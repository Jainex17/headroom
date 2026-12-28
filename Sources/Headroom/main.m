// The part of Headroom that is always running: a small face in the menu bar, a slow timer, the shortcuts,
// a look at whether something was copied or a snippet was typed, and keeping the Mac awake.
// The rest is done by programs that quit soon after: HeadroomPanel shows the windows,
// HeadroomClip saves a copy and inserts a snippet.
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/ps/IOPSKeys.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#import <IOKit/pwr_mgt/IOPMLibDefs.h>
#import <mach/mach.h>
#import <fcntl.h>
#import <signal.h>
#import <spawn.h>
#import <sys/sysctl.h>
#import <sys/wait.h>
#import "schedule.h"

extern char **environ;

typedef NS_ENUM(int, Pressure) { PressureNormal = 1, PressureWarning = 2, PressureCritical = 4 };

static const uint64_t kInterval = 15 * NSEC_PER_SEC, kLeeway = 5 * NSEC_PER_SEC;
/// Asking macOS for free space is slow, so it happens about every two minutes.
static const unsigned kDiskEvery = 8;
/// macOS does not tell when something is copied, so ask for the number of copies so far. That takes some microseconds.
static const uint64_t kCopyInterval = NSEC_PER_SEC / 2, kCopyLeeway = NSEC_PER_SEC / 5;
/// Nobody copies while nobody is there. After this many seconds without a key or a click it asks every two seconds.
static const double kAway = 20;

// Settings, which the other programs change.
static NSString *const kHistory = @"clipboardHistory";
static NSString *const kExpands = @"expandSnippets", *const kKeywords = @"snippetKeywords";
/// The session to stay awake: "until" in seconds since 1970 or 0 for no end, "app" to stop when that app quits,
/// and "lid", which is "stop" to end when the lid closes or "run" to go on with the lid closed.
static NSString *const kAwake = @"awake", *const kSchedules = @"awakeSchedules";
/// Go on with the lid closed, for every session and schedule.
static NSString *const kLid = @"awakeLid";
static NSString *const kDisplay = @"awakeDisplay", *const kBattery = @"awakeBattery";
static NSString *const kAwakeAtStart = @"awakeAtStart", *const kAwakeOnPower = @"awakeOnPower";

/// The windows a shortcut can open. The setting is "<name>Shortcut" with "<key code> <modifiers> <name of the key>", or empty for none.
static NSString *const kPickers[] = {@"clipboard", @"emoji", @"apps", @"snippets", @"awake"};
enum { kPickerCount = sizeof kPickers / sizeof *kPickers };
/// Headroom puts this on each key press it makes. The same number is in Keyboard.swift.
static const int64_t kOwnKeyPress = 0x48656164;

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
/// While it keeps the Mac awake, its eyes are wide open.
/// The body takes the color for memory, the room the one for the disk. Without them the icon follows the menu bar's look.
static NSImage *buddy(CGFloat height, BOOL squeezed, BOOL awake, NSColor *memoryAlert, NSColor *diskAlert) {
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
                NSRect eye = awake ? NSMakeRect(9 + side * 2.3 - 1.5, top - 4.6, 3, 3) : NSMakeRect(9 + side * 1.8 - 0.8, top - 4.05, 1.6, 2.5);
                [[NSBezierPath bezierPathWithOvalInRect:eye] fill];
            }
        }
        CGContextEndTransparencyLayer(context);
        return YES;
    }];
    image.template = !memoryAlert && !diskAlert;
    return image;
}

@interface Agent : NSObject <NSApplicationDelegate>
- (void)openPicker:(NSUInteger)picker;
@end

static OSStatus shortcutPressed(EventHandlerCallRef next, EventRef event, void *agent) {
    EventHotKeyID key;
    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof key, NULL, &key) != noErr) return eventNotHandledErr;
    [(__bridge Agent *)agent openPicker:key.id];
    return noErr;
}

