#import "pulse.h"
#import <Foundation/Foundation.h>

typedef NS_ENUM(uint8_t, PUBinding) { PULoopback, PUAllInterfaces, PUSpecificAddress };

@interface PUPort : NSObject
@property(nonatomic, readonly) uint32_t ownerIndex;
@property(nonatomic, readonly) uint16_t number;
@property(nonatomic, readonly) BOOL udp;
@property(nonatomic, readonly) PUBinding binding;
@end

// A local snapshot of TCP listeners and unconnected, bound UDP sockets.
// Never retain addresses, remote endpoints or file descriptor numbers.
@interface PUPortSample : NSObject
@property(nonatomic, readonly) NSArray<PUPort *> *ports;
@property(nonatomic, readonly) NSUInteger checked;
- (BOOL)checkedOwnerAt:(NSUInteger)index;
- (instancetype)initWithRows:(const pulse_Process *)rows count:(NSUInteger)count;
@end
