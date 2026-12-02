#import <Foundation/Foundation.h>

id YTLMediaObjectProperty(id object, SEL getter);
void YTLSkipSponsorSegment(id player, NSString *videoID, NSTimeInterval time,
                           NSTimeInterval duration, void (^seek)(NSTimeInterval));
void YTLDownloadVideo(id playerData, NSString *videoID, void (^completion)(NSURL *file));