@implementation Agent {
    NSStatusItem *_item;
    dispatch_source_t _timer, _pressure;
    unsigned _ticks;
    long _freeGB, _diskFree;
    long _shown;
    pid_t _panel, _picker;
    /// The way to tell a running picker what to show.
    int _pickerInput;
    /// The same for the panel.
    int _panelInput;
    unsigned _hovers;
    dispatch_source_t _copyTimer;
    BOOL _saving, _away;
    NSInteger _copies;
    EventHotKeyRef _shortcuts[kPickerCount];
    NSMutableSet<dispatch_source_t> *_running;

    id _keyMonitor;
    NSArray<NSString *> *_keywords;
    /// The last characters typed, only as many as the longest keyword has.
    NSMutableString *_typed;

    IOPMAssertionID _noSleep;
    BOOL _ignoresLid;
    BOOL _keepsDisplay;
    NSString *_awakeText;
    dispatch_source_t _awakeTimer, _quit;
    CFRunLoopSourceRef _power;
    BOOL _onPower, _watchesApps;
#ifdef DEBUG
    dispatch_source_t _testClick;
#endif
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    _shown = -1;
    _pickerInput = _panelInput = -1;
    _running = [NSMutableSet new];
    _typed = [NSMutableString new];
    _item.button.target = self;
    _item.button.action = @selector(togglePanel);
    [_item.button sendActionOn:NSEventMaskLeftMouseDown];
    [_item.button addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:nil]];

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

    const EventTypeSpec pressed = {kEventClassKeyboard, kEventHotKeyPressed};
    InstallApplicationEventHandler(shortcutPressed, 1, &pressed, (__bridge void *)self, NULL);
    // The panel is another program. macOS passes its changes on.
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    // PickerSettings.swift has the same values.
    // One shortcut opens the list of everything. The other windows get one only when the user sets it.
    [defaults registerDefaults:@{@"appsShortcut": @"49 2048 Space", kDisplay: @YES}];
    if ([defaults boolForKey:kAwakeAtStart]) [defaults setObject:@{@"until": @0} forKey:kAwake];
    NSMutableArray *watched = [@[kHistory, kExpands, kKeywords, kAwake, kSchedules, kDisplay, kLid, kBattery, kAwakeOnPower] mutableCopy];
    for (int i = 0; i < kPickerCount; i++) [watched addObject:[kPickers[i] stringByAppendingString:@"Shortcut"]];
    for (NSString *key in watched) [defaults addObserver:self forKeyPath:key options:0 context:NULL];
    // The last run may have ended without turning this off.
    ignoreLid(NO);
    [self readSettings];
    [center addObserver:self selector:@selector(updateAwake) name:NSWorkspaceDidWakeNotification object:nil];
    [center addObserver:self selector:@selector(updateAwake) name:NSWorkspaceWillSleepNotification object:nil];
    // With another display connected, closing the lid does not put the Mac to sleep.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(updateAwake) name:NSApplicationDidChangeScreenParametersNotification object:nil];
    signal(SIGTERM, SIG_IGN);
    _quit = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(_quit, ^{ [NSApp terminate:nil]; });
    dispatch_activate(_quit);
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(updateAwake) name:NSSystemClockDidChangeNotification object:nil];

    [self welcomeOnce];
#ifdef DEBUG
    // Lets a test script click the icon: kill -USR2 <pid>
    signal(SIGUSR2, SIG_IGN);
    _testClick = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGUSR2, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(_testClick, ^{ [weakSelf togglePanel]; });
    dispatch_activate(_testClick);
#endif
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    if (_ignoresLid) ignoreLid(NO);
}

