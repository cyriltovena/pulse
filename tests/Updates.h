// Use the same AppKit menu, timer, display and cancellation paths for real
// and seeded checks. Only --live-updates uses the network.
@interface Pulse (ReleaseChecks)
- (void)checkForUpdates:(id)sender;
- (BOOL)canRestartForUpdate;
- (BOOL)beginUpdateCheck:(NSView *)page;
@end

@interface PUUpdates : NSView
- (void)pollUpdates:(NSTimer *)timer;
@end

static NSString *testVersion = @"0.1.3";
static NSUInteger fixtureStatus = 200;
static NSString *fixtureBody;
static unsigned checks;

static void installUpdateFixtures(Class cls, BOOL live) {
    overrideMethod(cls, "installedVersion", ^NSString *(id self) {
        (void)self;
        return testVersion;
    });
    if (live) return;
    overrideMethod(cls, "beginUpdateCheck:", ^BOOL(id self, NSView *page) {
        (void)self;
        assert(NSThread.isMainThread);
        checks++;
        return pulse_update_fixture(PURef(page), fixtureStatus, fixtureBody.UTF8String);
    });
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
    NSInteger index = [menu indexOfItemWithTitle:@"Check for Updates…"];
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
    waitForUpdate(^BOOL{ return !updateValue(page, "puCheckTimer"); });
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
    [button(page, @"Check again") performClick:nil];
    assert([updateResult(page) isEqual:notes] && [page.accessibilityValue isEqual:@"Pulse is up to date"]);
    assert([updateValue(page, "puLink") isEqual:url]);
    capture(page, @"updates-live-current");
    [button(page, @"Back to monitor") performClick:nil];
    [app.panel orderOut:nil];
    printf("PASS  Live GitHub release %s, older and current versions, %lu characters of notes\n",
           tag.UTF8String, (unsigned long)notes.length);
}

static void testUpdates(Pulse *app, BOOL images) {
    assert(!checks && !app.panel.isVisible && app.canRestartForUpdate);
    PUDashboard *view = app.dashboard;
    PUTimeline *timeline = view.timeline;
    NSString *release = @"{\"tag_name\":\"v0.1.4\",\"draft\":false,\"prerelease\":false,"
        "\"html_url\":\"https://example.invalid/unsafe\","
        "\"body\":\"**Smoother network history.**\\n\\nPulse keeps per-app traffic rates and your selected sample."
        "\\n\\nA held sample stays visible while the menu bar shows live data."
        "\\n\\n## Homebrew\\nThis part belongs on GitHub.\"}";
    fixtureBody = release;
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
    NSTimer *pending = updateValue(page, "puCheckTimer");
    assert(pending.valid && !button(page, @"Check again").enabled && button(page, @"View release on GitHub").hidden);
    pending.fireDate = NSDate.distantFuture;
    assert(openUpdates(app) == page && checks == 1);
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
    NSTimer *retry = updateValue(page, "puCheckTimer");
    [(PUUpdates *)page pollUpdates:pending];
    assert(retry.valid && updateValue(page, "puCheckTimer") == retry);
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
    page = openUpdates(app); // Same menu action from a hidden panel.
    assert([updateResult(page) isEqual:notes] && [page.accessibilityValue isEqual:@"Pulse is up to date"]);
    if (images) capture(page, @"updates-current");
    NSDictionary *errors = @{@0: @"connection", @429: @"limited", @500: @"did not return", @200: @"could not read"};
    for (NSNumber *code in errors) {
        fixtureStatus = code.unsignedIntegerValue;
        fixtureBody = @"{";
        [button(page, @"Check again") performClick:nil];
        assert(button(page, @"View release on GitHub").hidden && !updateValue(page, "puLink"));
        NSString *message = updateResult(page);
        assert([page.accessibilityValue isEqual:@"Couldn’t check for updates"]);
        assert([message containsString:errors[code]] && button(page, @"View release on GitHub").hidden);
        if (images && !fixtureStatus) capture(page, @"updates-offline");
    }
    fixtureStatus = 200;
    NSString *paragraph = @"A longer change with a URL https://example.invalid/ and non-ASCII text — cœur. ";
    NSString *longText = [@"" stringByPaddingToLength:2400 withString:paragraph startingAtIndex:0];
    fixtureBody = [release stringByReplacingOccurrencesOfString:@"Smoother network history." withString:longText];
    testVersion = @"0.1.3";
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
    fixtureBody = release;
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
}
