#import "../Utils/YTLMediaFeatures.h"

@interface LegacyPlayer : NSObject
- (id)playerResponse;
@end

@implementation LegacyPlayer
- (id)playerResponse { return @"legacy response"; }
@end

@interface IncompatiblePlayer : NSObject
- (NSInteger)playerResponse;
@end

@implementation IncompatiblePlayer
- (NSInteger)playerResponse {
    [NSException raise:NSInternalInconsistencyException format:@"Scalar getter should not be called"];
    return 1;
}
@end

int main(void) {
    @autoreleasepool {
        SEL getter = @selector(playerResponse);
        NSCAssert(YTLMediaObjectProperty([NSObject new], getter) == nil, @"Missing getter must be safe");
        NSCAssert(YTLMediaObjectProperty([IncompatiblePlayer new], getter) == nil, @"Scalar getter must be ignored");
        NSCAssert([YTLMediaObjectProperty([LegacyPlayer new], getter) isEqual:@"legacy response"],
                  @"Compatible getter must still return its value");

        __block NSUInteger callbacks = 0;
        YTLDownloadVideo(nil, @"dQw4w9WgXcQ", ^(NSURL *file) {
            NSCAssert(file == nil, @"Missing playback data must report an unavailable file");
            callbacks++;
        });
        NSCAssert(callbacks == 1, @"An unavailable download must complete once");
    }
    return 0;
}