- (void)pause {
    dispatch_source_set_timer(_timer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
    if (_copyTimer) dispatch_source_set_timer(_copyTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
}

- (void)resume {
    dispatch_source_set_timer(_timer, DISPATCH_TIME_NOW, kInterval, kLeeway);
    _away = NO;
    if (_copyTimer) dispatch_source_set_timer(_copyTimer, DISPATCH_TIME_NOW, kCopyInterval, kCopyLeeway);
}

- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    dispatch_async(dispatch_get_main_queue(), ^{ [self readSettings]; });
}

- (void)readSettings {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    BOOL history = [defaults boolForKey:kHistory];
    if (history && !_copyTimer) {
        // What was copied before the history was turned on stays out of it.
        _copies = NSPasteboard.generalPasteboard.changeCount;
        _away = NO;
        __weak Agent *weakSelf = self;
        _copyTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(_copyTimer, ^{ [weakSelf saveNewCopy]; });
        dispatch_source_set_timer(_copyTimer, DISPATCH_TIME_NOW, kCopyInterval, kCopyLeeway);
        dispatch_activate(_copyTimer);
    } else if (!history && _copyTimer) {
        dispatch_source_cancel(_copyTimer);
        _copyTimer = nil;
    }
    for (int i = 0; i < kPickerCount; i++) {
        if (_shortcuts[i]) UnregisterEventHotKey(_shortcuts[i]);
        _shortcuts[i] = NULL;
        NSArray<NSString *> *parts = [[defaults stringForKey:[kPickers[i] stringByAppendingString:@"Shortcut"]] componentsSeparatedByString:@" "];
        if (parts.count < 2 || (i == 0 && !history)) continue;
        RegisterEventHotKey(parts[0].intValue, parts[1].intValue, (EventHotKeyID){'Head', i}, GetApplicationEventTarget(), 0, &_shortcuts[i]);
    }
    _keywords = [defaults boolForKey:kExpands] ? [defaults stringArrayForKey:kKeywords] : nil;
    [self watchTyping];
    [self updateAwake];
}

- (void)saveNewCopy {
    @autoreleasepool {
        NSInteger copies = NSPasteboard.generalPasteboard.changeCount;
        BOOL away = CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateCombinedSessionState, kCGAnyInputEventType) > kAway;
        if (away != _away) {
            _away = away;
            uint64_t interval = away ? 4 * kCopyInterval : kCopyInterval;
            dispatch_source_set_timer(_copyTimer, dispatch_time(DISPATCH_TIME_NOW, interval), interval, away ? 4 * kCopyLeeway : kCopyLeeway);
        }
        // While one copy is being saved the number stays old, so the next look finds the new one.
        if (copies == _copies || _saving) return;
        _copies = copies;
        _saving = YES;
        __weak Agent *weakSelf = self;
        [self runClip:@[@"--save"] then:^{
            Agent *agent = weakSelf;
            if (agent) agent->_saving = NO;
        }];
    }
}

- (void)runClip:(NSArray<NSString *> *)arguments then:(dispatch_block_t)done {
    [self run:@"HeadroomClip" arguments:arguments then:done];
}

/// Starts a program and calls `done` when it has quit.
- (void)run:(NSString *)program arguments:(NSArray<NSString *> *)arguments then:(dispatch_block_t)done {
    pid_t pid = [self start:program arguments:arguments input:NULL];
    if (!pid) return done();
    dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, pid, DISPATCH_PROC_EXIT, dispatch_get_main_queue());
    [_running addObject:source];
    __weak Agent *weakSelf = self;
    __weak dispatch_source_t weakSource = source;
    dispatch_source_set_event_handler(source, ^{
        waitpid(pid, NULL, 0);
        dispatch_source_t ended = weakSource;
        Agent *agent = weakSelf;
        if (ended) {
            dispatch_source_cancel(ended);
            if (agent) [agent->_running removeObject:ended];
        }
        done();
    });
    dispatch_activate(source);
}

#pragma mark Snippets

/// macOS sends key presses only to apps with the Accessibility permission, and none from password fields.
- (void)watchTyping {
    BOOL wanted = _keywords.count > 0 && AXIsProcessTrusted();
    if (wanted == (_keyMonitor != nil)) return;
    if (!wanted) {
        [NSEvent removeMonitor:_keyMonitor];
        _keyMonitor = nil;
        [_typed setString:@""];
        return;
    }
    __weak Agent *weakSelf = self;
    _keyMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskKeyDown | NSEventMaskLeftMouseDown handler:^(NSEvent *event) {
        [weakSelf typed:event];
    }];
}

static BOOL hasWindow(pid_t pid) {
    if (!pid) return NO;
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    for (NSDictionary *window in windows) if ([window[(id)kCGWindowOwnerPID] intValue] == pid) return YES;
    return NO;
}

