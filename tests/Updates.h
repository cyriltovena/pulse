// Use the same AppKit menu, timer, display and cancellation paths for real
// and seeded checks. Only --live-updates uses the network.
@interface PUUpdateDefaults : NSObject
@property(nonatomic) BOOL automatic;
@end
@implementation PUUpdateDefaults
- (BOOL)boolForKey:(NSString *)key {
    assert([key isEqual:@"AutomaticallyInstallPulseUpdates"]);
    return self.automatic;
}
- (void)setBool:(BOOL)flag forKey:(NSString *)key {
    assert([key isEqual:@"AutomaticallyInstallPulseUpdates"]);
    self.automatic = flag;
}
@end

@interface Pulse (ReleaseChecks)
- (void)checkForUpdates:(id)sender;
- (BOOL)canRestartForUpdate;
- (void)pollUpdates:(NSTimer *)timer;
- (void)installUpdate:(id)sender;
- (void)restartUpdate:(id)sender;
- (PUUpdateDefaults *)updatePreferences;
@end

static NSString *testVersion = @"0.1.3";
static void installUpdateFixtures(Class cls) {
    PUUpdateDefaults *preferences = [PUUpdateDefaults new];
    overrideMethod(cls, "installedVersion", ^NSString *(id self) {
        (void)self;
        return testVersion;
    });
    overrideMethod(cls, "updatePreferences", ^id(id self) {
        (void)self;
        return preferences;
    });
}

typedef NS_ENUM(NSUInteger, PUProvider) { PUUnknown, PUUnavailable, PUPinned, PUHomebrew, PUDirect, PUInspectionFailed };
typedef NS_ENUM(NSUInteger, PUOutcome) { PUSuccess, PUInstallFailure, PUSignatureFailure, PURestartFailure };

static void fixture(Pulse *app, NSUInteger status, NSString *body, PUProvider source, PUOutcome result) {
    assert(NSThread.isMainThread);
    assert(pulse_update_fixture(PURef(app), status, body.UTF8String, source, result, 0, false));
}

static id updateValue(id owner, const char *key) {
    return objc_getAssociatedObject(owner, sel_registerName(key));
}

static void waitForUpdate(BOOL (^ready)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:35];
    while (!ready() && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
    assert(ready() && !blood_last_trap_code());
}

static NSView *openUpdates(Pulse *app) {
    NSMenu *menu = app.options;
    NSInteger index = [menu indexOfItemWithTarget:app andAction:@selector(checkForUpdates:)];
    assert(index >= 0);
    NSMenuItem *item = [menu itemAtIndex:index];
    assert(item.target == app && item.action == @selector(checkForUpdates:));
    [menu performActionForItemAtIndex:index];
    NSView *page = updateValue(app.panel, "puUpdates");
    assert(app.panel.isVisible && page.window == app.panel && !app.dashboard.window);
    assert([page isKindOfClass:NSClassFromString(@"PUUpdates")]);
    return page;
}

static NSString *updateResult(NSView *page) {
    waitForUpdate(^BOOL{
        NSTimer *timer = updateValue(NSApp.delegate, "puCheckTimer");
        return !timer || timer.timeInterval > 60;
    });
    assert(button(page, @"Check again").enabled);
    NSTextView *notes = updateValue(page, "puNotes");
    assert(notes.selectable && !notes.editable && !notes.richText && !notes.automaticLinkDetectionEnabled);
    return notes.string;
}

// Exercise the real button without opening a browser on the test Mac.
static void checkReleaseButton(NSButton *button, NSURL *expected) {
    __block NSURL *destination;
    Method open = class_getInstanceMethod(NSWorkspace.sharedWorkspace.class, @selector(openURL:));
    IMP intercept = imp_implementationWithBlock(^BOOL(id self, NSURL *url) {
        (void)self;
        destination = url;
        return YES;
    });
    IMP original = method_setImplementation(open, intercept);
    [button performClick:nil];
    method_setImplementation(open, original);
    imp_removeBlock(intercept);
    assert([destination isEqual:expected]);
}

