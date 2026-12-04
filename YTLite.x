#import "YTLite.h"
#import "Utils/YTLFeedAds.h"
#import "Utils/YTLMediaFeatures.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import "../protobuf/objectivec/GPBDescriptor.h"

@interface GPBMessage (YTLReelExtensions)
- (NSArray<GPBExtensionDescriptor *> *)extensionsCurrentlySet;
@end

static UIImage *YTImageNamed(NSString *imageName) {
    return [UIImage imageNamed:imageName inBundle:[NSBundle mainBundle] compatibleWithTraitCollection:nil];
}

static char watchPlaybackResponseKey;

static id YTLWatchPlayerItem(YTPlayerViewController *player) {
    id active = YTLMediaObjectProperty(player, @selector(activeVideo));
    return YTLMediaObjectProperty(active, @selector(playerItem));
}

static id YTLActiveVideoData(id controller) {
    return YTLMediaObjectProperty(controller, @selector(videoData)) ?: YTLMediaObjectProperty(controller, @selector(singleVideo));
}

static BOOL YTLCurrentFormatsMatchVideo(YTPlayerViewController *player, id controller, id item, NSString *videoID) {
    NSString *itemID = YTLPlaybackVideoID(YTLMediaObjectProperty(item, @selector(video)));
    NSString *controllerID = YTLPlaybackVideoID(YTLActiveVideoData(controller));
    if ((itemID && ![videoID isEqual:itemID]) || (controllerID && ![videoID isEqual:controllerID])) return NO;
    return itemID || controllerID || [videoID isEqual:YTLMediaObjectProperty(player, @selector(currentVideoID))];
}

static NSArray *watchResponseSourcesForVideo(YTPlayerViewController *player, NSString *videoID) {
    if (!player || videoID.length == 0) return @[];
    id overlay = player.activeVideoPlayerOverlay;
    id playback = YTLMediaObjectProperty(player, @selector(contentPlaybackData));
    id controller = YTLMediaObjectProperty(player, @selector(activeVideo));
    id active = YTLActiveVideoData(controller);
    id activePlayback = YTLMediaObjectProperty(active, @selector(playbackData));
    id responses[] = {
        YTLMediaObjectProperty(player, @selector(contentPlayerResponse)),
        YTLMediaObjectProperty(playback, @selector(playerResponse)),
        YTLMediaObjectProperty(playback, @selector(video)),
        overlay ? objc_getAssociatedObject(overlay, &watchPlaybackResponseKey) : nil,
        objc_getAssociatedObject(player, &watchPlaybackResponseKey),
        YTLMediaObjectProperty(activePlayback, @selector(playerResponse)),
        YTLMediaObjectProperty(activePlayback, @selector(video)),
        YTLMediaObjectProperty(player, @selector(playerResponse)),
        YTLMediaObjectProperty(active, @selector(video)),
        YTLMediaObjectProperty(YTLWatchPlayerItem(player), @selector(video))
    };
    NSMutableArray *availableResponses = [NSMutableArray array];
    for (NSUInteger index = 0; index < sizeof(responses) / sizeof(responses[0]); index++) {
        if (responses[index]) [availableResponses addObject:responses[index]];
    }
    return YTLPlaybackSourcesForVideo(availableResponses, videoID);
}

static NSDictionary<NSNumber *, NSArray<NSArray<NSURL *> *> *> *YTLWatchDownloadPlansByHeight(YTPlayerViewController *player, NSString *videoID) {
    if (![videoID isEqual:YTLMediaObjectProperty(player, @selector(contentVideoID))] ||
        ([player respondsToSelector:@selector(isPlayingAd)] && player.isPlayingAd)) return @{};

    id controller = YTLMediaObjectProperty(player, @selector(activeVideo));
    id item = YTLWatchPlayerItem(player);
    NSMutableArray *providers = [NSMutableArray array];
    if (YTLCurrentFormatsMatchVideo(player, controller, item, videoID)) {
        if (controller) [providers addObject:controller];
        if (item) [providers addObject:item];
    }
    return YTLVideoDownloadPlansByHeight(watchResponseSourcesForVideo(player, videoID), providers);
}

// YouTube-X (https://github.com/PoomSmart/YouTube-X/)
// Background Playback
%hook YTIPlayabilityStatus
- (BOOL)isPlayableInBackground { return ytlBool(@"backgroundPlayback") ? YES : NO; }
%end

%hook MLVideo
- (BOOL)playableInBackground { return ytlBool(@"backgroundPlayback") ? YES : NO; }
%end

// Disable Ads
%hook YTIPlayerResponse
- (BOOL)isMonetized { return ytlBool(@"noAds") ? NO : %orig; }
- (NSMutableArray *)playerAdsArray { return ytlBool(@"noAds") ? [NSMutableArray array] : %orig; }
- (NSMutableArray *)adSlotsArray { return ytlBool(@"noAds") ? [NSMutableArray array] : %orig; }
- (NSMutableArray *)adPlacementsArray { return ytlBool(@"noAds") ? [NSMutableArray array] : %orig; }
- (id)adBreakParams { return ytlBool(@"noAds") ? nil : %orig; }
- (id)adNextParams { return ytlBool(@"noAds") ? nil : %orig; }
%end

%hook YTDataUtils
+ (id)spamSignalsDictionary { return ytlBool(@"noAds") ? nil : %orig; }
+ (id)spamSignalsDictionaryWithoutIDFA { return ytlBool(@"noAds") ? nil : %orig; }
%end

%hook YTAdsInnerTubeContextDecorator
- (void)decorateContext:(id)context { if (!ytlBool(@"noAds")) %orig; }
%end

%hook YTAccountScopedAdsInnerTubeContextDecorator
- (void)decorateContext:(id)context { if (!ytlBool(@"noAds")) %orig; }
%end

%hook YTAccountScopedAdsInnerTubeContextDecoratorImpl
- (void)decorateContext:(id)context { if (!ytlBool(@"noAds")) %orig; }
- (void)decorateContext:(id)context serviceType:(long long)type { if (!ytlBool(@"noAds")) %orig; }
%end

%hook YTAdsInnerTubeContextDecoratorImpl
- (void)decorateContext:(id)context { if (!ytlBool(@"noAds")) %orig; }
- (void)decorateContext:(id)context serviceType:(long long)type { if (!ytlBool(@"noAds")) %orig; }
%end

static BOOL YTLIsPremiumOfferIdentifier(NSString *identifier) {
    NSString *name = identifier.lowercaseString;
    return [name containsString:@"premium_upsell"] || [name containsString:@"premium_promo"] ||
        [name containsString:@"get_youtube_premium"];
}

%hook YTIElementRenderer
// Companion ads can open a sponsor panel while the main video keeps playing.
- (id)companionAd { return ytlBool(@"noAds") ? nil : %orig; }
- (BOOL)hasCompanionAdRenderer { return ytlBool(@"noAds") ? NO : %orig; }
- (BOOL)hasAppPromoCompanionAdRenderer { return ytlBool(@"noAds") ? NO : %orig; }
- (BOOL)hasShoppingCompanionAdRenderer { return ytlBool(@"noAds") ? NO : %orig; }

- (NSData *)elementData {
    NSString *description = self.description;
    NSArray *shortsToRemove = @[@"shorts_shelf.eml", @"shorts_video_cell.eml", @"6Shorts"];
    for (NSString *shorts in shortsToRemove) {
        if (ytlBool(@"hideShorts") && [description containsString:shorts] && ![description containsString:@"history*"]) {
            return nil;
        }
    }

    return %orig;
}
%end

static BOOL YTLIsPremiumOfferEntry(id entry) {
    id renderer = [entry isKindOfClass:%c(YTIElementRenderer)] ? entry :
        ([entry respondsToSelector:@selector(elementRenderer)] ? [entry elementRenderer] : nil);
    // Use the renderer's template name, rather than visible text from the whole feed item.
    NSString *name = [renderer description];
    return name.length <= 96 && YTLIsPremiumOfferIdentifier(name);
}

static NSIndexSet *YTLAdEntryIndexes(NSArray *entries, BOOL removeAds) {
    return [entries indexesOfObjectsPassingTest:^BOOL(id entry, NSUInteger index, BOOL *stop) {
        return YTLIsPremiumOfferEntry(entry) || (removeAds && YTLIsAdEntry(entry));
    }];
}

%hook YTSectionListViewController
- (void)loadWithModel:(YTISectionListRenderer *)model {
    if (![model respondsToSelector:@selector(contentsArray)]) {
        %orig;
        return;
    }

    NSArray<YTISectionListSupportedRenderers *> *sections = model.contentsArray;
    BOOL removeAds = ytlBool(@"noAds");
    NSMutableIndexSet *adSections = [NSMutableIndexSet indexSet];
    YTISectionListRenderer *filteredModel = nil;
    for (NSUInteger index = 0; index < sections.count; index++) {
        YTISectionListSupportedRenderers *section = sections[index];
        if (YTLIsPremiumOfferEntry(section) || (removeAds && YTLIsAdEntry(section))) {
            [adSections addIndex:index];
            continue;
        }
        NSArray *items = section.itemSectionRenderer.contentsArray;
        NSIndexSet *adItems = YTLAdEntryIndexes(items, removeAds);
        if (adItems.count == 0) continue;
        if (adItems.count == items.count) {
            [adSections addIndex:index];
        } else {
            if (!filteredModel) filteredModel = [model copy];
            [filteredModel.contentsArray[index].itemSectionRenderer.contentsArray removeObjectsAtIndexes:adItems];
        }
    }
    if (adSections.count) {
        if (!filteredModel) filteredModel = [model copy];
        [filteredModel.contentsArray removeObjectsAtIndexes:adSections];
    }
    %orig(filteredModel ?: model);
}
%end

// The feed can add entries after the section list has been loaded.
%hook YTArraySectionViewModel
- (instancetype)initWithEntries:(NSArray *)entries {
    return %orig(YTLFeedEntriesByRemovingAds(entries, ytlBool(@"noAds")));
}

- (instancetype)initWithTransform:(id)transform entries:(NSArray *)entries {
    return %orig(transform, YTLFeedEntriesByRemovingAds(entries, ytlBool(@"noAds")));
}

- (void)insertEntries:(NSArray *)entries atIndex:(NSUInteger)index {
    NSArray *filtered = YTLFeedEntriesByRemovingAds(entries, ytlBool(@"noAds"));
    if (filtered == entries || filtered.count) %orig(filtered, index);
}

- (void)replaceEntry:(id)oldEntry withEntry:(id)newEntry {
    if (!ytlBool(@"noAds") || !YTLIsAdEntry(newEntry)) %orig;
}
%end

%hook YTAdElementsCellExternallyManagedSlotAdapterImpl
- (BOOL)isValidSlotType:(int)type { return ytlBool(@"noAds") ? NO : %orig; }
%end

static BOOL YTLIsAdPanelCommand(id command) {
    // The root show command includes the identifier of the panel it opens.
    static NSRegularExpression *adPanelIdentifiers;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        adPanelIdentifiers = [NSRegularExpression regularExpressionWithPattern:
            @"(?<![A-Za-z0-9_-])(?:engagement-panel-ads|PAproduct_list|shopping_panel|product_engagement_panel)(?![A-Za-z0-9_-])"
            options:0 error:nil];
    });
    NSString *commandDescription = [command description];
    return commandDescription.length &&
        [adPanelIdentifiers firstMatchInString:commandDescription options:0
                                        range:NSMakeRange(0, commandDescription.length)] != nil;
}

%hook YTEngagementPanelViewControllerManager
- (id)createNavigationControllerWithRootShowCommand:(id)command parentResponder:(id)parent delegate:(id)delegate {
    if (ytlBool(@"noAds") && YTLIsAdPanelCommand(command)) return nil;
    return %orig;
}
%end

@protocol YTLReelAdModel
- (int)videoType;
- (id)renderer;
- (GPBMessage *)customData;
@end

static BOOL YTLIsReelAd(id<YTLReelAdModel> model) {
    // YouTube's reel model uses video type 3 for video ads.
    if ([(id)model respondsToSelector:@selector(videoType)] && model.videoType == 3) return YES;
    if (![(id)model isKindOfClass:%c(YTReelNonVideoContentModel)]) return NO;

    GPBMessage *customData = [(id<YTLReelAdModel>)model.renderer customData];
    if (![customData respondsToSelector:@selector(extensionsCurrentlySet)]) return NO;
    for (GPBExtensionDescriptor *extension in customData.extensionsCurrentlySet) {
        if ([extension.singletonName hasSuffix:@"_reelNonVideoAdsCustomData"]) return YES;
    }
    return NO;
}

static id YTLFilterReelModel(id model) {
    return ytlBool(@"noAds") && YTLIsReelAd(model) ? nil : model;
}

%hook YTReelContentModel
+ (id)makeContentModelForEntry:(id)entry { return YTLFilterReelModel(%orig); }
%end

%hook YTReelDataSource
- (id)makeContentModelForEntry:(id)entry { return YTLFilterReelModel(%orig); }
%end

%hook YTReelInfinitePlaybackDataSource
- (id)makeContentModelForEntry:(id)entry { return YTLFilterReelModel(%orig); }

- (void)setReels:(NSMutableOrderedSet *)reels {
    if (ytlBool(@"noAds")) {
        NSIndexSet *adIndexes = [reels indexesOfObjectsPassingTest:^BOOL(id model, NSUInteger index, BOOL *stop) {
            return YTLIsReelAd(model);
        }];
        if (adIndexes.count) {
            reels = [reels mutableCopy];
            [reels removeObjectsAtIndexes:adIndexes];
        }
    }
    %orig(reels);
}
%end