- (void)typed:(NSEvent *)event {
    CGEventRef raw = event.CGEvent;
    if (!raw || CGEventGetIntegerValueField(raw, kCGEventSourceUserData) == kOwnKeyPress) return;
    NSString *text = event.type == NSEventTypeKeyDown ? event.characters : nil;
    if (event.keyCode == kVK_Delete && text && !(event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl))) {
        if (_typed.length) [_typed deleteCharactersInRange:[_typed rangeOfComposedCharacterSequenceAtIndex:_typed.length - 1]];
        return;
    }
    unichar first = text.length ? [text characterAtIndex:0] : 0;
    // Arrows, Return, shortcuts and clicks move the cursor, so what was typed before does not count.
    if (first < ' ' || first == 0x7F || (first >= 0xF700 && first <= 0xF8FF)
        || event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) {
        [_typed setString:@""];
        return;
    }
    [_typed appendString:text];
    NSString *best = nil;
    NSUInteger longest = 0;
    for (NSString *keyword in _keywords) {
        longest = MAX(longest, keyword.length);
        if (![_typed hasSuffix:keyword] || keyword.length <= best.length) continue;
        // "brb" must not go off inside a longer word. "!mail" can.
        NSUInteger start = _typed.length - keyword.length;
        NSCharacterSet *letters = NSCharacterSet.alphanumericCharacterSet;
        if (start && [letters characterIsMember:[keyword characterAtIndex:0]] && [letters characterIsMember:[_typed characterAtIndex:start - 1]]) continue;
        best = keyword;
    }
    if (best) {
        [_typed setString:@""];
        // The windows of Headroom are other programs, so what is typed there arrives here too.
        if (hasWindow(_picker) || hasWindow(_panel)) return;
        [self runClip:@[@"--expand", best] then:^{}];
    } else if (_typed.length > longest + 1) {
        [_typed deleteCharactersInRange:NSMakeRange(0, _typed.length - longest - 1)];
    }
}

#pragma mark Staying awake

/// Percent, or -1 when the Mac runs on its power adapter.
static int batteryLevel(void) {
    CFTypeRef info = IOPSCopyPowerSourcesInfo();
    CFArrayRef list = info ? IOPSCopyPowerSourcesList(info) : NULL;
    int level = -1;
    for (CFIndex i = 0; list && i < CFArrayGetCount(list); i++) {
        NSDictionary *source = (__bridge NSDictionary *)IOPSGetPowerSourceDescription(info, CFArrayGetValueAtIndex(list, i));
        if ([source[@kIOPSPowerSourceStateKey] isEqual:@kIOPSBatteryPowerValue]) level = [source[@kIOPSCurrentCapacityKey] intValue];
    }
    if (list) CFRelease(list);
    if (info) CFRelease(info);
    return level;
}

static BOOL lidClosed(void) {
    io_service_t root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"));
    if (!root) return NO;
    NSNumber *closed = CFBridgingRelease(IORegistryEntryCreateCFProperty(root, CFSTR("AppleClamshellState"), NULL, 0));
    IOObjectRelease(root);
    return closed.boolValue;
}

/// The assertions of macOS hold off only the sleep of an idle Mac. This also holds off the sleep of a closed lid,
/// on battery too. It stays on until something turns it off or the Mac restarts, so it must be turned off on quit.
static BOOL ignoreLid(BOOL ignore) {
    static io_connect_t power;
    if (!power) power = IOPMFindPowerManagement(MACH_PORT_NULL);
    const uint64_t value = ignore;
    return power && IOConnectCallScalarMethod(power, kPMSetClamshellSleepState, &value, 1, NULL, NULL) == kIOReturnSuccess;
}

static void powerChanged(void *agent) { [(__bridge Agent *)agent updateAwake]; }

