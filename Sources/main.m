#import <AppKit/AppKit.h>
#import <IOKit/ps/IOPowerSources.h>
#import <ServiceManagement/ServiceManagement.h>
#import "Dashboard.h"
#import "Settings.h"
#import "Worktrees.h"
#import "MenuSurface.h"
#import "MenuTheme.h"
#import "BatteryAlert.h"

@interface AppDelegate : NSObject <NSApplicationDelegate, NSWindowDelegate>
- (void)powerChanged;
@end

static void powerSourceChanged(void *context) { [(__bridge AppDelegate *)context powerChanged]; }

static NSURL *powerLogURL(void) {
    return [NSURL fileURLWithPath:@"/var/db/powerlog/Library/BatteryLife/CurrentPowerlog.PLSQL"];
}

@implementation AppDelegate {
    NSStatusItem *_item;
    Sampler *_sampler;
    SystemSample _system;
    BatterySample _battery;
    BatterySample _lastVisiblePower;
    BatteryAlertPanel *_alertPanel;
    NSArray *_lastFields;
    ReadoutOptions _options;
    SettingsController *_settings;
    WorktreeController *_worktrees;
    BOOL _openedForPreview;
    NSTimer *_timer;
    CFRunLoopSourceRef _powerSource;
    BOOL _displaySleeping;
    BOOL _systemSleeping;
    NSTimeInterval _pausedAt;
    NSMutableData *_history;
    NSPanel *_panel;
    MenuBackdrop *_backdrop;
    id _outsideClick;
    Dashboard *_dashboard;
    History *_archive;
    Section _activeSection;
    NSTimeInterval _detailsDate;
    NSTimeInterval _screenUsageDate;
    Details *_details;
    DetailsReader *_reader;
    Hardware *_thermometer;
    NSTimeInterval _lastTrend;
    Details *_overview;
    NSTimeInterval _overviewDate;
    dispatch_queue_t _worker;
    NSUInteger _session;
    BOOL _collecting;
    BOOL _networkPrimed, _healthPrimed;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    (void)note;
    _sampler = [Sampler new];
    _lastVisiblePower.percent = -1;
    setMenuTheme(menuThemeNamed([NSUserDefaults.standardUserDefaults stringForKey:@"MenuTheme"]));
    _options = loadReadoutOptions(NSUserDefaults.standardUserDefaults);
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                          inDomains:NSUserDomainMask]
                         .firstObject;
    // Preserve the original archive across the rename to Mino.
    _archive = [[History alloc]
        initWithArchiveAtURL:[support URLByAppendingPathComponent:@"Stats Menu/History.plist"]];
    _activeSection = NoSection;
    _history = [NSMutableData data];
    _worker = dispatch_queue_create("local.statsmenu.details", DISPATCH_QUEUE_SERIAL);
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    _item.autosaveName = @"Combined";
    _item.button.target = self;
    _item.button.action = @selector(statusClick:);
    [_item.button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    _item.button.imagePosition = NSImageOnly;
    _item.button.toolTip = menuAppName();
    _item.button.imageScaling = NSImageScaleNone;

    _powerSource = IOPSNotificationCreateRunLoopSource(powerSourceChanged, (__bridge void *)self);
    if (_powerSource)
        CFRunLoopAddSource(CFRunLoopGetMain(), _powerSource, kCFRunLoopCommonModes);
    NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
    for (NSNotificationName name in @[
             NSWorkspaceWillSleepNotification, NSWorkspaceDidWakeNotification,
             NSWorkspaceScreensDidSleepNotification, NSWorkspaceScreensDidWakeNotification
         ]) {
        [center addObserver:self selector:@selector(sleepStateChanged:) name:name object:nil];
    }
    [center addObserver:self
               selector:@selector(dismissDashboard:)
                   name:NSWorkspaceActiveSpaceDidChangeNotification
                 object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(dismissDashboard:)
                                               name:NSApplicationDidChangeScreenParametersNotification
                                             object:nil];
    [self startSampling];
}
- (void)dismissDashboard:(NSNotification *)note {
    if (_alertPanel.visible && [note.name isEqual:NSApplicationDidChangeScreenParametersNotification])
        [_alertPanel center];
    [_panel close];
}