// NOYTPremium (https://github.com/PoomSmart/NoYTPremium)
// Alert
%hook YTCommerceEventGroupHandler
- (void)addEventHandlers {}
%end

// Full-screen
%hook YTInterstitialPromoEventGroupHandler
- (void)addEventHandlers {}
%end

%hook YTPromosheetEventGroupHandler
- (void)addEventHandlers {}
%end

%hook YTPromoThrottleController
- (BOOL)canShowThrottledPromo { return NO; }
- (BOOL)canShowThrottledPromoWithFrequencyCap:(id)arg1 { return NO; }
- (BOOL)canShowThrottledPromoWithFrequencyCaps:(id)arg1 { return NO; }
%end

%hook YTPromoThrottleControllerImpl
- (BOOL)canShowThrottledPromo { return NO; }
- (BOOL)canShowThrottledPromoWithFrequencyCap:(id)cap { return NO; }
- (BOOL)canShowThrottledPromoWithFrequencyCaps:(id)caps { return NO; }
%end

%hook YTIShowFullscreenInterstitialCommand
- (BOOL)shouldThrottleInterstitial { return YES; }
%end

// "Try new features" in settings
%hook YTSettingsSectionItemManager
- (void)updatePremiumEarlyAccessSectionWithEntry:(id)arg1 {}
%end

// Survey
%hook YTSurveyController
- (void)showSurveyWithRenderer:(id)arg1 surveyParentResponder:(id)arg2 {}
%end

// Navbar Stuff
// Disable Cast
%hook MDXPlaybackRouteButtonController
- (BOOL)isPersistentCastIconEnabled { return ytlBool(@"noCast") ? NO : YES; }
- (void)updateRouteButton:(id)arg1 { if (!ytlBool(@"noCast")) %orig; }
- (void)updateAllRouteButtons { if (!ytlBool(@"noCast")) %orig; }
%end

%hook YTSettings
- (void)setDisableMDXDeviceDiscovery:(BOOL)arg1 { %orig(ytlBool(@"noCast")); }
%end

// Hide Navigation Bar Buttons
%hook YTRightNavigationButtons
- (void)layoutSubviews {
    %orig;

    if (ytlBool(@"noNotifsButton")) self.notificationButton.hidden = YES;
    if (ytlBool(@"noSearchButton")) self.searchButton.hidden = YES;

    for (UIView *subview in self.subviews) {
        if (ytlBool(@"noVoiceSearchButton") && [subview.accessibilityLabel isEqualToString:NSLocalizedString(@"search.voice.access", nil)]) subview.hidden = YES;
        if (ytlBool(@"noCast") && [subview.accessibilityIdentifier isEqualToString:@"id.mdx.playbackroute.button"]) subview.hidden = YES;
    }
}
%end

%hook YTSearchViewController
- (void)viewDidLoad {
    %orig;

    if (ytlBool(@"noVoiceSearchButton")) [self setValue:@(NO) forKey:@"_isVoiceSearchAllowed"];
}

- (void)setSuggestions:(id)arg1 { if (!ytlBool(@"noSearchHistory")) %orig; }
%end

%hook YTPersonalizedSuggestionsCacheProvider
- (id)activeCache { return ytlBool(@"noSearchHistory") ? nil : %orig; }
%end

// Remove Videos Section Under Player
%hook YTWatchNextResultsViewController
- (void)setVisibleSections:(NSInteger)arg1 {
    arg1 = (ytlBool(@"noRelatedWatchNexts")) ? 1 : arg1;
    %orig(arg1);
}
%end

%hook YTHeaderView
// Stick Navigation bar
- (BOOL)stickyNavHeaderEnabled { return ytlBool(@"stickyNavbar") ? YES : %orig; }

// Hide YouTube Logo
- (void)setCustomTitleView:(UIView *)customTitleView { if (!ytlBool(@"noYTLogo")) %orig; }
- (void)setTitle:(NSString *)title { ytlBool(@"noYTLogo") ? %orig(@"") : %orig; }
%end

// Premium logo
%hook UIImageView
- (void)setImage:(UIImage *)image {
    if (!ytlBool(@"premiumYTLogo")) return %orig;

    NSString *resourcesPath = [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"Frameworks/Module_Framework.framework/Innertube_Resources.bundle"];
    NSBundle *frameworkBundle = [NSBundle bundleWithPath:resourcesPath];

    if ([[image description] containsString:@"Resources: youtube_logo)"]) {
        image = [UIImage imageNamed:@"youtube_premium_logo" inBundle:frameworkBundle compatibleWithTraitCollection:nil];
    }

    else if ([[image description] containsString:@"Resources: youtube_logo_dark)"]) {
        image = [UIImage imageNamed:@"youtube_premium_logo_white" inBundle:frameworkBundle compatibleWithTraitCollection:nil];
    }

    %orig(image);
}
%end

// Remove Subbar
%hook YTMySubsFilterHeaderView
- (void)setChipFilterView:(id)arg1 { if (!ytlBool(@"noSubbar")) %orig; }
%end

%hook YTHeaderContentComboView
- (void)enableSubheaderBarWithView:(id)arg1 { if (!ytlBool(@"noSubbar")) %orig; }
- (void)setFeedHeaderScrollMode:(int)arg1 { ytlBool(@"noSubbar") ? %orig(0) : %orig; }
%end

%hook YTChipCloudCell
- (void)layoutSubviews {
    if (self.superview && ytlBool(@"noSubbar")) {
        [self removeFromSuperview];
    } %orig;
}
%end

@interface YTLVideoFileExport : NSObject <UIDocumentPickerDelegate>
@property(nonatomic, strong) NSURL *file;
@end

@implementation YTLVideoFileExport
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    YTLRemoveVideoDownload(self.file);
    self.file = nil;
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    YTLRemoveVideoDownload(self.file);
    self.file = nil;
}

- (void)dealloc { YTLRemoveVideoDownload(self.file); }
@end

static UIViewController *YTLDownloadPresenter(void) {
    return [%c(YTUIUtils) topViewControllerForPresenting];
}

static void YTLExportVideoToFiles(NSURL *file, UIViewController *presenter) {
    UIDocumentPickerViewController *picker;
    if (@available(iOS 14.0, *)) {
        picker = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[file] asCopy:YES];
    } else {
        picker = [[UIDocumentPickerViewController alloc] initWithURL:file inMode:UIDocumentPickerModeExportToService];
    }
    YTLVideoFileExport *export = [YTLVideoFileExport new];
    export.file = file;
    picker.delegate = export;
    objc_setAssociatedObject(picker, @selector(documentPickerWasCancelled:), export, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [presenter presentViewController:picker animated:YES completion:nil];
}

static void YTLVideoToast(NSString *message, UIResponder *responder) {
    [[%c(YTToastResponderEvent) eventWithMessage:LOC(message) firstResponder:responder] send];
}

static void YTLSaveVideoToPhotos(NSURL *file, void (^completion)(NSString *errorKey)) {
    NSString *usage = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NSPhotoLibraryAddUsageDescription"];
    if (![usage isKindOfClass:NSString.class] || !usage.length) {
        completion(@"VideoPhotoPermission");
        return;
    }
    dispatch_block_t write = ^{
        [PHPhotoLibrary.sharedPhotoLibrary performChanges:^{
            [PHAssetChangeRequest creationRequestForAssetFromVideoAtFileURL:file];
        } completionHandler:^(BOOL success, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(success ? nil : @"VideoPhotoSaveFailed");
            });
        }];
    };
    if (@available(iOS 14.0, *)) {
        [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus status) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusLimited) write();
                else completion(@"VideoPhotoPermission");
            });
        }];
    } else {
        write();
    }
}

static NSString *const YTLDownloadToastCategory = @"com.dvntm.ytlite.video-download";

%group YTLDownloadProgressToast
%hook GOOHUDMessage
- (NSTimeInterval)duration {
    // The active transfer dismisses its toast when it finishes or is cancelled.
    return [self.category isEqualToString:YTLDownloadToastCategory] ? 60 * 60 : %orig;
}
%end
%end

static void YTLDrawDownloadProgress(CGContextRef context, CGRect bounds, CGFloat progress, CGFloat glowOpacity, BOOL rightToLeft) {
    const CGFloat height = 5.0;
    CGRect track = CGRectMake(CGRectGetMinX(bounds), CGRectGetMidY(bounds) - height / 2.0, CGRectGetWidth(bounds), height);
    CGPathRef trackPath = CGPathCreateWithRoundedRect(track, height / 2.0, height / 2.0, NULL);
    CGContextSetRGBFillColor(context, 1, 1, 1, 0.3);
    CGContextAddPath(context, trackPath);
    CGContextFillPath(context);
    CGPathRelease(trackPath);

    CGFloat filledWidth = progress * CGRectGetWidth(track);
    if (filledWidth <= 0) return;
    CGRect fill = track;
    if (rightToLeft) fill.origin.x = CGRectGetMaxX(track) - filledWidth;
    fill.size.width = filledWidth;
    CGFloat fillRadius = MIN(height, filledWidth) / 2.0;
    CGPathRef fillPath = CGPathCreateWithRoundedRect(fill, fillRadius, fillRadius, NULL);
    CGContextSetRGBFillColor(context, 0.64, 0.64, 0.64, 1);
    CGContextAddPath(context, fillPath);
    CGContextFillPath(context);

    if (glowOpacity <= 0) {
        CGPathRelease(fillPath);
        return;
    }
    static CGGradientRef glowGradient;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
        const CGFloat colors[] = {1, 1, 1, 0, 1, 1, 1, 0.72, 1, 1, 1, 1};
        const CGFloat stops[] = {0, 0.55, 1};
        glowGradient = CGGradientCreateWithColorComponents(colorSpace, colors, stops, 3);
        CGColorSpaceRelease(colorSpace);
    });

    CGFloat tipX = rightToLeft ? CGRectGetMinX(fill) : CGRectGetMaxX(fill);
    CGFloat trailingWidth = MIN(filledWidth, 22.0);
    CGFloat startX = tipX + (rightToLeft ? trailingWidth : -trailingWidth);
    CGPoint start = CGPointMake(startX, CGRectGetMidY(track));
    CGPoint finish = CGPointMake(tipX, CGRectGetMidY(track));

    CGContextSaveGState(context);
    CGContextAddPath(context, fillPath);
    CGContextClip(context);
    CGContextSetAlpha(context, glowOpacity);
    CGContextDrawLinearGradient(context, glowGradient, start, finish, 0);
    CGContextRestoreGState(context);
    CGPathRelease(fillPath);

}

@interface YTLDownloadProgressView : UIView
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic) CFTimeInterval animationStart;
@property (nonatomic) float startProgress;
@property (nonatomic) float targetProgress;
@property (nonatomic) float displayedProgress;
@property (nonatomic) CGFloat glowOpacity;
- (void)setProgress:(float)progress;
- (void)advanceToProgress:(float)progress;
@end

@implementation YTLDownloadProgressView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.opaque = NO;
        self.contentMode = UIViewContentModeRedraw;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitUpdatesFrequently;
    }
    return self;
}

- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, 20); }

- (NSString *)accessibilityValue {
    return [NSNumberFormatter localizedStringFromNumber:@(self.displayedProgress) numberStyle:NSNumberFormatterPercentStyle];
}

- (void)drawRect:(CGRect)rect {
    BOOL rightToLeft = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    YTLDrawDownloadProgress(UIGraphicsGetCurrentContext(), self.bounds, self.displayedProgress, self.glowOpacity, rightToLeft);
}

- (void)finishProgressAnimation {
    [self.displayLink invalidate];
    self.displayLink = nil;
    self.displayedProgress = self.targetProgress;
    self.glowOpacity = 0;
    [self setNeedsDisplay];
}

- (void)setProgress:(float)progress {
    self.targetProgress = progress;
    [self finishProgressAnimation];
}

- (void)advanceToProgress:(float)progress {
    if (progress <= self.targetProgress) return;
    if (!self.window || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        [self setProgress:progress];
        return;
    }

    self.targetProgress = progress;
    self.startProgress = UIAccessibilityIsReduceMotionEnabled() ? progress : self.displayedProgress;
    self.animationStart = CACurrentMediaTime();
    if (!self.displayLink) {
        self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(animateProgress:)];
        [self.displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
}

- (void)animateProgress:(CADisplayLink *)link {
    const CFTimeInterval moveDuration = 0.28;
    const CFTimeInterval fadeDuration = 0.20;
    CFTimeInterval elapsed = MAX(0.0, link.timestamp - self.animationStart);
    if (elapsed >= moveDuration + fadeDuration || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        [self finishProgressAnimation];
        return;
    }

    double remaining = MAX(0.0, 1.0 - elapsed / moveDuration);
    self.displayedProgress = self.targetProgress - (self.targetProgress - self.startProgress) * remaining * remaining;
    self.glowOpacity = MIN(1.0, (moveDuration + fadeDuration - elapsed) / fadeDuration);
    [self setNeedsDisplay];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window && self.displayLink) [self finishProgressAnimation];
}

@end

@interface YTLDownloadToastContent : UIStackView
@property (nonatomic, strong, readonly) YTLDownloadProgressView *progressBar;
@property (nonatomic, copy) dispatch_block_t cancel;
- (instancetype)initWithTitle:(NSString *)title cancel:(dispatch_block_t)cancel;
@end

@implementation YTLDownloadToastContent

