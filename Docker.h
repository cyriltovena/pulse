#import <Foundation/Foundation.h>

@interface PUContainer : NSObject
@property(nonatomic, readonly) NSString *name, *identifier;
@property(nonatomic, readonly) double cpu, memory;
@end

@interface PUDockerSample : NSObject
@property(nonatomic, readonly) NSArray<PUContainer *> *rows;
@property(nonatomic, readonly) NSUInteger listed;
@end

// Read-only access to the local engine. Call from the sampler queue.
@interface PUDockerReader : NSObject
- (PUDockerSample *)readAt:(double)time;
@end