- (void)updateDashboard {
    [_dashboard update:_system battery:_battery history:[_history copy] details:_details];
    NSSize size = _dashboard.preferredContentSize;
    NSScreen *screen = [self dashboardScreen];
    if (!screen)
        return;
    NSRect visible = screen.visibleFrame;
    NSRect button = [_item.button.window convertRectToScreen:[_item.button convertRect:_item.button.bounds
                                                                                toView:nil]];
    CGFloat x = MAX(NSMinX(visible), MIN(NSMinX(button), NSMaxX(visible) - size.width));
    NSRect frame = NSMakeRect(x, NSMaxY(visible) - size.height, size.width, size.height);
    if (_openedForPreview)
        frame = [_settings previewFrameForDashboard:frame onScreen:visible];
    if (!NSEqualRects(frame, _panel.frame)) {
        [_panel setFrame:frame display:YES];
        [_backdrop showBehindWindow:_panel];
    }
}

static BOOL needsSectionSample(Section s) {
    return s == Sensors || s == Network || s == Disk || s == Battery;
}
- (void)scheduleSectionSample {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(sampleAfterHover) object:nil];
    // Slide across cards without queuing a hardware/network scan for each card crossed.
    if (needsSectionSample(_activeSection))
        [self performSelector:@selector(sampleAfterHover)
                   withObject:nil
                   afterDelay:.05
                      inModes:@[ NSRunLoopCommonModes ]];
}
- (void)sampleAfterHover {
    [self collectDetails];
}

- (void)collectDetails {
    if (!_panel.visible || _collecting)
        return;
    _collecting = YES;
    NSUInteger session = _session;
    DetailsReader *existing = _reader;
    Section requested = _activeSection;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    BOOL refreshScreen = requested == Battery && fabs(now - _screenUsageDate) >= 60;
    dispatch_async(_worker, ^{
        @autoreleasepool {
            DetailsReader *reader = existing ?: [DetailsReader new];
            Details *details = [reader readForSection:requested];
            NSDictionary *hours = refreshScreen ? [History screenOnAtURL:powerLogURL() time:now] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (session != self->_session)
                    return;
                self->_collecting = NO;
                self->_reader = reader;
                self->_details = details;
                if (hours) {
                    self->_archive.screenOn = hours;
                    self->_screenUsageDate = now;
                }
                self->_detailsDate = NSDate.date.timeIntervalSinceReferenceDate;
                [self recordDetails:details section:requested];
                [self updateDashboard];
                // The first reading is only a baseline. A pointer move must never cancel
                // the second reading for clocks, cores, frame rate and process deltas.
                if (!existing)
                    [self performSelector:@selector(collectDetails) withObject:nil afterDelay:.30
                                  inModes:@[ NSRunLoopCommonModes ]];
                if (requested != self->_activeSection && needsSectionSample(self->_activeSection)) {
                    [self scheduleSectionSample];
                } else if ((requested == Network && !self->_networkPrimed) ||
                           (requested == Battery && !details.batteryHealth && !self->_healthPrimed)) {
                    self->_networkPrimed |= requested == Network;
                    self->_healthPrimed |= requested == Battery;
                    [self performSelector:@selector(sampleAfterHover)
                               withObject:nil
                               afterDelay:.5
                                  inModes:@[ NSRunLoopCommonModes ]];
                }
            });
        }
    });
}

- (void)recordTrends:(Details *)d temperature:(double)temperature at:(NSTimeInterval)t {
    if (d.capacity)
        [_archive add:@"Free Storage" first:d.available / 1e9 second:0 time:t];
    if (temperature > 0)
        [_archive add:@"CPU Temperature" first:temperature second:0 time:t];
}

// Sample just these two values every fifth tick while closed. Leave the expensive
// process lists, IOReport subscription and full sensor scan on the open-menu path.
- (void)collectTrends {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (_lastTrend && now - _lastTrend < 14)
        return;
    _lastTrend = now;
    dispatch_async(_worker, ^{
        if (!self->_thermometer)
            self->_thermometer = [[Hardware alloc] initForTemperature];
        double temperature = self->_thermometer.cpuTemperature;
        Details *volume = [Details new];
        [volume readVolumeCapacity];
        volume.hardware = (HardwareSample){temperature, NAN, NAN, NAN, NAN, NAN, NAN};
        volume.efficiencyGHz = volume.performanceGHz = volume.busVoltage = NAN;
        volume.ssdTemperature = volume.ssdHealth = NAN;
        NSTimeInterval timestamp = NSDate.date.timeIntervalSince1970;
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_overview = volume;
            self->_overviewDate = timestamp;
            [self recordTrends:volume temperature:temperature at:timestamp];
        });
    });
}

