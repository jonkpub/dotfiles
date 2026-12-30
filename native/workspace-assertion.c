// Tiny macOS API adapter. Blood owns policy. The only lifetime token is stdin,
// a private pipe held by the session owner. Owner death always releases it.
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <errno.h>
#include <string.h>
#include <unistd.h>

#include <CoreGraphics/CoreGraphics.h>
#include <CoreAudio/CoreAudio.h>
#include <IOKit/IOKitLib.h>
#include <mach/mach.h>
#include <stdio.h>
#include <sys/mount.h>
#import <AppKit/AppKit.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <sys/socket.h>

// Sensor exit codes: 0 for match or valid data, 1 for absence, 2 for error.
// Device lists and volume paths stay in-process.
static int frontmost(const char *wanted) {
    @autoreleasepool {
        NSRunningApplication *app = NSWorkspace.sharedWorkspace.frontmostApplication;
        NSString *name = [NSString stringWithUTF8String:wanted];
        if (!app) return 2;
        return !name.length || !([app.localizedName isEqualToString:name] ||
                                 [app.bundleIdentifier isEqualToString:name]);
    }
}

static int interface_active(const char *name) {
    struct ifaddrs *addresses = NULL;
    if (getifaddrs(&addresses)) return 2;
    int match = 0;
    for (struct ifaddrs *entry = addresses; entry; entry = entry->ifa_next) {
        if (!entry->ifa_addr || strcmp(name, entry->ifa_name)) continue;
        const unsigned required = IFF_UP | IFF_RUNNING;
        if ((entry->ifa_flags & required) != required) continue;
        if (entry->ifa_addr->sa_family == AF_INET || entry->ifa_addr->sa_family == AF_INET6) {
            match = 1;
            break;
        }
    }
    freeifaddrs(addresses);
    return !match;
}

static int idle_seconds(void) {
    double seconds = CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateCombinedSessionState,
                                                           kCGAnyInputEventType);
    if (!(seconds >= 0 && seconds < 4294967295.0)) return 2;
    printf("%u\n", (unsigned)seconds);
    return 0;
}

static int display_matches(int mirror) {
    CGDirectDisplayID displays[64];
    uint32_t count = 0;
    if (CGGetOnlineDisplayList(64, displays, &count) || !count) return 2;
    for (uint32_t i = 0; i < count; i++) {
        if (mirror ? CGDisplayIsInMirrorSet(displays[i]) :
                (!CGDisplayIsBuiltin(displays[i]) && CGDisplayIsActive(displays[i]))) return 0;
    }
    return 1;
}

static int playing_audio(void) {
    AudioDeviceID device = kAudioObjectUnknown;
    UInt32 bytes = sizeof device, active = 0;
    AudioObjectPropertyAddress property = { kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &property, 0, NULL, &bytes, &device)) return 2;
    property.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere;
    bytes = sizeof active;
    if (AudioObjectGetPropertyData(device, &property, 0, NULL, &bytes, &active)) return 2;
    return !active;
}

static int mounted(const char *name) {
    struct statfs *entries;
    int count = getmntinfo(&entries, MNT_NOWAIT);
    if (count <= 0) return 2;
    for (int i = 0; i < count; i++) {
        const char *path = entries[i].f_mntonname;
        if (!strncmp(path, "/Volumes/", 9) && !strcmp(path + 9, name)) return 0;
    }
    return 1;
}

static int usb_present(const char *product) {
    io_iterator_t devices = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"),
            &devices) != KERN_SUCCESS) return 2;
    int found = 0;
    io_object_t device;
    while (!found && (device = IOIteratorNext(devices))) {
        CFTypeRef value = IORegistryEntryCreateCFProperty(device, CFSTR("USB Product Name"),
                kCFAllocatorDefault, 0);
        char name[512];
        found = value && CFGetTypeID(value) == CFStringGetTypeID() &&
            CFStringGetCString((CFStringRef)value, name, sizeof name, kCFStringEncodingUTF8) &&
            !strcmp(name, product);
        if (value) CFRelease(value);
        IOObjectRelease(device);
    }
    IOObjectRelease(devices);
    return !found;
}

static int cpu_ticks(void) {
    host_cpu_load_info_data_t cpu;
    mach_msg_type_number_t n = HOST_CPU_LOAD_INFO_COUNT;
    if (host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, (host_info_t)&cpu, &n)) return 2;
    unsigned long long busy = (unsigned long long)cpu.cpu_ticks[CPU_STATE_USER] +
        cpu.cpu_ticks[CPU_STATE_NICE] + cpu.cpu_ticks[CPU_STATE_SYSTEM];
    printf("%llu %llu\n", busy + cpu.cpu_ticks[CPU_STATE_IDLE], busy);
    return 0;
}

static int acquire(CFStringRef type, IOPMAssertionID *id) {
    return IOPMAssertionCreateWithName(type, kIOPMAssertionLevelOn,
        CFSTR("Dotfiles Blood keep awake"), id) == kIOReturnSuccess;
}