static void testLiveUpdates(Pulse *app) {
    // Use real metadata and compare both sides of the same stable version.
    testVersion = @"0.1.3";
    NSView *page = openUpdates(app);
    NSString *notes = updateResult(page);
    NSURL *url = updateValue(page, "puLink");
    if (!url) fprintf(stderr, "%s\n", notes.UTF8String);
    assert([page.accessibilityValue hasSuffix:@" is available"] && notes.length);
    assert([url.absoluteString hasPrefix:@"https://github.com/cyriltovena/pulse/releases/tag/"]);
    assert(!button(page, @"View release on GitHub").hidden);
    capture(page, @"updates-live-available");
    NSString *tag = url.lastPathComponent;
    testVersion = [tag hasPrefix:@"v"] ? [tag substringFromIndex:1] : tag;
    assert(pulse_update_fixture(PURef(app), 200, "", PUUnknown, PUSuccess, 0, true));
    [button(page, @"Check again") performClick:nil];
    assert([updateResult(page) isEqual:notes] && [page.accessibilityValue isEqual:@"Pulse is up to date"]);
    assert([updateValue(page, "puLink") isEqual:url]);
    capture(page, @"updates-live-current");
    [button(page, @"Back to monitor") performClick:nil];
    [app.panel orderOut:nil];
    printf("PASS  Live GitHub release %s, older and current versions, %lu characters of notes\n",
           tag.UTF8String, (unsigned long)notes.length);
}

static NSTimer *checkTimer(Pulse *app) {
    return updateValue(app, "puCheckTimer");
}

static void tickUpdate(Pulse *app) {
    NSTimer *timer = checkTimer(app);
    assert(timer.valid);
    [timer fire];
    assert(!blood_last_trap_code());
}

static void holdSample(Pulse *app) {
    PUTimeline *timeline = app.dashboard.timeline;
    [timeline inspect:timeline.frame.sample.time target:timeline.frame.sample.cpu radius:1 lock:YES];
    assert(timeline.locked && !app.canRestartForUpdate);
}

static NSView *offer(Pulse *app, NSString *release, PUProvider provider, PUOutcome outcome) {
    fixture(app, 200, release, provider, outcome);
    NSView *page = openUpdates(app);
    tickUpdate(app);
    assert([page.accessibilityValue isEqual:@"Pulse 0.1.4 is available"]);
    assert(!button(page, @"View release on GitHub").hidden);
    NSButton *install = button(page, @"Install update");
    NSButton *automatic = updateValue(page, "puAutomatic");
    BOOL supported = provider == PUHomebrew || provider == PUDirect;
    assert(install.hidden == !supported && install.enabled == supported);
    assert(automatic && automatic.hidden == !supported && automatic.state == NSControlStateValueOff);
    assert(!checkTimer(app) && !app.updatePreferences.automatic);
    return page;
}