- (void)recordDetails:(Details *)d section:(Section)section {
    double t = NSDate.date.timeIntervalSince1970;
    [self recordTrends:d temperature:d.hardware.cpuTemperature at:t];
    if ([d.latency hasSuffix:@"ms"])
        [_archive add:@"Ping" first:d.latency.doubleValue second:0 time:t];
    if (d.load.length && ![d.load isEqual:@"—"])
        [_archive add:@"Load" first:d.load.doubleValue second:0 time:t];
    for (NSUInteger i = 0; i < d.cores.count; i++)
        [_archive add:[NSString stringWithFormat:@"Core %lu", i + 1]
                first:100 * d.cores[i].doubleValue
               second:0
                 time:t];
    if (d.hasRates && section != Sensors && section != Battery)
        return;
    for (NSString *key in d.temperatures)
        [_archive add:temperatureSeries(key) first:d.temperatures[key].doubleValue second:0 time:t];
    for (NSString *key in d.watts)
        [_archive add:[@"Power – " stringByAppendingString:key]
                first:d.watts[key].doubleValue
               second:0
                 time:t];
}

- (NSScreen *)dashboardScreen {
    if (_openedForPreview && _settings.window.screen)
        return _settings.window.screen;
    return _item.button.window.screen ?: NSScreen.mainScreen;
}

- (void)previewTheme:(MenuTheme)theme visible:(BOOL)visible {
    BOOL changed = menuTheme() != theme;
    setMenuTheme(theme);
    if (changed && _worktrees.window.visible)
        [_worktrees reloadTheme];
    if (!visible && _openedForPreview) {
        [_panel close];
    } else if (visible && !_panel.visible) {
        _openedForPreview = YES;
        [self openDashboard];
    } else if (_panel.visible && changed) {
        [_dashboard reloadTheme];
        [self updateDashboard];
    }
}

- (void)openDashboard {
    if (_panel.visible)
        return;
    _session++;
    // Seed storage and thermals from the last closed-menu sample while the full scan runs.
    if (fabs(NSDate.date.timeIntervalSinceReferenceDate - _detailsDate) > 10)
        _details = fabs(NSDate.date.timeIntervalSince1970 - _overviewDate) < 20 ? _overview : nil;
    _activeSection = NoSection;
    _networkPrimed = _healthPrimed = NO;
    _dashboard = [Dashboard new];
    _dashboard.archive = _archive;
    __weak AppDelegate *owner = self;
    _dashboard.sectionChanged = ^(Section s) {
        AppDelegate *app = owner;
        if (!app)
            return;
        app->_activeSection = s;
        if (s == Network)
            app->_networkPrimed = NO;
        if (s == Battery)
            app->_healthPrimed = NO;
        if (app->_panel.visible)
            [app scheduleSectionSample];
    };
    _panel = [[NSPanel alloc]
        initWithContentRect:NSMakeRect(0, 0, 301, 200)
                  styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                    backing:NSBackingStoreBuffered
                      defer:NO];
    _panel.releasedWhenClosed = NO;
    _panel.opaque = NO;
    _panel.backgroundColor = NSColor.clearColor;
    _panel.level = NSPopUpMenuWindowLevel;
    _panel.hasShadow = NO;
    _panel.hidesOnDeactivate = NO;
    _panel.delegate = self;
    _panel.contentViewController = _dashboard;
    [_dashboard sizeForScreen:[self dashboardScreen]];
    [self updateDashboard];
    [_panel orderFront:nil];
    _backdrop = [MenuBackdrop new];
    [_backdrop showBehindWindow:_panel];
    if (!_openedForPreview)
        [_backdrop makeKeyWindow];
    [_item.button highlight:YES];
    __weak AppDelegate *weakSelf = self;
    _outsideClick =
        [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown |
                                                       NSEventMaskOtherMouseDown
                                               handler:^(NSEvent *event) {
                                                   (void)event;
                                                   AppDelegate *owner = weakSelf;
                                                   if (!owner)
                                                       return;
                                                   NSStatusBarButton *button = owner->_item.button;
                                                   NSRect anchor = [button.window
                                                       convertRectToScreen:[button convertRect:button.bounds
                                                                                        toView:nil]];
                                                   if (!NSPointInRect(NSEvent.mouseLocation, anchor))
                                                       [owner->_panel close];
                                               }];
    [self collectDetails];
}