- (instancetype)initWithTitle:(NSString *)title cancel:(dispatch_block_t)cancel {
    UILabel *label = [UILabel new];
    label.text = title;
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    label.lineBreakMode = NSLineBreakByWordWrapping;
    label.textColor = UIColor.whiteColor;

    YTLDownloadProgressView *bar = [[YTLDownloadProgressView alloc] initWithFrame:CGRectZero];
    bar.accessibilityLabel = title;

    UIButton *cancelButton = [UIButton buttonWithType:UIButtonTypeSystem];
    cancelButton.tintColor = UIColor.whiteColor;
    [cancelButton setTitle:LOC(@"Cancel") forState:UIControlStateNormal];
    [cancelButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [cancelButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [cancelButton.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    UIStackView *controls = [[UIStackView alloc] initWithArrangedSubviews:@[bar, cancelButton]];
    controls.alignment = UIStackViewAlignmentCenter;
    controls.spacing = 12;

    self = [super initWithArrangedSubviews:@[label, controls]];
    if (self) {
        _progressBar = bar;
        _cancel = [cancel copy];
        [cancelButton addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventTouchUpInside];
        self.axis = UILayoutConstraintAxisVertical;
        self.layoutMargins = UIEdgeInsetsMake(12, 16, 0, 16);
        self.layoutMarginsRelativeArrangement = YES;
        UIView *background = [UIView new];
        background.backgroundColor = [UIColor colorWithWhite:0.15 alpha:1];
        background.layer.cornerRadius = 12;
        background.userInteractionEnabled = NO;
        background.translatesAutoresizingMaskIntoConstraints = NO;
        [self insertSubview:background atIndex:0];
        [NSLayoutConstraint activateConstraints:@[
            [background.topAnchor constraintEqualToAnchor:self.topAnchor],
            [background.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [background.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [background.trailingAnchor constraintEqualToAnchor:self.trailingAnchor]
        ]];
        self.frame = (CGRect){ CGPointZero, self.intrinsicContentSize };
    }
    return self;
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGFloat width = size.width > 0 ? MIN(size.width, 320.0) : 320.0;
    UIEdgeInsets margins = self.layoutMargins;
    CGFloat textWidth = MAX(width - margins.left - margins.right, 1);
    UILabel *label = (UILabel *)self.arrangedSubviews.firstObject;
    CGFloat textHeight = [label sizeThatFits:CGSizeMake(textWidth, CGFLOAT_MAX)].height;
    return CGSizeMake(width, margins.top + ceil(textHeight) + 44 + margins.bottom);
}

- (CGSize)intrinsicContentSize { return [self sizeThatFits:CGSizeMake(320, CGFLOAT_MAX)]; }

- (void)cancelTapped { if (self.cancel) self.cancel(); }

@end

@interface YTLVideoDownload : NSObject
@property (nonatomic, strong) YTLDownloadProgressView *progressBar;
@property (nonatomic, copy) NSString *videoTitle;
@property (nonatomic, copy) NSString *progressMessage;
@property (nonatomic, copy) void (^pendingResolutionPicker)(UIViewController *presenter);
@property (nonatomic, copy) dispatch_block_t cancelTransfer;
@property (nonatomic, strong) NSURL *file;
@property (nonatomic, copy) NSString *resultMessage;
@property (nonatomic) UIBackgroundTaskIdentifier backgroundTask;
@property (nonatomic) float fraction;
@property (nonatomic) BOOL saveToPhotos;
@property (nonatomic) BOOL finished;
@property (nonatomic) BOOL savingPhotos;
@property (nonatomic) BOOL presentationScheduled;
- (void)applicationDidBecomeActive:(NSNotification *)notification;
- (void)showProgress;
- (void)hideProgress;
- (void)presentResultWhenReady;
- (void)cancel;
- (void)updateProgress:(double)fraction;
- (void)finishWithFile:(NSURL *)file error:(NSString *)error;
@end

static YTLVideoDownload *YTLCurrentDownload;

@implementation YTLVideoDownload

- (instancetype)init {
    self = [super init];
    if (self) {
        _backgroundTask = UIBackgroundTaskInvalid;
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(applicationDidBecomeActive:)
            name:UIApplicationDidBecomeActiveNotification object:nil];
    }
    return self;
}

- (void)endBackgroundTask {
    if (self.backgroundTask == UIBackgroundTaskInvalid) return;
    UIBackgroundTaskIdentifier task = self.backgroundTask;
    self.backgroundTask = UIBackgroundTaskInvalid;
    [UIApplication.sharedApplication endBackgroundTask:task];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    if (self.finished || self.pendingResolutionPicker) {
        [self presentResultWhenReady];
        return;
    }
    if (!self.progressMessage) return;
    if (self.backgroundTask == UIBackgroundTaskInvalid) {
        __weak YTLVideoDownload *active = self;
        self.backgroundTask = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"YTLite video download"
            expirationHandler:^{ [active endBackgroundTask]; }];
    }
    [self showProgress];
}

- (void)showProgress {
    if (self.finished || !self.progressMessage || self.progressBar.window ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    Class manager = %c(GOOHUDManager);
    Class messageClass = %c(YTHUDSnackbarMessage);
    Class viewClass = %c(YTHUDSnackbarMessageView);
    if (![manager respondsToSelector:@selector(showMessage:)] ||
        ![manager respondsToSelector:@selector(dismissAndCallCompletionBlocksWithCategory:)] ||
        ![messageClass instancesRespondToSelector:@selector(initWithContentView:messageViewClass:)] || !viewClass) return;

    [self hideProgress];
    NSString *status = LOC(self.progressMessage);
    NSString *title = self.videoTitle.length ? [NSString stringWithFormat:@"%@\n%@", status, self.videoTitle] : status;
    __weak YTLVideoDownload *active = self;
    YTLDownloadToastContent *content = [[YTLDownloadToastContent alloc] initWithTitle:title cancel:^{ [active cancel]; }];
    [content.progressBar setProgress:self.fraction];
    self.progressBar = content.progressBar;

    YTHUDSnackbarMessage *message = [[messageClass alloc] initWithContentView:content messageViewClass:viewClass];
    message.accessibilityLabel = title;
    message.category = YTLDownloadToastCategory;
    message.duration = 10;
    [manager showMessage:message];
}

- (void)hideProgress {
    Class manager = %c(GOOHUDManager);
    if ([manager respondsToSelector:@selector(dismissAndCallCompletionBlocksWithCategory:)]) {
        [manager dismissAndCallCompletionBlocksWithCategory:YTLDownloadToastCategory];
    }
    self.progressBar = nil;
}

- (void)updateProgress:(double)fraction {
    if (self.finished || !isfinite(fraction) || fraction <= self.fraction) return;
    self.fraction = (float)fmin(fraction, 1.0);
    [self.progressBar advanceToProgress:self.fraction];
}

- (void)cancel {
    if (self.finished) return;
    self.finished = YES;
    if (self.cancelTransfer) self.cancelTransfer();
    self.cancelTransfer = nil;
    self.pendingResolutionPicker = nil;
    [self endBackgroundTask];
    [self hideProgress];
    if (YTLCurrentDownload == self) YTLCurrentDownload = nil;
}

- (void)finishWithFile:(NSURL *)file error:(NSString *)error {
    if (self.finished) {
        YTLRemoveVideoDownload(file);
        return;
    }
    self.finished = YES;
    self.cancelTransfer = nil;
    self.file = file;
    self.resultMessage = file ? nil : (error ?: @"VideoDownloadUnavailable");
    [self endBackgroundTask];
    [self hideProgress];
    [self presentResultWhenReady];
}

- (void)presentResultWhenReady {
    if (YTLCurrentDownload != self || (!self.finished && !self.pendingResolutionPicker) || self.savingPhotos ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;

    UIViewController *presenter = YTLDownloadPresenter();
    if (!presenter.viewIfLoaded.window || presenter.presentedViewController || presenter.isBeingDismissed ||
        presenter.isBeingPresented || [presenter isKindOfClass:UIAlertController.class]) {
        if (!self.presentationScheduled) {
            self.presentationScheduled = YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                self.presentationScheduled = NO;
                [self presentResultWhenReady];
            });
        }
        return;
    }

    if (self.pendingResolutionPicker) {
        void (^showPicker)(UIViewController *) = self.pendingResolutionPicker;
        self.pendingResolutionPicker = nil;
        showPicker(presenter);
        return;
    }

    if (self.file && self.saveToPhotos) {
        self.saveToPhotos = NO;
        self.savingPhotos = YES;
        YTLSaveVideoToPhotos(self.file, ^(NSString *error) {
            self.savingPhotos = NO;
            self.resultMessage = error ?: @"Saved";
            if (!error) {
                YTLRemoveVideoDownload(self.file);
                self.file = nil;
            }
            [self presentResultWhenReady];
        });
        return;
    }

    if (self.resultMessage) YTLVideoToast(self.resultMessage, presenter);
    if (self.file) {
        YTLExportVideoToFiles(self.file, presenter);
        self.file = nil;
    }
    YTLCurrentDownload = nil;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

@end

%group YTLDownloadSABRRequest
%hook HAMDataLoadRequest
- (NSURLRequest *)buildURLRequest {
    NSURLRequest *request = %orig;
    if ([request.HTTPMethod isEqualToString:@"POST"]) {
        YTLRememberSABRRequest(request, YTLMediaObjectProperty(self, @selector(HTTPBody)) ?: request.HTTPBody);
    }
    return request;
}
%end
%end

static NSURLRequest *YTLWatchSABRRequest(YTPlayerViewController *player, NSString *videoID) {
    if (![videoID isEqual:YTLMediaObjectProperty(player, @selector(contentVideoID))] ||
        ([player respondsToSelector:@selector(isPlayingAd)] && player.isPlayingAd)) return nil;

    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    NSMutableArray<NSString *> *nonces = [NSMutableArray array];
    for (id source in watchResponseSourcesForVideo(player, videoID)) {
        id streaming = YTLMediaObjectProperty(source, @selector(streamingData));
        id raw = YTLMediaObjectProperty(streaming, @selector(streamingData)) ?: streaming;
        id value = YTLMediaObjectProperty(streaming, @selector(serverABRStreamingURL)) ?:
            YTLMediaObjectProperty(raw, @selector(serverAbrStreamingURL));
        if ([value isKindOfClass:NSString.class]) value = [NSURL URLWithString:value];
        if ([value isKindOfClass:NSURL.class]) [urls addObject:value];
        id nonce = YTLMediaObjectProperty(streaming, @selector(CPN));
        if ([nonce isKindOfClass:NSString.class] && [nonce length]) [nonces addObject:nonce];
    }
    id controller = YTLMediaObjectProperty(player, @selector(activeVideo));
    id active = YTLActiveVideoData(controller);
    if ([videoID isEqual:YTLPlaybackVideoID(active)]) {
        id nonce = YTLMediaObjectProperty(active, @selector(CPN));
        if ([nonce isKindOfClass:NSString.class] && [nonce length]) [nonces addObject:nonce];
    }
    id overlay = YTLMediaObjectProperty(player, @selector(activeVideoPlayerOverlay));
    if ([videoID isEqual:YTLPlaybackVideoID(overlay)]) {
        id nonce = YTLMediaObjectProperty(overlay, @selector(CPN));
        if ([nonce isKindOfClass:NSString.class] && [nonce length]) [nonces addObject:nonce];
    }
    return YTLSABRRequestForVideo(nonces, urls);
}

static void YTLWaitForSABRRequest(YTPlayerViewController *player, NSString *videoID, NSTimeInterval deadline,
                                  BOOL (^isCancelled)(void), void (^ready)(NSURLRequest *request)) {
    if (isCancelled()) return;
    if (![videoID isEqual:YTLMediaObjectProperty(player, @selector(contentVideoID))]) {
        ready(nil);
        return;
    }
    NSURLRequest *request = YTLWatchSABRRequest(player, videoID);
    if (request || NSProcessInfo.processInfo.systemUptime >= deadline) {
        ready(request);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        YTLWaitForSABRRequest(player, videoID, deadline, isCancelled, ready);
    });
}

static void YTLStartSelectedVideoDownload(YTLVideoDownload *download, NSString *videoID, NSArray<NSArray<NSURL *> *> *plans,
                                          NSURLRequest *request, NSInteger height) {
    if (!download || YTLCurrentDownload != download || download.finished) return;
    download.progressMessage = @"VideoDownloadInProgress";
    [download applicationDidBecomeActive:nil];

    __weak YTLVideoDownload *active = download;
    YTLVideoDownloadProgress progress = ^(double fraction) { [active updateProgress:fraction]; };
    void (^completed)(NSURL *, NSString *) = ^(NSURL *file, NSString *error) {
        YTLVideoDownload *job = active;
        if (job) [job finishWithFile:file error:error];
        else YTLRemoveVideoDownload(file);
    };
    if (plans.count) {
        download.cancelTransfer = YTLStartVideoDownload(plans, videoID, progress, ^(NSURL *file) { completed(file, nil); });
    } else if (request) {
        download.cancelTransfer = YTLStartSABRDownload(request, videoID, height, progress, completed);
    } else {
        completed(nil, @"VideoSABRNoRequest");
    }
}

static void YTLChooseVideoDownloadHeight(YTLVideoDownload *download, NSString *videoID,
                                         NSDictionary<NSNumber *, NSArray<NSArray<NSURL *> *> *> *directPlans,
                                         NSURLRequest *request) {
    if (!download || YTLCurrentDownload != download || download.finished) return;
    NSArray<NSNumber *> *sabrHeights = YTLSABRDownloadHeights(request);
    if (!directPlans[@0].count && !sabrHeights.count) {
        [download finishWithFile:nil error:request ? @"VideoSABRNoFormats" : @"VideoSABRNoRequest"];
        return;
    }

    NSMutableSet<NSNumber *> *heights = [NSMutableSet setWithArray:directPlans.allKeys];
    [heights addObjectsFromArray:sabrHeights];
    [heights removeObject:@0];
    NSArray<NSNumber *> *sortedHeights = [heights.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSNumber *left, NSNumber *right) {
        return [right compare:left];
    }];
    download.progressMessage = nil;
    [download hideProgress];

    __weak YTLVideoDownload *active = download;
    download.pendingResolutionPicker = ^(UIViewController *presenter) {
        YTLVideoDownload *job = active;
        if (!job || job.finished) return;
        UIAlertController *picker = [UIAlertController alertControllerWithTitle:LOC(@"VideoDownloadResolution")
            message:job.videoTitle preferredStyle:UIAlertControllerStyleAlert];
        [picker addAction:[UIAlertAction actionWithTitle:LOC(@"VideoDownloadAutoResolution") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            YTLStartSelectedVideoDownload(active, videoID, directPlans[@0], request, 0);
        }]];
        for (NSNumber *height in sortedHeights) {
            NSString *label = [NSString stringWithFormat:@"%ldp", (long)height.integerValue];
            [picker addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
                YTLStartSelectedVideoDownload(active, videoID, directPlans[height], request, height.integerValue);
            }]];
        }
        [picker addAction:[UIAlertAction actionWithTitle:LOC(@"Cancel") style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *action) {
            [active cancel];
        }]];
        [presenter presentViewController:picker animated:YES completion:nil];
    };
    [download presentResultWhenReady];
}