// Each case gets its own test process. Only this process exits. Transfusion
// simulates the install and helper, while AppKit delivers the final notification.
static void testHomebrewQuit(Pulse *app, NSString *scenario) {
    BOOL retry = [scenario isEqual:@"retry"];
    BOOL cancel = [scenario isEqual:@"cancel"];
    BOOL lateVeto = [scenario isEqual:@"inspect"];
    BOOL failure = [scenario isEqual:@"failure"];
    assert(retry || cancel || lateVeto || failure);
    NSString *release = @"{\"tag_name\":\"v0.1.4\",\"draft\":false,\"prerelease\":false,\"body\":\"Fixture\"}";
    NSView *page = offer(app, release, PUHomebrew, failure ? PURestartFailure : PUSuccess);
    [button(page, @"Install update") performClick:nil];
    tickUpdate(app);
    NSButton *restart = button(page, @"Restart Pulse");
    assert(restart.enabled && !checkTimer(app) && pulse_fixture_quit(PURef(app)) == pulse_FixtureQuit_Ready);

    // Cancel once before AppKit asks, once after permission, and once when
    // inspection begins between the click and the delegate's veto check.
    __block unsigned attempts = 0;
    Method terminate = class_getInstanceMethod(NSApp.class, @selector(terminate:));
    IMP intercept = imp_implementationWithBlock(^(id self, id sender) {
        assert(self == NSApp && sender == app);
        attempts++;
        if (attempts == 1) return;
        if (attempts == 3) holdSample(app);
        NSApplicationTerminateReply answer = [app applicationShouldTerminate:NSApp];
        assert(answer == (attempts == 3 ? NSTerminateCancel : NSTerminateNow));
    });
    IMP original = method_setImplementation(terminate, intercept);
    // A voluntary quit after AppKit accepted but cancelled must stay separate.
    for (unsigned i = 1; i <= (cancel ? 2 : 3); i++) {
        [restart performClick:nil];
        assert(attempts == i && pulse_fixture_quit(PURef(app)) == pulse_FixtureQuit_Ready);
        assert(!checkTimer(app) && [page.accessibilityValue isEqual:@"Update ready to restart"]);
    }
    method_setImplementation(terminate, original);
    imp_removeBlock(intercept);
    if (!cancel) {
        assert(restart.hidden && app.dashboard.timeline.locked);
        [app.dashboard goLive];
        assert(openUpdates(app) == page && !restart.hidden);
    }

    __block BOOL observed = NO;
    assert(atexit_b(^{ assert(observed); }) == 0);
    pulse_FixtureQuit expected = retry ? pulse_FixtureQuit_Restarting :
        failure ? pulse_FixtureQuit_RelaunchFailed : pulse_FixtureQuit_Ready;
    SEL final = @selector(applicationWillTerminate:);
    void (*willTerminate)(id, SEL, id) = (void *)[app methodForSelector:final];
    overrideMethod(app.class, "applicationWillTerminate:", ^(Pulse *owner, NSNotification *note) {
        assert(!observed && note.object == NSApp && [note.name isEqual:NSApplicationWillTerminateNotification]);
        if (lateVeto) holdSample(owner);
        willTerminate(owner, final, note);
        assert(!owner.canRestartForUpdate && pulse_fixture_quit(PURef(owner)) == expected);
        assert(!blood_last_trap_code());
        observed = YES;
        printf("PASS  Homebrew final AppKit quit, %s\n", scenario.UTF8String);
    });
    if (cancel) [NSApp terminate:nil];
    else [restart performClick:nil];
    assert(false && "AppKit did not terminate the disposable test host");
}

static void testOptOut(Pulse *app, NSString *release, BOOL images) {
    NSView *page = offer(app, release, PUHomebrew, PUSuccess);
    [updateValue(page, "puAutomatic") performClick:nil];
    [button(page, @"Back to monitor") performClick:nil];
    fixture(app, 200, release, PUHomebrew, PUSuccess);
    tickUpdate(app); // First automatic poll. The response has not been consumed.
    NSTimer *pending = checkTimer(app);
    page = openUpdates(app);
    assert(pending.valid && !button(page, @"Check again").enabled);
    NSInteger off = [app.options indexOfItemWithTitle:@"Turn Off Automatic Updates"];
    assert(off >= 0);
    [app.options performActionForItemAtIndex:off];
    assert(!pending.valid && !checkTimer(app) && !app.updatePreferences.automatic);
    assert([page.accessibilityValue isEqual:@"Update check cancelled"] && !updateValue(page, "puLink"));
    if (images) capture(page, @"updates-cancelled");
    [app pollUpdates:pending];
    assert(!checkTimer(app) && [updateValue(page, "puAction") isHidden]);
    [button(page, @"Check again") performClick:nil];
    tickUpdate(app);
    assert(button(page, @"Install update").enabled);

    // The same opt-out during a manual refresh must preserve that check.
    [updateValue(page, "puAutomatic") performClick:nil];
    [button(page, @"Check again") performClick:nil];
    assert(checkTimer(app).valid && app.updatePreferences.automatic);
    [app.options performActionForItemAtIndex:off];
    assert(!app.updatePreferences.automatic && !checkTimer(app));
    assert(button(page, @"Install update").enabled && updateValue(page, "puLink"));
    [button(page, @"Back to monitor") performClick:nil];
}

