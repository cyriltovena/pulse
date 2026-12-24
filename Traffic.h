#import "pulse.h"
#import <Foundation/Foundation.h>

@interface PUTrafficSample : NSObject
@property(nonatomic, readonly) const pulse_Traffic *rows NS_RETURNS_INNER_POINTER;
@property(nonatomic, readonly) NSUInteger count;
- (pulse_Traffic)ratesFor:(pulse_Process)process;
@end

// One system monitor per sampler, used only on the serial sampling queue.
@interface PUTrafficReader : NSObject
- (void)startIfNeeded;
- (PUTrafficSample *)read:(const pulse_Process *)rows count:(NSUInteger)count
                     wall:(double)wall seconds:(double)seconds;
@end
