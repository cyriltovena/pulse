#import "StopPanel.h"
#import "ProcessTarget.h"
#import "Rows.h"

@implementation PUStopPanel {
    PUProcess *_process;
    PUProcessTarget *_target;
    PUButton *_cancel, *_quit, *_force;
    NSString *_result, *_detail;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }

- (PUButton *)button:(NSString *)title action:(SEL)action {
    PUButton *button = [NSClassFromString(@"PUButton") new];
    button.title = button.accessibilityLabel = title;
    button.target = self;
    button.action = action;
    button.tint = NSColor.whiteColor;
    [self addSubview:button];
    return button;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.hidden = YES;
    _cancel = [self button:@"Cancel" action:@selector(dismiss)];
    _quit = [self button:@"Quit Process" action:@selector(stop:)];
    _force = [self button:@"Force Kill" action:@selector(stop:)];
    _force.hasDestructiveAction = YES;
    _quit.accessibilityHelp = @"Ask only this process to exit (SIGTERM)";
    _force.accessibilityHelp = @"Stop only this process immediately (SIGKILL)";
    [self setAccessibilityElement:YES];
    self.accessibilityRole = NSAccessibilityGroupRole;
    return self;
}
- (CGFloat)reviewTop { return MIN(369, self.bounds.size.height - 246); }
- (NSRect)card {
    CGFloat height = self.bounds.size.height >= 697 ? 306 : 230;
    return NSMakeRect(26, round((self.reviewTop + self.bounds.size.height - height) / 2), 412, height);
}
- (void)layout {
    [super layout];
    CGFloat y = NSMaxY(self.card) - 53;
    _cancel.frame = NSMakeRect(_target ? 46 : 182, y, 100, 33);
    _quit.frame = NSMakeRect(174, y, 122, 33);
    _force.frame = NSMakeRect(305, y, 113, 33);
}
- (void)updateButtons {
    _cancel.title = _cancel.accessibilityLabel = _target ? @"Cancel" : @"Done";
    _quit.hidden = _force.hidden = !_target;
    self.accessibilityLabel = [NSString stringWithFormat:@"%@  %@  PID %u. CPU %@, memory %@. %@",
        _result ?: @"Stop process?", _process.name, _process.usage.pid, PUShare(_process.usage.cpu),
        PUValue(PUMemory, _process.usage.memory), _detail];
    self.needsLayout = YES;
    self.needsDisplay = YES;
}
- (void)present:(PUProcess *)process {
    _process = process;
    _target = [[NSClassFromString(@"PUProcessTarget") alloc] initWithProcess:process];
    _result = _target ? nil : @"Process unavailable";
    _detail = _target ? @"You can lose unsaved work." :
        @"The process exited or macOS restricts access.";
    [self updateButtons];
    self.hidden = NO;
    [self.window makeFirstResponder:self];
}
- (void)dismiss {
    _target = nil;
    _process = nil;
    self.hidden = YES;
    [self.window makeFirstResponder:self.superview];
    if (self.onDismiss) self.onDismiss();
}
- (void)stop:(PUButton *)sender {
    if (!_target || self.hidden) return;
    BOOL force = sender == _force;
    int error = [_target stopForced:force];
    _target = nil;
    if (error) {
        _result = @"Could not stop process";
        _detail = error == ESRCH ? @"The process exited or its identity changed." :
            [NSError errorWithDomain:NSPOSIXErrorDomain code:error userInfo:nil].localizedDescription;
    } else {
        _result = force ? @"Kill signal sent" : @"Quit requested";
        _detail = force ? @"Pulse sent SIGKILL to this process only." :
            @"The process can take time to exit or ignore the request.";
    }
    [self updateButtons];
}
- (void)drawRect:(NSRect)dirty {
    if (!_process) return;
    NSRect card = self.card;
    // The confirmation replaces the list inside the panel. Keep the sample
    // above it readable and consume clicks until the review ends.
    CGFloat top = self.reviewTop;
    NSRect area = NSMakeRect(.5, top, self.bounds.size.width - 1, self.bounds.size.height - top - .5);
    NSRectClip(area);
    PURound(NSInsetRect(self.bounds, .5, .5), 22, PUColor(0x1c1922));
    PURound(NSMakeRect(20, top, 424, 1), .5, [NSColor.whiteColor colorWithAlphaComponent:.18]);
    CGFloat y = NSMinY(card);
    NSColor *dim = PUColor(0xc9c5d0);
    PUSymbol(_target ? @"stop.circle" : @"info.circle", NSMakeRect(46, y + 20, 25, 25), PUAccent(PUCPU));
    PUText(_result ?: @"Stop process?", NSMakeRect(81, y + 16, 334, 32),
           PUFont(19, NSFontWeightSemibold), NSColor.whiteColor, NSTextAlignmentLeft);
    NSString *pid = [NSString stringWithFormat:@"PID %u", _process.usage.pid];
    PUText(_process.name, NSMakeRect(46, y + 54, 276, 24), PUFont(15, NSFontWeightSemibold),
           NSColor.whiteColor, NSTextAlignmentLeft);
    PUText(pid, NSMakeRect(319, y + 54, 98, 24), PUDigits(13, NSFontWeightMedium), dim, NSTextAlignmentRight);
    NSString *parent = _process.parent ? [NSString stringWithFormat:@"Parent  ·  %@  (PID %u)",
                                          _process.parent.name, _process.parent.usage.pid] : @"No visible parent";
    PUText(parent, NSMakeRect(46, y + 78, 372, 22), PUFont(12, NSFontWeightMedium), dim, NSTextAlignmentLeft);
    if (card.size.height > 230) {
        for (PUMetric metric = PUCPU; metric <= PUMemory; metric++) {
            CGFloat x = metric == PUCPU ? 46 : 237;
            NSColor *color = PUAccent(metric);
            NSString *value = metric == PUCPU ? PUShare(_process.usage.cpu) : PUValue(metric, _process.usage.memory);
            PURound(NSMakeRect(x, y + 110, 181, 63), 11, [color colorWithAlphaComponent:.10]);
            PUText([PULabel(metric) stringByAppendingString:@" at selection"], NSMakeRect(x+12, y+114, 158, 22),
                   PUFont(12, NSFontWeightMedium), color, NSTextAlignmentLeft);
            PUText(value, NSMakeRect(x+12, y+136, 158, 29), PUDigits(20, NSFontWeightSemibold),
                   NSColor.whiteColor, NSTextAlignmentLeft);
        }
        y += 76;
    }
    if (_target) {
        PUText(@"Quit asks it to exit. Force Kill stops it immediately.", NSMakeRect(46, y + 111, 372, 23),
               PUFont(13, NSFontWeightMedium), NSColor.whiteColor, NSTextAlignmentLeft);
        PURound(_quit.frame, 9, PUColor(0x524b5b));
        PURound(_force.frame, 9, PUColor(0xcb2744));
    }
    PUText(_detail, NSMakeRect(46, y + (_target ? 134 : 116), 372, 22),
           PUFont(13, NSFontWeightMedium), _target ? PUColor(0xff9aa7) : dim, NSTextAlignmentLeft);
    PURound(_cancel.frame, 9, PUColor(0x413b46));
}
@end