static void testInstallFlow(Pulse *app, NSString *release, BOOL images) {
    // Only the Homebrew restart test above may ask the host to quit.
    Method quit = class_getInstanceMethod(NSApp.class, @selector(terminate:));
    IMP intercept = imp_implementationWithBlock(^(id self, id sender) {
        (void)self;
        (void)sender;
        assert(false && "Unexpected quit during an update");
    });
    IMP original = method_setImplementation(quit, intercept);
    const PUProvider readOnly[] = {PUUnknown, PUUnavailable, PUPinned, PUInspectionFailed};
    for (size_t i = 0; i < sizeof(readOnly) / sizeof(*readOnly); i++) {
        PUProvider provider = readOnly[i];
        NSView *page = offer(app, release, provider, PUSuccess);
        [app installUpdate:updateValue(page, "puAction")];
        assert(!checkTimer(app));
        if (images && provider == PUPinned) capture(page, @"updates-pinned");
        if (provider == PUInspectionFailed) {
            assert([updateValue(page, "puHint") isEqual:@"Couldn’t check Homebrew"]);
            checkReleaseButton(button(page, @"View release on GitHub"), updateValue(page, "puLink"));
            if (images) capture(page, @"updates-inspection-failed");
        }
        if (provider == PUUnavailable) {
            assert([updateValue(page, "puHint") isEqual:@"No verified Homebrew update"]);
        }
        [button(page, @"Back to monitor") performClick:nil];
    }

    testOptOut(app, release, images);
    NSView *page = offer(app, release, PUHomebrew, PUSuccess);
    NSButton *install = button(page, @"Install update");
    NSButton *automatic = updateValue(page, "puAutomatic");
    assert([updateValue(page, "puSource") isEqual:@"Homebrew"]);
    assert(!NSIntersectsRect(automatic.frame, install.frame));
    if (images) capture(page, @"updates-install");
    [automatic performClick:nil];
    assert(app.updatePreferences.automatic && automatic.state == NSControlStateValueOn);
    assert(![app.options itemWithTitle:@"Turn Off Automatic Updates"].hidden);
    if (images) capture(page, @"updates-enabled");
    assert(checkTimer(app).timeInterval >= 60 && install.enabled);
    [automatic performClick:nil];
    assert(!app.updatePreferences.automatic && !checkTimer(app));
    assert([app.options itemWithTitle:@"Turn Off Automatic Updates"].hidden);

    // The sample can change after the app draws the offer. Recheck the veto
    // at the click, and never reuse a stale prompt on another page.
    holdSample(app);
    [install performClick:nil];
    assert(install.hidden && !checkTimer(app));
    [button(page, @"Back to monitor") performClick:nil];
    [app.dashboard goLive];
    page = offer(app, release, PUDirect, PUSuccess);
    [app installUpdate:install];
    assert(!checkTimer(app));
    [button(page, @"Install update") performClick:nil];
    assert([page.accessibilityValue isEqual:@"Installing Pulse · 50%"]);
    assert(!button(page, @"Check again").enabled && checkTimer(app).valid);
    if (images) capture(page, @"updates-progress");
    NSTimer *progress = checkTimer(app);
    [button(page, @"Back to monitor") performClick:nil];
    assert(progress.valid);
    holdSample(app);
    PUFrame *held = app.dashboard.timeline.frame;
    tickUpdate(app);
    assert(!checkTimer(app) && [app.options itemWithTitle:@"Update Ready to Restart…"]);
    page = openUpdates(app);
    assert([page.accessibilityValue isEqual:@"Update ready to restart"]);
    assert([updateValue(page, "puAction") isHidden] && [app applicationShouldTerminate:NSApp] == NSTerminateCancel);
    if (images) capture(page, @"updates-held");
    press(app.panel, 53);
    assert(held == app.dashboard.timeline.frame && app.dashboard.timeline.locked);
    [app.dashboard goLive];
    page = openUpdates(app);
    NSButton *restart = button(page, @"Restart Pulse");
    assert(!restart.hidden && restart.enabled);
    assert([updateValue(page, "puHint") isEqual:@"Restart clears local history"]);
    if (images) capture(page, @"updates-restart");
    holdSample(app);
    [restart performClick:nil];
    assert(restart.hidden);
    [app.dashboard goLive];
    page = openUpdates(app);
    [button(page, @"Restart Pulse") performClick:nil];
    assert([page.accessibilityValue isEqual:@"Restarting Pulse…"]);
    [app restartUpdate:restart];
    assert(pulse_fixture_quit(PURef(app)) == pulse_FixtureQuit_Restarting);
    [button(page, @"Back to monitor") performClick:nil];

    // Neither failed validation nor a failed Sparkle handoff may quit.
    for (PUOutcome result = PUInstallFailure; result <= PURestartFailure; result++) {
        page = offer(app, release, result == PUInstallFailure ? PUHomebrew : PUDirect, result);
        [button(page, @"Install update") performClick:nil];
        tickUpdate(app);
        if (result == PURestartFailure) [button(page, @"Restart Pulse") performClick:nil];
        assert([page.accessibilityValue hasPrefix:@"Couldn’t"] && !checkTimer(app));
        assert([[updateValue(page, "puNotes") string] containsString:@"Smoother network history."]);
        assert([updateValue(page, "puAction") isHidden] && !button(page, @"View release on GitHub").hidden);
        assert([button(page, @"Check again").title isEqual:@"Retry"]);
        if (images && result == PUSignatureFailure) capture(page, @"updates-signature");
        [button(page, @"Check again") performClick:nil];
        tickUpdate(app);
        assert(button(page, @"Install update").enabled);
        [button(page, @"Back to monitor") performClick:nil];
    }

    // Simulate a later launch after explicit consent. No timer can install
    // while a sample is held, and opting out cancels the deferred action.
    page = offer(app, release, PUDirect, PUSuccess);
    [updateValue(page, "puAutomatic") performClick:nil];
    [button(page, @"Back to monitor") performClick:nil];
    fixture(app, 200, release, PUDirect, PUSuccess);
    holdSample(app);
    tickUpdate(app);
    tickUpdate(app);
    assert(checkTimer(app).valid && !updateValue(app.panel, "puUpdates"));
    page = openUpdates(app);
    automatic = updateValue(page, "puAutomatic");
    assert(automatic.state == NSControlStateValueOn && [updateValue(page, "puAction") isHidden]);
    [automatic performClick:nil];
    assert(!app.updatePreferences.automatic && !checkTimer(app));
    [button(page, @"Back to monitor") performClick:nil];
    [app.dashboard goLive];

    page = offer(app, release, PUDirect, PUSuccess);
    [updateValue(page, "puAutomatic") performClick:nil];
    [button(page, @"Back to monitor") performClick:nil];
    fixture(app, 200, release, PUDirect, PUSuccess);
    holdSample(app);
    tickUpdate(app);
    tickUpdate(app);
    assert(checkTimer(app).timeInterval >= 1);
    [app.dashboard goLive];
    tickUpdate(app); // Start a fixture installation only after the veto clears.
    assert([app.options itemWithTitle:@"Update in Progress…"]);
    NSInteger off = [app.options indexOfItemWithTitle:@"Turn Off Automatic Updates"];
    assert(off >= 0 && ![app.options itemAtIndex:off].hidden);
    [app.options performActionForItemAtIndex:off];
    assert(!app.updatePreferences.automatic && [app.options itemAtIndex:off].hidden);
    assert(checkTimer(app).valid);
    tickUpdate(app);
    assert(!checkTimer(app) && !updateValue(app.panel, "puUpdates"));
    page = openUpdates(app);
    assert([updateValue(page, "puSource") isEqual:@"Direct download"]);
    [button(page, @"Restart Pulse") performClick:nil];
    assert([page.accessibilityValue isEqual:@"Restarting Pulse…"]);
    holdSample(app);
    assert([app applicationShouldTerminate:NSApp] == NSTerminateCancel);
    [app.dashboard goLive];
    assert([app applicationShouldTerminate:NSApp] == NSTerminateNow);
    [button(page, @"Back to monitor") performClick:nil];
    method_setImplementation(quit, original);
    imp_removeBlock(intercept);
    assert(!app.updatePreferences.automatic);
    fixture(app, 200, release, PUUnknown, PUSuccess);
    [app.panel orderOut:nil];
    assert(!blood_last_trap_code());
    puts("PASS  Verified offers, opt-out during automatic and manual checks, deferred install, retry and Sparkle veto");
}

