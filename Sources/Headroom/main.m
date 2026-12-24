// The part of Headroom that is always running: a menu bar icon and a slow timer.
// A click starts HeadroomPanel, a separate program that quits soon after it closes.
#import <AppKit/AppKit.h>
#import <mach/mach.h>
#import <signal.h>
#import <spawn.h>
#import <sys/sysctl.h>
#import <sys/wait.h>

extern char **environ;

typedef NS_ENUM(int, Pressure) { PressureNormal = 1, PressureWarning = 2, PressureCritical = 4 };

static const uint64_t kInterval = 15 * NSEC_PER_SEC, kLeeway = 5 * NSEC_PER_SEC;
/// Asking macOS for free space is slow, so it happens on every eighth tick, about every two minutes.
static const unsigned kDiskEvery = 8;

/// The same sum Activity Monitor calls "Memory Used", from 0 to 1.
static double memoryUsed(void) {
    static mach_port_t host;
    if (!host) host = mach_host_self();
    vm_statistics64_data_t s;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&s, &count) != KERN_SUCCESS) return 0;
    uint64_t app = s.internal_page_count > s.purgeable_count ? s.internal_page_count - s.purgeable_count : 0;
    double used = (double)(app + s.wire_count + s.compressor_page_count) * vm_kernel_page_size;
    return MIN(1, used / NSProcessInfo.processInfo.physicalMemory);
}

static Pressure memoryPressure(void) {
    int level = PressureNormal;
    size_t size = sizeof level;
    sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, NULL, 0);
    return level;
}

static void drawArc(CGFloat radius, double level, NSColor *color) {
    // The opening at the bottom is 100 degrees wide, so a full arc is 260.
    const double shares[] = {1, MAX(0.02, level)}, opacities[] = {0.28, 1};
    for (int i = 0; i < 2; i++) {
        NSBezierPath *path = [NSBezierPath bezierPath];
        [path appendBezierPathWithArcWithCenter:NSMakePoint(9, 8) radius:radius
                                     startAngle:220 endAngle:220 - 260 * shares[i] clockwise:YES];
        path.lineWidth = 2.3;
        path.lineCapStyle = NSLineCapStyleRound;
        [[color colorWithAlphaComponent:color.alphaComponent * opacities[i]] setStroke];
        [path stroke];
    }
}

/// Memory outside, disk inside. A nil color means "no problem" and follows the menu bar's look.
static NSImage *icon(double memory, double disk, NSColor *memoryAlert, NSColor *diskAlert) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(18, 18) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        drawArc(7.7, memory, memoryAlert ?: NSColor.labelColor);
        drawArc(3.9, disk, diskAlert ?: NSColor.labelColor);
        return YES;
    }];
    image.template = !memoryAlert && !diskAlert;
    return image;
}

@interface Agent : NSObject <NSApplicationDelegate>
@end

@implementation Agent {
    NSStatusItem *_item;
    dispatch_source_t _timer, _pressure;
    unsigned _ticks;
    double _diskUsed;
    long _freeGB;
    long _shown;
    pid_t _panel;
#ifdef DEBUG
    dispatch_source_t _testClick;
#endif
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    _item.button.target = self;
    _item.button.action = @selector(togglePanel);
    [_item.button sendActionOn:NSEventMaskLeftMouseDown];
    _shown = -1;

    __weak Agent *weakSelf = self;
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(_timer, ^{ [weakSelf refresh]; });
    dispatch_activate(_timer);
    [self resume];

    // macOS reports pressure changes by itself, so a slow timer does not delay the warning color.
    _pressure = dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE, 0,
        DISPATCH_MEMORYPRESSURE_NORMAL | DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL,
        dispatch_get_main_queue());
    dispatch_source_set_event_handler(_pressure, ^{ [weakSelf refresh]; });
    dispatch_activate(_pressure);

    NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
    [center addObserver:self selector:@selector(pause) name:NSWorkspaceScreensDidSleepNotification object:nil];
    [center addObserver:self selector:@selector(resume) name:NSWorkspaceScreensDidWakeNotification object:nil];

    [self openAtLoginOnFirstLaunch];