@interface YTMainAppControlsOverlayView (YTLVideoDownloads)
@property(nonatomic, strong) UIButton *ytlVideoDownloadButton;
- (id)eventsDelegate;
- (void)ytlUpdateDownloadButtonVisible:(BOOL)visible;
- (void)ytlDownloadCurrentVideo:(UIButton *)sender;
@end

static YTPlayerViewController *YTLPlayerForControls(YTMainAppControlsOverlayView *controls) {
    Class playerClass = %c(YTPlayerViewController);
    id player = YTLMediaObjectProperty(controls, @selector(playerViewController));
    if ([player isKindOfClass:playerClass]) return player;

    id overlay = YTLMediaObjectProperty(controls, @selector(eventsDelegate));
    if ([overlay isKindOfClass:%c(YTMainAppVideoPlayerOverlayViewController)]) {
        player = YTLMediaObjectProperty(overlay, @selector(delegate));
        if ([player isKindOfClass:playerClass]) return player;
    }

    for (UIResponder *responder = controls.nextResponder; responder; responder = responder.nextResponder) {
        if ([responder isKindOfClass:playerClass]) return (YTPlayerViewController *)responder;
        if ([responder isKindOfClass:%c(YTPlayerView)]) {
            player = YTLMediaObjectProperty(responder, @selector(playerViewDelegate));
            if ([player isKindOfClass:playerClass]) return player;
        } else if ([responder isKindOfClass:%c(YTWatchViewController)]) {
            player = YTLMediaObjectProperty(responder, @selector(playerViewController));
            if ([player isKindOfClass:playerClass]) return player;
        }
    }
    return nil;
}

%hook YTMainAppControlsOverlayView
%property (nonatomic, strong) UIButton *ytlVideoDownloadButton;

- (void)layoutSubviews {
    %orig;
    if ([self respondsToSelector:@selector(isOverlayVisible)]) {
        BOOL visible = ((BOOL (*)(id, SEL))objc_msgSend)(self, @selector(isOverlayVisible));
        [self ytlUpdateDownloadButtonVisible:visible];
    }
}

%new
- (void)ytlUpdateDownloadButtonVisible:(BOOL)visible {
    BOOL leftToRight = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionLeftToRight;
    CGRect area = UIEdgeInsetsInsetRect(self.bounds, self.safeAreaInsets);
    BOOL show = visible && self.window && CGRectGetWidth(area) >= 200 && CGRectGetHeight(area) >= 100 &&
        !ytlBool(@"noPlayerDownloadButton");
    UIButton *button = self.ytlVideoDownloadButton;
    if (show && !button) {
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        [button setImage:[UIImage systemImageNamed:@"arrow.down.to.line"] forState:UIControlStateNormal];
        button.accessibilityLabel = LOC(@"SaveVideoFile");
        button.accessibilityIdentifier = @"Noctessia.VideoDownload";
        button.tintColor = UIColor.whiteColor;
        button.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
        button.layer.cornerRadius = 22.0;
        [button addTarget:self action:@selector(ytlDownloadCurrentVideo:) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:button];
        self.ytlVideoDownloadButton = button;
    }
    button.hidden = !show;
    if (show) {
        CGFloat x = leftToRight ? CGRectGetMinX(area) + 12 : CGRectGetMaxX(area) - 56;
        button.frame = CGRectMake(x, CGRectGetMidY(area) - 22, 44, 44);
    }
}

%new
- (void)ytlDownloadCurrentVideo:(UIButton *)sender {
    if (!self.window) return;
    if (YTLCurrentDownload) {
        [YTLCurrentDownload showProgress];
        return;
    }
    YTPlayerViewController *player = YTLPlayerForControls(self);
    if ([player respondsToSelector:@selector(isPlayingAd)] && player.isPlayingAd) return;
    id identifier = YTLMediaObjectProperty(player, @selector(contentVideoID));
    if (![identifier isKindOfClass:NSString.class] || ![identifier length]) {
        YTLVideoToast(@"VideoDownloadNoPlaybackData", player ?: self);
        return;
    }
    NSString *videoID = [identifier copy];
    YTLVideoDownload *download = [YTLVideoDownload new];
    download.videoTitle = YTLPlaybackTitleFromSources(watchResponseSourcesForVideo(player, videoID));
    YTLCurrentDownload = download;
    download.saveToPhotos = ytlBool(@"saveDownloadsToPhotos");
    NSDictionary *directPlans = YTLWatchDownloadPlansByHeight(player, videoID);
    NSURLRequest *request = YTLWatchSABRRequest(player, videoID);
    if (directPlans[@0] || request) {
        YTLChooseVideoDownloadHeight(download, videoID, directPlans, request);
        return;
    }
    download.progressMessage = @"VideoDownloadPreparing";
    [download applicationDidBecomeActive:nil];
    __weak YTLVideoDownload *active = download;
    YTLWaitForSABRRequest(player, videoID, NSProcessInfo.processInfo.systemUptime + 8, ^BOOL{
        return !active || active.finished;
    }, ^(NSURLRequest *readyRequest) {
        YTLChooseVideoDownloadHeight(active, videoID, directPlans, readyRequest);
    });
}

// Hide Autoplay Switch
- (void)setAutoplaySwitchButtonRenderer:(id)arg1 { if (!ytlBool(@"hideAutoplay")) %orig; }

// Hide Subs Button
- (void)setClosedCaptionsOrSubtitlesButtonAvailable:(BOOL)arg1 { ytlBool(@"hideSubs") ? %orig(NO) : %orig; }

// Pause On Overlay
- (void)setOverlayVisible:(BOOL)visible {
    %orig;

    [self ytlUpdateDownloadButtonVisible:visible];
    if (!ytlBool(@"pauseOnOverlay")) return;

    YTPlayerViewController *player = YTLPlayerForControls(self);
    if (visible && [player respondsToSelector:@selector(pause)]) [player pause];
    if (!visible && [player respondsToSelector:@selector(play)]) [player play];
}
%end

// Remove HUD Messages
%hook YTHUDMessageView
- (id)initWithMessage:(id)message dismissHandler:(id)handler {
    return ytlBool(@"noHUDMsgs") ? nil : %orig;
}
%end

%hook YTColdConfig
// Hide Next & Previous buttons
- (BOOL)removeNextPaddleForSingletonVideos { return ytlBool(@"hidePrevNext") ? YES : %orig; }
- (BOOL)removePreviousPaddleForSingletonVideos { return ytlBool(@"hidePrevNext") ? YES : %orig; }
// Replace Next & Previous with Fast Forward & Rewind buttons
- (BOOL)replaceNextPaddleWithFastForwardButtonForSingletonVods { return ytlBool(@"replacePrevNext") ? YES : %orig; }
- (BOOL)replacePreviousPaddleWithRewindButtonForSingletonVods { return ytlBool(@"replacePrevNext") ? YES : %orig; }
// Disable Free Zoom
- (BOOL)videoZoomFreeZoomEnabledGlobalConfig { return ytlBool(@"noFreeZoom") ? NO : %orig; }
// Stick Sort Buttons in Comments Section
- (BOOL)enableHideChipsInTheCommentsHeaderOnScrollIos { return ytlBool(@"stickSortComments") ? NO : %orig; }
// Hide Sort Buttons in Comments Section
- (BOOL)enableChipsInTheCommentsHeaderIos { return ytlBool(@"hideSortComments") ? NO : %orig; }
// Use System Theme
- (BOOL)shouldUseAppThemeSetting { return YES; }
// Dismiss Panel By Swiping in Fullscreen Mode
- (BOOL)isLandscapeEngagementPanelSwipeRightToDismissEnabled { return YES; }
// Remove Video in Playlist By Swiping To The Right
- (BOOL)enableSwipeToRemoveInPlaylistWatchEp { return YES; }
// Enable Old-style Minibar For Playlist Panel
- (BOOL)queueClientGlobalConfigEnableFloatingPlaylistMinibar { return ytlBool(@"playlistOldMinibar") ? NO : %orig; }
%end

// Remove Dark Background in Overlay
%hook YTMainAppVideoPlayerOverlayView
- (void)setBackgroundVisible:(BOOL)arg1 isGradientBackground:(BOOL)arg2 { ytlBool(@"noDarkBg") ? %orig(NO, arg2) : %orig; }
%end

// No Endscreen Cards
%hook YTCreatorEndscreenView
- (void)setHidden:(BOOL)arg1 { ytlBool(@"endScreenCards") ? %orig(YES) : %orig; }
%end

// Disable Fullscreen Actions
%hook YTFullscreenActionsView
- (BOOL)enabled { return ytlBool(@"noFullscreenActions") ? NO : YES; }
- (void)setEnabled:(BOOL)arg1 { ytlBool(@"noFullscreenActions") ? %orig(NO) : %orig; }
%end

// Dont Show Related Videos on Finish
%hook YTFullscreenEngagementOverlayController
- (void)setRelatedVideosVisible:(BOOL)arg1 { ytlBool(@"noRelatedVids") ? %orig(NO) : %orig; }
%end

// Hide Paid Promotion Cards
%hook YTMainAppVideoPlayerOverlayViewController
- (void)setPaidContentWithPlayerData:(id)data { if (!ytlBool(@"noPromotionCards")) %orig; }
- (void)playerOverlayProvider:(YTPlayerOverlayProvider *)provider didInsertPlayerOverlay:(YTPlayerOverlay *)overlay {
    NSString *identifier = overlay.overlayIdentifier;
    if ([identifier isEqualToString:@"player_overlay_paid_content"] && ytlBool(@"noPromotionCards")) return;
    if ([identifier isEqualToString:@"player_overlay_product_in_video"] && ytlBool(@"noAds")) return;
    %orig;
}
%end

%hook YTInlineMutedPlaybackPlayerOverlayViewController
- (void)setPaidContentWithPlayerData:(id)data { if (!ytlBool(@"noPromotionCards")) %orig; }
%end

%hook YTInlinePlayerBarContainerView
- (void)setPlayerBarAlpha:(CGFloat)alpha { ytlBool(@"persistentProgressBar") ? %orig(1.0) : %orig; }
%end

// Remove Watermarks
%hook YTAnnotationsViewController
- (void)loadFeaturedChannelWatermark { if (!ytlBool(@"noWatermarks")) %orig; }
%end

%hook YTMainAppVideoPlayerOverlayView
- (BOOL)isWatermarkEnabled { return ytlBool(@"noWatermarks") ? NO : %orig; }
%end

// Forcibly Enable Miniplayer
%hook YTWatchMiniBarViewController
- (void)updateMiniBarPlayerStateFromRenderer { if (!ytlBool(@"miniplayer")) %orig; }
%end

// Portrait Fullscreen
%hook YTWatchViewController
- (unsigned long long)allowedFullScreenOrientations { return ytlBool(@"portraitFullscreen") ? UIInterfaceOrientationMaskAllButUpsideDown : %orig; }
%end

// Disable Autoplay
%hook YTPlaybackConfig
- (void)setStartPlayback:(BOOL)arg1 { ytlBool(@"disableAutoplay") ? %orig(NO) : %orig; }
%end

// Skip Content Warning (https://github.com/qnblackcat/uYouPlus/blob/main/uYouPlus.xm#L452-L454)
%hook YTPlayabilityResolutionUserActionUIController
- (void)showConfirmAlert { ytlBool(@"noContentWarning") ? [self confirmAlertDidPressConfirm] : %orig; }
%end

// Classic Video Quality (https://github.com/PoomSmart/YTClassicVideoQuality)
%hook YTVideoQualitySwitchControllerFactory
- (id)videoQualitySwitchControllerWithParentResponder:(id)responder {
    Class originalClass = %c(YTVideoQualitySwitchOriginalController);
    return ytlBool(@"classicQuality") && originalClass ? [[originalClass alloc] initWithParentResponder:responder] : %orig;
}
%end

// Extra Speed Options
%hook YTVarispeedSwitchController
- (void)setDelegate:(id)arg1 {
    NSMutableArray *optionsCopy = [[self valueForKey:@"_options"] mutableCopy];
    NSArray *speedOptions = @[@"2.5", @"3", @"3.5", @"4", @"5"];

    for (NSString *title in speedOptions) {
        float rate = [title floatValue];
        YTVarispeedSwitchControllerOption *option = [[%c(YTVarispeedSwitchControllerOption) alloc] initWithTitle:title rate:rate];
        [optionsCopy addObject:option];
    }

    if (ytlBool(@"extraSpeedOptions")) [self setValue:[optionsCopy copy] forKey:@"_options"];

    return %orig;
}
%end

