// The part of Headroom that is always running: a small face in the menu bar and a slow timer.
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
/// Asking macOS for free space is slow, so it happens about every two minutes.
static const unsigned kDiskEvery = 8;

static mach_port_t host(void) {
    // mach_host_self() adds a port reference on every call, so keep one.
    static mach_port_t port;
    if (!port) port = mach_host_self();
    return port;
}

/// What is left after the sum Activity Monitor calls "Memory Used", in bytes.
static double memoryFree(void) {
    vm_statistics64_data_t s;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(host(), HOST_VM_INFO64, (host_info64_t)&s, &count) != KERN_SUCCESS) return 0;
    uint64_t app = s.internal_page_count > s.purgeable_count ? s.internal_page_count - s.purgeable_count : 0;
    double used = (double)(app + s.wire_count + s.compressor_page_count) * vm_kernel_page_size;
    return MAX(0, NSProcessInfo.processInfo.physicalMemory - used);
}

/// Percent of all cores together that had nothing to do since the last call, or -1.
static int processorFree(void) {
    static uint32_t lastIdle, lastAll;
    host_cpu_load_info_data_t s;
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    if (host_statistics(host(), HOST_CPU_LOAD_INFO, (host_info_t)&s, &count) != KERN_SUCCESS) return -1;
    uint32_t idle = s.cpu_ticks[CPU_STATE_IDLE];
    uint32_t all = idle + s.cpu_ticks[CPU_STATE_USER] + s.cpu_ticks[CPU_STATE_SYSTEM] + s.cpu_ticks[CPU_STATE_NICE];
    // The counters start again at zero after some weeks. Unsigned subtraction stays right then.
    uint32_t idleNow = idle - lastIdle, allNow = all - lastAll;
    BOOL first = lastAll == 0;
    lastIdle = idle;
    lastAll = all;
    return first || allNow == 0 ? -1 : (int)lround(100.0 * idleNow / allNow);
}

static Pressure memoryPressure(void) {
    int level = PressureNormal;
    size_t size = sizeof level;
    sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, NULL, 0);
    return level;
}

static const CGFloat kSmallest = 6.5, kLargest = 10.8;

/// Buddy lives in a room and grows with the memory in use. The space above is what is free.
/// When memory is tight it is squeezed under the ceiling with its eyes shut.
/// The body takes the color for memory, the room the one for the disk. Without them the icon follows the menu bar's look.
static NSImage *buddy(CGFloat height, BOOL squeezed, NSColor *memoryAlert, NSColor *diskAlert) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(18, 18) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        NSBezierPath *room = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(1.6, 1.6, 14.8, 14.8) xRadius:4.4 yRadius:4.4];
        room.lineWidth = 1.5;
        [(diskAlert ?: NSColor.labelColor) setStroke];
        [room stroke];

        // The eyes are holes in the body only, so it gets a layer of its own.
        CGContextRef context = NSGraphicsContext.currentContext.CGContext;
        CGContextBeginTransparencyLayer(context, NULL);
        const CGFloat left = 3.7, right = 14.3, bottom = 3.6, top = bottom + height;
        const CGFloat head = squeezed ? 2.4 : MIN(4.4, height - 1.5), foot = 2.4;
        NSBezierPath *body = [NSBezierPath bezierPath];
        [body moveToPoint:NSMakePoint(left, bottom + foot)];
        [body appendBezierPathWithArcFromPoint:NSMakePoint(left, top) toPoint:NSMakePoint(9, top) radius:head];
        [body appendBezierPathWithArcFromPoint:NSMakePoint(right, top) toPoint:NSMakePoint(right, bottom + foot) radius:head];
        [body appendBezierPathWithArcFromPoint:NSMakePoint(right, bottom) toPoint:NSMakePoint(9, bottom) radius:foot];
        [body appendBezierPathWithArcFromPoint:NSMakePoint(left, bottom) toPoint:NSMakePoint(left, bottom + foot) radius:foot];
        [body closePath];
        [(memoryAlert ?: NSColor.labelColor) setFill];
        [body fill];

        NSGraphicsContext.currentContext.compositingOperation = NSCompositingOperationDestinationOut;
        [NSColor.blackColor set];
        if (squeezed) {
            const CGFloat y = top - 3.9;
            NSBezierPath *eyes = [NSBezierPath bezierPath];
            for (int side = -1; side <= 1; side += 2) {
                [eyes moveToPoint:NSMakePoint(9 + side * 3.4, y + 1.1)];
                [eyes lineToPoint:NSMakePoint(9 + side * 1.4, y)];
                [eyes lineToPoint:NSMakePoint(9 + side * 3.4, y - 1.1)];
            }
            eyes.lineWidth = 1.1;
            eyes.lineCapStyle = NSLineCapStyleRound;
            eyes.lineJoinStyle = NSLineJoinStyleRound;
            [eyes stroke];
        } else {
            for (int side = -1; side <= 1; side += 2) {
                [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(9 + side * 1.8 - 0.8, top - 4.05, 1.6, 2.5)] fill];
            }
        }
        CGContextEndTransparencyLayer(context);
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
    long _freeGB;
    long _shown;
    pid_t _panel;