/// Compares what the settings ask for with what is on, and sets a timer for the next change.
- (void)updateAwake {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    BOOL lid = [defaults boolForKey:kLid] || [[defaults dictionaryForKey:kAwake][@"lid"] isEqual:@"run"];
    // A closed Mac in a bag must not run until the battery is empty.
    NSInteger limit = MAX([defaults integerForKey:kBattery], lid ? 10 : 0);
    BOOL startsOnPower = [defaults boolForKey:kAwakeOnPower], watchesPower = limit > 0 || startsOnPower;
    int battery = watchesPower ? batteryLevel() : -1;
    if (watchesPower != (_power != NULL)) {
        if (watchesPower) {
            _power = IOPSNotificationCreateRunLoopSource(powerChanged, (__bridge void *)self);
            if (_power) CFRunLoopAddSource(CFRunLoopGetMain(), _power, kCFRunLoopCommonModes);
            _onPower = battery < 0;
        } else {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), _power, kCFRunLoopCommonModes);
            CFRelease(_power);
            _power = NULL;
        }
    }

    NSDictionary *session = [defaults dictionaryForKey:kAwake];
    if (watchesPower) {
        BOOL plugged = battery < 0 && !_onPower;
        _onPower = battery < 0;
        if (plugged && startsOnPower && !session) session = @{@"until": @0};
    }
    BOOL tooLow = limit > 0 && battery >= 0 && battery < limit;
    double now = NSDate.date.timeIntervalSince1970, until = [session[@"until"] doubleValue], wait = INFINITY;
    NSString *app = session[@"app"];
    if (tooLow || (until > 0 && until <= now) || ([session[@"lid"] isEqual:@"stop"] && lidClosed()) || (app && [NSRunningApplication runningApplicationsWithBundleIdentifier:app].count == 0)) session = nil;
    if (session && until > 0) wait = until - now;
    // Only while a session waits for an app, so the quit of any other app does not wake this program.
    BOOL watchesApps = session[@"app"] != nil;
    if (watchesApps != _watchesApps) {
        _watchesApps = watchesApps;
        NSNotificationCenter *apps = NSWorkspace.sharedWorkspace.notificationCenter;
        if (watchesApps) [apps addObserver:self selector:@selector(updateAwake) name:NSWorkspaceDidTerminateApplicationNotification object:nil];
        else [apps removeObserver:self name:NSWorkspaceDidTerminateApplicationNotification object:nil];
    }
    if (![session isEqual:[defaults dictionaryForKey:kAwake]] && (session || [defaults objectForKey:kAwake])) {
        if (session) [defaults setObject:session forKey:kAwake]; else [defaults removeObjectForKey:kAwake];
    }

    HRSchedule schedules[32];
    int count = 0;
    BOOL scheduled = NO;
    NSDateComponents *time = [NSCalendar.currentCalendar components:NSCalendarUnitWeekday | NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond fromDate:NSDate.date];
    int weekday = (int)time.weekday - 1, minute = (int)(time.hour * 60 + time.minute);
    for (NSString *text in [defaults stringArrayForKey:kSchedules]) {
        if (count == 32 || !hr_schedule_read(text.UTF8String, &schedules[count])) continue;
        scheduled |= hr_schedule_covers(schedules[count++], weekday, minute);
    }
    int next = hr_schedule_next_change(schedules, count, weekday, minute);
    if (next > 0) wait = MIN(wait, next * 60 - time.second);

    BOOL on = session || (scheduled && !tooLow), display = [defaults boolForKey:kDisplay];
    if (_noSleep && (!on || display != _keepsDisplay)) {
        IOPMAssertionRelease(_noSleep);
        _noSleep = 0;
    }
    if (on && !_noSleep) {
        CFStringRef type = display ? kIOPMAssertPreventUserIdleDisplaySleep : kIOPMAssertPreventUserIdleSystemSleep;
        IOPMAssertionCreateWithName(type, kIOPMAssertionLevelOn, CFSTR("Headroom keeps the Mac awake"), &_noSleep);
        _keepsDisplay = display;
    }
    BOOL ignore = on && lid && ![session[@"lid"] isEqual:@"stop"];
    if (ignore != _ignoresLid && ignoreLid(ignore)) _ignoresLid = ignore;

    NSString *text = nil;
    if (session && until > 0) {
        text = [@"Awake until " stringByAppendingString:[NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:until]
            dateStyle:NSDateFormatterNoStyle timeStyle:NSDateFormatterShortStyle]];
    } else if (on) {
        text = app && session ? [@"Awake while " stringByAppendingFormat:@"%@ runs", session[@"name"] ?: app] : session ? ([session[@"lid"] isEqual:@"stop"] ? @"Awake until the lid closes" : @"Awake") : @"Awake on schedule";
    }
    if (text != _awakeText && ![text isEqualToString:_awakeText]) {
        _awakeText = text;
        [self refresh];
    }

    if (_awakeTimer) dispatch_source_cancel(_awakeTimer);
    _awakeTimer = nil;
    if (wait == INFINITY) return;
    // Wall time goes on while the Mac sleeps.
    _awakeTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(_awakeTimer, dispatch_walltime(NULL, (int64_t)(MAX(wait, 0.1) * NSEC_PER_SEC)), DISPATCH_TIME_FOREVER, NSEC_PER_SEC / 2);
    __weak Agent *weakSelf = self;
    dispatch_source_set_event_handler(_awakeTimer, ^{ [weakSelf updateAwake]; });
    dispatch_activate(_awakeTimer);
}