// Temprorary Fix For 'Classic Video Quality' and 'Extra Speed Options'
%hook YTVersionUtils
+ (NSString *)appVersion {
    NSString *originalVersion = %orig;
    NSString *fakeVersion = @"18.18.2";

    return (!ytlBool(@"classicQuality") && !ytlBool(@"extraSpeedOptions") && [originalVersion compare:fakeVersion options:NSNumericSearch] == NSOrderedDescending) ? originalVersion : fakeVersion;
}
%end

// Show real version in YT Settings
%hook YTSettingsCell
- (void)setDetailText:(id)arg1 {
    NSDictionary *infoDictionary = [[NSBundle mainBundle] infoDictionary];
    NSString *appVersion = infoDictionary[@"CFBundleShortVersionString"];

    if ([arg1 isEqualToString:@"18.18.2"]) {
        arg1 = appVersion;
    } %orig(arg1);
}
%end

// Disable Snap To Chapter (https://github.com/qnblackcat/uYouPlus/blob/main/uYouPlus.xm#L457-464)
%hook YTSegmentableInlinePlayerBarView
- (void)didMoveToWindow { %orig; if (ytlBool(@"dontSnapToChapter")) self.enableSnapToChapter = NO; }
%end

// Red Progress Bar and Gray Buffer Progress
%hook YTInlinePlayerBarContainerView
- (id)quietProgressBarColor { return ytlBool(@"redProgressBar") ? [UIColor redColor] : %orig; }
%end

%hook YTSegmentableInlinePlayerBarView
- (void)setBufferedProgressBarColor:(id)arg1 { if (ytlBool(@"redProgressBar")) %orig([UIColor colorWithRed:0.65 green:0.65 blue:0.65 alpha:0.60]); }
%end

// Disable Hints
%hook YTSettings
- (BOOL)areHintsDisabled { return ytlBool(@"noHints") ? YES : NO; }
- (void)setHintsDisabled:(BOOL)arg1 { ytlBool(@"noHints") ? %orig(YES) : %orig; }
%end

%hook YTUserDefaults
- (BOOL)areHintsDisabled { return ytlBool(@"noHints") ? YES : NO; }
- (void)setHintsDisabled:(BOOL)arg1 { ytlBool(@"noHints") ? %orig(YES) : %orig; }
%end

void addEndTime(YTPlayerViewController *self, YTSingleVideoController *video, YTSingleVideoTime *time) {
    if (!ytlBool(@"videoEndTime")) return;

    CGFloat rate = video.playbackRate != 0 ? video.playbackRate : 1.0;
    NSTimeInterval remainingTime = (lround(video.totalMediaTime) - lround(time.time)) / rate;

    NSDate *estimatedEndTime = [NSDate dateWithTimeIntervalSinceNow:remainingTime];

    NSDateFormatter *dateFormatter = [[NSDateFormatter alloc] init];
    [dateFormatter setLocale:[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"]];
    [dateFormatter setDateFormat:ytlBool(@"24hrFormat") ? @"HH:mm" : @"h:mm a"];

    NSString *formattedEndTime = [dateFormatter stringFromDate:estimatedEndTime];

    YTPlayerView *playerView = (YTPlayerView *)self.view;
    if (![playerView.overlayView isKindOfClass:%c(YTMainAppVideoPlayerOverlayView)]) return;

    YTMainAppVideoPlayerOverlayView *overlay = (YTMainAppVideoPlayerOverlayView*)playerView.overlayView;
    YTLabel *durationLabel = overlay.playerBar.durationLabel;
    overlay.playerBar.endTimeString = formattedEndTime;

    if (![durationLabel.text containsString:formattedEndTime]) {
        durationLabel.text = [durationLabel.text stringByAppendingString:[NSString stringWithFormat:@" • %@", formattedEndTime]];
        [durationLabel sizeToFit];
    }
}

void autoSkipShorts(YTPlayerViewController *self, YTSingleVideoController *video, YTSingleVideoTime *time) {
    if (!ytlBool(@"autoSkipShorts")) return;

    if (floor(time.time) >= floor(video.totalMediaTime)) {
        if ([self.parentViewController isKindOfClass:%c(YTShortsPlayerViewController)]) {
            YTShortsPlayerViewController *shortsVC = (YTShortsPlayerViewController *)self.parentViewController;

            if ([shortsVC respondsToSelector:@selector(reelContentViewRequestsAdvanceToNextVideo:)]) {
                [shortsVC performSelector:@selector(reelContentViewRequestsAdvanceToNextVideo:)];
            }
        }
    }
}

static void updateSponsorBlock(YTPlayerViewController *player, YTSingleVideoController *video, YTSingleVideoTime *time) {
    if (!ytlBool(@"sponsorBlock") || ![player respondsToSelector:@selector(seekToTime:)]) return;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ updateSponsorBlock(player, video, time); });
        return;
    }
    if (video != player.activeVideo || ([player respondsToSelector:@selector(isPlayingAd)] && player.isPlayingAd)) return;
    YTLSkipSponsorSegment(player, player.contentVideoID, time.time, video.totalMediaTime, ^(NSTimeInterval position) {
        [player seekToTime:position];
    });
}

%hook YTPlayerViewController
- (void)playbackControllerDidActivateVideo:(id)controller withPlayerResponse:(id)response {
    if (response) objc_setAssociatedObject(self, &watchPlaybackResponseKey, response, OBJC_ASSOCIATION_RETAIN);
    %orig;
}

- (void)playbackController:(id)controller didActivateVideo:(id)video withPlaybackData:(id)data {
    id response = YTLMediaObjectProperty(data, @selector(playerResponse));
    if (response) objc_setAssociatedObject(self, &watchPlaybackResponseKey, response, OBJC_ASSOCIATION_RETAIN);
    %orig;
}

- (void)loadWithPlayerTransition:(id)arg1 playbackConfig:(id)arg2 {
    %orig;

    if (ytlInt(@"wiFiQualityIndex") != 0 || ytlInt(@"cellQualityIndex") != 0) [self performSelector:@selector(autoQuality) withObject:nil afterDelay:1.0];
    if (ytlBool(@"autoFullscreen")) [self performSelector:@selector(autoFullscreen) withObject:nil afterDelay:0.75];
    if (ytlBool(@"shortsToRegular")) [self performSelector:@selector(shortsToRegular) withObject:nil afterDelay:0.75];
    if (ytlInt(@"autoSpeedIndex") != 3) [self performSelector:@selector(setAutoSpeed) withObject:nil afterDelay:0.75];
    if (ytlBool(@"disableAutoCaptions")) [self performSelector:@selector(turnOffCaptions) withObject:nil afterDelay:1.0];
}

%new
- (void)autoFullscreen {
    YTWatchController *watchController = [self valueForKey:@"_UIDelegate"];
    [watchController showFullScreen];
}

%new
- (void)shortsToRegular {
    if (self.contentVideoID != nil && [self.parentViewController isKindOfClass:NSClassFromString(@"YTShortsPlayerViewController")]) {
        NSString *vidLink = [NSString stringWithFormat:@"vnd.youtube://%@", self.contentVideoID];
        if ([[UIApplication sharedApplication] canOpenURL:[NSURL URLWithString:vidLink]]) {
            [[UIApplication sharedApplication] openURL:[NSURL URLWithString:vidLink] options:@{} completionHandler:nil];
        }
    }
}

%new
- (void)turnOffCaptions {
    if ([self.view.superview isKindOfClass:NSClassFromString(@"YTWatchView")]) {
        [self setActiveCaptionTrack:nil];
    }
}

%new
- (void)setAutoSpeed {
    if ([self.activeVideoPlayerOverlay isKindOfClass:NSClassFromString(@"YTMainAppVideoPlayerOverlayViewController")]
        && [self.view.superview isKindOfClass:NSClassFromString(@"YTWatchView")]) {
        YTMainAppVideoPlayerOverlayViewController *overlayVC = (YTMainAppVideoPlayerOverlayViewController *)self.activeVideoPlayerOverlay;

        NSArray *speedLabels = @[@0.25, @0.5, @0.75, @1.0, @1.25, @1.5, @1.75, @2.0, @3.0, @4.0, @5.0];
        NSUInteger index = ytlIndex(@"autoSpeedIndex", speedLabels.count, 3);
        if (index != 3) [overlayVC setPlaybackRate:[speedLabels[index] floatValue]];
    }
}

%new
- (void)autoQuality {
    if (![self.view.superview isKindOfClass:NSClassFromString(@"YTWatchView")]) {
        return;
    }

    NetworkStatus status = [[Reachability reachabilityForInternetConnection] currentReachabilityStatus];
    if (status == NotReachable) return;

    NSArray *qualityLabels = @[@"Default", @"Best", @"2160p60", @"2160p", @"1440p60", @"1440p", @"1080p60", @"1080p", @"720p60", @"720p", @"480p", @"360p"];
    NSInteger qualityIndex = status == ReachableViaWiFi ? ytlInt(@"wiFiQualityIndex") : ytlInt(@"cellQualityIndex");
    if (qualityIndex <= 0 || (NSUInteger)qualityIndex >= qualityLabels.count) return;

    NSArray<MLFormat *> *formats = self.activeVideo.selectableVideoFormats;
    NSString *bestQualityLabel = nil;
    int highestResolution = 0;
    for (MLFormat *format in formats) {
        int reso = format.singleDimensionResolution;
        if (reso > highestResolution && format.qualityLabel.length > 0) {
            highestResolution = reso;
            bestQualityLabel = format.qualityLabel;
        }
    }
    if (!bestQualityLabel) return;

    NSString *qualityLabel = qualityIndex == 1 ? bestQualityLabel : qualityLabels[qualityIndex];

    if (![qualityLabel isEqualToString:bestQualityLabel]) {
        BOOL exactMatch = NO;
        NSString *closestQualityLabel = bestQualityLabel;

        for (MLFormat *format in formats) {
            if ([format.qualityLabel isEqualToString:qualityLabel]) {
                exactMatch = YES;
                break;
            }
        }

        if (!exactMatch) {
            NSInteger bestQualityDifference = NSIntegerMax;

            NSInteger targetQuality = qualityLabel.integerValue;
            for (MLFormat *format in formats) {
                NSArray *formatComponents = [format.qualityLabel componentsSeparatedByString:@"p"];
                NSInteger formatQuality = [formatComponents.firstObject integerValue];
                if (formatComponents.count == 2 && formatQuality > 0) {
                    NSInteger difference = labs(formatQuality - targetQuality);
                    if (difference < bestQualityDifference) {
                        bestQualityDifference = difference;
                        closestQualityLabel = format.qualityLabel;
                    }
                }
            }

            qualityLabel = closestQualityLabel;
        }
    }

    Class constraintClass = %c(MLQuickMenuVideoQualitySettingFormatConstraint);
    if ([constraintClass instancesRespondToSelector:@selector(initWithVideoQualitySetting:formatSelectionReason:qualityLabel:)]) {
        MLQuickMenuVideoQualitySettingFormatConstraint *constraint = [[constraintClass alloc] initWithVideoQualitySetting:3 formatSelectionReason:2 qualityLabel:qualityLabel];
        [self.activeVideo setVideoFormatConstraint:constraint];
    }
}

- (void)singleVideo:(YTSingleVideoController *)video currentVideoTimeDidChange:(YTSingleVideoTime *)time {
    %orig;

    addEndTime(self, video, time);
    autoSkipShorts(self, video, time);
    updateSponsorBlock(self, video, time);
}

- (void)potentiallyMutatedSingleVideo:(YTSingleVideoController *)video currentVideoTimeDidChange:(YTSingleVideoTime *)time {
    %orig;

    addEndTime(self, video, time);
    autoSkipShorts(self, video, time);
    updateSponsorBlock(self, video, time);
}
%end

%hook YTInlinePlayerBarContainerView
%property (nonatomic, strong) NSString *endTimeString;
- (void)setPeekableViewVisible:(BOOL)visible {
    %orig;

    if (!ytlBool(@"videoEndTime")) return;

    if (self.endTimeString && ![self.durationLabel.text containsString:self.endTimeString]) {
        self.durationLabel.text = [self.durationLabel.text stringByAppendingString:[NSString stringWithFormat:@" • %@", self.endTimeString]];
        [self.durationLabel sizeToFit];
    }
}
%end

// Exit Fullscreen on Finish
%hook YTWatchFlowController
- (BOOL)shouldExitFullScreenOnFinish { return ytlBool(@"exitFullscreen") ? YES : NO; }
%end

%hook YTMainAppVideoPlayerOverlayViewController
- (void)setPlayerResponse:(id)response CPN:(id)cpn {
    objc_setAssociatedObject(self, &watchPlaybackResponseKey, response, OBJC_ASSOCIATION_RETAIN);
    %orig;
}

// Disable Double Tap To Seek
- (BOOL)allowDoubleTapToSeekGestureRecognizer { return ytlBool(@"noDoubleTapToSeek") ? NO : %orig; }

// Disable Two Finger Double Tap
- (BOOL)allowTwoFingerDoubleTapGestureRecognizer { return ytlBool(@"noTwoFingerSnapToChapter") ? NO : %orig; }

