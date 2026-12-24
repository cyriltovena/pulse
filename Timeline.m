#import "Timeline.h"

@implementation PUTimeline {
    PUHistory *_snapshot;
    NSUInteger _selection;
    double _cursorTime, _windowEnd;
}
- (instancetype)init {
    if ((self = [super init])) {
        _live = [PUHistory new];
        _range = 60;
    }
    return self;
}
- (PUHistory *)history { return _snapshot ?: _live; }
- (BOOL)inspecting { return _snapshot != nil; }
- (NSUInteger)index { return _snapshot ? _selection : (_live.count ? _live.count - 1 : NSNotFound); }
- (PUFrame *)frame { return [self.history frameAt:self.index]; }
- (double)cursor { return _snapshot ? _cursorTime : self.end; }
- (double)end {
    if (_snapshot) return _windowEnd;
    return _live.count ? _live.samples[_live.count - 1].time : 0;
}
- (double)start {
    PUHistory *h = self.history;
    // The range limits the view. Fit a short session to the available width.
    double duration = h.count ? self.end - h.samples[0].time : 0;
    return self.end - MIN(_range, MAX(duration, 12));
}
- (NSUInteger)peak {
    PUHistory *h = self.history;
    NSUInteger index = pulse_peak(h.samples, h.count, _metric, self.start, self.end);
    return index == h.count ? NSNotFound : index;
}
- (void)revealSelection {
    if (!_snapshot) return;
    if (_cursorTime < self.start || _cursorTime > self.end) {
        double last = _snapshot.samples[_snapshot.count - 1].time;
        _windowEnd = MIN(last, _cursorTime + _range / 2);
    }
}
- (void)setRange:(double)range {
    _range = range;
    if (_snapshot) {
        _windowEnd = _snapshot.samples[_snapshot.count - 1].time;
        [self revealSelection];
    }
}
- (void)selectIndex:(NSUInteger)index time:(double)time lock:(BOOL)lock {
    if (!_snapshot) {
        _windowEnd = self.end;
        _snapshot = [_live copy];
    }
    _locked = lock;
    _selection = index;
    _cursorTime = _selection < _snapshot.count ? _snapshot.samples[_selection].time : time;
    [self revealSelection];
}
- (void)inspect:(double)time target:(double)value radius:(double)radius lock:(BOOL)lock {
    PUHistory *h = self.history;
    if (!h.count || (_locked && !lock)) return;
    // Restrict the search before snapping. A reading just outside the plot
    // must not pull the cursor across a sleep gap or move the time window.
    double start = self.start, end = self.end;
    NSUInteger first = 0, limit = h.count;
    while (first < limit && h.samples[first].time < start) first++;
    while (limit > first && h.samples[limit - 1].time > end) limit--;
    NSUInteger offset = pulse_pick(h.samples + first, limit - first, _metric, time, value, radius);
    NSUInteger index = first + offset < limit ? first + offset : h.count;
    [self selectIndex:index time:time lock:lock];
}
- (void)selectPeak {
    NSUInteger i = self.peak;
    if (i != NSNotFound) [self selectIndex:i time:self.history.samples[i].time lock:YES];
}
- (void)step:(NSInteger)amount {
    PUHistory *h = self.history;
    if (!h.count) return;
    NSInteger i = self.index;
    if (i == (NSInteger)h.count) {
        // The cursor is in a gap. Step from its nearest edge in this direction.
        i = 0;
        while (i < (NSInteger)h.count && h.samples[i].time < _cursorTime) i++;
        if (amount > 0) i--;
    }
    i = MAX(0, MIN((NSInteger)h.count - 1, i + amount));
    [self selectIndex:i time:h.samples[i].time lock:YES];
}
- (void)goLive {
    _snapshot = nil;
    _locked = NO;
}
@end
