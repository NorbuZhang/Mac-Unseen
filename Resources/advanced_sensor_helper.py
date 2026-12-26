#!/usr/bin/python3
# SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
# Original Mac Unseen contributions under MPL-2.0. See Resources/Attributions.txt for upstream notices.

"""Read undocumented Apple SPU sensors and publish a local JSON snapshot.

The helper is intentionally read-only. It enables reporting on AppleSPUHID
drivers, listens for input reports, and invokes the iSMC-derived probe for
thermal/electrical telemetry.

Apple SPU access patterns and report layouts are adapted from
olvvier/apple-silicon-accelerometer, Copyright (c) 2026 olvvier, under the
MIT License. The complete notice is bundled with Mac Unseen.
"""

from __future__ import annotations

import argparse
import collections
import copy
import ctypes
import ctypes.util
import json
import math
import os
import re
import signal
import struct
import subprocess
import sys
import tempfile
import threading
import time

PAGE_VENDOR = 0xFF00
PAGE_SENSOR = 0x0020
USAGE_ACCEL = 3
USAGE_GYRO = 9
USAGE_ALS = 4
USAGE_LID = 138

IMU_REPORT_LEN = 22
IMU_DATA_OFFSET = 6
ALS_REPORT_LEN = 122
REPORT_BUFFER_SIZE = 4096
REPORT_INTERVAL_US = 5000
SPU_FIRST_REPORT_TIMEOUT = 5.0
IOHID_REPORT_TYPE_FEATURE = 2
ACTIVE_SNAPSHOT_INTERVAL = 0.1
BATTERY_SNAPSHOT_INTERVAL = 0.5
SNAPSHOT_HEARTBEAT_INTERVAL = 2.0
CONFIG_POLL_INTERVAL = 0.25
LID_POLL_INTERVAL = 1.0 / 15.0
LUX_POLL_INTERVAL = 1.0
LUX_RETRY_INTERVAL = 5.0
RAW_SAMPLE_RATE = 200
DEFAULT_SAMPLE_RATE = 100
MINIMUM_IMU_HARDWARE_RATE = 50
Q16_SCALE = 65536.0

CF_UTF8 = 0x08000100
CF_SINT32 = 3
CF_SINT64 = 4

state_lock = threading.Lock()
stop_event = threading.Event()
configuration_changed = threading.Condition()

state = {
    "status": "starting",
    "timestamp": time.time(),
    "collectorTimestamps": {},
    "collectorErrors": {},
    "capabilities": {
        "accelerometer": "unknown",
        "gyroscope": "unknown",
        "lidAngle": "unknown",
        "spectral": "unknown",
        "ambientLux": "unknown",
        "fans": "unknown",
        "temperature": "unknown",
        "power": "unknown",
    },
    "motion": {
        "accelerometer": None,
        "gyroscope": None,
        "vibration": {
            "rms": 0.0,
            "peak": 0.0,
            "sampleRate": 0.0,
        },
    },
    "environment": {
        "lidAngle": None,
        "alsIntensity": None,
        "lux": None,
        "spectralChannels": [],
    },
    "storageSmart": {
        "available": False,
    },
    "livePower": {},
    "ismc": {},
    "errors": [],
}

accel_decimation = 0
gyro_decimation = 0
imu_decimation = RAW_SAMPLE_RATE // DEFAULT_SAMPLE_RATE
imu_hardware_rate = RAW_SAMPLE_RATE
app_active = True
active_section = "overview"
background_vibration_seconds = 0
section_generation = 0
sample_counter = 0
sample_window_start = time.monotonic()
last_gyro_time = None
yaw_degrees = 0.0
callback_roots = []
model_identifier = None
spu_ready_event = threading.Event()
spu_sensor_lock = threading.Lock()
spu_opened_capabilities = set()
spu_reported_capabilities = set()


def append_error(message: str) -> None:
    with state_lock:
        errors = state.setdefault("errors", [])
        if not errors or errors[-1] != message:
            errors.append(message)
            del errors[:-8]


def apply_configuration(configuration: dict) -> None:
    global app_active, active_section
    global section_generation, imu_decimation
    global imu_hardware_rate, background_vibration_seconds
    if not isinstance(configuration, dict):
        return
    allowed_rates = (25, 50, 100, 200)
    requested = int(
        configuration.get("imuSampleRate", DEFAULT_SAMPLE_RATE)
    )
    if requested not in allowed_rates:
        return
    interval = configuration.get("backgroundVibrationSeconds", 0)
    vibration = interval if type(interval) is int and interval in (1, 2, 5, 10, 30, 60) else 0
    active = bool(configuration.get("appActive", True))
    section = str(configuration.get("activeSection", "overview")) if active else "inactive"
    high_rate = bool(configuration.get("highRateActive", False))
    effective_rate = requested if high_rate and section == "motion" else 25
    hardware_rate = max(MINIMUM_IMU_HARDWARE_RATE, effective_rate)

    with configuration_changed:
        changed = (active, section) != (app_active, active_section)
        app_active, active_section = active, section
        background_vibration_seconds = vibration
        imu_hardware_rate = hardware_rate
        imu_decimation = max(1, round(hardware_rate / effective_rate))
        # Only changing pages should restart long-running work such as SMART.
        if changed:
            section_generation += 1
            configuration_changed.notify_all()


def load_configuration(path: str, previous_mtime=None):
    try:
        modified_ns = os.stat(path).st_mtime_ns
        if modified_ns != previous_mtime:
            with open(path, "r", encoding="utf-8") as stream:
                apply_configuration(json.load(stream))
        return modified_ns
    except (OSError, ValueError, TypeError, OverflowError):
        return previous_mtime


def request_stop() -> None:
    with configuration_changed:
        stop_event.set()
        configuration_changed.notify_all()
    spu_ready_event.set()


def poll_configuration(path: str, last_modified_ns, stop_path: str) -> None:
    # One file watcher serves every collector and the snapshot publisher.
    while not stop_event.is_set():
        if os.path.exists(stop_path):
            request_stop()
            return
        last_modified_ns = load_configuration(path, last_modified_ns)
        stop_event.wait(CONFIG_POLL_INTERVAL)