- (void)refresh {
    @autoreleasepool {
        if (_ticks++ % kDiskEvery == 0) [self readDisk];
        // The permission can come and go at any time, and macOS does not tell.
        [self watchTyping];
        Pressure pressure = memoryPressure();
        int processor = processorFree();
        double memory = memoryFree();
        NSString *cpu = processor < 0 ? @"..." : [NSString stringWithFormat:@"%d%%", processor];
        NSString *text = [NSString stringWithFormat:@"Free now\nMemory %ld%%\nCPU %@\nDisk %ld%%",
            100 - lround((1 - memory / NSProcessInfo.processInfo.physicalMemory) * 100), cpu, _diskFree];
        if (_awakeText) text = [text stringByAppendingFormat:@"\n%@", _awakeText];
        _item.button.toolTip = text;
        _item.button.accessibilityLabel = [@"Headroom. " stringByAppendingString:text];

        // Under 40% use the size stays the same. Draw again only when it changes by a pixel, and there are two per point.
        double used = 1 - memory / NSProcessInfo.processInfo.physicalMemory;
        long pixels = lround((kSmallest + (kLargest - kSmallest) * MAX(0, used - 0.4) / 0.6) * 2);
        BOOL squeezed = pressure >= PressureWarning || used > 0.92, diskLow = _freeGB < 10;
        long key = (pixels * 10 + pressure) * 100 + squeezed * 10 + diskLow + (_awakeText ? 1000000 : 0);
        if (key == _shown) return;
        _shown = key;
        NSColor *memoryAlert = pressure >= PressureCritical ? NSColor.systemRedColor
            : pressure >= PressureWarning ? NSColor.systemOrangeColor : nil;
        _item.button.image = buddy(squeezed ? kLargest : pixels / 2.0, squeezed, _awakeText != nil, memoryAlert, diskLow ? NSColor.systemRedColor : nil);
    }
}

/// The number Finder shows. It includes space macOS can reclaim by itself.
- (void)readDisk {
    NSURL *volume = [NSURL fileURLWithPath:@"/System/Volumes/Data"];
    NSDictionary *values = [volume resourceValuesForKeys:@[
        NSURLVolumeTotalCapacityKey, NSURLVolumeAvailableCapacityForImportantUsageKey
    ] error:nil];
    double available = [values[NSURLVolumeAvailableCapacityForImportantUsageKey] doubleValue];
    double total = [values[NSURLVolumeTotalCapacityKey] doubleValue];
    if (available <= 0 || total <= 0) return;
    _freeGB = (long)(available / 1e9);
    // Rounded like in the panel, so both show the same number.
    _diskFree = 100 - lround((1 - MIN(1, available / total)) * 100);
}

/// With `input`, the program reads from a pipe and `input` gets the end to write to.
- (pid_t)start:(NSString *)program arguments:(NSArray<NSString *> *)arguments input:(int *)input {
    NSString *folder = NSBundle.mainBundle.executablePath.stringByDeletingLastPathComponent;
    const char *path = [folder stringByAppendingPathComponent:program].fileSystemRepresentation;
    char *list[6] = {(char *)path};
    for (NSUInteger i = 0; i < MIN(arguments.count, 4u); i++) list[i + 1] = (char *)arguments[i].UTF8String;
    int ends[2] = {-1, -1};
    if (input && pipe(ends) != 0) return 0;
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    if (input) {
        // Other programs started later must not keep the pipe open, and a write to a program that quit must not end this one.
        fcntl(ends[1], F_SETFD, FD_CLOEXEC);
        fcntl(ends[1], F_SETNOSIGPIPE, 1);
        posix_spawn_file_actions_adddup2(&actions, ends[0], STDIN_FILENO);
        posix_spawn_file_actions_addclose(&actions, ends[0]);
    }
    // This program ignores SIGTERM to handle it itself. The new one must not get that.
    posix_spawnattr_t attributes;
    posix_spawnattr_init(&attributes);
    sigset_t defaults;
    sigemptyset(&defaults);
    sigaddset(&defaults, SIGTERM);
    posix_spawnattr_setsigdefault(&attributes, &defaults);
    posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETSIGDEF);
    // The scan in the panel works on several cores at once. With one pool of memory for all of them they would wait for each other.
    char **environment = environ, **own = NULL;
    if ([arguments.firstObject isEqual:@"--panel"]) {
        size_t count = 0;
        while (environ[count]) count++;
        environment = own = calloc(count + 1, sizeof *own);
        for (size_t from = 0, to = 0; from < count; from++) {
            if (strncmp(environ[from], "MallocMaxMagazines=", 19) != 0) own[to++] = environ[from];
        }
    }
    pid_t pid = 0;
    if (posix_spawn(&pid, path, &actions, &attributes, list, environment) != 0) pid = 0;
    free(own);
    posix_spawnattr_destroy(&attributes);
    posix_spawn_file_actions_destroy(&actions);
    if (input) {
        close(ends[0]);
        if (pid) *input = ends[1]; else close(ends[1]);
    }
    return pid;
}