#ifdef DEBUG
    // Lets a test script click the icon: kill -USR2 <pid>
    signal(SIGUSR2, SIG_IGN);
    _testClick = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGUSR2, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(_testClick, ^{ [weakSelf togglePanel]; });
    dispatch_activate(_testClick);
#endif
}

- (void)pause { dispatch_source_set_timer(_timer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0); }
- (void)resume { dispatch_source_set_timer(_timer, DISPATCH_TIME_NOW, kInterval, kLeeway); }

- (void)refresh {
    @autoreleasepool {
        if (_ticks++ % kDiskEvery == 0) [self readDisk];
        double memory = memoryUsed();
        Pressure pressure = memoryPressure();
        // One step is about one pixel of the outer arc. Smaller changes are not visible.
        long step = lround(memory * 50);
        long key = (step * 10 + pressure) * 100000 + _freeGB;
        if (key == _shown) return;
        _shown = key;
        NSColor *memoryAlert = pressure >= PressureCritical ? NSColor.systemRedColor
            : pressure >= PressureWarning ? NSColor.systemOrangeColor : nil;
        _item.button.image = icon(memory, _diskUsed, memoryAlert, _freeGB < 10 ? NSColor.systemRedColor : nil);
        NSString *text = [NSString stringWithFormat:@"Memory %.0f%% used\n%ld GB free on disk", memory * 100, _freeGB];
        _item.button.toolTip = text;
        _item.button.accessibilityLabel = [@"Headroom. " stringByAppendingString:text];
    }
}

/// The number Finder shows. It includes space macOS can reclaim by itself.
- (void)readDisk {
    NSURL *volume = [NSURL fileURLWithPath:@"/System/Volumes/Data"];
    NSDictionary *values = [volume resourceValuesForKeys:@[
        NSURLVolumeTotalCapacityKey, NSURLVolumeAvailableCapacityForImportantUsageKey
    ] error:nil];
    double total = [values[NSURLVolumeTotalCapacityKey] doubleValue];
    double available = [values[NSURLVolumeAvailableCapacityForImportantUsageKey] doubleValue];
    if (total <= 0) return;
    _diskUsed = 1 - available / total;
    _freeGB = (long)(available / 1e9);
}

- (pid_t)startPanel:(NSArray<NSString *> *)arguments {
    NSString *folder = NSBundle.mainBundle.executablePath.stringByDeletingLastPathComponent;
    const char *path = [folder stringByAppendingPathComponent:@"HeadroomPanel"].fileSystemRepresentation;
    char *list[5] = {(char *)path};
    for (NSUInteger i = 0; i < MIN(arguments.count, 3u); i++) list[i + 1] = (char *)arguments[i].UTF8String;
    pid_t pid = 0;
    return posix_spawn(&pid, path, NULL, NULL, list, environ) == 0 ? pid : 0;
}

- (void)togglePanel {
    // Until waitpid collects it, macOS does not give this pid to another process, so the signal is safe.
    if (_panel && waitpid(_panel, NULL, WNOHANG) == 0) {
        kill(_panel, SIGUSR1);
        return;
    }
    NSStatusBarButton *button = _item.button;
    NSRect frame = [button.window convertRectToScreen:[button convertRect:button.bounds toView:nil]];
    _panel = [self startPanel:@[
        @"--panel", [NSString stringWithFormat:@"%f", NSMidX(frame)], [NSString stringWithFormat:@"%f", NSMinY(frame)]
    ]];
    if (!_panel) NSBeep();
}

- (void)openAtLoginOnFirstLaunch {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![NSBundle.mainBundle.bundlePath hasPrefix:@"/Applications/"] || [defaults boolForKey:@"askedForLogin"]) return;
    [defaults setBool:YES forKey:@"askedForLogin"];
    _panel = [self startPanel:@[@"--open-at-login"]];
}

@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        static Agent *agent;
        agent = [Agent new];
        app.activationPolicy = NSApplicationActivationPolicyAccessory;
        app.delegate = agent;
        [app run];
    }
}