def wait_for_configuration_change(timeout: float | None, generation: int) -> None:
    # Checking the generation under the same lock as notify_all avoids a lost
    # wake-up when a command finishes just as the user switches pages.
    with configuration_changed:
        configuration_changed.wait_for(
            lambda: stop_event.is_set() or section_generation != generation,
            timeout,
        )


def set_collector_error(name: str, message) -> None:
    with state_lock:
        errors = state.setdefault("collectorErrors", {})
        if message:
            errors[name] = message
        else:
            errors.pop(name, None)


def set_capability(name: str, status: str) -> None:
    with state_lock:
        state["capabilities"][name] = status


def mark_spu_opened(name: str) -> None:
    with spu_sensor_lock:
        spu_opened_capabilities.add(name)
    set_capability(name, "probing")


def mark_spu_report(name: str) -> None:
    with spu_sensor_lock:
        if name not in spu_reported_capabilities:
            spu_reported_capabilities.add(name)
            set_capability(name, "available")


def expire_missing_spu_reports(capabilities) -> None:
    with spu_sensor_lock:
        missing = [
            capability
            for capability in capabilities
            if capability in spu_opened_capabilities
            and capability not in spu_reported_capabilities
        ]
        for capability in missing:
            set_capability(capability, "unsupported")


def is_known_fanless_model() -> bool:
    global model_identifier
    if model_identifier is None:
        process = subprocess.run(
            ["/usr/sbin/sysctl", "-n", "hw.model"],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        model_identifier = process.stdout.strip()
    return (
        model_identifier.startswith("MacBookAir")
        or model_identifier == "Mac17,5"
    )


def normalized_ismc_section(decoded: dict, section_name: str) -> dict:
    candidate = decoded.get(section_name)
    if isinstance(candidate, dict) and not any(
        key in candidate for key in ("key", "value", "quantity", "unit")
    ):
        return candidate
    return decoded


def atomic_write_json(path: str, payload: dict) -> None:
    directory = os.path.dirname(path)
    os.makedirs(directory, mode=0o755, exist_ok=True)
    fd, temporary_path = tempfile.mkstemp(prefix=".snapshot-", dir=directory)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            json.dump(payload, stream, ensure_ascii=False, separators=(",", ":"))
        os.chmod(temporary_path, 0o644)
        os.replace(temporary_path, path)
    finally:
        try:
            os.unlink(temporary_path)
        except FileNotFoundError:
            pass


def snapshot_for_section(section: str) -> dict:
    """Publish visible readings plus an opt-in vibration summary."""
    snapshot = {
        "status": state["status"],
        "timestamp": state["timestamp"],
        "collectorTimestamps": dict(state["collectorTimestamps"]),
        "collectorErrors": dict(state["collectorErrors"]),
        "capabilities": dict(state["capabilities"]),
        "errors": list(state["errors"]),
    }
    if section == "motion":
        motion = copy.deepcopy(state["motion"])
        # Estimate tilt once per published frame, not on every 25–200 Hz report.
        # A background vibration sample contains only a timestamp.
        accel = motion["accelerometer"]
        motion["orientation"] = None
        if accel and all(axis in accel for axis in ("x", "y", "z")):
            x, y, z = accel["x"], accel["y"], accel["z"]
            # At rest gravity points down (-Z). Right edge down is positive
            # roll about Y. Hinge up is positive pitch about X.
            if x or y or z:
                motion["orientation"] = {
                    "roll": math.degrees(math.atan2(x, -z)) if x or z else 0.0,
                    "pitch": math.degrees(math.atan2(-y, math.hypot(x, z))),
                    "yaw": yaw_degrees,
                }
        snapshot["motion"] = motion
    elif section == "environment":
        snapshot["environment"] = copy.deepcopy(state["environment"])
    elif section == "storage":
        snapshot["storageSmart"] = copy.deepcopy(state["storageSmart"])
    else:
        ismc_section = {
            "overview": "Power",
            "battery": "Power",
            "fans": "Fans",
            "temperature": "Temperature",
        }.get(section)
        if ismc_section:
            snapshot["ismc"] = {
                ismc_section: copy.deepcopy(
                    state["ismc"].get(ismc_section, {})
                )
            }
        if section == "battery":
            snapshot["livePower"] = copy.deepcopy(state["livePower"])
    if background_vibration_seconds and section != "motion":
        accel = state["motion"]["accelerometer"]
        if accel is not None:
            snapshot["motion"] = {
                "accelerometer": {"timestamp": accel["timestamp"]},
                "vibration": {"rms": state["motion"]["vibration"]["rms"]},
            }
    return snapshot


def complete_fan_count(values: dict) -> int | None:
    """Accept zero fans and stopped fans, but retry incomplete legacy readings."""
    entry = values.get("Fan Count")
    if not isinstance(entry, dict) or entry.get("type") != "probe":
        return None
    count = entry.get("quantity")
    if type(count) not in (int, float) or not 0 <= count <= 32 or int(count) != count:
        return None
    for index in range(1, int(count) + 1):
        speed = values.get(f"Fan {index} Current Speed")
        rpm = speed.get("quantity") if isinstance(speed, dict) else None
        if type(rpm) not in (int, float) or not math.isfinite(rpm) or rpm < 0:
            return None
    return int(count)


def read_fan_speeds(fan_probe_path: str) -> tuple[int, dict]:
    process = subprocess.run(
        [fan_probe_path],
        capture_output=True,
        text=True,
        timeout=5,
        check=False,
    )
    if process.returncode != 0:
        message = process.stderr.strip().splitlines()
        raise RuntimeError(message[-1] if message else "fan probe failed")
    decoded = json.loads(process.stdout)
    fan_count = int(decoded.get("fanCount", 0))
    values = {}
    for speed in decoded.get("speeds", []):
        index = int(speed["index"])
        key = str(speed["key"])
        rpm = float(speed["rpm"])
        values[f"Fan {index} Current Speed"] = {
            "key": key,
            "type": "probe",
            "value": f"{rpm:.0f} rpm",
            "quantity": rpm,
            "unit": "rpm",
        }
    return fan_count, values


def metric_quantity(entry):
    if not isinstance(entry, dict):
        return None
    quantity = smart_number(entry.get("quantity"))
    if quantity is not None:
        return quantity
    value = entry.get("value")
    if isinstance(value, str):
        match = re.search(r"[-+]?(?:\d+(?:\.\d*)?|\.\d+)", value)
        if match:
            return float(match.group(0))
    return smart_number(value)


def probe_power_metrics(decoded: dict) -> dict:
    metrics = {}
    for field, name, key in (
        ("inputPower", "DC In", "PDTR"),
        ("systemPower", "System Total", "PSTR"),
        ("batteryPower", "Battery", "PPBR"),
    ):
        value = smart_number(decoded.get(field))
        if value is None or not math.isfinite(value) or abs(value) > 1000:
            continue
        metrics[name] = {
            "key": key,
            "type": "probe",
            "value": f"{value:.6f} W",
            "quantity": value,
            "unit": "W",
        }
    return metrics


def live_power_payload(values: dict, decoded: dict, timestamp: float) -> dict:
    payload = {"timestamp": timestamp}
    for field, name in (
        ("inputPower", "DC In"),
        ("batteryPower", "Battery"),
        ("systemPower", "System Total"),
    ):
        quantity = metric_quantity(values.get(name))
        if quantity is not None and math.isfinite(quantity):
            payload[field] = quantity
    input_voltage = smart_number(decoded.get("inputVoltage"))
    if (
        input_voltage is not None
        and math.isfinite(input_voltage)
        and 0 < input_voltage <= 100
    ):
        payload["inputVoltage"] = input_voltage
        input_power = smart_number(payload.get("inputPower"))
        if input_power is not None and input_voltage > 0.1:
            payload["inputCurrent"] = abs(input_power) / input_voltage
    return payload


def read_ismc_power(ismc_path: str) -> dict:
    process = subprocess.run(
        [ismc_path, "-o", "json", "power"],
        capture_output=True,
        text=True,
        timeout=20,
        check=False,
    )
    output = process.stdout.strip()
    decoded = json.loads(output) if output else {}
    values = normalized_ismc_section(decoded, "Power")
    if not values:
        raise RuntimeError("iSMC power returned no readings")
    return values


def poll_live_power(power_probe_path: str, ismc_path: str) -> None:
    while not stop_event.is_set():
        generation = section_generation
        if not app_active or active_section != "battery":
            wait_for_configuration_change(None, generation)
            continue

        values = {}
        decoded = {}
        error = None
        used_fallback = False
        try:
            process = subprocess.run(
                [power_probe_path],
                capture_output=True,
                text=True,
                timeout=3,
                check=False,
            )
            decoded = json.loads(process.stdout.strip() or "{}")
            values = probe_power_metrics(decoded)
            if process.returncode != 0 or not values:
                message = process.stderr.strip().splitlines()
                raise RuntimeError(
                    message[-1]
                    if message
                    else "live power probe returned no readings"
                )
        except Exception as exc:
            used_fallback = True
            probe_error = f"LivePowerProbe: {exc}"
            try:
                values = read_ismc_power(ismc_path)
                decoded = {}
            except Exception as fallback_exc:
                error = f"{probe_error}; iSMC fallback: {fallback_exc}"

        if values:
            now = time.time()
            with state_lock:
                state["livePower"] = live_power_payload(values, decoded, now)
                state.setdefault("ismc", {})["Power"] = values
                state["collectorTimestamps"]["livePower"] = now
                state["collectorTimestamps"]["power"] = now
            set_capability("power", "available")
        elif error:
            set_capability("power", "unreadable")
        set_collector_error("livePower", error)
        wait_for_configuration_change(1.0 if used_fallback else 0.5, generation)


def poll_ismc(ismc_path: str, fan_probe_path: str) -> None:
    while not stop_event.is_set():
        generation = section_generation
        section = active_section
        collector = None
        command = None
        if app_active and section == "overview":
            collector = "power"
            command = "power"
        elif app_active and section == "fans":
            collector = "fans"
            command = "fans"
        elif app_active and section == "temperature":
            collector = "temperature"
            command = "temp"
        if command is None:
            wait_for_configuration_change(None, generation)
            continue

        try:
            process = subprocess.run(
                [ismc_path, "-o", "json", command],
                capture_output=True,
                text=True,
                timeout=20,
                check=False,
            )
            output = process.stdout.strip()
            decoded = json.loads(output) if output else {}
            section_name = {
                "power": "Power",
                "fans": "Fans",
                "temperature": "Temperature",
            }[collector]
            values = normalized_ismc_section(decoded, section_name)
            collector_error = None
            hardware_absent = False
            if section_name == "Fans":
                try:
                    fan_count = complete_fan_count(values)
                    if fan_count is None:
                        fan_count, live_speeds = read_fan_speeds(fan_probe_path)
                        values["Fan Count"] = {
                            "key": "FNum",
                            "type": "probe",
                            "value": str(fan_count),
                            "quantity": fan_count,
                            "unit": "",
                        }
                        values.update(live_speeds)
                        if fan_count > 0 and not live_speeds:
                            collector_error = "Fan speed keys are present but returned no readings"
                    hardware_absent = fan_count == 0
                    set_capability(
                        "fans",
                        "unsupported" if fan_count == 0 else "available",
                    )
                except Exception as exc:
                    if is_known_fanless_model():
                        hardware_absent = True
                        set_capability("fans", "unsupported")
                        values["Fan Count"] = {
                            "key": "FNum",
                            "type": "inferred",
                            "value": "0",
                            "quantity": 0,
                            "unit": "",
                        }
                    else:
                        set_capability("fans", "unreadable")
                        collector_error = f"Fan speed probe: {exc}"
            elif section_name == "Temperature":
                set_capability(
                    "temperature",
                    "available" if values else "unsupported",
                )
            elif section_name == "Power":
                set_capability(
                    "power",
                    "available" if values else "unsupported",
                )
            if not values:
                raise RuntimeError(f"iSMC {command} returned no readings")
            with state_lock:
                telemetry = state.setdefault("ismc", {})
                if section_name == "Fans":
                    existing = telemetry.get("Fans", {})
                    count = metric_quantity(values.get("Fan Count"))
                    if count and count == metric_quantity(existing.get("Fan Count")):
                        for name, entry in existing.items():
                            if name.endswith(("Minimal Speed", "Maximum Speed", "Safe Speed")):
                                values.setdefault(name, entry)
                telemetry[section_name] = values
                state["collectorTimestamps"][collector] = time.time()
            set_collector_error(collector, collector_error)
            if (
                collector_error is None
                and not hardware_absent
                and process.returncode != 0
                and process.stderr.strip()
            ):
                message = process.stderr.strip().splitlines()[-1]
                set_collector_error(collector, f"iSMC: {message}")
                append_error("iSMC: " + message)
        except Exception as exc:
            if collector in ("temperature", "power"):
                with state_lock:
                    capability = state["capabilities"].get(collector)
                if capability != "unsupported":
                    set_capability(collector, "unreadable")
            set_collector_error(collector, f"iSMC: {exc}")
            append_error(f"iSMC unavailable: {exc}")
        wait_for_configuration_change(1.0, generation)


LUX_QUERIES = (
    ("/usr/sbin/ioreg", "-l", "-w0", "-r", "-c", "AppleSPUHIDDevice"),
    ("/usr/sbin/ioreg", "-l", "-w0", "-r", "-n", "als"),
    ("/usr/sbin/ioreg", "-l", "-w0", "-r", "-c", "AppleLMUController"),
    ("/usr/sbin/ioreg", "-l", "-w0", "-r", "-c", "AppleHIDALSService"),
)


def poll_environment_lux() -> None:
    preferred_query = None
    registry_service = None
    iokit = None
    try:
        (
            iokit,
            core_foundation,
            _allocator,
            _run_loop_mode,
            _mach_to_seconds,
            cf_string,
            _cf_number32,
            _property_integer,
        ) = initialize_iokit()
        registry_service = find_lux_registry_service(iokit)

        while not stop_event.is_set():
            generation = section_generation
            if not app_active or active_section != "environment":
                wait_for_configuration_change(None, generation)
                continue
            lux = None
            try:
                lux = read_registry_lux(
                    iokit,
                    core_foundation,
                    registry_service,
                    cf_string,
                )
                matched_query = None
                if lux is None:
                    queries = (
                        (preferred_query,)
                        if preferred_query is not None
                        else LUX_QUERIES
                    )
                    lux, matched_query = read_current_lux(queries)
                if lux is None and preferred_query is not None:
                    fallback_queries = tuple(
                        query for query in LUX_QUERIES
                        if query != preferred_query
                    )
                    lux, matched_query = read_current_lux(
                        fallback_queries
                    )
                if lux is not None:
                    if matched_query is not None:
                        preferred_query = matched_query
                    with state_lock:
                        state["environment"]["lux"] = lux
                        state["collectorTimestamps"]["environment"] = (
                            time.time()
                        )
                    set_capability("ambientLux", "available")
                else:
                    preferred_query = None
                    set_capability("ambientLux", "unsupported")
            except Exception:
                lux = None
                preferred_query = None
                set_capability("ambientLux", "unreadable")
            wait_for_configuration_change(
                LUX_POLL_INTERVAL
                if lux is not None
                else LUX_RETRY_INTERVAL,
                generation,
            )
    except Exception:
        set_capability("ambientLux", "unreadable")
    finally:
        if registry_service is not None and iokit is not None:
            iokit.IOObjectRelease(registry_service)


def read_current_lux(queries=LUX_QUERIES):
    for query in queries:
        process = subprocess.run(
            query,
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )
        matches = re.findall(r'"CurrentLux"\s*=\s*(\d+)', process.stdout)
        if matches:
            return float(matches[-1]), query
    return None, None


def smart_number(value):
    if isinstance(value, (int, float)):
        return value
    if isinstance(value, str):
        try:
            return float(value)
        except ValueError:
            return None
    return None


def poll_storage_smart(smartctl_path: str) -> None:
    while not stop_event.is_set():
        generation = section_generation
        if not app_active or active_section != "storage":
            wait_for_configuration_change(None, generation)
            continue
        try:
            process = subprocess.run(
                [smartctl_path, "-a", "-j", "/dev/disk0"],
                capture_output=True,
                text=True,
                timeout=20,
                check=False,
            )
            decoded = json.loads(process.stdout)
            log = decoded.get("nvme_smart_health_information_log", {})
            percentage_used = smart_number(log.get("percentage_used"))
            units_read = smart_number(log.get("data_units_read"))
            units_written = smart_number(log.get("data_units_written"))
            temperature = smart_number(log.get("temperature"))
            smart_status = decoded.get("smart_status", {})
            payload = {
                "available": bool(log),
                "healthPercentage": (
                    max(0.0, min(100.0, 100.0 - percentage_used))
                    if percentage_used is not None
                    else None
                ),
                "percentageUsed": percentage_used,
                "totalBytesRead": (
                    units_read * 512000 if units_read is not None else None
                ),
                "totalBytesWritten": (
                    units_written * 512000 if units_written is not None else None
                ),
                "powerOnHours": smart_number(log.get("power_on_hours")),
                "powerCycles": smart_number(log.get("power_cycles")),
                "unsafeShutdowns": smart_number(log.get("unsafe_shutdowns")),
                "mediaErrors": smart_number(log.get("media_errors")),
                "availableSpare": smart_number(log.get("available_spare")),
                "temperature": temperature,
                "passed": smart_status.get("passed"),
            }
            with state_lock:
                state["storageSmart"] = payload
                state["collectorTimestamps"]["storage"] = time.time()
            if not log and process.stderr.strip():
                append_error(
                    "SMART: " + process.stderr.strip().splitlines()[-1]
                )
        except Exception as exc:
            append_error(f"SMART unavailable: {exc}")
        wait_for_configuration_change(300.0, generation)


def initialize_iokit():
    iokit = ctypes.cdll.LoadLibrary(ctypes.util.find_library("IOKit"))
    core_foundation = ctypes.cdll.LoadLibrary(
        ctypes.util.find_library("CoreFoundation")
    )
    libc = ctypes.cdll.LoadLibrary(ctypes.util.find_library("c"))

    allocator = ctypes.c_void_p.in_dll(
        core_foundation, "kCFAllocatorDefault"
    )
    run_loop_mode = ctypes.c_void_p.in_dll(
        core_foundation, "kCFRunLoopDefaultMode"
    )

    iokit.IOServiceMatching.restype = ctypes.c_void_p
    iokit.IOServiceMatching.argtypes = [ctypes.c_char_p]
    iokit.IOServiceNameMatching.restype = ctypes.c_void_p
    iokit.IOServiceNameMatching.argtypes = [ctypes.c_char_p]
    iokit.IOServiceGetMatchingServices.restype = ctypes.c_int
    iokit.IOServiceGetMatchingServices.argtypes = [
        ctypes.c_uint,
        ctypes.c_void_p,
        ctypes.POINTER(ctypes.c_uint),
    ]
    iokit.IOIteratorNext.restype = ctypes.c_uint
    iokit.IOIteratorNext.argtypes = [ctypes.c_uint]
    iokit.IOObjectRelease.argtypes = [ctypes.c_uint]
    iokit.IORegistryEntryCreateCFProperty.restype = ctypes.c_void_p
    iokit.IORegistryEntryCreateCFProperty.argtypes = [
        ctypes.c_uint,
        ctypes.c_void_p,
        ctypes.c_void_p,
        ctypes.c_uint,
    ]
    iokit.IORegistryEntrySearchCFProperty.restype = ctypes.c_void_p
    iokit.IORegistryEntrySearchCFProperty.argtypes = [
        ctypes.c_uint,
        ctypes.c_char_p,
        ctypes.c_void_p,
        ctypes.c_void_p,
        ctypes.c_uint,
    ]
    iokit.IORegistryEntrySetCFProperty.restype = ctypes.c_int
    iokit.IORegistryEntrySetCFProperty.argtypes = [
        ctypes.c_uint,
        ctypes.c_void_p,
        ctypes.c_void_p,
    ]
    iokit.IOHIDDeviceCreate.restype = ctypes.c_void_p
    iokit.IOHIDDeviceCreate.argtypes = [ctypes.c_void_p, ctypes.c_uint]
    iokit.IOHIDDeviceOpen.restype = ctypes.c_int
    iokit.IOHIDDeviceOpen.argtypes = [ctypes.c_void_p, ctypes.c_int]
    iokit.IOHIDDeviceClose.restype = ctypes.c_int
    iokit.IOHIDDeviceClose.argtypes = [ctypes.c_void_p, ctypes.c_int]
    iokit.IOHIDDeviceGetReport.restype = ctypes.c_int
    iokit.IOHIDDeviceGetReport.argtypes = [
        ctypes.c_void_p,
        ctypes.c_int,
        ctypes.c_long,
        ctypes.POINTER(ctypes.c_uint8),
        ctypes.POINTER(ctypes.c_long),
    ]
    iokit.IOHIDDeviceRegisterInputReportWithTimeStampCallback.restype = None
    iokit.IOHIDDeviceRegisterInputReportWithTimeStampCallback.argtypes = [
        ctypes.c_void_p,
        ctypes.c_void_p,
        ctypes.c_long,
        ctypes.c_void_p,
        ctypes.c_void_p,
    ]
    iokit.IOHIDDeviceScheduleWithRunLoop.restype = None
    iokit.IOHIDDeviceScheduleWithRunLoop.argtypes = [
        ctypes.c_void_p,
        ctypes.c_void_p,
        ctypes.c_void_p,
    ]

    core_foundation.CFStringCreateWithCString.restype = ctypes.c_void_p
    core_foundation.CFStringCreateWithCString.argtypes = [
        ctypes.c_void_p,
        ctypes.c_char_p,
        ctypes.c_uint32,
    ]
    core_foundation.CFNumberCreate.restype = ctypes.c_void_p
    core_foundation.CFNumberCreate.argtypes = [
        ctypes.c_void_p,
        ctypes.c_int,
        ctypes.c_void_p,
    ]
    core_foundation.CFNumberGetValue.restype = ctypes.c_bool
    core_foundation.CFNumberGetValue.argtypes = [
        ctypes.c_void_p,
        ctypes.c_int,
        ctypes.c_void_p,
    ]
    core_foundation.CFRunLoopGetCurrent.restype = ctypes.c_void_p
    core_foundation.CFRunLoopRunInMode.restype = ctypes.c_int32
    core_foundation.CFRunLoopRunInMode.argtypes = [
        ctypes.c_void_p,
        ctypes.c_double,
        ctypes.c_bool,
    ]
    core_foundation.CFRelease.argtypes = [ctypes.c_void_p]

    class MachTimebaseInfo(ctypes.Structure):
        _fields_ = [("numer", ctypes.c_uint32), ("denom", ctypes.c_uint32)]

    libc.mach_timebase_info.restype = ctypes.c_int
    libc.mach_timebase_info.argtypes = [ctypes.POINTER(MachTimebaseInfo)]
    timebase = MachTimebaseInfo()
    libc.mach_timebase_info(ctypes.byref(timebase))
    mach_to_seconds = (timebase.numer / timebase.denom) * 1e-9

    def cf_string(value: str):
        return core_foundation.CFStringCreateWithCString(
            None, value.encode("utf-8"), CF_UTF8
        )

    def cf_number32(value: int):
        raw = ctypes.c_int32(value)
        return core_foundation.CFNumberCreate(
            None, CF_SINT32, ctypes.byref(raw)
        )

    def property_integer(service: int, key: str):
        key_ref = cf_string(key)
        value_ref = iokit.IORegistryEntryCreateCFProperty(
            service, key_ref, None, 0
        )
        core_foundation.CFRelease(key_ref)
        if not value_ref:
            return None
        raw = ctypes.c_long()
        ok = core_foundation.CFNumberGetValue(
            value_ref, CF_SINT64, ctypes.byref(raw)
        )
        core_foundation.CFRelease(value_ref)
        return raw.value if ok else None

    return (
        iokit,
        core_foundation,
        allocator,
        run_loop_mode,
        mach_to_seconds,
        cf_string,
        cf_number32,
        property_integer,
    )


def find_lux_registry_service(iokit):
    matching = iokit.IOServiceNameMatching(b"als")
    iterator = ctypes.c_uint()
    if iokit.IOServiceGetMatchingServices(
        0, matching, ctypes.byref(iterator)
    ) != 0:
        return None
    service = iokit.IOIteratorNext(iterator.value)
    if iterator.value:
        iokit.IOObjectRelease(iterator.value)
    return service or None


def read_registry_lux(iokit, core_foundation, service, cf_string):
    if service is None:
        return None
    key_ref = cf_string("CurrentLux")
    value_ref = iokit.IORegistryEntrySearchCFProperty(
        service,
        b"IOService",
        key_ref,
        None,
        1,
    )
    core_foundation.CFRelease(key_ref)
    if not value_ref:
        return None
    raw = ctypes.c_long()
    ok = core_foundation.CFNumberGetValue(
        value_ref, CF_SINT64, ctypes.byref(raw)
    )
    core_foundation.CFRelease(value_ref)
    return float(raw.value) if ok else None


def spu_settings():
    return imu_hardware_rate, app_active and active_section == "environment"


def configure_spu_drivers(
    iokit, core_foundation, cf_string, cf_number32, property_integer, settings
) -> None:
    hardware_rate, environment = settings
    matching = iokit.IOServiceMatching(b"AppleSPUHIDDriver")
    iterator = ctypes.c_uint()
    iokit.IOServiceGetMatchingServices(0, matching, ctypes.byref(iterator))
    while True:
        service = iokit.IOIteratorNext(iterator.value)
        if not service:
            break
        usage_page = property_integer(service, "PrimaryUsagePage") or 0
        usage = property_integer(service, "PrimaryUsage") or 0
        if (usage_page, usage) in (
            (PAGE_VENDOR, USAGE_ACCEL),
            (PAGE_VENDOR, USAGE_GYRO),
        ):
            report_interval = round(1_000_000 / hardware_rate)
        elif (usage_page, usage) == (PAGE_VENDOR, USAGE_ALS):
            report_interval = (
                REPORT_INTERVAL_US
                if environment
                else round(1_000_000 / MINIMUM_IMU_HARDWARE_RATE)
            )
        else:
            iokit.IOObjectRelease(service)
            continue
        for key, value in (
            ("SensorPropertyReportingState", 1),
            ("SensorPropertyPowerState", 1),
            ("ReportInterval", report_interval),
        ):
            key_ref = cf_string(key)
            value_ref = cf_number32(value)
            iokit.IORegistryEntrySetCFProperty(
                service, key_ref, value_ref
            )
            core_foundation.CFRelease(key_ref)
            core_foundation.CFRelease(value_ref)
        iokit.IOObjectRelease(service)
    if iterator.value:
        iokit.IOObjectRelease(iterator.value)


def poll_lid_angle() -> None:
    device = None
    iokit = None
    try:
        (
            iokit,
            _core_foundation,
            allocator,
            _run_loop_mode,
            _mach_to_seconds,
            _cf_string,
            _cf_number32,
            property_integer,
        ) = initialize_iokit()

        matching = iokit.IOServiceMatching(b"AppleSPUHIDDevice")
        iterator = ctypes.c_uint()
        iokit.IOServiceGetMatchingServices(
            0, matching, ctypes.byref(iterator)
        )
        while True:
            service = iokit.IOIteratorNext(iterator.value)
            if not service:
                break
            usage_page = property_integer(service, "PrimaryUsagePage") or 0
            usage = property_integer(service, "PrimaryUsage") or 0
            if usage_page == PAGE_SENSOR and usage == USAGE_LID:
                mark_spu_opened("lidAngle")
                device = iokit.IOHIDDeviceCreate(allocator, service)
                iokit.IOObjectRelease(service)
                break
            iokit.IOObjectRelease(service)

        if iterator.value:
            iokit.IOObjectRelease(iterator.value)
        if device is None:
            set_capability("lidAngle", "unsupported")
            return
        if iokit.IOHIDDeviceOpen(device, 0) != 0:
            set_capability("lidAngle", "unreadable")
            return

        report = (ctypes.c_uint8 * 8)()
        while not stop_event.is_set():
            generation = section_generation
            if not app_active or active_section != "environment":
                wait_for_configuration_change(None, generation)
                continue
            length = ctypes.c_long(len(report))
            result = iokit.IOHIDDeviceGetReport(
                device,
                IOHID_REPORT_TYPE_FEATURE,
                1,
                report,
                ctypes.byref(length),
            )
            if result == 0 and length.value >= 3:
                angle = (int(report[2]) << 8) | int(report[1])
                if angle <= 0x1FF:
                    with state_lock:
                        state["environment"]["lidAngle"] = float(angle)
                        state["collectorTimestamps"]["lidAngle"] = time.time()
                    mark_spu_report("lidAngle")
            wait_for_configuration_change(LID_POLL_INTERVAL, generation)
    except Exception as exc:
        set_capability("lidAngle", "unreadable")
        set_collector_error("lidAngle", f"Lid angle unavailable: {exc}")
    finally:
        if device is not None and iokit is not None:
            iokit.IOHIDDeviceClose(device, 0)
            _core_foundation.CFRelease(device)


class VibrationWindow:
    """Rolling RMS and peak over the same 300 accepted accelerometer samples."""

    def __init__(self, capacity=300):
        self.samples = collections.deque(maxlen=capacity)
        self.peaks = collections.deque()
        self.total = 0.0
        self.until_rebase = capacity

    def append(self, value: float) -> tuple[float, float]:
        if len(self.samples) == self.samples.maxlen:
            expired = self.samples[0]
            self.total -= expired * expired
            if expired == self.peaks[0]:
                self.peaks.popleft()
        self.samples.append(value)
        self.total += value * value
        # A newer, larger sample outlives all smaller candidates it replaces.
        while self.peaks and self.peaks[-1] < value:
            self.peaks.pop()
        self.peaks.append(value)
        self.until_rebase -= 1
        if not self.until_rebase or not self.peaks[0]:
            # Bound floating-point drift to one window, including long sessions.
            self.total = math.fsum(x * x for x in self.samples) if self.peaks[0] else 0.0
            self.until_rebase = self.samples.maxlen
        return math.sqrt(max(0.0, self.total) / len(self.samples)), self.peaks[0]


def imu_vector(report):
    """Both SPU reports store signed Q16 X, Y, Z in the same order."""
    x, y, z = struct.unpack_from("<iii", report, IMU_DATA_OFFSET)
    return x / Q16_SCALE, y / Q16_SCALE, z / Q16_SCALE


def register_sensors():
    vibration_window = VibrationWindow()
    (
        iokit,
        core_foundation,
        allocator,
        run_loop_mode,
        mach_to_seconds,
        cf_string,
        cf_number32,
        property_integer,
    ) = initialize_iokit()

    callback_type = ctypes.CFUNCTYPE(
        None,
        ctypes.c_void_p,
        ctypes.c_int,
        ctypes.c_void_p,
        ctypes.c_int,
        ctypes.c_uint32,
        ctypes.POINTER(ctypes.c_uint8),
        ctypes.c_long,
        ctypes.c_uint64,
    )

    def on_accelerometer(
        context, result, sender, report_type, report_id, report, length, timestamp
    ):
        del context, result, sender, report_type, report_id
        global accel_decimation, sample_counter, sample_window_start
        foreground = app_active and active_section == "motion"
        if not foreground and not background_vibration_seconds:
            return
        if length != IMU_REPORT_LEN:
            return
        accel_decimation += 1
        if accel_decimation < imu_decimation:
            return
        accel_decimation = 0

        x, y, z = imu_vector(ctypes.string_at(report, length))
        magnitude = math.sqrt(x * x + y * y + z * z)
        dynamic = abs(magnitude - 1.0)
        rms, peak = vibration_window.append(dynamic)
        if not foreground:
            # Only the RMS chart is enabled. Skip orientation and gyroscope work.
            with state_lock:
                state["motion"]["accelerometer"] = {"timestamp": timestamp * mach_to_seconds}
                state["motion"]["vibration"]["rms"] = rms
            return

        now = time.monotonic()
        sample_counter += 1
        elapsed = now - sample_window_start
        rate = None
        if elapsed >= 1.0:
            rate = sample_counter / elapsed
            sample_counter = 0
            sample_window_start = now

        with state_lock:
            state["motion"]["accelerometer"] = {
                "x": x,
                "y": y,
                "z": z,
                "magnitude": magnitude,
                "timestamp": timestamp * mach_to_seconds,
            }
            vibration = state["motion"]["vibration"]
            vibration["rms"] = rms
            vibration["peak"] = peak
            if rate is not None:
                vibration["sampleRate"] = rate
        mark_spu_report("accelerometer")

    def on_gyroscope(
        context, result, sender, report_type, report_id, report, length, timestamp
    ):
        del context, result, sender, report_type, report_id
        global gyro_decimation, last_gyro_time, yaw_degrees
        if not app_active or active_section != "motion":
            return
        if length != IMU_REPORT_LEN:
            return
        gyro_decimation += 1
        if gyro_decimation < imu_decimation:
            return
        gyro_decimation = 0

        x, y, z = imu_vector(ctypes.string_at(report, length))
        report_time = timestamp * mach_to_seconds
        with state_lock:
            if last_gyro_time is not None:
                delta = max(0.0, min(0.1, report_time - last_gyro_time))
                yaw_degrees = (yaw_degrees + z * delta + 180.0) % 360.0 - 180.0
            last_gyro_time = report_time
            state["motion"]["gyroscope"] = {
                "x": x,
                "y": y,
                "z": z,
                "magnitude": math.sqrt(x * x + y * y + z * z),
                "timestamp": report_time,
            }
        mark_spu_report("gyroscope")

    def on_ambient_light(
        context, result, sender, report_type, report_id, report, length, timestamp
    ):
        del context, result, sender, report_type, report_id, timestamp
        if not app_active or active_section != "environment":
            return
        if length != ALS_REPORT_LEN:
            return
        data = ctypes.string_at(report, length)
        channels = [struct.unpack_from("<I", data, offset)[0] for offset in (20, 24, 28, 32)]
        intensity = struct.unpack_from("<f", data, 40)[0]
        if not math.isfinite(intensity):
            return
        with state_lock:
            state["environment"]["alsIntensity"] = intensity
            state["environment"]["spectralChannels"] = channels
        mark_spu_report("spectral")

    callbacks = {
        (PAGE_VENDOR, USAGE_ACCEL): callback_type(on_accelerometer),
        (PAGE_VENDOR, USAGE_GYRO): callback_type(on_gyroscope),
        (PAGE_VENDOR, USAGE_ALS): callback_type(on_ambient_light),
    }
    callback_roots.extend(callbacks.values())

    initial_settings = spu_settings()
    configure_spu_drivers(
        iokit, core_foundation, cf_string, cf_number32, property_integer, initial_settings
    )

    capability_names = {
        (PAGE_VENDOR, USAGE_ACCEL): "accelerometer",
        (PAGE_VENDOR, USAGE_GYRO): "gyroscope",
        (PAGE_VENDOR, USAGE_ALS): "spectral",
    }
    seen = set()
    opened = []
    matching = iokit.IOServiceMatching(b"AppleSPUHIDDevice")
    iterator = ctypes.c_uint()
    iokit.IOServiceGetMatchingServices(0, matching, ctypes.byref(iterator))
    while True:
        service = iokit.IOIteratorNext(iterator.value)
        if not service:
            break
        usage_page = property_integer(service, "PrimaryUsagePage") or 0
        usage = property_integer(service, "PrimaryUsage") or 0
        callback = callbacks.get((usage_page, usage))
        if callback is not None:
            capability = capability_names[(usage_page, usage)]
            seen.add(capability)
            device = iokit.IOHIDDeviceCreate(allocator, service)
            if device and iokit.IOHIDDeviceOpen(device, 0) == 0:
                report_buffer = (ctypes.c_uint8 * REPORT_BUFFER_SIZE)()
                iokit.IOHIDDeviceRegisterInputReportWithTimeStampCallback(
                    device,
                    report_buffer,
                    REPORT_BUFFER_SIZE,
                    callback,
                    None,
                )
                iokit.IOHIDDeviceScheduleWithRunLoop(
                    device,
                    core_foundation.CFRunLoopGetCurrent(),
                    run_loop_mode,
                )
                opened.append((device, report_buffer))
                mark_spu_opened(capability)
            else:
                set_capability(capability, "unreadable")
        iokit.IOObjectRelease(service)

    if iterator.value:
        iokit.IOObjectRelease(iterator.value)
    callback_roots.extend(opened)
    for capability in capability_names.values():
        if capability not in seen:
            set_capability(capability, "unsupported")

    if not opened:
        return None
    return (
        iokit, core_foundation, run_loop_mode, cf_string, cf_number32,
        property_integer, initial_settings,
    )


def run_spu_loop() -> None:
    try:
        sensors = register_sensors()
        spu_ready_event.set()
        if sensors is None:
            # A run loop without any registered devices returns immediately.
            return
        (
            iokit, core_foundation, run_loop_mode, cf_string, cf_number32,
            property_integer, last_settings,
        ) = sensors
        while not stop_event.is_set():
            settings = spu_settings()
            if settings != last_settings:
                configure_spu_drivers(
                    iokit, core_foundation, cf_string, cf_number32, property_integer, settings
                )
                last_settings = settings
            # HID callbacks run as reports arrive, independently of the timeout.
            interactive = active_section in ("motion", "environment")
            core_foundation.CFRunLoopRunInMode(
                run_loop_mode, 0.05 if interactive else CONFIG_POLL_INTERVAL, False
            )
    except Exception as exc:
        append_error(f"SPU initialization failed: {exc}")
        for capability in (
            "accelerometer",
            "gyroscope",
            "spectral",
        ):
            set_capability(capability, "unreadable")
        set_collector_error("spu", f"SPU initialization failed: {exc}")
        spu_ready_event.set()


def monitor_spu_startup(timeout: float = 12.0) -> None:
    if spu_ready_event.wait(timeout):
        return
    for capability in (
        "accelerometer",
        "gyroscope",
        "spectral",
    ):
        set_capability(capability, "unreadable")
    message = "SPU sensor interface did not respond during initialization"
    set_collector_error("spu", message)
    append_error(message)


def monitor_spu_reports(timeout: float = SPU_FIRST_REPORT_TIMEOUT) -> None:
    section_capabilities = {
        "motion": ("accelerometer", "gyroscope"),
        "environment": ("spectral", "lidAngle"),
    }
    spu_ready_event.wait()
    while not stop_event.is_set():
        generation = section_generation
        capabilities = section_capabilities.get(active_section)
        if capabilities:
            wait_for_configuration_change(timeout, generation)
            if generation != section_generation or stop_event.is_set():
                continue
            expire_missing_spu_reports(capabilities)
        wait_for_configuration_change(None, generation)


def handle_signal(signum, frame):
    del signum, frame
    request_stop()


def snapshot_interval() -> float:
    if active_section in ("motion", "environment"):
        return ACTIVE_SNAPSHOT_INTERVAL
    if active_section == "battery":
        return BATTERY_SNAPSHOT_INTERVAL
    if active_section in ("overview", "temperature", "fans") or background_vibration_seconds == 1:
        return 1.0
    return SNAPSHOT_HEARTBEAT_INTERVAL


def publish_snapshots(output: str) -> None:
    last_write = 0.0
    last_payload = None
    previous_generation = None
    while not stop_event.is_set():
        generation = section_generation
        interval = snapshot_interval()
        if generation != previous_generation:
            # Let probes populate the first snapshot after a page switch.
            interval = min(interval, CONFIG_POLL_INTERVAL)
            previous_generation = generation
        wait_for_configuration_change(interval, generation)
        if stop_event.is_set() or generation != section_generation:
            continue
        now = time.monotonic()
        with state_lock:
            state["timestamp"] = time.time()
            snapshot = snapshot_for_section(active_section)
        comparable = dict(snapshot)
        comparable.pop("timestamp", None)
        if comparable != last_payload or now - last_write >= SNAPSHOT_HEARTBEAT_INTERVAL:
            atomic_write_json(output, snapshot)
            last_payload = comparable
            last_write = now


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", required=True)
    parser.add_argument("--stop", required=True)
    parser.add_argument("--ismc", required=True)
    parser.add_argument("--fan-probe", required=True)
    parser.add_argument("--power-probe", required=True)
    parser.add_argument("--smartctl", required=True)
    parser.add_argument("--config", required=True)
    args = parser.parse_args()

    if os.geteuid() != 0:
        print("advanced_sensor_helper requires administrator privileges", file=sys.stderr)
        return 2

    try:
        os.unlink(args.stop)
    except FileNotFoundError:
        pass

    signal.signal(signal.SIGTERM, handle_signal)
    signal.signal(signal.SIGINT, handle_signal)
    initial_config_mtime = load_configuration(args.config)

    workers = (
        (poll_configuration, (args.config, initial_config_mtime, args.stop)),
        (poll_ismc, (args.ismc, args.fan_probe)),
        (poll_live_power, (args.power_probe, args.ismc)),
        (poll_environment_lux, ()),
        (poll_storage_smart, (args.smartctl,)),
        (poll_lid_angle, ()),
        (run_spu_loop, ()),
        (monitor_spu_startup, ()),
        (monitor_spu_reports, ()),
    )
    for target, arguments in workers:
        threading.Thread(target=target, args=arguments, daemon=True).start()

    with state_lock:
        state["status"] = "running"

    publish_snapshots(args.output)
    with state_lock:
        state["status"] = "stopped"
        state["timestamp"] = time.time()
        snapshot = snapshot_for_section(active_section)
    atomic_write_json(args.output, snapshot)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
