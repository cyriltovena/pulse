#import "Menu.h"
#import "AppKitBridge.h"
#import <ServiceManagement/ServiceManagement.h>

@interface PUPanel : NSPanel
- (void)setDashboard:(PUDashboard *)dashboard;
@end

@implementation Pulse {
    PUTimeline *_timeline;
    PUSampler *_sampler;
    dispatch_source_t _timer;
    NSMenu *_menu;
    pulse_MenuItems _items;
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

- (void)updateMenu {
    SMAppServiceStatus status = self.loginService.status;
    pulse_MenuState state = {
        .enabled = status == SMAppServiceStatusEnabled,
        .pending = status == SMAppServiceStatusRequiresApproval,
        .needs_settings = _loginFailed || status == SMAppServiceStatusNotFound,
        .docker = _sampler.monitorDocker,
    };
    pulse_menu_state(&_items, &state);
    PUCheckAppKit();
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
    [self updateMenu];
    NSString *message;
    if (sender.state == NSControlStateValueMixed) {
        message = @"Allow Pulse in System Settings › Login Items";
    } else if (!ok) {
        message = @"Could not change Open at Login. Check Login Items.";
        NSLog(@"Open at Login: %@", error.localizedDescription);
    } else {
        message = sender.state == NSControlStateValueOn ? @"Pulse will open at login" : @"Open at Login is off";
    }
    [_dashboard showNotice:message];
}

- (NSMenu *)options {
    [self updateMenu];
    return _menu;
}

- (void)showOptions:(NSView *)button {
    _showingMenu = YES;
    pulse_popup(PURef(self.options), PURef(button));
    PUCheckAppKit();
    _showingMenu = NO;
}

- (void)toggleDocker:(id)sender {
    _sampler.monitorDocker = PURef(sender) != _items.docker || !_sampler.monitorDocker;
    [NSUserDefaults.standardUserDefaults setBool:_sampler.monitorDocker forKey:@"MonitorLocalDocker"];
}

- (void)toggle:(id)sender {
    if (NSApp.currentEvent.type == NSEventTypeRightMouseUp ||
        (NSApp.currentEvent.modifierFlags & NSEventModifierFlagControl)) {
        [self showOptions:_item.button];
        return;
    }
    pulse_toggle_panel(PURef(_item.button), PURef(_panel), PURef(_dashboard));
    PUCheckAppKit();
}

- (void)windowDidResignKey:(NSNotification *)notification {
    if (!_dashboard.pinned && !_showingMenu) [_panel orderOut:nil];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    if (!_panel.isVisible) [self toggle:nil];
    return YES;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    _timeline = [NSClassFromString(@"PUTimeline") new];
    _sampler = [NSClassFromString(@"PUSampler") new];
    _sampler.monitorDocker = [NSUserDefaults.standardUserDefaults boolForKey:@"MonitorLocalDocker"];
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:94];
    _item.button.imagePosition = NSImageLeft;
    _item.button.font = PUDigits(12, NSFontWeightSemibold);
    _item.button.image = PUStatusTrace(_timeline.live);
    [_item.button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    _menu = [NSMenu new];
    _items = pulse_menu(PURef(_menu), PURef(_item.button), PURef(self));
    PUCheckAppKit();

    _dashboard = [[NSClassFromString(@"PUDashboard") alloc] initWithTimeline:_timeline];
    _panel = [[NSClassFromString(@"PUPanel") alloc] initWithContentRect:_dashboard.bounds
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
    [(PUPanel *)_panel setDashboard:_dashboard];
    [self startSampling];
    NSArray *args = NSProcessInfo.processInfo.arguments;
    _dashboard.pinned = [args containsObject:@"--pin"];
    if (_dashboard.pinned || [args containsObject:@"--show"]) [self toggle:nil];
}
@end
