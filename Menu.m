#import "Menu.h"
#import <ServiceManagement/ServiceManagement.h>

@interface PUPanel : NSPanel
@property(nonatomic, weak) PUDashboard *dashboard;
@end

@implementation PUPanel
- (void)setDashboard:(PUDashboard *)dashboard {
    _dashboard = dashboard;
    dashboard.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.appearance = dashboard.appearance;
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
    if (@available(macOS 26.0, *)) {
        NSGlassEffectView *glass = [[NSGlassEffectView alloc] initWithFrame:dashboard.bounds];
        glass.cornerRadius = 22;
        glass.contentView = dashboard;
        self.contentView = glass;
        return;
    }
#endif
    NSVisualEffectView *backdrop = [[NSVisualEffectView alloc] initWithFrame:dashboard.bounds];
    backdrop.material = NSVisualEffectMaterialHUDWindow;
    backdrop.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    backdrop.state = NSVisualEffectStateActive;
    backdrop.wantsLayer = YES;
    backdrop.layer.cornerRadius = 22;
    backdrop.layer.masksToBounds = YES;
    [backdrop addSubview:dashboard];
    self.contentView = backdrop;
}
- (BOOL)canBecomeKeyWindow { return YES; }
- (void)orderOut:(id)sender {
    [super orderOut:sender];
    [_dashboard dismissInspection];
}
- (void)sendEvent:(NSEvent *)event {
    if (event.type == NSEventTypeKeyDown) {
        if ([_dashboard handleKey:event]) return;
        if (event.keyCode == 53) { [self orderOut:nil]; return; }
        if ((event.modifierFlags & NSEventModifierFlagCommand) &&
            [event.charactersIgnoringModifiers isEqualToString:@"q"]) {
            [NSApp terminate:nil];
            return;
        }
    }
    [super sendEvent:event];
}
@end

@implementation Pulse {
    PUTimeline *_timeline;
    PUSampler *_sampler;
    dispatch_source_t _timer;
    NSMenu *_menu;
    NSMenuItem *_dockerItem, *_loginItem, *_loginSettings;
    BOOL _showingMenu, _loginFailed;
}

- (void)displayFrame:(PUFrame *)frame {
    [_timeline.live append:frame];
    NSString *cpu = PUValue(PUCPU, frame.sample.cpu);
    NSString *title = [@" " stringByAppendingString:cpu];
    if (![_item.button.title isEqual:title]) _item.button.title = title;
    _item.button.image = PUStatusTrace(_timeline.live);
    NSString *summary = [NSString stringWithFormat:@"Pulse  ·  CPU %@  ·  Memory %@", cpu,
                         PUValue(PUMemory, frame.sample.memory)];
    _item.button.accessibilityLabel = summary;
    if (_panel.isVisible && !_showingMenu && !_timeline.inspecting) [_dashboard refresh:YES];
}

- (void)startSampling {
    dispatch_queue_t queue = dispatch_queue_create("dev.cyriltovena.pulse.sampler",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    PUSampler *sampler = _sampler;
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(_timer, DISPATCH_TIME_NOW, NSEC_PER_SEC, 65 * NSEC_PER_MSEC);
    __weak Pulse *weakSelf = self;
    dispatch_source_set_event_handler(_timer, ^{
        @autoreleasepool {
            PUFrame *frame = [sampler read];
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf displayFrame:frame]; });
        }
    });
    dispatch_resume(_timer);
}

- (SMAppService *)loginService { return SMAppService.mainAppService; }

- (void)updateLoginItem {
    // macOS owns this setting. The user can change it outside Pulse.
    SMAppServiceStatus status = self.loginService.status;
    BOOL pending = status == SMAppServiceStatusRequiresApproval;
    _loginItem.state = pending ? NSControlStateValueMixed :
        status == SMAppServiceStatusEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _loginItem.title = pending ? @"Open at Login · Approval Needed" : @"Open at Login";
    _loginSettings.hidden = !pending && !_loginFailed && status != SMAppServiceStatusNotFound;
}

- (void)openLoginSettings:(id)sender {
    [SMAppService openSystemSettingsLoginItems];
}

- (void)toggleLogin:(NSMenuItem *)sender {
    SMAppService *service = self.loginService;
    NSError *error = nil;
    BOOL enable = sender.state == NSControlStateValueOff;
    BOOL ok = enable ? [service registerAndReturnError:&error] : [service unregisterAndReturnError:&error];
    _loginFailed = !ok;
    [self updateLoginItem];
    NSString *message;
    if (_loginItem.state == NSControlStateValueMixed) {
        message = @"Allow Pulse in System Settings › Login Items";
    } else if (!ok) {
        message = @"Could not change Open at Login. Check Login Items.";
        NSLog(@"Open at Login: %@", error.localizedDescription);
    } else {
        message = _loginItem.state == NSControlStateValueOn ? @"Pulse will open at login" : @"Open at Login is off";
    }
    [_dashboard showNotice:message];
}

