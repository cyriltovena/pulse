#import "pulse.h"
#import <Foundation/Foundation.h>

@interface PUGPUDevice : NSObject
@property(nonatomic, readonly) uint64_t identifier;
@property(nonatomic, readonly) NSString *model;
@property(nonatomic, readonly) NSUInteger cores;
@property(nonatomic, readonly) double busy, renderer, tiler, memory, allocated;
@end

@interface PUGPUUsage : NSObject
@property(nonatomic, readonly) uint32_t pid;
@property(nonatomic, readonly) uint64_t start;
@property(nonatomic, readonly) NSString *name;
@property(nonatomic, readonly) double millisecondsPerSecond;
@end

@interface PUGPUSample : NSObject
@property(nonatomic, readonly) NSArray<PUGPUDevice *> *devices;
@property(nonatomic, readonly) NSDictionary<NSNumber *, PUGPUUsage *> *owners;
@property(nonatomic, readonly) double busiest;
- (PUGPUDevice *)deviceWithID:(uint64_t)identifier;
- (double)timeFor:(pulse_Process)process;
@end

@interface PUGPUReader : NSObject
- (PUGPUSample *)readWithInterval:(double)seconds;
@end