// Copy Timestamped Link by Pressing On Pause
- (void)didPressPause:(id)arg1 {
    %orig;

    if (ytlBool(@"copyWithTimestamp")) {
        NSInteger mediaTimeInteger = (NSInteger)self.mediaTime;
        NSString *currentTimeLink = [NSString stringWithFormat:@"https://www.youtube.com/watch?v=%@&t=%lds", self.videoID, mediaTimeInteger];

        UIPasteboard *pasteboard = [UIPasteboard generalPasteboard];
        pasteboard.string = currentTimeLink;
    }
}
%end

// Fit 'Play All' Buttons Text For Localizations
%hook YTQTMButton
- (UILabel *)titleLabel {
    UILabel *label = %orig;

    if ([self.accessibilityIdentifier isEqualToString:@"id.playlist.playall.button"]) {
        label.adjustsFontSizeToFitWidth = YES;
    }

    return label;
}
%end

// Fit Shorts Button Labels For Localizations
%hook YTReelPlayerButton
- (UILabel *)titleLabel {
    UILabel *label = %orig;
    label.adjustsFontSizeToFitWidth = YES;

    return label;
}
%end

// Fix Playlist Mini-bar Height For Small Screens
%hook YTPlaylistMiniBarView
- (void)setFrame:(CGRect)frame {
    if (frame.size.height < 54.0) frame.size.height = 54.0;
    %orig(frame);
}
%end

// Remove "Play next in queue" from the menu @PoomSmart (https://github.com/qnblackcat/uYouPlus/issues/1138#issuecomment-1606415080)
%hook YTMenuItemVisibilityHandler
- (BOOL)shouldShowServiceItemRenderer:(YTIMenuConditionalServiceItemRenderer *)renderer {
    if (ytlBool(@"removePlayNext") && renderer.icon.iconType == 251) {
        return NO;
    } return %orig;
}
%end

// Remove Download button from the menu
%hook YTDefaultSheetController
- (void)addAction:(YTActionSheetAction *)action {
    NSString *identifier = [action valueForKey:@"_accessibilityIdentifier"];

    NSDictionary *actionsToRemove = @{
        @"7": @(ytlBool(@"removeDownloadMenu")),
        @"1": @(ytlBool(@"removeWatchLaterMenu")),
        @"3": @(ytlBool(@"removeSaveToPlaylistMenu")),
        @"5": @(ytlBool(@"removeShareMenu")),
        @"12": @(ytlBool(@"removeNotInterestedMenu")),
        @"31": @(ytlBool(@"removeDontRecommendMenu")),
        @"58": @(ytlBool(@"removeReportMenu"))
    };

    if (![actionsToRemove[identifier] boolValue]) {
        %orig;
    }
}
%end

// Hide buttons under the video player (@PoomSmart)
static BOOL findCell(ASNodeController *nodeController, NSArray <NSString *> *identifiers) {
    for (id child in [nodeController children]) {
        if ([child isKindOfClass:%c(ELMNodeController)]) {
            NSArray <ELMComponent *> *elmChildren = [(ELMNodeController *)child children];
            for (ELMComponent *elmChild in elmChildren) {
                for (NSString *identifier in identifiers) {
                    if ([[elmChild description] containsString:identifier])
                        return YES;
                }
            }
        }

        if ([child isKindOfClass:%c(ASNodeController)]) {
            ASDisplayNode *childNode = ((ASNodeController *)child).node; // ELMContainerNode
            NSArray *yogaChildren = childNode.yogaChildren;
            for (ASDisplayNode *displayNode in yogaChildren) {
                if ([identifiers containsObject:displayNode.accessibilityIdentifier])
                    return YES;
            }

            return findCell(child, identifiers);
        }

        return NO;
    }
    return NO;
}

static BOOL shouldHideFeedNode(ASCellNode *node) {
    NSString *identifier = node.accessibilityIdentifier;
    NSString *label = node.accessibilityLabel;
    return YTLIsPremiumOfferIdentifier(identifier) ||
        [label isEqualToString:@"Get YouTube Premium"] ||
        [label isEqualToString:@"YouTube Premium に登録"] ||
        [label isEqualToString:@"YouTube Premium に加入"] ||
        [identifier isEqualToString:@"statement_banner.view"] ||
        (ytlBool(@"noAds") && [identifier isEqualToString:@"eml.expandable_metadata.vpp"]) ||
        (ytlBool(@"hideShorts") && ([identifier isEqualToString:@"eml.shorts-grid"] ||
                                  [identifier isEqualToString:@"eml.shorts-shelf"]));
}

@interface ASCollectionElement (NoctessiaFeed)
- (ASCellNode *)nodeIfAllocated;
@end

%hook ASCollectionView
- (CGSize)sizeForElement:(ASCollectionElement *)element {
    if ([self isKindOfClass:%c(YTAsyncCollectionView)] && [element respondsToSelector:@selector(nodeIfAllocated)] &&
        shouldHideFeedNode([element nodeIfAllocated])) {
        return CGSizeZero;
    }

    if ([self.accessibilityIdentifier isEqualToString:@"id.video.scrollable_action_bar"]) {
        ASCellNode *node = [element node];
        ASNodeController *nodeController = [node controller];

        if (ytlBool(@"noPlayerRemixButton") && findCell(nodeController, @[@"id.video.remix.button"])) {
            return CGSizeZero;
        }

        if (ytlBool(@"noPlayerClipButton") && findCell(nodeController, @[@"clip_button.eml"])) {
            return CGSizeZero;
        }

        if (ytlBool(@"noPlayerDownloadButton") && findCell(nodeController, @[@"id.ui.add_to.offline.button"])) {
            return CGSizeZero;
        }
    }

    return %orig;
}
%end

// Remove Premium Pop-up, Horizontal Video Carousel and Shorts (https://github.com/MiRO92/YTNoShorts)
static char hiddenFeedCellKey;

static void restoreFeedCell(UICollectionViewCell *cell) {
    if (objc_getAssociatedObject(cell, &hiddenFeedCellKey)) {
        cell.contentView.hidden = NO;
        objc_setAssociatedObject(cell, &hiddenFeedCellKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

%hook UICollectionViewCell
- (void)prepareForReuse {
    restoreFeedCell(self);
    %orig;
}
%end

%hook YTAsyncCollectionView
- (id)cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    UICollectionViewCell *cell = %orig;
    BOOL hide = ([cell isKindOfClass:%c(YTReelShelfCell)] && ytlBool(@"hideShorts")) ||
                ([cell isKindOfClass:%c(YTHorizontalCardListCell)] && ytlBool(@"noContinueWatching"));

    if ([cell isKindOfClass:%c(_ASCollectionViewCell)] && [cell respondsToSelector:@selector(node)]) {
        hide = hide || shouldHideFeedNode([(_ASCollectionViewCell *)cell node]);
    }

    // YouTube owns the collection's data source. Leave its item indexes intact.
    if (hide && !cell.contentView.hidden) {
        objc_setAssociatedObject(cell, &hiddenFeedCellKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        cell.contentView.hidden = YES;
    } else if (!hide) {
        restoreFeedCell(cell);
    }
    return cell;
}
%end

// Shorts Progress Bar (https://github.com/PoomSmart/YTShortsProgress)
%hook YTReelPlayerViewController
- (BOOL)shouldEnablePlayerBar { return ytlBool(@"shortsProgress") ? YES : NO; }
- (BOOL)shouldAlwaysEnablePlayerBar { return ytlBool(@"shortsProgress") ? YES : NO; }
- (BOOL)shouldEnablePlayerBarOnlyOnPause { return ytlBool(@"shortsProgress") ? NO : YES; }
%end

%hook YTReelPlayerViewControllerSub
- (BOOL)shouldEnablePlayerBar { return ytlBool(@"shortsProgress") ? YES : NO; }
- (BOOL)shouldAlwaysEnablePlayerBar { return ytlBool(@"shortsProgress") ? YES : NO; }
- (BOOL)shouldEnablePlayerBarOnlyOnPause { return ytlBool(@"shortsProgress") ? NO : YES; }
%end

%hook YTShortsPlayerViewController
- (BOOL)shouldAlwaysEnablePlayerBar { return ytlBool(@"shortsProgress") ? YES : NO; }
- (BOOL)shouldEnablePlayerBarOnlyOnPause { return ytlBool(@"shortsProgress") ? NO : YES; }
%end

%hook YTColdConfig
- (BOOL)iosEnableVideoPlayerScrubber { return ytlBool(@"shortsProgress") ? YES : NO; }
- (BOOL)mobileShortsTabInlined { return ytlBool(@"shortsProgress") ? YES : NO; }
- (BOOL)iosUseSystemVolumeControlInFullscreen { return ytlBool(@"stockVolumeHUD") ? YES : NO; }
%end

%hook YTHotConfig
- (BOOL)enablePlayerBarForVerticalVideoWhenControlsHiddenInFullscreen { return ytlBool(@"shortsProgress") ? YES : NO; }
%end

// Dont Startup Shorts
%hook YTShortsStartupCoordinator
- (id)evaluateResumeToShorts { return ytlBool(@"resumeShorts") ? nil : %orig; }
%end

// Hide Shorts Elements
%hook YTReelPausedStateCarouselView
- (void)setPausedStateCarouselVisible:(BOOL)arg1 animated:(BOOL)arg2 { ytlBool(@"hideShortsSubscriptions") ? %orig(arg1 = NO, arg2) : %orig; }
%end

%hook YTReelWatchPlaybackOverlayView
- (void)setReelLikeButton:(id)arg1 { if (!ytlBool(@"hideShortsLike")) %orig; }
- (void)setReelDislikeButton:(id)arg1 { if (!ytlBool(@"hideShortsDislike")) %orig; }
- (void)setViewCommentButton:(id)arg1 { if (!ytlBool(@"hideShortsComments")) %orig; }
- (void)setRemixButton:(id)arg1 { if (!ytlBool(@"hideShortsRemix")) %orig; }
- (void)setShareButton:(id)arg1 { if (!ytlBool(@"hideShortsShare")) %orig; }
- (void)setNativePivotButton:(id)arg1 { if (!ytlBool(@"hideShortsAvatars")) %orig; }
- (void)setPivotButtonElementRenderer:(id)arg1 { if (!ytlBool(@"hideShortsAvatars")) %orig; }
%end

%hook YTReelHeaderView
- (void)setTitleLabelVisible:(BOOL)arg1 animated:(BOOL)arg2 { ytlBool(@"hideShortsLogo") ? %orig(arg1 = NO, arg2) : %orig; }
%end

%hook YTReelTransparentStackView
- (void)layoutSubviews {
    %orig;

    for (YTQTMButton *button in self.subviews) {
        if ([button respondsToSelector:@selector(buttonRenderer)]) {
            if (ytlBool(@"hideShortsSearch") && button.buttonRenderer.icon.iconType == 1045) button.hidden = YES;
            if (ytlBool(@"hideShortsCamera") && button.buttonRenderer.icon.iconType == 1046) button.hidden = YES;
            if (ytlBool(@"hideShortsMore") && button.buttonRenderer.icon.iconType == 1047) button.hidden = YES;
        }
    }
}
%end

%hook YTReelWatchHeaderView
- (void)setChannelBarElementRenderer:(id)renderer { if (!ytlBool(@"hideShortsChannelName")) %orig; }
- (void)setHeaderRenderer:(id)renderer { if (!ytlBool(@"hideShortsDescription")) %orig; }
- (void)setShortsVideoTitleElementRenderer:(id)renderer { if (!ytlBool(@"hideShortsDescription")) %orig; }
- (void)setSoundMetadataElementRenderer:(id)renderer { if (!ytlBool(@"hideShortsAudioTrack")) %orig; }
- (void)setActionElement:(id)renderer { if (!ytlBool(@"hideShortsPromoCards")) %orig; }
- (void)setBadgeRenderer:(id)renderer { if (!ytlBool(@"hideShortsThanks")) %orig; }
- (void)setMultiFormatLinkElementRenderer:(id)renderer { if (!ytlBool(@"hideShortsSource")) %orig; }
%end

static BOOL isOverlayShown = YES;

%hook YTPlayerView
- (void)didPinch:(UIPinchGestureRecognizer *)gesture {
    %orig;

    if (ytlBool(@"pinchToFullscreenShorts") && [self.playerViewDelegate.parentViewController isKindOfClass:NSClassFromString(@"YTShortsPlayerViewController")]) {
        YTShortsPlayerViewController *shortsPlayerVC = (YTShortsPlayerViewController *)self.playerViewDelegate.parentViewController;
        YTReelContentView *contentView = (YTReelContentView *)shortsPlayerVC.view;
        UIWindow *mainWindow = [[[UIApplication sharedApplication] delegate] window];
        YTAppViewController *appVC = (YTAppViewController *)mainWindow.rootViewController;

        if (gesture.scale > 1) {
            if (!ytlBool(@"shortsOnlyMode")) [appVC hidePivotBar];

            [UIView animateWithDuration:0.3 animations:^{
                contentView.playbackOverlay.alpha = 0;
                isOverlayShown = contentView.playbackOverlay.alpha;
            }];
        } else {
            if (!ytlBool(@"shortsOnlyMode")) [appVC showPivotBar];

            [UIView animateWithDuration:0.3 animations:^{
                contentView.playbackOverlay.alpha = 1;
                isOverlayShown = contentView.playbackOverlay.alpha;
            }];
        }
    }
}
%end

%hook YTReelContentView
- (void)setPlaybackView:(id)arg1 {
    %orig;

    self.playbackOverlay.alpha = isOverlayShown;

    if (ytlBool(@"shortsOnlyMode")) {
        UILongPressGestureRecognizer *longPressGesture = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(turnShortsOnlyModeOff:)];
        longPressGesture.numberOfTouchesRequired = 2;
        longPressGesture.minimumPressDuration = 0.5;

        [self addGestureRecognizer:longPressGesture];
    }
}

%new
- (void)turnShortsOnlyModeOff:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        ytlSetBool(NO, @"shortsOnlyMode");

        [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"ShortsModeTurnedOff") firstResponder:[%c(YTUIUtils) topViewControllerForPresenting]] send];

        UIWindow *mainWindow = [[[UIApplication sharedApplication] delegate] window];
        YTAppViewController *appVC = (YTAppViewController *)mainWindow.rootViewController;
        [appVC performSelector:@selector(showPivotBar) withObject:nil afterDelay:1.0];
    }
}
%end