static void testUpdates(Pulse *app, BOOL images) {
    assert(!updateValue(app, "puCheckTimer") && !app.panel.isVisible && app.canRestartForUpdate);
    assert([app.options itemWithTitle:@"Check for Updates…"] && !app.updatePreferences.automatic);
    PUDashboard *view = app.dashboard;
    PUTimeline *timeline = view.timeline;
    NSString *release = @"{\"tag_name\":\"v0.1.4\",\"draft\":false,\"prerelease\":false,"
        "\"html_url\":\"https://example.invalid/unsafe\","
        "\"body\":\"**Smoother network history.**\\n\\nPulse keeps per-app traffic rates and your selected sample."
        "\\n\\nA held sample stays visible while the menu bar shows live data."
        "\\n\\n## Homebrew\\nThis part belongs on GitHub.\"}";
    fixture(app, 200, release, PUUnknown, PUSuccess);
    [app.item.button performClick:nil];
    [button(view, @"Inspect the highest visible sample") performClick:nil];
    PUFrame *held = timeline.frame;
    double cursor = timeline.cursor;
    assert(timeline.locked && !app.canRestartForUpdate);
    NSView *surface = app.panel.contentView;
    NSRect originalPanel = app.panel.frame;
    NSView *page = openUpdates(app);
    assert(NSMaxY(app.panel.frame) == NSMaxY(originalPanel) && NSMinX(app.panel.frame) == NSMinX(originalPanel));
    assert(NSHeight(page.bounds) <= 556 && NSWidth(page.bounds) == NSWidth(view.bounds));
    NSTimer *pending = updateValue(app, "puCheckTimer");
    assert(pending.valid && !button(page, @"Check again").enabled && button(page, @"View release on GitHub").hidden);
    pending.fireDate = NSDate.distantFuture;
    assert(openUpdates(app) == page && updateValue(app, "puCheckTimer") == pending);
    if (images) capture(page, @"updates-checking");
    NSImage *trace = app.item.button.image;
    waitForUpdate(^BOOL{ return app.item.button.image != trace; });
    press(app.panel, 123); // The arrow must not step the hidden timeline.
    assert(timeline.locked && timeline.frame == held && timeline.cursor == cursor && !app.canRestartForUpdate);
    press(app.panel, 53);
    assert(!pending.valid && view.window == app.panel && app.panel.contentView == surface);
    assert(NSEqualRects(app.panel.frame, originalPanel));
    assert(timeline.frame == held && timeline.cursor == cursor);
    page = openUpdates(app);
    NSTimer *retry = updateValue(app, "puCheckTimer");
    [app pollUpdates:pending];
    assert(retry.valid && updateValue(app, "puCheckTimer") == retry);
    NSString *notes = updateResult(page);
    assert(!retry.valid);
    assert([notes containsString:@"Smoother network history."] && ![notes containsString:@"Homebrew"]);
    assert([page.accessibilityValue isEqual:@"Pulse 0.1.4 is available"]);
    NSButton *open = button(page, @"View release on GitHub");
    assert(!open.hidden && open.target == page && [page respondsToSelector:open.action] && !app.canRestartForUpdate);
    NSURL *link = updateValue(page, "puLink");
    assert([link.absoluteString isEqual:@"https://github.com/cyriltovena/pulse/releases/tag/v0.1.4"]);
    checkReleaseButton(open, link);
    assert(timeline.frame == held && !app.canRestartForUpdate);
    if (images) capture(page, @"updates-available");
    [app.panel orderOut:nil];
    assert(!app.panel.isVisible && !updateValue(app.panel, "puUpdates"));
    assert(timeline.locked && timeline.frame == held && !app.canRestartForUpdate);
    [app.item.button performClick:nil];
    assert(view.window == app.panel && timeline.frame == held && timeline.locked && !app.canRestartForUpdate);
    [view goLive];
    assert(app.canRestartForUpdate);
    [app.panel orderOut:nil];
    testVersion = @"0.1.4";
    fixture(app, 200, release, PUUnknown, PUSuccess);
    page = openUpdates(app); // Same menu action from a hidden panel.
    assert([updateResult(page) isEqual:notes] && [page.accessibilityValue isEqual:@"Pulse is up to date"]);
    if (images) capture(page, @"updates-current");
    NSDictionary *errors = @{@0: @"connection", @429: @"limited", @500: @"did not return", @200: @"could not read"};
    for (NSNumber *code in errors) {
        fixture(app, code.unsignedIntegerValue, @"{", PUUnknown, PUSuccess);
        [button(page, @"Check again") performClick:nil];
        assert(button(page, @"View release on GitHub").hidden && !updateValue(page, "puLink"));
        NSString *message = updateResult(page);
        assert([page.accessibilityValue isEqual:@"Couldn’t check for updates"]);
        assert([message containsString:errors[code]] && button(page, @"View release on GitHub").hidden);
        if (images && !code.unsignedIntegerValue) capture(page, @"updates-offline");
    }
    assert(pulse_update_fixture(PURef(app), 429, "", PUUnknown, PUSuccess, 300, false));
    [button(page, @"Check again") performClick:nil];
    assert([updateResult(page) containsString:@"5 minutes"] && !checkTimer(app));
    assert([button(page, @"Check again").title isEqual:@"Retry"] && !updateValue(page, "puLink"));
    if (images) capture(page, @"updates-rate-limit");
    NSString *paragraph = @"A longer change with a URL https://example.invalid/ and non-ASCII text — cœur. ";
    NSString *longText = [@"" stringByPaddingToLength:2400 withString:paragraph startingAtIndex:0];
    NSString *fixtureBody = [release stringByReplacingOccurrencesOfString:@"Smoother network history." withString:longText];
    testVersion = @"0.1.3";
    fixture(app, 200, fixtureBody, PUUnknown, PUSuccess);
    [button(page, @"Check again") performClick:nil];
    assert([updateResult(page) hasPrefix:longText]);
    NSSize original = page.bounds.size;
    [app.panel setContentSize:[view sizeForAvailableHeight:520]];
    [page layoutSubtreeIfNeeded];
    for (NSView *child in page.subviews) assert(NSContainsRect(page.bounds, child.frame));
    NSTextView *body = updateValue(page, "puNotes");
    NSRange url = [body.string rangeOfString:@"https://"];
    assert(![body.textStorage attribute:NSLinkAttributeName atIndex:url.location effectiveRange:NULL]);
    [body scrollToEndOfDocument:nil];
    assert(NSMinY(body.visibleRect) > 0);
    fixture(app, 200, release, PUUnknown, PUSuccess);
    [button(page, @"Check again") performClick:nil];
    assert([updateResult(page) isEqual:notes] && !button(page, @"View release on GitHub").hidden);
    assert(NSMinY(body.visibleRect) == 0);
    if (images) capture(page, @"updates-compact");
    [app.panel setContentSize:original];
    [button(page, @"Back to monitor") performClick:nil];
    assert(app.panel.contentView == surface && !timeline.inspecting && app.canRestartForUpdate);
    assert(NSEqualRects(app.panel.frame, originalPanel));
    [app.panel orderOut:nil];
    assert(!blood_last_trap_code());
    puts("PASS  Manual update check, live tray, held sample, restart veto, cancellation, errors and retry");
    testInstallFlow(app, release, images);
}
