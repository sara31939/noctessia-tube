#import <Foundation/Foundation.h>

BOOL YTLIsAdEntry(id entry);
NSArray *YTLFeedEntriesByRemovingAds(NSArray *entries, BOOL removeAds);

typedef NS_OPTIONS(NSUInteger, YTLFeedKind) {
    YTLFeedShorts = 1 << 0,
    YTLFeedCommunity = 1 << 1,
    YTLFeedMix = 1 << 2,
    YTLFeedLive = 1 << 3,
    YTLFeedHorizontal = 1 << 4,
    YTLFeedMoreTopics = 1 << 5,
    YTLFeedPlayables = 1 << 6,
};

YTLFeedKind YTLFeedKindsForTemplate(NSString *templateName);
YTLFeedKind YTLFeedKindsForEntry(id entry);
BOOL YTLIsShortsURL(NSURL *url);