static void downloadImageFromURL(UIResponder *responder, NSURL *URL, BOOL download) {
    NSString *URLString = URL.absoluteString;

    if (ytlBool(@"fixAlbums") && [URLString hasPrefix:@"https://yt3."]) {
        URLString = [URLString stringByReplacingOccurrencesOfString:@"https://yt3." withString:@"https://yt4."];
    }

    NSURL *downloadURL = nil;
    if ([URLString containsString:@"c-fcrop"]) {
        NSRange croppedURL = [URLString rangeOfString:@"c-fcrop"];
        if (croppedURL.location != NSNotFound) {
            NSString *newURL = [URLString stringByReplacingOccurrencesOfString:[URLString substringFromIndex:croppedURL.location] withString:@"nd-v1"];
            downloadURL = [NSURL URLWithString:newURL];
        }
    } else {
        downloadURL = URL;
    }

    NSURLSession *session = [NSURLSession sharedSession];
    [[session dataTaskWithURL:downloadURL completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (data) {
            if (download) {
                [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                    PHAssetCreationRequest *request = [PHAssetCreationRequest creationRequestForAsset];
                    [request addResourceWithType:PHAssetResourceTypePhoto data:data options:nil];
                } completionHandler:^(BOOL success, NSError *error) {
                    [[%c(YTToastResponderEvent) eventWithMessage:success ? LOC(@"Saved") : [NSString stringWithFormat:LOC(@"%@: %@"), LOC(@"Error"), error.localizedDescription] firstResponder:responder] send];
                }];
            } else {
                [UIPasteboard generalPasteboard].image = [UIImage imageWithData:data];
                [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:responder] send];
            }
        } else {
            [[%c(YTToastResponderEvent) eventWithMessage:[NSString stringWithFormat:LOC(@"%@: %@"), LOC(@"Error"), error.localizedDescription] firstResponder:responder] send];
        }
    }] resume];
}

static void genImageFromLayer(CALayer *layer, UIColor *backgroundColor, void (^completionHandler)(UIImage *)) {
    UIGraphicsBeginImageContextWithOptions(layer.frame.size, NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(context, backgroundColor.CGColor);
    CGContextFillRect(context, CGRectMake(0, 0, layer.frame.size.width, layer.frame.size.height));
    [layer renderInContext:context];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    if (completionHandler) {
        completionHandler(image);
    }
}

%hook ELMContainerNode
%property (nonatomic, strong) NSString *copiedComment;
%property (nonatomic, strong) NSURL *copiedURL;
%end

%hook ASDisplayNode
- (void)setFrame:(CGRect)frame {
    %orig;

    if (ytlBool(@"commentManager") && [[self valueForKey:@"_accessibilityIdentifier"] isEqualToString:@"id.comment.content.label"]) {
        if ([self isKindOfClass:NSClassFromString(@"ASTextNode")]) {
            ASTextNode *textNode = (ASTextNode *)self;

            NSString *comment;
            if ([textNode respondsToSelector:@selector(attributedText)]) {
                if (textNode.attributedText) comment = textNode.attributedText.string;
            }

            NSMutableArray *allObjects = self.supernodes.allObjects;
            for (ELMContainerNode *containerNode in allObjects) {
                if ([containerNode.description containsString:@"id.ui.comment_cell"] && comment) {
                    containerNode.copiedComment = comment;
                    break;
                }
            }
        }
    }

    if (ytlBool(@"postManager") && [self isKindOfClass:NSClassFromString(@"ELMExpandableTextNode")]) {
        ELMExpandableTextNode *expandableTextNode = (ELMExpandableTextNode *)self;

        if ([expandableTextNode.currentTextNode isKindOfClass:NSClassFromString(@"ASTextNode")]) {
            ASTextNode *textNode = (ASTextNode *)expandableTextNode.currentTextNode;

            NSString *text;
            if ([textNode respondsToSelector:@selector(attributedText)]) {
                if (textNode.attributedText) text = textNode.attributedText.string;
            }

            NSMutableArray *allObjects = self.supernodes.allObjects;
            for (ELMContainerNode *containerNode in allObjects) {
                if ([containerNode.description containsString:@"id.ui.backstage.original_post"] && text) {
                    containerNode.copiedComment = text;
                    break;
                }
            }
        }
    }
}
%end

%hook YTImageZoomNode
- (BOOL)gestureRecognizer:(id)arg1 shouldRecognizeSimultaneouslyWithGestureRecognizer:(id)arg2 {
    BOOL isImageLoaded = [self valueForKey:@"_didLoadImage"];
    if (ytlBool(@"postManager") && isImageLoaded) {
        ASDisplayNode *displayNode = (ASDisplayNode *)self;
        ASNetworkImageNode *imageNode = (ASNetworkImageNode *)self;
        NSURL *URL = imageNode.URL;

        NSMutableArray *allObjects = displayNode.supernodes.allObjects;
        for (ELMContainerNode *containerNode in allObjects) {
            if ([containerNode.description containsString:@"id.ui.backstage.original_post"]) {
                containerNode.copiedURL = URL;
                break;
            }
        }
    }

    return %orig;
}
%end

%hook _ASDisplayView
- (void)setKeepalive_node:(id)arg1 {
    %orig;

    NSArray *gesturesInfo = @[
        @{@"selector": @"postManager:", @"text": @"id.ui.backstage.original_post", @"key": @(ytlBool(@"postManager"))},
        @{@"selector": @"savePFP:", @"text": @"ELMImageNode-View", @"key": @(ytlBool(@"saveProfilePhoto"))},
        @{@"selector": @"commentManager:", @"text": @"id.ui.comment_cell", @"key": @(ytlBool(@"commentManager"))}
    ];

    for (NSDictionary *gestureInfo in gesturesInfo) {
        SEL selector = NSSelectorFromString(gestureInfo[@"selector"]);

        if ([gestureInfo[@"key"] boolValue] && [[self description] containsString:gestureInfo[@"text"]]) {
            UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:selector];
            longPress.minimumPressDuration = 0.3;
            [self addGestureRecognizer:longPress];
            break;
        }
    }
}

%new
- (void)savePFP:(UILongPressGestureRecognizer *)sender {
    if (sender.state == UIGestureRecognizerStateBegan) {

        ASNetworkImageNode *imageNode = (ASNetworkImageNode *)self.keepalive_node;
        NSString *URLString = imageNode.URL.absoluteString;
        if (URLString) {
            NSRange sizeRange = [URLString rangeOfString:@"=s"];
            if (sizeRange.location != NSNotFound) {
                NSRange dashRange = [URLString rangeOfString:@"-" options:0 range:NSMakeRange(sizeRange.location, URLString.length - sizeRange.location)];
                if (dashRange.location != NSNotFound) {
                    NSString *newURLString = [URLString stringByReplacingCharactersInRange:NSMakeRange(sizeRange.location + 2, dashRange.location - sizeRange.location - 2) withString:@"1024"];
                    NSURL *PFPURL = [NSURL URLWithString:newURLString];

                    UIImage *image = [UIImage imageWithData:[NSData dataWithContentsOfURL:PFPURL]];
                    if (image) {
                        YTDefaultSheetController *sheetController = [%c(YTDefaultSheetController) sheetControllerWithParentResponder:nil];
    
                        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"SaveProfilePicture") iconImage:YTImageNamed(@"yt_outline_image_24pt") style:0 handler:^ {
                            UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil);

                            [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Saved") firstResponder:self.keepalive_node.closestViewController] send];
                        }]];

                        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyProfilePicture") iconImage:YTImageNamed(@"yt_outline_library_image_24pt") style:0 handler:^ {
                            [UIPasteboard generalPasteboard].image = image;
                            [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:self.keepalive_node.closestViewController] send];
                        }]];

                        [sheetController presentFromViewController:self.keepalive_node.closestViewController animated:YES completion:nil];
                    }
                }
            }
        }
    }
}

%new
- (void)postManager:(UILongPressGestureRecognizer *)sender {
    if (sender.state == UIGestureRecognizerStateBegan) {
        ELMContainerNode *nodeForLayer = (ELMContainerNode *)self.keepalive_node.yogaChildren[0];
        ELMContainerNode *containerNode = (ELMContainerNode *)self.keepalive_node;
        NSString *text = containerNode.copiedComment;
        NSURL *URL = containerNode.copiedURL;
        CALayer *layer = nodeForLayer.layer;
        UIColor *backgroundColor = containerNode.closestViewController.view.backgroundColor;

        YTDefaultSheetController *sheetController = [%c(YTDefaultSheetController) sheetControllerWithParentResponder:nil];
        
        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyPostText") iconImage:YTImageNamed(@"yt_outline_message_bubble_right_24pt") style:0 handler:^ {
            if (text) {
                [UIPasteboard generalPasteboard].string = text;
                [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:containerNode.closestViewController] send];
            }
        }]];

        if (URL) {
            [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"SaveCurrentImage") iconImage:YTImageNamed(@"yt_outline_image_24pt") style:0 handler:^ {
                downloadImageFromURL(containerNode.closestViewController, URL, YES);
            }]];

            [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyCurrentImage") iconImage:YTImageNamed(@"yt_outline_library_image_24pt") style:0 handler:^ {
                downloadImageFromURL(containerNode.closestViewController, URL, NO);
            }]];
        }

        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"SavePostAsImage") titleColor:[UIColor colorWithRed:0.75 green:0.50 blue:0.90 alpha:1.0] iconImage:YTImageNamed(@"yt_outline_image_24pt") iconColor:[UIColor colorWithRed:0.75 green:0.50 blue:0.90 alpha:1.0] disableAutomaticButtonColor:YES accessibilityIdentifier:nil handler:^ {
            genImageFromLayer(layer, backgroundColor, ^(UIImage *image) {
                [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                    PHAssetCreationRequest *request = [PHAssetCreationRequest creationRequestForAssetFromImage:image];
                    request.creationDate = [NSDate date];
                } completionHandler:^(BOOL success, NSError *error) {
                    NSString *message = success ? LOC(@"Saved") : [NSString stringWithFormat:LOC(@"%@: %@"), LOC(@"Error"), error.localizedDescription];
                    [[%c(YTToastResponderEvent) eventWithMessage:message firstResponder:containerNode.closestViewController] send];
                }];
            });
        }]];

        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyPostAsImage") titleColor:[UIColor colorWithRed:0.75 green:0.50 blue:0.90 alpha:1.0] iconImage:YTImageNamed(@"yt_outline_library_image_24pt") iconColor:[UIColor colorWithRed:0.75 green:0.50 blue:0.90 alpha:1.0] disableAutomaticButtonColor:YES accessibilityIdentifier:nil handler:^ {
            genImageFromLayer(layer, backgroundColor, ^(UIImage *image) {
                [UIPasteboard generalPasteboard].image = image;
                [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:containerNode.closestViewController] send];
            });
        }]];

        [sheetController presentFromViewController:containerNode.closestViewController animated:YES completion:nil];
    }
}

%new
- (void)commentManager:(UILongPressGestureRecognizer *)sender {
    if (sender.state == UIGestureRecognizerStateBegan) {
        ELMContainerNode *containerNode = (ELMContainerNode *)self.keepalive_node;
        NSString *comment = containerNode.copiedComment;

        CALayer *layer = self.layer;
        UIColor *backgroundColor = containerNode.closestViewController.view.backgroundColor;

        YTDefaultSheetController *sheetController = [%c(YTDefaultSheetController) sheetControllerWithParentResponder:nil];

        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyCommentText") iconImage:YTImageNamed(@"yt_outline_message_bubble_right_24pt") style:0 handler:^ {
            if (comment) {
                [UIPasteboard generalPasteboard].string = comment;
                [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:containerNode.closestViewController] send];
            }
        }]];

        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"SaveCommentAsImage") iconImage:YTImageNamed(@"yt_outline_image_24pt") style:0 handler:^ {
            genImageFromLayer(layer, backgroundColor, ^(UIImage *image) {
                [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                    PHAssetCreationRequest *request = [PHAssetCreationRequest creationRequestForAssetFromImage:image];
                    request.creationDate = [NSDate date];
                } completionHandler:^(BOOL success, NSError *error) {
                    NSString *message = success ? LOC(@"Saved") : [NSString stringWithFormat:LOC(@"%@: %@"), LOC(@"Error"), error.localizedDescription];
                    [[%c(YTToastResponderEvent) eventWithMessage:message firstResponder:containerNode.closestViewController] send];
                }];
            });
        }]];

        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyCommentAsImage") iconImage:YTImageNamed(@"yt_outline_library_image_24pt") style:0 handler:^ {
            genImageFromLayer(layer, backgroundColor, ^(UIImage *image) {
                [UIPasteboard generalPasteboard].image = image;
                [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:containerNode.closestViewController] send];
            });
        }]];

        [sheetController presentFromViewController:containerNode.closestViewController animated:YES completion:nil];
    }
}
%end

