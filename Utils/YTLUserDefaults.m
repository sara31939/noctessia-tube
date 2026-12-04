#import "YTLUserDefaults.h"

@implementation YTLUserDefaults

static NSString *const kDefaultsSuiteName = @"com.dvntm.ytlite";

+ (YTLUserDefaults *)standardUserDefaults {
    static dispatch_once_t onceToken;
    static YTLUserDefaults *defaults = nil;

    dispatch_once(&onceToken, ^{
        defaults = [[self alloc] initWithSuiteName:kDefaultsSuiteName];
        [defaults registerDefaults];
    });

    return defaults;
}

- (void)reset {
    [self removePersistentDomainForName:kDefaultsSuiteName];
}

- (void)registerDefaults {
    [self registerDefaults:@{
        @"noAds": @YES,
        @"backgroundPlayback": @YES,
        @"saveDownloadsToPhotos": @NO,
        @"downloadHeight": @0,
        @"downloadDestination": @0,
        @"sponsorBlockNotifications": @YES,
        @"sb_sponsor": @YES,
        @"removeUploads": @YES,
        @"speedIndex": @1,
        @"autoSpeedIndex": @3,
        @"wiFiQualityIndex": @0,
        @"cellQualityIndex": @0,
        @"pivotIndex": @0
    }];
}

+ (void)resetUserDefaults {
    [[self standardUserDefaults] reset];
}

@end

NSDictionary<NSString *, NSString *> *YTLTabTitleKeys(void) {
    return @{
        @"FEwhat_to_watch": @"Home",
        @"FEexplore": @"Explore",
        @"FEsubscriptions": @"Subscriptions",
        @"FElibrary": @"Library",
        @"FEuploads": @"TabCreate",
        @"FEhistory": @"TabHistory",
        @"FEpost_home": @"TabPosts",
        @"VLWL": @"TabWatchLater",
    };
}

NSArray<NSString *> *YTLDefaultTabOrder(void) {
    return @[@"FEwhat_to_watch", @"FEexplore", @"FEsubscriptions", @"FEuploads",
        @"FElibrary", @"FEhistory", @"FEpost_home", @"VLWL"];
}

NSArray<NSString *> *YTLConfiguredTabOrder(void) {
    NSArray *defaults = YTLDefaultTabOrder();
    NSArray *saved = [[YTLUserDefaults standardUserDefaults] arrayForKey:@"tabOrder"];
    if (!saved.count) return @[];
    NSMutableOrderedSet *order = [NSMutableOrderedSet orderedSet];
    for (id identifier in saved) {
        if ([defaults containsObject:identifier]) [order addObject:identifier];
    }
    [order addObjectsFromArray:defaults];
    return order.array;
}

static NSString *YTLTabVisibilityKey(NSString *identifier) {
    return @{
        @"FEwhat_to_watch": @"removeHome",
        @"FEexplore": @"addExplore",
        @"FEsubscriptions": @"removeSubscriptions",
        @"FEuploads": @"removeUploads",
        @"FElibrary": @"removeLibrary",
        @"FEhistory": @"showHistoryTab",
        @"FEpost_home": @"showPostsTab",
        @"VLWL": @"showWatchLaterTab",
    }[identifier];
}

NSNumber *YTLTabVisibility(NSString *identifier) {
    NSString *key = YTLTabVisibilityKey(identifier);
    if (!key) return nil;
    YTLUserDefaults *defaults = [YTLUserDefaults standardUserDefaults];
    if ([defaults objectForKey:key]) {
        BOOL enabled = [defaults boolForKey:key];
        return @([key hasPrefix:@"remove"] ? !enabled : enabled);
    }
    if ([key isEqualToString:@"addExplore"] && [defaults boolForKey:@"reExplore"]) return @YES;
    return nil;
}

void YTLSetTabVisibility(NSString *identifier, BOOL visible) {
    NSString *key = YTLTabVisibilityKey(identifier);
    if (key) [[YTLUserDefaults standardUserDefaults] setBool:[key hasPrefix:@"remove"] ? !visible : visible forKey:key];
}

NSString *YTLStartupTab(void) {
    YTLUserDefaults *defaults = [YTLUserDefaults standardUserDefaults];
    NSString *selected = [defaults stringForKey:@"startupTabIdentifier"];
    if (selected && ![selected isEqualToString:@"FEuploads"] && YTLTabTitleKeys()[selected]) return selected;
    NSArray *oldIdentifiers = @[@"FEwhat_to_watch", @"FEexplore", @"FEwhat_to_watch", @"FEsubscriptions", @"FElibrary"];
    NSInteger index = [defaults integerForKey:@"pivotIndex"];
    return index >= 0 && (NSUInteger)index < oldIdentifiers.count ? oldIdentifiers[index] : oldIdentifiers.firstObject;
}
