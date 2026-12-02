#import <Foundation/Foundation.h>

void YTLSkipSponsorSegment(id player, NSString *videoID, NSTimeInterval time,
                           NSTimeInterval duration, void (^seek)(NSTimeInterval));
void YTLDownloadVideo(id playerData, NSString *videoID, void (^completion)(NSURL *file));
