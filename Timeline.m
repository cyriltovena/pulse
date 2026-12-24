#import "Timeline.h"

@implementation PUTimeline {
    PUHistory *_snapshot;
    pulse_Window _window;
}
- (instancetype)init {
    if ((self = [super init])) {
        _live = [PUHistory new];
        _window.range = 60;
    }
    return self;
}
- (PUHistory *)history { return _snapshot ?: _live; }
- (pulse_Window)currentWindow {
    return _snapshot ? _window : pulse_live(_live.samples, _live.count, _window.range);
}
- (BOOL)inspecting { return _snapshot != nil; }
- (BOOL)locked { return _snapshot && _window.locked; }
- (NSUInteger)index { return self.history.count ? self.currentWindow.index : NSNotFound; }
- (PUFrame *)frame { return [self.history frameAt:self.index]; }
- (double)cursor { return self.currentWindow.cursor; }
- (double)end { return self.currentWindow.end; }
- (double)start { return self.currentWindow.start; }
- (double)range { return _window.range; }
- (NSUInteger)peak {
    PUHistory *h = self.history;
    pulse_Window window = self.currentWindow;
    NSUInteger index = pulse_peak(h.samples, h.count, _metric, window.start, window.end);
    return index == h.count ? NSNotFound : index;
}
- (void)setRange:(double)range {
    if (_snapshot) pulse_resize(_snapshot.samples, _snapshot.count, &_window, range);
    else _window.range = range;
}
- (void)hold:(pulse_Window)window {
    // Freeze the frames and numeric history together on the first selection.
    if (!_snapshot) _snapshot = [_live copy];
    _window = window;
}
- (void)inspect:(double)time target:(double)value radius:(double)radius lock:(BOOL)lock {
    PUHistory *h = self.history;
    pulse_Window window = self.currentWindow;
    if (pulse_inspect(h.samples, h.count, &window, _metric, time, value, radius, lock)) [self hold:window];
}
- (void)selectPeak {
    PUHistory *h = self.history;
    pulse_Window window = self.currentWindow;
    if (pulse_select_peak(h.samples, h.count, &window, _metric)) [self hold:window];
}
- (void)step:(NSInteger)amount {
    PUHistory *h = self.history;
    pulse_Window window = self.currentWindow;
    if (pulse_step(h.samples, h.count, &window, amount)) [self hold:window];
}
- (void)goLive { _snapshot = nil; }
@end
