// SPDX-FileCopyrightText: 2019–2026 Dinko Korunic (dkorunic/iSMC)
// SPDX-FileCopyrightText: 2022 Roland Schaer (iSMC output)
// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: GPL-3.0-only
// Adapted 2026-12-19 from iSMC v0.16.5. Only the three JSON queries used by
// Mac Unseen are implemented. This executable runs independently of the Swift app.
#import <Foundation/Foundation.h>
#import <IOKit/hidsystem/IOHIDEventSystemClient.h>
#include <sys/sysctl.h>
#include "probe_value.h"

typedef struct { char key[5]; const char *label, *family; } Sensor;
#include "probe_tables.h"
#define COUNT(a) (sizeof(a) / sizeof((a)[0]))

extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef);
extern int IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef, CFDictionaryRef);
extern CFTypeRef IOHIDServiceClientCopyEvent(CFTypeRef, int64_t, int32_t, int64_t);
extern CFTypeRef IOHIDServiceClientCopyProperty(CFTypeRef, CFStringRef);
extern double IOHIDEventGetFloatValue(CFTypeRef, int32_t);

static const char *chipFamily(void) {
    char model[128] = {0};
    size_t size = sizeof(model);
    if (sysctlbyname("hw.model", model, &size, NULL, 0) == 0) {
        for (size_t i = 0; i < COUNT(models); ++i)
            if (!strcmp(model, models[i].model)) return models[i].family;
    }
    return "Apple";
}

static NSDictionary *measurement(NSString *key, NSString *type, double number, NSString *unit) {
    NSString *value = [unit isEqualToString:@"rpm"]
        ? [NSString stringWithFormat:@"%.0f rpm", number]
        : [NSString stringWithFormat:@"%.8g %@", number, unit];
    return @{@"key":key, @"type":type, @"value":value, @"quantity":@(number), @"unit":unit};
}

static void addTemperatures(NSMutableDictionary *result) {
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    if (!client) return;
    NSDictionary *filter = @{@"PrimaryUsagePage":@0xff00, @"PrimaryUsage":@5};
    IOHIDEventSystemClientSetMatching(client, (__bridge CFDictionaryRef)filter);
    NSArray *services = CFBridgingRelease(IOHIDEventSystemClientCopyServices(client));
    for (id service in services) {
        CFTypeRef ref = (__bridge CFTypeRef)service;
        CFTypeRef event = IOHIDServiceClientCopyEvent(ref, 15, 0, 0);
        if (!event) continue;
        double value = IOHIDEventGetFloatValue(event, 15 << 16);
        CFRelease(event);
        if (!isfinite(value) || value < 0.005) continue;
        NSString *name = CFBridgingRelease(IOHIDServiceClientCopyProperty(ref, CFSTR("Product")));
        if (![name isKindOfClass:NSString.class]) continue;
        NSRange tdev = [name rangeOfString:@"tdev"];
        if (value > 130 && tdev.location != NSNotFound && NSMaxRange(tdev) < name.length) {
            unichar c = [name characterAtIndex:NSMaxRange(tdev)];
            if (c >= '1' && c <= '9') value /= 256.0;
        }
        NSRange space = [name rangeOfString:@" " options:NSBackwardsSearch];
        NSString *key = space.location == NSNotFound ? @"" : [name substringFromIndex:NSMaxRange(space)];
        result[name] = measurement(key, @"hid", value, @"°C");
    }
    CFRelease(client);
}

static void collect(io_connect_t conn, NSMutableDictionary *result, const Sensor *table, size_t count) {
    const char *family = table == temp ? chipFamily() : "";
    NSString *unit = table == temp ? @"°C" : table == fans ? @"rpm" : @"W";
    unsigned instances = 10;
    if (table == fans) {
        SMCVal_t raw;
        if (SMCReadKey(conn, "FNum", &raw) != kIOReturnSuccess || !raw.dataSize || raw.dataSize > 4) return;
        instances = read_big_endian_uint(raw.bytes, raw.dataSize);
        if (instances > 32) return;
        result[@"Fan Count"] = @{@"key":@"FNum", @"type":@"probe", @"quantity":@(instances),
                                  @"value":@(instances).stringValue, @"unit":@""};
    }
    for (size_t i = 0; i < count; ++i) {
        const Sensor *row = &table[i];
        if (table == temp && strcmp(row->family, "All") && strcmp(row->family, "Apple") &&
            strcmp(row->family, family) && row->family[0]) continue;
        char key[5];
        memcpy(key, row->key, sizeof(key));
        char *wildcard = strchr(key, '%');
        for (unsigned index = 0; index < (wildcard ? MIN(instances, 10u) : 1); ++index) {
            if (wildcard) *wildcard = '0' + index;
            SMCVal_t raw;
            double value;
            if (SMCReadKey(conn, key, &raw) != kIOReturnSuccess || !decode_value(&raw, &value)) continue;
            if (value < (table == temp ? 10.0 : table == fans ? 0.0 : 0.005)) continue;
            NSString *label = @(row->label);
            if (wildcard) label = [label stringByReplacingOccurrencesOfString:@"%" withString:@(index + 1).stringValue];
            NSString *type = [@(raw.dataType) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (type) result[label] = measurement(@(key), type, value, unit);
        }
    }
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 4 || strcmp(argv[1], "-o") || strcmp(argv[2], "json")) return 2;
        const char *cmd = argv[3];
        const Sensor *table = !strcmp(cmd, "temp") ? temp : !strcmp(cmd, "power") ? power :
                              !strcmp(cmd, "fans") ? fans : NULL;
        if (!table) return 2;
        NSMutableDictionary *result = [NSMutableDictionary dictionary];
        io_connect_t conn = IO_OBJECT_NULL;
        if (SMCOpen("AppleSMC", &conn) == kIOReturnSuccess) {
            collect(conn, result, table, table == temp ? COUNT(temp) : table == power ? COUNT(power) : COUNT(fans));
            SMCClose(conn);
        }
        if (table == temp) addTemperatures(result);
        NSData *data = [NSJSONSerialization dataWithJSONObject:result options:0 error:nil];
        if (!data || fwrite(data.bytes, 1, data.length, stdout) != data.length) return 1;
        putchar('\n');
        return 0;
    }
}