#ifdef DEBUG
    dispatch_source_t _testClick;
#endif
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    _shown = -1;
    _item.button.target = self;
    _item.button.action = @selector(togglePanel);
    [_item.button sendActionOn:NSEventMaskLeftMouseDown];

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

    // CPU use needs two readings, so take the second one soon.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [weakSelf refresh]; });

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
        Pressure pressure = memoryPressure();
        int processor = processorFree();
        double memory = memoryFree();
        NSString *cpu = processor < 0 ? @"..." : [NSString stringWithFormat:@"%d%%", processor];
        NSString *text = [NSString stringWithFormat:@"Free now\nMemory %.1f GB\nCPU %@\nDisk %ld GB", memory / (1 << 30), cpu, _freeGB];
        _item.button.toolTip = text;
        _item.button.accessibilityLabel = [@"Headroom. " stringByAppendingString:text];

        // Under 40% use the size stays the same. Draw again only when it changes by a pixel, and there are two per point.
        double used = 1 - memory / NSProcessInfo.processInfo.physicalMemory;
        long pixels = lround((kSmallest + (kLargest - kSmallest) * MAX(0, used - 0.4) / 0.6) * 2);
        BOOL squeezed = pressure >= PressureWarning || used > 0.92, diskLow = _freeGB < 10;
        long key = (pixels * 10 + pressure) * 100 + squeezed * 10 + diskLow;
        if (key == _shown) return;
        _shown = key;
        NSColor *memoryAlert = pressure >= PressureCritical ? NSColor.systemRedColor
            : pressure >= PressureWarning ? NSColor.systemOrangeColor : nil;
        _item.button.image = buddy(squeezed ? kLargest : pixels / 2.0, squeezed, memoryAlert, diskLow ? NSColor.systemRedColor : nil);
    }
}

/// The number Finder shows. It includes space macOS can reclaim by itself.
- (void)readDisk {
    NSURL *volume = [NSURL fileURLWithPath:@"/System/Volumes/Data"];
    NSDictionary *values = [volume resourceValuesForKeys:@[
        NSURLVolumeAvailableCapacityForImportantUsageKey
    ] error:nil];
    double available = [values[NSURLVolumeAvailableCapacityForImportantUsageKey] doubleValue];
    if (available <= 0) return;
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
#ifdef DEBUG
        // Saves pictures of the menu bar icon for checking the design.
        NSString *folder = NSProcessInfo.processInfo.environment[@"HEADROOM_ICONS"];
        if (folder) {
            NSArray<NSImage *> *images = @[
                buddy(kSmallest, NO, nil, nil), buddy(7.5, NO, nil, nil), buddy(9.5, NO, nil, nil), buddy(kLargest, YES, nil, nil),
                buddy(kLargest, YES, NSColor.systemOrangeColor, nil), buddy(kLargest, YES, NSColor.systemRedColor, NSColor.systemRedColor),
            ];
                NSSize size = NSMakeSize(images.count * 30, 24);
                NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:size.width * 6 pixelsHigh:size.height * 6
                    bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
                bitmap.size = size;
                NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
                [[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua] performAsCurrentDrawingAppearance:^{
                    [[NSColor colorWithWhite:0.2 alpha:1] setFill];
                    NSRectFill(NSMakeRect(0, 0, size.width, size.height));
                    for (NSUInteger n = 0; n < images.count; n++) [images[n] drawInRect:NSMakeRect(6 + 30 * n, 3, 18, 18)];
                }];
                [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[NSString stringWithFormat:@"%@/buddy.png", folder] atomically:YES];
            return 0;
        }
#endif
        NSApplication *app = NSApplication.sharedApplication;
        static Agent *agent;
        agent = [Agent new];
        app.activationPolicy = NSApplicationActivationPolicyAccessory;
        app.delegate = agent;
        [app run];
    }
}