// Remove Tabs
%hook YTPivotBarView
- (void)setRenderer:(YTIPivotBarRenderer *)renderer {
    NSMutableArray <YTIPivotBarSupportedRenderers *> *items = [renderer itemsArray];
    if (!items) return %orig;

    NSDictionary *identifiersToRemove = @{
        @"FEshorts": @[@(ytlBool(@"removeShorts")), @(ytlBool(@"reExplore"))],
        @"FEsubscriptions": @[@(ytlBool(@"removeSubscriptions"))],
        @"FEuploads": @[@(ytlBool(@"removeUploads"))],
        @"FElibrary": @[@(ytlBool(@"removeLibrary"))]
    };

    for (NSString *identifier in identifiersToRemove) {
        NSArray *removeValues = identifiersToRemove[identifier];
        BOOL shouldRemoveItem = [removeValues containsObject:@(YES)];

        NSUInteger index = [items indexOfObjectPassingTest:^BOOL(YTIPivotBarSupportedRenderers *renderer, NSUInteger idx, BOOL *stop) {
            if ([identifier isEqualToString:@"FEuploads"]) {
                return shouldRemoveItem && [[[renderer pivotBarIconOnlyItemRenderer] pivotIdentifier] isEqualToString:identifier];
            } else {
                return shouldRemoveItem && [[[renderer pivotBarItemRenderer] pivotIdentifier] isEqualToString:identifier];
            }
        }];

        if (index != NSNotFound) {
            [items removeObjectAtIndex:index];
        }
    }
    
    NSUInteger exploreIndex = [items indexOfObjectPassingTest:^BOOL(YTIPivotBarSupportedRenderers *renderers, NSUInteger idx, BOOL *stop) {
        return [[[renderers pivotBarItemRenderer] pivotIdentifier] isEqualToString:[%c(YTIBrowseRequest) browseIDForExploreTab]];
    }];

    if (exploreIndex == NSNotFound && (ytlBool(@"reExplore") || ytlBool(@"addExplore"))) {
        YTIPivotBarSupportedRenderers *exploreTab = [%c(YTIPivotBarRenderer) pivotSupportedRenderersWithBrowseId:[%c(YTIBrowseRequest) browseIDForExploreTab] title:LOC(@"Explore") iconType:292];
        if (exploreTab) [items insertObject:exploreTab atIndex:MIN((NSUInteger)1, items.count)];
    }

    %orig;
}
%end

// Hide Tab Bar Indicators
%hook YTPivotBarIndicatorView
- (void)setFillColor:(id)arg1 { %orig(ytlBool(@"removeIndicators") ? [UIColor clearColor] : arg1); }
- (void)setBorderColor:(id)arg1 { %orig(ytlBool(@"removeIndicators") ? [UIColor clearColor] : arg1); }
%end

// Hide Tab Labels
%hook YTPivotBarItemView
- (void)setRenderer:(YTIPivotBarRenderer *)renderer {
    %orig;

    if (ytlBool(@"removeLabels")) {
        [self.navigationButton setTitle:@"" forState:UIControlStateNormal];
        [self.navigationButton setSizeWithPaddingAndInsets:NO];
    }

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(manageTab:)];
    longPress.minimumPressDuration = 0.3;
    if ([self.renderer.pivotIdentifier isEqualToString:@"FEwhat_to_watch"]) [self addGestureRecognizer:longPress];
}

%new
- (void)manageTab:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        ytlBool(@"removeLibrary") ? ytlSetBool(NO, @"removeLibrary") : ytlSetBool(YES, @"removeLibrary");
        [[[%c(YTHeaderContentComboViewController) alloc] init] refreshPivotBar];
        [[%c(YTToastResponderEvent) eventWithMessage:ytlBool(@"removeLibrary") ? LOC(@"LibraryRemoved") : LOC(@"LibraryAdded") firstResponder:self.delegate] send];
    }
}
%end

// Startup Tab
BOOL isTabSelected = NO;
%hook YTPivotBarViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;

    if (!isTabSelected && !ytlBool(@"shortsOnlyMode")) {
        NSArray *pivotIdentifiers = @[@"FEwhat_to_watch", @"FEexplore", @"FEshorts", @"FEsubscriptions", @"FElibrary"];
        [self selectItemWithPivotIdentifier:pivotIdentifiers[ytlIndex(@"pivotIndex", pivotIdentifiers.count, 0)]];
        isTabSelected = YES;
    }

    if (ytlBool(@"shortsOnlyMode")) {
        [self selectItemWithPivotIdentifier:@"FEshorts"];
        [self.parentViewController hidePivotBar];
    }
}
%end

%hook YTAppViewController
- (void)showPivotBar {
    if (!ytlBool(@"shortsOnlyMode")) {
        %orig;

        isOverlayShown = YES;
    }
}
%end

%hook YTReelWatchRootViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;

    if (ytlBool(@"shortsOnlyMode")) {
        [self.navigationController.parentViewController hidePivotBar];
    }
}
%end

%hook YTEngagementPanelView
- (void)layoutSubviews {
    %orig;

    if (ytlBool(@"copyVideoInfo") && [self.panelIdentifier.identifierString isEqualToString:@"video-description-ep-identifier"]) {
        YTQTMButton *copyInfoButton = [%c(YTQTMButton) iconButton];
        copyInfoButton.accessibilityLabel = LOC(@"CopyVideoInfo");
        [copyInfoButton setTag:999];
        [copyInfoButton enableNewTouchFeedback];
        [copyInfoButton setImage:YTImageNamed(@"yt_outline_copy_24pt") forState:UIControlStateNormal];
        [copyInfoButton setTintColor:[UIColor labelColor]];
        [copyInfoButton setTranslatesAutoresizingMaskIntoConstraints:false];
        [copyInfoButton addTarget:self action:@selector(didTapCopyInfoButton:) forControlEvents:UIControlEventTouchUpInside];

        if (self.headerView && ![self.headerView viewWithTag:999]) {
            [self.headerView addSubview:copyInfoButton];

            [NSLayoutConstraint activateConstraints:@[
                [copyInfoButton.trailingAnchor constraintEqualToAnchor:self.headerView.trailingAnchor constant:-48],
                [copyInfoButton.centerYAnchor constraintEqualToAnchor:self.headerView.centerYAnchor],
                [copyInfoButton.widthAnchor constraintEqualToConstant:40.0],
                [copyInfoButton.heightAnchor constraintEqualToConstant:40.0],
            ]];
        }
    }
}

%new
- (void)didTapCopyInfoButton:(UIButton *)sender {
    YTPlayerViewController *playerVC = self.resizeDelegate.parentViewController.parentViewController.parentViewController.playerViewController;
    id data = [watchResponseSourcesForVideo(playerVC, playerVC.contentVideoID) firstObject];
    id details = YTLMediaObjectProperty(data, @selector(videoDetails));
    NSString *title = YTLMediaObjectProperty(details, @selector(title));
    NSString *shortDescription = YTLMediaObjectProperty(details, @selector(shortDescription));
    if (!title && !shortDescription) return;

    YTDefaultSheetController *sheetController = [%c(YTDefaultSheetController) sheetControllerWithParentResponder:nil];

    [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyTitle") iconImage:YTImageNamed(@"yt_outline_text_box_24pt") style:0 handler:^ {
        [UIPasteboard generalPasteboard].string = title;
        [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:self.resizeDelegate] send];
    }]];

    [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyDescription") iconImage:YTImageNamed(@"yt_outline_message_bubble_right_24pt") style:0 handler:^ {
        [UIPasteboard generalPasteboard].string = shortDescription;
        [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:self.resizeDelegate] send];
    }]];

    [sheetController presentFromViewController:self.resizeDelegate animated:YES completion:nil];
}
%end

CGFloat rateBeforeSpeedmaster = 1.0;

static void manageSpeedmasterYTLite(UILongPressGestureRecognizer *gesture, YTMainAppVideoPlayerOverlayViewController *delegate, YTInlinePlayerScrubUserEducationView *edu) {
    NSArray *speedLabels = @[@0, @2.0, @0.25, @0.5, @0.75, @1.0, @1.25, @1.5, @1.75, @2.0, @3.0, @4.0, @5.0];
    NSNumber *speed = speedLabels[ytlIndex(@"speedIndex", speedLabels.count, 1)];

    YTLabel *label = [edu valueForKey:@"_userEducationLabel"];
    edu.labelType = 1;
    [label setValue:[NSString stringWithFormat:@"%@: %@×", LOC(@"PlaybackSpeed"), speed] forKey:@"text"];

    if (gesture.state == UIGestureRecognizerStateBegan) {
        rateBeforeSpeedmaster = delegate.currentPlaybackRate;
        [delegate setPlaybackRate:speed.floatValue];
        [edu setVisible:YES];
    }

    else if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled) {
        [delegate setPlaybackRate:rateBeforeSpeedmaster];
        [edu setVisible:NO];
    }
}

%hook YTMainAppVideoPlayerOverlayView
- (void)setSeekAnywherePanGestureRecognizer:(id)arg1 {
    if (ytlInt(@"speedIndex") == 0) return %orig;

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(speedmasterYtLite:)];
    longPress.minimumPressDuration = 0.3;
    if (ytlInt(@"speedIndex") != 0) [self addGestureRecognizer:longPress];
}

%new
- (void)speedmasterYtLite:(UILongPressGestureRecognizer *)gesture {
    YTInlinePlayerScrubUserEducationView *edu = self.scrubUserEducationView;
    manageSpeedmasterYTLite(gesture, self.delegate, edu);
}
%end

%hook YTSpeedmasterController
- (void)speedmasterDidLongPressWithRecognizer:(UILongPressGestureRecognizer *)gesture {
    if (ytlInt(@"speedIndex") == 0) return;
    if (ytlInt(@"speedIndex") == 1) return %orig;

    YTMainAppVideoPlayerOverlayViewController *delegate = [self valueForKey:@"_delegate"];
    YTInlinePlayerScrubUserEducationView *edu = (YTInlinePlayerScrubUserEducationView *)delegate.videoPlayerOverlayView.scrubUserEducationView;
    manageSpeedmasterYTLite(gesture, delegate, edu);
}
%end

// Disable Right-To-Left Formatting
%hook NSParagraphStyle
+ (NSWritingDirection)defaultWritingDirectionForLanguage:(id)lang { return ytlBool(@"disableRTL") ? NSWritingDirectionLeftToRight : %orig; }
+ (NSWritingDirection)_defaultWritingDirection { return ytlBool(@"disableRTL") ? NSWritingDirectionLeftToRight : %orig; }
%end

// Fix Albums For Russian Users
static NSURL *newCoverURL(NSURL *originalURL) {
    NSString *host = originalURL.host;
    if (!host || !ytlBool(@"fixAlbums")) return originalURL;

    NSDictionary <NSString *, NSString *> *hostsToReplace = @{
        @"yt3.ggpht.com": @"yt4.ggpht.com",
        @"yt3.googleusercontent.com": @"yt4.googleusercontent.com",
    };

    NSString *replacement = hostsToReplace[host];
    if (replacement) {
        NSURLComponents *components = [NSURLComponents componentsWithURL:originalURL resolvingAgainstBaseURL:NO];
        components.host = replacement;
        return components.URL ?: originalURL;
    }
    return originalURL;
}

%hook YTImageSelectionStrategyImageURLs
- (id)initWithSelectedImageURL:(NSURL *)selectedImageURL updatedImageURL:(NSURL *)updatedImageURL {
    return %orig(newCoverURL(selectedImageURL), newCoverURL(updatedImageURL));
}
%end

// %hook ELMImageDownloader
// - (id)downloadImageWithURL:(id)arg1 targetSize:(CGSize)arg2 callbackQueue:(id)arg3 downloadProgress:(id)arg4 completion:(id)arg5 {
//     return %orig(newCoverURL(arg1), arg2, arg3, arg4, arg5);
// }
// %end

%group YTLDownloadPlaybackResponse
%hook YTMainAppVideoPlayerOverlayViewController
- (void)setPlayerResponse:(id)response CPN:(id)cpn loading:(BOOL)loading {
    objc_setAssociatedObject(self, &watchPlaybackResponseKey, response, OBJC_ASSOCIATION_RETAIN);
    %orig;
}
%end
%end

%ctor {
    %init;
    if ([%c(YTMainAppVideoPlayerOverlayViewController) instancesRespondToSelector:@selector(setPlayerResponse:CPN:loading:)]) {
        %init(YTLDownloadPlaybackResponse);
    }
    if ([%c(GOOHUDMessage) instancesRespondToSelector:@selector(duration)] &&
        [%c(GOOHUDMessage) instancesRespondToSelector:@selector(category)]) {
        %init(YTLDownloadProgressToast);
    }
    if ([%c(HAMDataLoadRequest) instancesRespondToSelector:@selector(buildURLRequest)]) {
        %init(YTLDownloadSABRRequest);
    }
    if (ytlBool(@"shortsOnlyMode") && (ytlBool(@"removeShorts") || ytlBool(@"reExplore"))) {
        ytlSetBool(NO, @"removeShorts");
        ytlSetBool(NO, @"reExplore");
    }

    if (!ytlBool(@"advancedMode") && !ytlBool(@"advancedModeReminder")) {
        ytlSetBool(YES, @"advancedModeReminder");

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            YTAlertView *alertView = [%c(YTAlertView) confirmationDialogWithAction:^{
                ytlSetBool(YES, @"advancedMode");
            }
            actionTitle:LOC(@"Yes")
            cancelTitle:LOC(@"No")];
            alertView.title = @"Noctessia Tube";
            alertView.subtitle = [NSString stringWithFormat:LOC(@"AdvancedModeReminder"), @"Noctessia Tube", LOC(@"Version"), LOC(@"Advanced")];
            [alertView show];
        });
    }
}