- (void)windowWillClose:(NSNotification *)note {
    (void)note;
    _session++;
    _collecting = NO;
    _reader = nil;
    _dashboard.sectionChanged = nil;
    [_backdrop dismiss];
    _backdrop = nil;
    [_dashboard dismissFlyouts];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(collectDetails) object:nil];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(sampleAfterHover) object:nil];
    _dashboard = nil;
    if (_outsideClick) {
        [NSEvent removeMonitor:_outsideClick];
        _outsideClick = nil;
    }
    [_item.button highlight:NO];
    _panel = nil;
    _openedForPreview = NO;
    [_settings endThemePreview];
}

- (void)openShortcut:(NSMenuItem *)item {
    if ([NSWorkspace.sharedWorkspace openURL:item.representedObject])
        [_panel close];
}

- (void)showWorktrees:(id)sender {
    [_panel close];
    if (!_worktrees)
        _worktrees = [WorktreeController new];
    if (@available(macOS 14, *))
        [NSApp activate];
    else
        [NSApp activateIgnoringOtherApps:YES];
    [_worktrees showWindow:sender];
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    (void)sender;
    if (_worktrees.removing) {
        [_worktrees showWindow:nil];
        return NSTerminateCancel;
    }
    return NSTerminateNow;
}

- (void)showSettings:(id)sender {
    [_panel close];
    if (!_settings) {
        _settings = [[SettingsController alloc] initWithOptions:_options];
        __weak AppDelegate *owner = self;
        _settings.onThemePreview = ^(MenuTheme theme, BOOL visible) {
            [owner previewTheme:theme visible:visible];
        };
        _settings.onChange = ^(ReadoutOptions options, MenuTheme theme) {
            AppDelegate *app = owner;
            if (!app)
                return;
            app->_options = options;
            NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
            saveReadoutOptions(options, defaults);
            [defaults setObject:menuThemeNames()[theme] forKey:@"MenuTheme"];
            app->_lastFields = nil;
            [app render];
            if (app->_panel.visible)
                [app updateDashboard];
        };
    }
    if (@available(macOS 14, *))
        [NSApp activate];
    else
        [NSApp activateIgnoringOtherApps:YES];
    [_settings showWindow:sender];
    [_settings updatePreview:[[Readout alloc] initWithSystem:_system battery:_battery]];
}

- (void)statusClick:(id)sender {
    NSEvent *event = NSApp.currentEvent;
    if (event.type == NSEventTypeRightMouseUp || (event.modifierFlags & NSEventModifierFlagControl)) {
        [_panel close];
        [menuAppCommands() popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, -2) inView:sender];
    } else if (_panel.visible) {
        [_panel close];
    } else {
        [self openDashboard];
    }
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
    (void)app;
    (void)visible;
    [self openDashboard];
    return NO;
}

- (void)render {
    Readout *readout = [[Readout alloc] initWithSystem:_system battery:_battery];
    if ([readout.fields isEqual:_lastFields])
        return;
    _lastFields = readout.fields;
    NSImage *image = [readout imageForOptions:_options];
    if (_settings.window.visible)
        [_settings updatePreview:readout];
    if (_item.length != image.size.width + 5)
        _item.length = image.size.width + 5;
    _item.button.image = image;
    [_item.button setAccessibilityLabel:[readout labelForOptions:_options]];
}

- (void)samplePower {
    BatterySample previous = _battery;
    _battery = currentBattery();
    if (previous.charging != _battery.charging || previous.externalPower != _battery.externalPower)
        _lastFields = nil;
    if (_displaySleeping || _battery.percent < 0)
        return;
    BatteryAlert *event = [BatteryAlert from:_lastVisiblePower to:_battery];
    _lastVisiblePower = _battery;
    if (event) {
        if (!_alertPanel)
            _alertPanel = [BatteryAlertPanel new];
        [_alertPanel presentAlert:event];
    }
}