- (NSMenu *)options {
    [self updateLoginItem];
    return _menu;
}

- (void)showOptions:(NSView *)button {
    _showingMenu = YES;
    [self.options popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSMaxY(button.bounds) + 3) inView:button];
    _showingMenu = NO;
}

- (void)toggleDocker:(id)sender {
    _sampler.monitorDocker = sender != _dockerItem || !_sampler.monitorDocker;
    _dockerItem.state = _sampler.monitorDocker ? NSControlStateValueOn : NSControlStateValueOff;
    [NSUserDefaults.standardUserDefaults setBool:_sampler.monitorDocker forKey:@"MonitorLocalDocker"];
}

- (void)toggle:(id)sender {
    if (NSApp.currentEvent.type == NSEventTypeRightMouseUp ||
        (NSApp.currentEvent.modifierFlags & NSEventModifierFlagControl)) {
        [self showOptions:_item.button];
        return;
    }
    if (_panel.isVisible) {
        [_panel orderOut:nil];
        return;
    }
    NSStatusBarButton *button = _item.button;
    NSRect anchor = [button.window convertRectToScreen:[button convertRect:button.bounds toView:nil]];
    NSScreen *screen = button.window.screen ?: NSScreen.mainScreen;
    NSRect visible = screen.visibleFrame;
    NSSize size = [_dashboard sizeForAvailableHeight:visible.size.height - 10];
    [_panel setContentSize:size];
    CGFloat x = MIN(MAX(NSMinX(visible) + 6, NSMidX(anchor) - size.width / 2),
                    NSMaxX(visible) - size.width - 6);
    CGFloat top = MIN(NSMaxY(visible), NSMinY(anchor)) - 5;
    [_panel setFrameTopLeftPoint:NSMakePoint(round(x), round(MAX(top, NSMinY(visible) + size.height + 4)))];
    [_dashboard goLive];
    [_panel makeKeyAndOrderFront:nil];
    [_panel makeFirstResponder:_dashboard];
}

- (void)windowDidResignKey:(NSNotification *)notification {
    if (!_dashboard.pinned && !_showingMenu) [_panel orderOut:nil];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    if (!_panel.isVisible) [self toggle:nil];
    return YES;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    _timeline = [PUTimeline new];
    _sampler = [PUSampler new];
    _sampler.monitorDocker = [NSUserDefaults.standardUserDefaults boolForKey:@"MonitorLocalDocker"];
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:94];
    _item.button.imagePosition = NSImageLeft;
    _item.button.font = PUDigits(12, NSFontWeightSemibold);
    _item.button.image = PUStatusTrace(_timeline.live);
    _item.button.title = @" —";
    _item.button.target = self;
    _item.button.action = @selector(toggle:);
    [_item.button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    _menu = [NSMenu new];
    _loginItem = [_menu addItemWithTitle:@"Open at Login" action:@selector(toggleLogin:) keyEquivalent:@""];
    _loginItem.target = self;
    _loginSettings = [_menu addItemWithTitle:@"Login Items Settings…" action:@selector(openLoginSettings:) keyEquivalent:@""];
    _loginSettings.target = self;
    _dockerItem = [_menu addItemWithTitle:@"Monitor Local Docker" action:@selector(toggleDocker:) keyEquivalent:@""];
    _dockerItem.target = self;
    _dockerItem.state = _sampler.monitorDocker ? NSControlStateValueOn : NSControlStateValueOff;
    [_menu addItem:NSMenuItem.separatorItem];
    [_menu addItemWithTitle:@"Quit Pulse" action:@selector(terminate:) keyEquivalent:@"q"];

    _dashboard = [[PUDashboard alloc] initWithTimeline:_timeline];
    __weak Pulse *weakSelf = self;
    _dashboard.showMenu = ^(NSView *button) { [weakSelf showOptions:button]; };
    _panel = [[PUPanel alloc] initWithContentRect:_dashboard.bounds
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:YES];
    _panel.colorSpace = NSColorSpace.sRGBColorSpace;
    _panel.title = @"Pulse";
    _panel.delegate = self;
    _panel.opaque = NO;
    _panel.backgroundColor = NSColor.clearColor;
    _panel.hasShadow = YES;
    _panel.hidesOnDeactivate = NO;
    _panel.level = NSStatusWindowLevel;
    _panel.collectionBehavior = NSWindowCollectionBehaviorTransient | NSWindowCollectionBehaviorFullScreenAuxiliary |
                                NSWindowCollectionBehaviorMoveToActiveSpace;
    _panel.acceptsMouseMovedEvents = YES;
    ((PUPanel *)_panel).dashboard = _dashboard;
    [self startSampling];
    NSArray *args = NSProcessInfo.processInfo.arguments;
    _dashboard.pinned = [args containsObject:@"--pin"];
    if (_dashboard.pinned || [args containsObject:@"--show"]) [self toggle:nil];
}
@end