// Only the recognized inactive Dev window can be hidden. Never launch it,
// issue a quit, or send keys through Accessibility.
static int opencode_window(const char *target, int report) {
    @autoreleasepool {
        NSArray *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"ai.opencode.desktop.dev"];
        if (apps.count != 1) return 1;
        NSRunningApplication *app = apps.firstObject;
        if (app.terminated || app.processIdentifier <= 1 ||
            ![app.bundleURL.lastPathComponent isEqualToString:@"OpenCode Dev.app"]) return 1;
        if (report) {
            if (app.hidden) { puts("hidden"); return 0; }
            NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
                kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
            if (!windows) return 1;
            for (NSDictionary *item in windows) {
                if ([item[(id)kCGWindowOwnerPID] intValue] == app.processIdentifier &&
                    [item[(id)kCGWindowLayer] intValue] == 0 &&
                    [item[(id)kCGWindowAlpha] doubleValue] > 0.1) {
                    puts(app.active ? "active" : "inactive-visible");
                    return 0;
                }
            }
            puts("offscreen");
            return 0;
        }
        if (app.active || app.hidden) return 1;
        NSString *identity = [NSString stringWithFormat:@"%d", app.processIdentifier];
        if (!target) { puts(identity.UTF8String); return 0; }
        if (strcmp(target,identity.UTF8String) || app.active || app.hidden) return 1;
        [app hide];
        for (int i=0;i<20 && !app.hidden;i++)
            [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        return !app.hidden;
    }
}

int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "opencode-state")) return opencode_window(NULL, 1);
    if (argc == 2 && !strcmp(argv[1], "opencode-window")) return opencode_window(NULL, 0);
    if (argc == 3 && !strcmp(argv[1], "hide-opencode")) return opencode_window(argv[2], 0);
    if (argc == 2 && !strcmp(argv[1], "idle")) return idle_seconds();
    if (argc == 3 && !strcmp(argv[1], "focus")) return frontmost(argv[2]);
    if (argc == 3 && !strcmp(argv[1], "interface")) return interface_active(argv[2]);
    if (argc == 2 && !strcmp(argv[1], "cpu")) return cpu_ticks();
    if (argc == 3 && !strcmp(argv[1], "displays")) {
        uint32_t count = 0;
        if (CGGetOnlineDisplayList(0, NULL, &count) || !count || count > 64) return 2;
        char value[12];
        snprintf(value, sizeof value, "%u", count);
        return strcmp(value, argv[2]) != 0;
    }
    if (argc == 2 && !strcmp(argv[1], "external")) return display_matches(0);
    if (argc == 2 && !strcmp(argv[1], "mirror")) return display_matches(1);
    if (argc == 2 && !strcmp(argv[1], "audio")) return playing_audio();
    if (argc == 3 && !strcmp(argv[1], "usb")) return usb_present(argv[2]);
    if (argc == 3 && !strcmp(argv[1], "volume")) return mounted(argv[2]);
    const int acknowledge = argc == 3 && !strcmp(argv[2], "--ack");
    if (argc != 2 && !acknowledge) return 2;
    const int want_display = !strcmp(argv[1], "display") || !strcmp(argv[1], "displaydisk");
    const int want_disk = !strcmp(argv[1], "awakedisk") || !strcmp(argv[1], "displaydisk");
    if (!want_display && !want_disk && strcmp(argv[1], "awake")) return 2;
    IOPMAssertionID system = kIOPMNullAssertionID, display = kIOPMNullAssertionID, disk = kIOPMNullAssertionID;
    if (!acquire(kIOPMAssertionTypePreventUserIdleSystemSleep, &system)) return 1;
    if (want_display && !acquire(kIOPMAssertionTypePreventUserIdleDisplaySleep, &display)) {
        IOPMAssertionRelease(system);
        return 1;
    }
    // Request disk idle prevention from IOKit, without probing or writing files.
    if (want_disk && !acquire(kIOPMAssertPreventDiskIdle, &disk)) {
        if (display != kIOPMNullAssertionID) IOPMAssertionRelease(display);
        IOPMAssertionRelease(system);
        return 1;
    }
    // Only acknowledge after every requested assertion has succeeded. Keep
    // the one-argument protocol silent for owners started before an upgrade.
    ssize_t n = -1;
    if (!acknowledge || (puts("held") != EOF && fflush(stdout) == 0)) {
        char buf[64];
        do {
            n = read(STDIN_FILENO, buf, sizeof buf);
        } while (n > 0 || (n == -1 && errno == EINTR));
    }
    if (disk != kIOPMNullAssertionID) IOPMAssertionRelease(disk);
    if (display != kIOPMNullAssertionID) IOPMAssertionRelease(display);
    IOPMAssertionRelease(system);
    return n < 0;
}