/// Until waitpid collects it, macOS does not give this pid to another process, so a signal to it is safe.
- (BOOL)isRunning:(pid_t)pid { return pid && waitpid(pid, NULL, WNOHANG) == 0; }

- (void)openPicker:(NSUInteger)picker {
    if (picker >= kPickerCount) return;
    // A copy made in the last half second must be in the list that opens now.
    if (_copyTimer) [self saveNewCopy];
    if ([self isRunning:_picker]) {
        const char *line = [kPickers[picker] stringByAppendingString:@"\n"].UTF8String;
        if (write(_pickerInput, line, strlen(line)) > 0) return;
        // It is quitting right now.
        waitpid(_picker, NULL, 0);
    }
    if (_pickerInput >= 0) close(_pickerInput);
    _pickerInput = -1;
    _picker = [self start:@"HeadroomPanel" arguments:@[@"--pick", kPickers[picker]] input:&_pickerInput];
    if (!_picker) NSBeep();
}

/// macOS needs over 100 ms to start a program with a window. A pointer that rests on the icon mostly clicks it a moment later,
/// so the panel starts then and only has to show itself on the click. One that only passes by starts nothing.
- (void)mouseEntered:(NSEvent *)event {
    unsigned hover = ++_hovers;
    __weak Agent *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        Agent *agent = weakSelf;
        if (agent && agent->_hovers == hover && ![agent isRunning:agent->_panel] && memoryPressure() < PressureWarning) [agent startPanel:YES];
    });
}

- (void)mouseExited:(NSEvent *)event { _hovers++; }

- (void)startPanel:(BOOL)waits {
    NSPoint place = [self iconPlace];
    if (_panelInput >= 0) close(_panelInput);
    _panelInput = -1;
    NSArray *arguments = @[@"--panel", [NSString stringWithFormat:@"%f", place.x], [NSString stringWithFormat:@"%f", place.y]];
    _panel = [self start:@"HeadroomPanel" arguments:waits ? [arguments arrayByAddingObject:@"wait"] : arguments input:&_panelInput];
}

- (NSPoint)iconPlace {
    NSStatusBarButton *button = _item.button;
    NSRect frame = [button.window convertRectToScreen:[button convertRect:button.bounds toView:nil]];
    return NSMakePoint(NSMidX(frame), NSMinY(frame));
}

- (void)togglePanel {
    _hovers++;
    if ([self isRunning:_panel]) {
        NSPoint place = [self iconPlace];
        const char *line = [NSString stringWithFormat:@"%f %f\n", place.x, place.y].UTF8String;
        if (write(_panelInput, line, strlen(line)) > 0) return;
        // It is quitting right now.
        waitpid(_panel, NULL, 0);
    }
    [self startPanel:NO];
    if (!_panel) NSBeep();
}

/// The welcome window sets the shortcut and asks for the permissions. On the very first start it also adds Headroom to the login items.
- (void)welcomeOnce {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![NSBundle.mainBundle.bundlePath hasPrefix:@"/Applications/"] || [defaults boolForKey:@"welcomed"]) return;
    BOOL first = ![defaults boolForKey:@"askedForLogin"];
    [defaults setBool:YES forKey:@"welcomed"];
    [defaults setBool:YES forKey:@"askedForLogin"];
    [self run:@"HeadroomPanel" arguments:first ? @[@"--welcome", @"first"] : @[@"--welcome"] then:^{}];
}

@end

int main(void) {
    @autoreleasepool {
#ifdef DEBUG
        // Saves pictures of the menu bar icon for checking the design.
        NSString *folder = NSProcessInfo.processInfo.environment[@"HEADROOM_ICONS"];
        if (folder) {
            NSArray<NSImage *> *images = @[
                buddy(kSmallest, NO, NO, nil, nil), buddy(7.5, NO, NO, nil, nil), buddy(9.5, NO, NO, nil, nil), buddy(kLargest, YES, NO, nil, nil),
                buddy(kLargest, YES, NO, NSColor.systemOrangeColor, nil), buddy(kLargest, YES, NO, NSColor.systemRedColor, NSColor.systemRedColor),
                buddy(kSmallest, NO, YES, nil, nil), buddy(9.5, NO, YES, nil, nil),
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
