#import "Monitor.h"

// Short-lived. Created only when the user reviews a live process.
@interface PUProcessTarget : NSObject
@property(nonatomic, readonly) PUProcess *process;
- (instancetype)initWithProcess:(PUProcess *)process;
- (int)stopForced:(BOOL)force;
@end
