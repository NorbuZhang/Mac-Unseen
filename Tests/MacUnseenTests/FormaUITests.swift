// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import AppKit
import FanServiceProtocol
import SwiftUI
import XCTest

@testable import MacUnseen

/// Opt-in native previews. Example:
/// FORMA_PREVIEW=/tmp/forma FORMA_PAGES=overview,ports,settings swift test --filter FormaUITests/testRender
/// FORMA_PREVIEW=/tmp/forma FORMA_FLIGHT=1 FORMA_LANDING=performance FORMA_FRAMES=/tmp/runway FORMA_1X=1 swift test --filter FormaUITests/testRender
final class FormaUITests: XCTestCase {
    @MainActor
    func testRender() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let output = environment["FORMA_PREVIEW"], !output.isEmpty else {
            throw XCTSkip("Set FORMA_PREVIEW to an absolute directory to render native previews.")
        }
        guard output.hasPrefix("/") else {
            XCTFail("FORMA_PREVIEW must be an absolute directory path.")
            return
        }
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let names = Set(DashboardSection.allCases.map(\.rawValue) + ["settings", "menu"])
        let selected = environment["FORMA_PAGES"].map { list in
            Set(list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        } ?? names
        guard !selected.isEmpty, selected.isSubset(of: names) else {
            XCTFail("Choose comma-separated entries from " + names.sorted().joined(separator: ", "))
            return
        }
        let landingPage = environment["FORMA_LANDING"]
        guard let seconds = Int(environment["FORMA_SAMPLES"] ?? (landingPage == nil ? "20" : "1")), seconds >= 0 else {
            XCTFail("FORMA_SAMPLES must be a nonnegative number of seconds.")
            return
        }

        _ = NSApplication.shared
        let savedLanguage = AppLocalization.language
        defer { AppLocalization.language = savedLanguage }
        let chinese = languageSettings(.simplifiedChinese)
        let english = languageSettings(.english)
        let suite = "FormaUITests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(environment["FORMA_FOCUS"] == "1", forKey: "formaFocus")
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        let bundle = environment["FORMA_BUNDLE"].flatMap { Bundle(path: $0) } ?? .main
        let store = SensorStore(defaults: defaults, sensorDirectory: scratch, probeDirectory: bundle.resourceURL)
        defer {
            store.stop()
            try? FileManager.default.removeItem(at: scratch)
        }
        let monitor = MenuBarMonitor(settings: defaults)
        monitor.store = store
        AppLocalization.language = .simplifiedChinese
        store.selectedSection = .overview
        if !selected.isSubset(of: ["settings", "menu"]) { try await Task.sleep(for: .seconds(seconds)) }
        #if DEBUG
        if let landingPage {
            guard let section = DashboardSection(rawValue: landingPage), environment["FORMA_FLIGHT"] == "1",
                  let frames = environment["FORMA_FRAMES"], frames.hasPrefix("/") else {
                XCTFail("Set FORMA_LANDING to a sidebar page, FORMA_FLIGHT=1 and FORMA_FRAMES to an absolute directory.")
                return
            }
            store.selectedSection = .motion
            try await renderTransition(store: store, monitor: monitor, language: chinese, defaults: defaults,
                                       directory: URL(fileURLWithPath: frames, isDirectory: true),
                                       full: environment["FORMA_MOVIE"] == "1", landingPage: section)
            return
        }
        #endif

        // Keep the overview samples intact for all three appearances before switching collectors.
        for section in DashboardSection.allCases where selected.contains(section.rawValue) {
            if let card = environment["FORMA_FIRST_CARD"] {
                defaults.set(try JSONEncoder().encode([card]), forKey: PageCardOrder.key(for: section))
            }
            if section == .network {
                // The store's network setter can prompt for Location Services. Display only
                // existing network readings, including any collected on the ports page.
                store.navigation.selectedSection = .network
            } else if store.selectedSection != section {
                store.selectedSection = section
            }
            // Only this opt-in preview uses synthetic touch data, never the application.
            let previewContacts = section == .trackpad && environment["FORMA_SAMPLE_TOUCHES"] == "1"
            if previewContacts {
                store.setAppActive(false)
                store.trackpadAvailable = true
                let positions = [(0.14, 0.45), (0.33, 0.70), (0.51, 0.80), (0.72, 0.65), (0.84, 0.34), (0.42, 0.22)]
                store.trackpadTouches = positions.enumerated().map { i, point in
                    TrackpadTouch(id: Int32(i + 1), state: 4, x: point.0, y: point.1,
                                  velocityX: 0, velocityY: 0, total: 0.09 + point.1 / 10,
                                  pressure: point.0 / 2, angle: 0, majorAxis: 0.02,
                                  minorAxis: 0.01, density: point.1 / 3)
                }
            }
            var variants: [Variant] = [.light, .compact]
            if section == .overview || (section == .performance && environment["FORMA_FOCUS"] == "1") {
                variants.insert(.dark, at: 1)
            }
            for variant in variants {
                let language = variant == .compact ? english : chinese
                AppLocalization.language = language.language
                let view = ContentView(store: store, monitor: monitor)
                    .environment(\.formaBundle, bundle)
                    .environmentObject(monitor.updates)
                    .environmentObject(monitor.fanControl)
                    .environmentObject(store)
                    .environment(\.sensorActions, SensorActions(store: store))
                    .environmentObject(language)
                    .frame(width: variant.size.width, height: variant.size.height)
                let delay: Int = switch section {
                case .ports, .storage, .systemInfo: 1_800
                case .processes: 3_800
                case .performance, .fans, .battery, .power: 1_800
                default: 400
                }
                try await capture(view, variant: variant, defaults: defaults,
                                  url: directory.appendingPathComponent(section.rawValue + variant.suffix),
                                  delay: variant == .light ? delay : 350)
            }
            if previewContacts { store.setAppActive(true) }
        }
        if selected.contains("environment"), environment["FORMA_SCALE_PREVIEW"] == "1" {
            // Hold illuminance fixed to compare the actual scale at three test temperatures.
            AppLocalization.language = .simplifiedChinese
            let comparison = VStack(alignment: .leading, spacing: 18) {
                Text("色温标尺示例 · 照度固定为 79 lux")
                    .font(.headline).foregroundStyle(AppPalette.muted)
                ForEach([2700, 4325, 8500], id: \.self) { kelvin in
                    FormaRule()
                    HStack(spacing: 22) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(String(kelvin)).font(.system(size: 23, weight: .medium)).monospacedDigit()
                            Text("K").font(.callout).foregroundStyle(AppPalette.muted)
                        }.frame(width: 82, alignment: .leading)
                        AmbientLightScales(lux: 79, kelvin: Double(kelvin))
                    }
                }
            }
            .foregroundStyle(AppPalette.ink).padding(24).frame(width: 596).background(AppPalette.paper)
            try await capture(comparison, variant: .light, defaults: defaults,
                              url: directory.appendingPathComponent("ambient-scales.png"), delay: 120)
        }
        #if DEBUG
        if selected.contains("motion"), environment["FORMA_FLIGHT"] == "1" {
            store.selectedSection = .motion
            if let frames = environment["FORMA_FRAMES"] {
                try await renderTransition(store: store, monitor: monitor, language: chinese, defaults: defaults,
                                           directory: URL(fileURLWithPath: frames, isDirectory: true),
                                           full: environment["FORMA_MOVIE"] == "1")
            }
            var shots: [(String, DashboardSection)] = [
                ("ready",.motion),("cores",.performance),("turn",.fans),("charge",.battery),
                ("fold",.storage),("chase",.performance),("runway",.storage),("final",.storage),("landed",.storage)]
            if environment["FORMA_ALL_FLIGHT"] == "1" {
                shots += DashboardSection.allCases.map { ("page-" + $0.rawValue,$0) }
            }
            for (label,section) in shots {
                for variant in (label.hasPrefix("page-") ? [Variant.light] : [.light, .compact, .dark]) {
                    let language = variant == .compact ? english : chinese
                    AppLocalization.language = language.language
                    let w = variant.size.width-223, h = variant.size.height-53
                    let space = FlightSpace(size:CGSize(width:w,height:h),origin:CGPoint(x:223,y:53),
                                            height:h - (variant == .compact ? 147 : 169))
                    var example = Approach()
                    example.select(section)
                    if label != "ready" {
                        for _ in 0..<36 {
                            example.advance(dt:1/60,roll:0,pitch:0,space:space,
                                             pointer:CGPoint(x:w*0.52,y:min(236,h*0.43)))
                        }
                    }
                    if label == "fold" || label == "chase" {
                        example.beginLanding()
                        let fraction = label == "fold" ? 0.32 : 0.7
                        for _ in 0..<Int(Approach.cameraDuration * 60 * fraction) {
                            Self.descend(&example, space:space)
                        }
                    } else if section == .storage && !label.hasPrefix("page-") {
                        example.beginLanding()
                        let afterCamera = label == "runway" ? 1 : label == "final" ? 588 : 900
                        for _ in 0..<(Int(ceil(Approach.cameraDuration * 60)) + afterCamera) {
                            Self.descend(&example, space:space)
                        }
                        if label == "landed" { XCTAssertEqual(example.outcome,.landed) }
                    }
                    let view = ContentView(store: store, monitor: monitor)
                        .environmentObject(monitor.fanControl)
                        .environmentObject(store)
                        .environment(\.sensorActions, SensorActions(store: store))
                        .environment(\.practicePreview, example)
                        .environmentObject(language)
                        .frame(width: variant.size.width, height: variant.size.height)
                    try await capture(view, variant: variant, defaults: defaults,
                                    url: directory.appendingPathComponent(label + variant.suffix), delay: 465)
                }
            }
        }
        #endif
        if selected.contains("menu") {
            let probe = bundle.url(forResource: "LivePowerProbe", withExtension: nil)
            let sampler = MenuSampler(readPower: { LivePowerSnapshot.probe(at: probe) })
            _ = await sampler.sample(.overview, expanded: true)
            try await Task.sleep(for: .seconds(1))
            let measurement = await sampler.sample(.overview, expanded: true)
            let panelMonitor = MenuBarMonitor(settings: defaults, initialReading: measurement)
            panelMonitor.enabled = true
            panelMonitor.selectOverviewMetric(.systemPower)
            panelMonitor.selectOverviewMetric(.power)
            defaults.set(MenuMetric.systemPower.rawValue, forKey: "menuMonitorMetric")
            let powerMonitor = MenuBarMonitor(settings: defaults, initialReading: measurement)
            defaults.set(MenuMetric.cpuPower.rawValue, forKey: "menuMonitorMetric")
            let componentMonitor = MenuBarMonitor(settings: defaults, initialReading: measurement)
            defaults.set(MenuMetric.fans.rawValue, forKey: "menuMonitorMetric")
            let fanMonitor = MenuBarMonitor(settings: defaults, initialReading: measurement)
            defaults.removeObject(forKey: "menuMonitorMetric")
            // Only the preview uses these two example readings. No fan service is contacted.
            let demo = DaemonStatus(fans: [
                FanStatus(id: 0, name: "Left Fan", actualRPM: 2450, targetRPM: 2450,
                          minRPM: 1700, maxRPM: 5800, forced: false),
                FanStatus(id: 1, name: "Right Fan", actualRPM: 2630, targetRPM: 2630,
                          minRPM: 1800, maxRPM: 6200, forced: false)
            ], cpuTemp: 50, config: DaemonConfig(), failsafeActive: false, canControl: true, version: "preview")
            let fans = FanControlSession(readStatus: { demo }, writeConfig: { _ in demo })
            await fans.refresh()
            for variant in [Variant.light, .compact] {
                AppLocalization.language = variant == .compact ? .english : .simplifiedChinese
                let panel = MenuMonitorPanel(monitor: panelMonitor, maxHeight: 570)
                    .environmentObject(panelMonitor.fanControl)
                try await capture(panel, variant: variant, defaults: defaults,
                                  url: directory.appendingPathComponent("menu" + variant.suffix), delay: 300)
                let fanPanel = MenuMonitorPanel(monitor: fanMonitor, maxHeight: 570).environmentObject(fans)
                try await capture(fanPanel, variant: variant, defaults: defaults,
                                  url: directory.appendingPathComponent("menu-fans" + variant.suffix), delay: 250)
                fans.mode = .manual
                try await capture(fanPanel, variant: variant, defaults: defaults,
                                  url: directory.appendingPathComponent("menu-fans-manual" + variant.suffix), delay: 250)
                fans.mode = .auto
                let components = MenuMonitorPanel(monitor: componentMonitor, maxHeight: 570)
                    .environmentObject(componentMonitor.fanControl)
                    .background(AppPalette.paper)
                try await capture(components, variant: variant, defaults: defaults,
                                  url: directory.appendingPathComponent("menu-chip" + variant.suffix), delay: 250)
                let powerPanel = MenuMonitorPanel(monitor: powerMonitor, maxHeight: 570)
                    .environmentObject(powerMonitor.fanControl)
                try await capture(powerPanel, variant: variant, defaults: defaults,
                                  url: directory.appendingPathComponent("menu-power" + variant.suffix), delay: 250)
            }
        }
        if selected.contains("settings") {
            for variant in [Variant.light, .compact] {
                AppLocalization.language = variant == .compact ? .english : .simplifiedChinese
                let settings = ChartSettingsView(preferences: store.chartPreferences, updates: monitor.updates)
                    .tint(AppPalette.accent)
                    .background(AppPalette.paper)
                try await capture(settings, variant: variant, defaults: defaults,
                                  url: directory.appendingPathComponent("settings" + variant.suffix), delay: 300)
            }
        }
    }

    private enum Variant {
        case light, dark, compact

        var size: CGSize {
            self == .compact ? CGSize(width: 980, height: 640) : CGSize(width: 1_220, height: 840)
        }

        var suffix: String {
            switch self {
            case .light: ".png"
            case .dark: "-dark.png"
            case .compact: "-en-dark.png"
            }
        }
    }

    #if DEBUG
    private static func descend(_ game: inout Approach, space: FlightSpace) {
        guard let runway = game.landing else { return }
        if game.zoom < 1 {
            game.advance(dt: 1/60, roll: 0, pitch: 0, space: space)
            return
        }
        game.advance(dt:1/60,roll:max(-1,min(1,-runway.x*0.16)),
                     pitch:max(-1,min(1,(runway.desiredHeight-runway.height)*0.30)),space:space)
    }

    // Deterministic frames from the real window hierarchy. No camera, mouse,
    // keyboard, helper, synthetic screenshot compositing or screen permission.
    @MainActor
    private func renderTransition(store: SensorStore, monitor: MenuBarMonitor, language: LanguageSettings,
                                  defaults: UserDefaults, directory: URL, full: Bool,
                                  landingPage: DashboardSection? = nil) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        AppLocalization.language = language.language
        let size = Variant.light.size
        let probe = FlightProbe()
        var measured: FlightSpace? { probe.space }
        let compactFrames = ProcessInfo.processInfo.environment["FORMA_1X"] == "1"
        func view(_ progress: Double, _ flight: Approach?) -> some View {
            ContentView(store: store, monitor: monitor)
                .environmentObject(monitor.fanControl)
                .environmentObject(store)
                .environment(\.sensorActions, SensorActions(store: store))
                .environment(\.practicePreview, flight)
                .environment(\.practiceProgress, progress)
                .environment(\.practiceProbe,probe)
                .environmentObject(language)
                .defaultAppStorage(defaults)
                .environment(\.locale, Locale(identifier: AppLocalization.language.rawValue))
                .environment(\.colorScheme, .light)
                .frame(width: size.width, height: size.height)
        }
        let host = NSHostingView(rootView: view(0, nil))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(380))
        var flight = Approach()
        var frames = 0
        func frame(_ phase: Double, copies: Int = 1) async throws {
            host.rootView = view(max(0,phase), phase < 0 ? nil : flight)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(6))
            let bytes: Data = try autoreleasepool {
                host.layoutSubtreeIfNeeded()
                host.displayIfNeeded()
                let bitmap: NSBitmapImageRep
                if compactFrames {
                    bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes:nil,
                        pixelsWide:Int(size.width),pixelsHigh:Int(size.height),bitsPerSample:8,
                        samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
                        bytesPerRow:0,bitsPerPixel:0))
                    bitmap.size = size
                } else {
                    bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in:host.bounds))
                }
                host.cacheDisplay(in: host.bounds, to: bitmap)
                return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            }
            for _ in 0..<copies {
                try bytes.write(to: directory.appendingPathComponent(String(format: "%04d.png", frames)), options: .atomic)
                frames += 1
            }
        }
        // Use the same 30 fps control sequence in the close-up and the complete flight.
        func land(in area: FlightSpace) async throws {
            let start = frames
            flight.beginLanding()
            if !full {
                for sample in 0...20 {
                    if sample > 0 {
                        let interval = Approach.cameraDuration / 20 + (sample == 20 ? 1e-9 : 0)
                        flight.advance(dt: interval, roll: 0, pitch: 0, space: area)
                    }
                    XCTAssertEqual(flight.zoom, Double(sample) / 20, accuracy: 0.00001)
                    try await frame(1)
                }
                print("Landing camera samples", start, "...", frames - 1)
                return
            }
            try await frame(1)
            var cockpit: Int?
            for _ in 0..<Int(ceil((Approach.cameraDuration + 15) * 30)) {
                for _ in 0..<2 { Self.descend(&flight, space: area) }
                if flight.zoom == 1 && cockpit == nil { cockpit = frames }
                try await frame(1)
                if flight.outcome != nil { break }
            }
            XCTAssertEqual(flight.outcome, .landed)
            let firstPerson = try XCTUnwrap(cockpit)
            let stopped = frames - 1
            try await frame(1, copies: landingPage == nil ? 38 : 18)
            let reverse = frames
            flight.flyAgain()
            for _ in 0..<120 {
                if flight.landing == nil { break }
                for _ in 0..<2 where flight.landing != nil {
                    flight.advance(dt: 1/60, roll: 0, pitch: 0, space: area)
                }
                try await frame(1)
            }
            XCTAssertNil(flight.landing)
            print("Landing camera", start, "cockpit", firstPerson, "stopped", stopped,
                  "reverse", reverse, "page", frames - 1)
            try await frame(1, copies: 18)
        }
        if let landingPage {
            flight.select(landingPage)
            host.rootView = view(1, flight)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(650))
            let area = try XCTUnwrap(measured)
            // End on a diagonal, with speed left for the camera to inherit.
            // The quick contact sheet advances through precisely the same inputs.
            for tick in -36...18 {
                let t = Double(max(0, tick)) / 18
                let aim = CGPoint(x: area.size.width * (0.86 - 0.19*t), y: area.height * (0.75 - 0.22*t))
                for _ in 0..<2 { flight.advance(dt: 1/60, roll: 0, pitch: 0, space: area, pointer: aim) }
                if full && tick > 0 { try await frame(1) }
            }
            XCTAssertEqual(flight.section, landingPage)
            try await land(in: area)
            XCTAssertEqual(flight.section, landingPage)
            print("Native landing preview", landingPage.rawValue, "frames", frames)
            return
        }
        try await frame(-1, copies: full ? 24 : 1)
        let entry = full ? 52 : 10
        for i in 0...entry { try await frame(Double(i)/Double(entry)) }
        guard full else { return }
        try await frame(1, copies: 12)
        let initial = try XCTUnwrap(measured)
        XCTAssertGreaterThan(initial.map.rows.count,10)
        func fly(to point:CGPoint, ticks:Int, altitude:Double = 0) async throws {
            for _ in 0..<ticks {
                let area = try XCTUnwrap(measured)
                for _ in 0..<2 {
                    flight.advance(dt:1/60,roll:0,pitch:0,space:area,altitude:altitude,pointer:point)
                }
                try await frame(1)
            }
        }
        func visit(_ id:DashboardSection) async throws {
            let rect = try XCTUnwrap(measured?.map.rows[id])
            let edge = CGPoint(x:rect.maxX-initial.origin.x-24,y:rect.midY-initial.origin.y)
            try await fly(to:CGPoint(x:65,y:edge.y),ticks:28,altitude:1)
            try await fly(to:edge,ticks:18,altitude:1)
            XCTAssertEqual(flight.section,id)
            try await frame(1,copies:7)
        }
        try await visit(.performance)
        try await fly(to:CGPoint(x:380,y:190),ticks:27,altitude:1)
        try await fly(to:CGPoint(x:772,y:192),ticks:25)
        try await fly(to:CGPoint(x:520,y:370),ticks:20)
        try await visit(.fans)
        if let dial = measured?.barriers.first {
            try await fly(to:CGPoint(x:dial.center.x,y:dial.center.y+150),ticks:20)
            try await fly(to:dial.center,ticks:16)
            XCTAssertGreaterThan(flight.impact,0)
            try await fly(to:CGPoint(x:dial.center.x+15,y:dial.center.y+20),ticks:15,altitude:-1)
            try await fly(to:CGPoint(x:dial.center.x+260,y:dial.center.y-10),ticks:20,altitude:-1)
        }
        try await visit(.battery)
        try await fly(to:CGPoint(x:410,y:188),ticks:28,altitude:1)
        try await fly(to:CGPoint(x:774,y:250),ticks:23)
        try await visit(.storage)
        try await fly(to:CGPoint(x:537,y:176),ticks:33)
        try await fly(to:CGPoint(x:675,y:176),ticks:15)
        try await land(in: initial)
        for i in (0..<31).reversed() { try await frame(Double(i)/31) }
        try await frame(-1, copies: 19)
        print("Native flight preview frames", frames)
    }
    #endif

    /// LanguageSettings writes to standard defaults on mutation. Initialize from a temporary
    /// process-only argument instead, restoring the test runner's arguments immediately.
    @MainActor
    private func languageSettings(_ language: AppLanguage) -> LanguageSettings {
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let oldArguments = defaults.volatileDomain(forName: domain)
        var arguments = oldArguments
        arguments["formaLanguage"] = language.rawValue
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(arguments, forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(oldArguments, forName: domain)
        }
        let settings = LanguageSettings()
        XCTAssertEqual(settings.language, language)
        return settings
    }

    @MainActor
    private func capture<Content: View>(
        _ content: Content, variant: Variant, defaults: UserDefaults, url: URL, delay: Int
    ) async throws {
        let dark = variant != .light
        let view = content
            .defaultAppStorage(defaults)
            .environment(\.locale, Locale(identifier: AppLocalization.language.rawValue))
            .environment(\.colorScheme, dark ? .dark : .light)
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(delay))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let image = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try image.write(to: url, options: .atomic)
    }
}
