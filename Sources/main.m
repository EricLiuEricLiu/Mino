#import <AppKit/AppKit.h>
#import <IOKit/ps/IOPowerSources.h>
#import <ServiceManagement/ServiceManagement.h>
#import "Dashboard.h"
#import "MenuSurface.h"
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
    BatteryAlert *_alert;
    NSTimer *_alertTimer;
    NSTimeInterval _alertStart;
    NSArray *_lastFields;
    ReadoutLayout _layout;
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
    dispatch_queue_t _worker;
    NSUInteger _session;
    BOOL _collecting;
    BOOL _networkPrimed, _healthPrimed;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    (void)note;
    _sampler = [Sampler new];
    _lastVisiblePower.percent = -1;
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:@"ReadoutLayout"];
    NSUInteger layout = saved ? [Readout.layoutNames indexOfObject:saved] : NSNotFound;
    _layout = layout == NSNotFound ? ReadoutClassic : (ReadoutLayout)layout;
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
    (void)note;
    [_panel close];
}

- (void)updateDashboard {
    [_dashboard update:_system battery:_battery history:[_history copy] details:_details];
    NSSize size = _dashboard.preferredContentSize;
    NSScreen *screen = _item.button.window.screen ?: NSScreen.mainScreen;
    if (!screen)
        return;
    NSRect visible = screen.visibleFrame;
    NSRect button = [_item.button.window convertRectToScreen:[_item.button convertRect:_item.button.bounds
                                                                                toView:nil]];
    CGFloat x = MAX(NSMinX(visible), MIN(NSMinX(button), NSMaxX(visible) - size.width));
    NSRect frame = NSMakeRect(x, NSMaxY(visible) - size.height, size.width, size.height);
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
        NSTimeInterval timestamp = NSDate.date.timeIntervalSince1970;
        dispatch_async(dispatch_get_main_queue(), ^{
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
- (void)openDashboard {
    if (_panel.visible)
        return;
    _session++;
    if (NSDate.date.timeIntervalSinceReferenceDate - _detailsDate > 10)
        _details = nil;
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
    [_dashboard sizeForScreen:_item.button.window.screen ?: NSScreen.mainScreen];
    [self updateDashboard];
    [_panel orderFront:nil];
    _backdrop = [MenuBackdrop new];
    [_backdrop showBehindWindow:_panel];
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
}

- (void)selectReadout:(NSMenuItem *)item {
    if (item.tag < 0 || item.tag >= (NSInteger)Readout.layoutNames.count)
        return;
    _layout = item.tag;
    [NSUserDefaults.standardUserDefaults setObject:Readout.layoutNames[_layout] forKey:@"ReadoutLayout"];
    _lastFields = nil;
    [self render];
}

- (NSMenu *)readoutMenu {
    NSMenu *menu = menuAppCommands();
    Readout *readout = [[Readout alloc] initWithSystem:_system battery:_battery];
    [menu insertItem:NSMenuItem.separatorItem atIndex:0];
    for (NSUInteger i = 0; i < Readout.layoutNames.count; i++) {
        NSMenuItem *item = [menu insertItemWithTitle:Readout.layoutNames[i]
                                              action:@selector(selectReadout:) keyEquivalent:@"" atIndex:i];
        item.target = self;
        item.tag = i;
        item.state = _layout == (ReadoutLayout)i ? NSControlStateValueOn : NSControlStateValueOff;
        item.image = [readout imageForLayout:i];
    }
    return menu;
}

- (void)statusClick:(id)sender {
    NSEvent *event = NSApp.currentEvent;
    if (event.type == NSEventTypeRightMouseUp || (event.modifierFlags & NSEventModifierFlagControl)) {
        [_panel close];
        [[self readoutMenu] popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, -2) inView:sender];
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
    if (_alert)
        return;
    Readout *readout = [[Readout alloc] initWithSystem:_system battery:_battery];
    if ([readout.fields isEqual:_lastFields])
        return;
    _lastFields = readout.fields;
    NSImage *image = [readout imageForLayout:_layout];
    if (_item.length != image.size.width + 5)
        _item.length = image.size.width + 5;
    _item.button.image = image;
    [_item.button setAccessibilityLabel:readout.accessibilityLabel];
}

- (void)clearAlert {
    [_alertTimer invalidate];
    _alertTimer = nil;
    _alert = nil;
    _lastFields = nil;
}

- (void)advanceAlert:(NSTimer *)timer {
    (void)timer;
    NSTimeInterval elapsed = NSProcessInfo.processInfo.systemUptime - _alertStart;
    NSTimeInterval remaining = 5 - elapsed;
    if (remaining <= 0) {
        [self clearAlert];
        [self render];
        return;
    }
    // Animate only the entrance. The settled image needs no refresh until dismissal.
    BOOL reduce = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    CGFloat progress = reduce ? 1 : MIN(1, elapsed / .9);
    _item.button.image = [_alert imageWithWidth:_item.button.image.size.width progress:progress];
    NSTimeInterval delay = progress < 1 ? 1.0 / 24 : remaining;
    _alertTimer = [NSTimer timerWithTimeInterval:delay target:self selector:@selector(advanceAlert:)
                                        userInfo:nil repeats:NO];
    [NSRunLoop.mainRunLoop addTimer:_alertTimer forMode:NSRunLoopCommonModes];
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
    if (event && _item.button.image) {
        [self clearAlert];
        _alert = event;
        _alertStart = NSProcessInfo.processInfo.systemUptime;
        [_item.button setAccessibilityLabel:event.title];
        [self advanceAlert:nil];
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
        [self clearAlert];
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
    [self clearAlert];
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