- (void)powerChanged {
    if (_systemSleeping)
        return;
    [self samplePower];
    if (_displaySleeping) {
        [_archive recordBattery:_battery at:NSDate.date.timeIntervalSince1970];
        return;
    }
    [self render];
    if (_panel.visible)
        [self updateDashboard];
}

- (void)tick:(NSTimer *)timer {
    (void)timer;
    if (!_powerSource)
        [self samplePower];
    _system = [_sampler sample];
    [_archive recordSystem:_system battery:_battery at:NSDate.date.timeIntervalSince1970];
    [_archive checkpoint:NO];
    if (_system.cpu >= 0 || _system.upload >= 0) {
        if (_history.length >= 89 * sizeof(_system))
            [_history replaceBytesInRange:NSMakeRange(0, sizeof(_system)) withBytes:NULL length:0];
        [_history appendBytes:&_system length:sizeof(_system)];
    }
    if (_panel.visible) {
        [self updateDashboard];
        [self collectDetails];
    } else {
        [self collectTrends];
    }
    [self render];
}

- (void)startSampling {
    [_sampler resetIntervals];
    if (_powerSource)
        [self samplePower];
    [self tick:nil];
    _timer = [NSTimer timerWithTimeInterval:3 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    _timer.tolerance = 0.25;
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];

    // Recover recent observations once on launch and after a pause. No sleep timer
    // or database reads on the hover path.
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    NSTimeInterval since = MAX(_pausedAt, now - 86400);
    if (now - since < 30)
        return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        History *log = [History batteryLogAtURL:powerLogURL() since:since until:now];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self->_archive fillBatteryGapsFrom:log];
        });
    });
}

- (void)sleepStateChanged:(NSNotification *)note {
    if ([note.name isEqual:NSWorkspaceWillSleepNotification])
        _systemSleeping = YES;
    if ([note.name isEqual:NSWorkspaceDidWakeNotification])
        _systemSleeping = NO;
    if ([note.name isEqual:NSWorkspaceScreensDidSleepNotification])
        _displaySleeping = YES;
    if ([note.name isEqual:NSWorkspaceScreensDidWakeNotification])
        _displaySleeping = NO;
    if (_systemSleeping || _displaySleeping) {
        [_alertPanel dismiss];
        if (_timer) {
            _pausedAt = NSDate.date.timeIntervalSince1970;
            [_archive recordBattery:currentBattery() at:_pausedAt];
        }
        [_panel close];
        [_timer invalidate];
        _timer = nil;
    } else if (!_timer) {
        [self startSampling];
    }
}

- (void)applicationWillTerminate:(NSNotification *)note {
    [_alertPanel dismiss];
    [_archive checkpoint:YES];
    (void)note;
    [_panel close];
    [_timer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    if (_powerSource) {
        CFRunLoopSourceInvalidate(_powerSource);
        CFRelease(_powerSource);
    }
}
@end

// Registration is explicit so a later launch or update respects changes in System Settings.
static int loginItem(BOOL enable) {
    SMAppService *service = SMAppService.mainAppService;
    NSError *error = nil;
    SMAppServiceStatus initial = service.status;
    if (enable && (initial == SMAppServiceStatusNotRegistered || initial == SMAppServiceStatusNotFound))
        [service registerAndReturnError:&error];
    if (service.status == SMAppServiceStatusEnabled) {
        puts("Mino is enabled at login.");
        return 0;
    }
    if (service.status == SMAppServiceStatusRequiresApproval) {
        fputs("Allow Mino in System Settings > General > Login Items & Extensions.\n", stderr);
        return 2;
    }
    if (error)
        fprintf(stderr, "%s\n", error.description.UTF8String);
    else
        fprintf(stderr, "Mino is not registered at login (status %ld).\n", (long)service.status);
    return 1;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "--enable-login"))
            return loginItem(YES);
        if (argc == 2 && !strcmp(argv[1], "--login-status"))
            return loginItem(NO);
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) AppDelegate *delegate = [AppDelegate new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
