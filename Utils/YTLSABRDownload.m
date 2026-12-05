#import "YTLMediaFeatures.h"
#import <AVFoundation/AVFoundation.h>

// Wire fields follow the VideoPlaybackAbrRequest and UMP schemas documented by googlevideo.
typedef struct {
    uint64_t number;
    unsigned wire;
    uint64_t value;
    NSRange payload;
    NSRange encoded;
} YTLProtoField;

static BOOL YTLReadProtoVarint(const uint8_t *bytes, NSUInteger length, NSUInteger *offset, uint64_t *value) {
    *value = 0;
    for (unsigned shift = 0; shift <= 63 && *offset < length; shift += 7) {
        uint8_t byte = bytes[(*offset)++];
        if (shift == 63 && byte > 1) return NO;
        *value |= (uint64_t)(byte & 127) << shift;
        if (!(byte & 128)) return YES;
    }
    return NO;
}

static BOOL YTLReadProtoField(NSData *message, NSUInteger *offset, YTLProtoField *field) {
    NSUInteger start = *offset;
    uint64_t key;
    if (!YTLReadProtoVarint(message.bytes, message.length, offset, &key) || key < 8) return NO;
    *field = (YTLProtoField){ .number = key >> 3, .wire = key & 7 };
    uint64_t size = 0;
    switch (field->wire) {
        case 0: if (!YTLReadProtoVarint(message.bytes, message.length, offset, &field->value)) return NO; break;
        case 1: size = 8; break;
        case 2: if (!YTLReadProtoVarint(message.bytes, message.length, offset, &size)) return NO; break;
        case 5: size = 4; break;
        default: return NO;
    }
    if (size > message.length - *offset) return NO;
    field->payload = NSMakeRange(*offset, (NSUInteger)size);
    *offset += (NSUInteger)size;
    field->encoded = NSMakeRange(start, *offset - start);
    return YES;
}

static NSArray<NSData *> *YTLProtoMessages(NSData *message, uint64_t number) {
    NSMutableArray *values = [NSMutableArray array];
    NSUInteger offset = 0;
    YTLProtoField field;
    while (offset < message.length) {
        if (!YTLReadProtoField(message, &offset, &field)) return nil;
        if (field.number == number && field.wire == 2) [values addObject:[message subdataWithRange:field.payload]];
    }
    return values;
}

static NSData *YTLProtoMessage(NSData *message, uint64_t number) {
    return YTLProtoMessages(message, number).lastObject;
}

static NSString *YTLProtoString(NSData *message, uint64_t number) {
    NSData *value = YTLProtoMessage(message, number);
    return value.length ? [[NSString alloc] initWithData:value encoding:NSUTF8StringEncoding] : nil;
}

static NSNumber *YTLProtoNumber(NSData *message, uint64_t number) {
    NSUInteger offset = 0;
    YTLProtoField field;
    while (offset < message.length && YTLReadProtoField(message, &offset, &field)) {
        if (field.number == number && field.wire == 0) return @(field.value);
    }
    return nil;
}

static uint64_t YTLProtoUInt(NSData *message, uint64_t number) {
    return YTLProtoNumber(message, number).unsignedLongLongValue;
}

static void YTLWriteVarint(NSMutableData *data, uint64_t value) {
    while (value >= 128) {
        uint8_t byte = (value & 127) | 128;
        [data appendBytes:&byte length:1];
        value >>= 7;
    }
    uint8_t byte = (uint8_t)value;
    [data appendBytes:&byte length:1];
}

static void YTLWriteNumber(NSMutableData *data, uint64_t number, uint64_t value) {
    YTLWriteVarint(data, number << 3);
    YTLWriteVarint(data, value);
}

static void YTLWriteMessage(NSMutableData *data, uint64_t number, NSData *value) {
    if (!value) return;
    YTLWriteVarint(data, (number << 3) | 2);
    YTLWriteVarint(data, value.length);
    [data appendData:value];
}

static NSMutableData *YTLProtoWithoutFields(NSData *source, NSIndexSet *removed) {
    NSMutableData *result = [NSMutableData data];
    NSUInteger offset = 0;
    YTLProtoField field;
    while (offset < source.length) {
        if (!YTLReadProtoField(source, &offset, &field)) return nil;
        if (![removed containsIndex:(NSUInteger)field.number]) [result appendData:[source subdataWithRange:field.encoded]];
    }
    return result;
}

static BOOL YTLSABRMediaURL(NSURL *url) {
    NSString *host = url.host.lowercaseString;
    return [url.scheme.lowercaseString isEqualToString:@"https"] && !url.user && !url.password &&
        (!url.port || url.port.integerValue == 443) &&
        ([host isEqualToString:@"googlevideo.com"] || [host hasSuffix:@".googlevideo.com"]) &&
        [url.path.lastPathComponent isEqualToString:@"videoplayback"];
}

static NSString *YTLSABRQuery(NSURL *url, NSString *key) {
    if (![url isKindOfClass:NSURL.class]) return nil;
    for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems) {
        if ([item.name isEqualToString:key]) return item.value;
    }
    return nil;
}

static NSCache<NSString *, NSURLRequest *> *YTLSABRRequests(void) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 16;
    });
    return cache;
}

void YTLRememberSABRRequest(NSURLRequest *request, NSData *plainBody) {
    NSURL *url = request.URL;
    if (![request.HTTPMethod isEqualToString:@"POST"] || !YTLSABRMediaURL(url) ||
        ![plainBody isKindOfClass:NSData.class] || !plainBody.length || plainBody.length > 512 * 1024) return;
    if (!YTLProtoMessage(plainBody, 1).length || !YTLProtoMessage(plainBody, 5).length) return;
    NSString *nonce = YTLSABRQuery(url, @"cpn");
    NSString *resource = YTLSABRQuery(url, @"id");
    if (!nonce.length && !resource.length) return;

    NSMutableURLRequest *copy = [NSMutableURLRequest requestWithURL:url];
    copy.HTTPMethod = @"POST";
    copy.HTTPBody = plainBody;
    [copy setValue:[request valueForHTTPHeaderField:@"Content-Type"] ?: @"application/x-protobuf" forHTTPHeaderField:@"Content-Type"];
    [copy setValue:[request valueForHTTPHeaderField:@"User-Agent"] forHTTPHeaderField:@"User-Agent"];
    NSCache *cache = YTLSABRRequests();
    if (nonce.length) [cache setObject:[copy copy] forKey:[@"cpn:" stringByAppendingString:nonce]];
    if (resource.length) [cache setObject:[copy copy] forKey:[@"id:" stringByAppendingString:resource]];
}

static BOOL YTLSABRURLExpired(NSURL *url) {
    NSTimeInterval expiry = [YTLSABRQuery(url, @"expire") doubleValue];
    return expiry > 0 && expiry <= NSDate.date.timeIntervalSince1970;
}

NSURLRequest *YTLSABRRequestForVideo(NSArray<NSString *> *playbackNonces, NSArray<NSURL *> *streamURLs) {
    NSCache *cache = YTLSABRRequests();
    for (NSString *nonce in playbackNonces) {
        if (nonce.length == 0) continue;
        NSURLRequest *request = [cache objectForKey:[@"cpn:" stringByAppendingString:nonce]];
        if (request && !YTLSABRURLExpired(request.URL)) return request;
    }
    for (NSURL *url in streamURLs) {
        NSString *resource = YTLSABRQuery(url, @"id");
        if (!resource.length) continue;
        NSURLRequest *request = [cache objectForKey:[@"id:" stringByAppendingString:resource]];
        if (!request || YTLSABRURLExpired(request.URL)) continue;
        NSString *nonce = YTLSABRQuery(request.URL, @"cpn");
        if (nonce.length && playbackNonces.count && ![playbackNonces containsObject:nonce]) continue;
        return request;
    }
    return nil;
}

static NSArray<NSData *> *YTLSABRConfiguredFormats(NSData *body) {
    NSData *config = YTLProtoMessage(body, 5);
    return YTLProtoMessages(YTLProtoMessage(config, 1), 6);
}

static NSData *YTLSABRFormat(NSData *body, NSUInteger field, NSArray<NSNumber *> *compatible) {
    NSArray *preferred = YTLProtoMessages(body, field);
    for (NSData *format in preferred) {
        if ([compatible containsObject:YTLProtoNumber(format, 1) ?: @0]) return format;
    }
    NSArray *formats = YTLSABRConfiguredFormats(body);
    for (NSNumber *itag in compatible) {
        for (NSData *format in formats) {
            if ([itag isEqual:YTLProtoNumber(format, 1)]) return format;
        }
    }
    return nil;
}

// MP4 video formats in automatic-selection order, paired with their quality labels.
static const struct { NSInteger itag; NSInteger height; } YTLSABRVideoFormats[] = {
    {137, 1080}, {136, 720}, {135, 480}, {134, 360}, {133, 240}, {160, 144},
    {299, 1080}, {298, 720}, {266, 2160}, {264, 1440},
    {399, 1080}, {398, 720}, {397, 480}, {396, 360}, {395, 240}, {394, 144},
};

static NSArray<NSNumber *> *YTLSABRVideoItags(NSInteger height) {
    NSMutableArray<NSNumber *> *itags = [NSMutableArray array];
    for (NSUInteger i = 0; i < sizeof(YTLSABRVideoFormats) / sizeof(YTLSABRVideoFormats[0]); i++) {
        if (height == 0 || height == YTLSABRVideoFormats[i].height) [itags addObject:@(YTLSABRVideoFormats[i].itag)];
    }
    return itags;
}

static NSData *YTLSABRAudioFormat(NSData *body) {
    return YTLSABRFormat(body, 16, @[@140, @139, @141]);
}

NSArray<NSNumber *> *YTLSABRDownloadHeights(NSURLRequest *request) {
    NSData *body = request.HTTPBody;
    if (!body.length || !YTLSABRMediaURL(request.URL) || YTLSABRURLExpired(request.URL) || !YTLSABRAudioFormat(body)) return @[];
    NSArray<NSData *> *formats = [(YTLProtoMessages(body, 17) ?: @[]) arrayByAddingObjectsFromArray:YTLSABRConfiguredFormats(body) ?: @[]];
    NSMutableSet<NSNumber *> *itags = [NSMutableSet set];
    for (NSData *format in formats) {
        NSNumber *itag = YTLProtoNumber(format, 1);
        if (itag) [itags addObject:itag];
    }
    NSMutableSet<NSNumber *> *heights = [NSMutableSet set];
    for (NSUInteger i = 0; i < sizeof(YTLSABRVideoFormats) / sizeof(YTLSABRVideoFormats[0]); i++) {
        if ([itags containsObject:@(YTLSABRVideoFormats[i].itag)]) [heights addObject:@(YTLSABRVideoFormats[i].height)];
    }
    return [heights.allObjects sortedArrayUsingSelector:@selector(compare:)];
}

@interface YTLSABRSegment : NSObject
@property (nonatomic) uint64_t sequence;
@property (nonatomic) uint64_t start;
@property (nonatomic) uint64_t duration;
@property (nonatomic) uint64_t length;
@property (nonatomic) BOOL initialization;
@property (nonatomic, strong) NSMutableData *data;
@end
@implementation YTLSABRSegment
@end

@interface YTLSABRTrack : NSObject
@property (nonatomic, strong) NSData *format;
@property (nonatomic, strong) NSURL *file;
@property (nonatomic, strong) NSFileHandle *writer;
@property (nonatomic, copy) NSString *mime;
@property (nonatomic, strong) NSNumber *endSequence;
@property (nonatomic, strong) NSNumber *lastSequence;
@property (nonatomic, strong) NSData *bufferedRange;
@property (nonatomic) uint64_t endTime;
@property (nonatomic) uint64_t position;
@property (nonatomic) BOOL initialized;
@property (nonatomic) BOOL verifiedVideo;
- (BOOL)complete;
- (double)downloadFraction;
@end

@implementation YTLSABRTrack
- (BOOL)complete {
    if (!self.verifiedVideo || !self.initialized || !self.lastSequence || !self.position) return NO;
    return self.endSequence ? [self.lastSequence compare:self.endSequence] != NSOrderedAscending :
        self.endTime && self.position >= self.endTime;
}

- (double)downloadFraction {
    if (self.complete) return 1.0;
    if (self.endTime) return MIN((double)self.position / self.endTime, 1.0);
    uint64_t endSequence = self.endSequence.unsignedLongLongValue;
    return endSequence ? MIN((double)self.lastSequence.unsignedLongLongValue / endSequence, 1.0) : 0.0;
}
@end

static NSData *YTLSABRBufferedRange(YTLSABRTrack *track, YTLSABRSegment *first, YTLSABRSegment *last) {
    uint64_t duration = last.start + last.duration - first.start;
    NSMutableData *timeRange = [NSMutableData data];
    YTLWriteNumber(timeRange, 1, first.start);
    YTLWriteNumber(timeRange, 2, duration);
    YTLWriteNumber(timeRange, 3, 1000);
    NSMutableData *range = [NSMutableData data];
    YTLWriteMessage(range, 1, track.format);
    YTLWriteNumber(range, 2, first.start);
    YTLWriteNumber(range, 3, duration);
    YTLWriteNumber(range, 4, first.sequence);
    YTLWriteNumber(range, 5, last.sequence);
    YTLWriteMessage(range, 6, timeRange);
    return range;
}

static BOOL YTLSABRFlushSegments(YTLSABRTrack *track, NSArray<YTLSABRSegment *> *segments) {
    NSArray<YTLSABRSegment *> *ordered = [segments sortedArrayUsingComparator:^NSComparisonResult(YTLSABRSegment *a, YTLSABRSegment *b) {
        if (a.initialization != b.initialization) return a.initialization ? NSOrderedAscending : NSOrderedDescending;
        return [@(a.sequence) compare:@(b.sequence)];
    }];
    YTLSABRSegment *first = nil, *last = nil;
    for (YTLSABRSegment *segment in ordered) {
        if (segment.initialization) {
            if (track.initialized) continue;
            if (!track.verifiedVideo || ![track.writer writeData:segment.data error:NULL]) return NO;
            track.initialized = YES;
            continue;
        }
        if (track.lastSequence && segment.sequence <= track.lastSequence.unsignedLongLongValue) continue;
        if (!track.initialized || !track.verifiedVideo || !segment.duration ||
            segment.duration > UINT64_MAX - segment.start ||
            (segment.start > track.position && segment.start - track.position > 250) ||
            (track.lastSequence && segment.sequence != track.lastSequence.unsignedLongLongValue + 1) ||
            ![track.writer writeData:segment.data error:NULL]) return NO;
        track.lastSequence = @(segment.sequence);
        track.position = MAX(track.position, segment.start + segment.duration);
        if (!first) first = segment;
        last = segment;
    }
    if (first) track.bufferedRange = YTLSABRBufferedRange(track, first, last);
    return YES;
}

static BOOL YTLReadUMPNumber(const uint8_t *bytes, NSUInteger length, NSUInteger *offset, uint64_t *value) {
    if (*offset >= length) return NO;
    uint8_t prefix = bytes[*offset];
    unsigned size = prefix < 128 ? 1 : prefix < 192 ? 2 : prefix < 224 ? 3 : prefix < 240 ? 4 : 5;
    if (size > length - *offset) return NO;
    unsigned shift = size == 5 ? 0 : 8 - size;
    *value = prefix & ((1U << shift) - 1);
    for (unsigned i = 1; i < size; i++, shift += 8) *value |= (uint64_t)bytes[*offset + i] << shift;
    *offset += size;
    return YES;
}

static uint64_t YTLTimeInMilliseconds(NSData *range, uint64_t field) {
    uint64_t ticks = YTLProtoUInt(range, field), scale = YTLProtoUInt(range, 3);
    return scale && ticks <= UINT64_MAX / 1000 ? ticks * 1000 / scale : 0;
}

static BOOL YTLSABRShouldRetry(NSHTTPURLResponse *response, NSError *error) {
    if (error) {
        if (![error.domain isEqualToString:NSURLErrorDomain]) return NO;
        switch (error.code) {
            case NSURLErrorTimedOut:
            case NSURLErrorCannotFindHost:
            case NSURLErrorCannotConnectToHost:
            case NSURLErrorNetworkConnectionLost:
            case NSURLErrorDNSLookupFailed:
            case NSURLErrorNotConnectedToInternet:
                return YES;
            default:
                return NO;
        }
    }
    switch (response.statusCode) {
        case 408:
        case 500:
        case 502:
        case 503:
        case 504:
            return YES;
        default:
            return NO;
    }
}

@interface YTLSABRDownload : NSObject <NSURLSessionTaskDelegate>
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSURLSessionDownloadTask *task;
@property (nonatomic, strong) AVAssetExportSession *export;
@property (nonatomic, strong) NSURLRequest *templateRequest;
@property (nonatomic, strong) NSURL *nextURL;
@property (nonatomic, strong) NSURL *directory;
@property (nonatomic, strong) NSData *playbackCookie;
@property (nonatomic, copy) NSString *videoID;
@property (nonatomic) NSInteger height;
@property (nonatomic, strong) YTLSABRTrack *video;
@property (nonatomic, strong) YTLSABRTrack *audio;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, copy) YTLVideoDownloadProgress progress;
@property (nonatomic, copy) void (^completion)(NSURL *, NSString *);
@property (nonatomic) NSUInteger requestRetries;
@property (nonatomic) NSUInteger stalledRounds;
@property (nonatomic) NSUInteger nextDelay;
- (void)start;
- (void)finish:(NSURL *)file error:(NSString *)error;
@end

static YTLSABRTrack *YTLSABROpenTrack(NSURL *directory, NSString *filename, NSString *mime, NSData *format) {
    if (!format) return nil;
    YTLSABRTrack *track = [YTLSABRTrack new];
    track.format = format;
    track.mime = mime;
    track.file = [directory URLByAppendingPathComponent:filename];
    if (![NSFileManager.defaultManager createFileAtPath:track.file.path contents:nil attributes:nil]) return nil;
    track.writer = [NSFileHandle fileHandleForWritingToURL:track.file error:NULL];
    return track.writer ? track : nil;
}

@implementation YTLSABRDownload

- (void)start {
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *directory = [files.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    if (![files createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:nil error:NULL]) {
        [self finish:nil error:@"VideoDownloadUnavailable"];
        return;
    }
    self.directory = directory;
    NSData *body = self.templateRequest.HTTPBody;
    self.video = YTLSABROpenTrack(directory, @"video.mp4", @"video/mp4",
        YTLSABRFormat(body, 17, YTLSABRVideoItags(self.height)));
    self.audio = YTLSABROpenTrack(directory, @"audio.m4a", @"audio/mp4", YTLSABRAudioFormat(body));
    if (!self.video || !self.audio) {
        [self finish:nil error:@"VideoSABRNoFormats"];
        return;
    }
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.HTTPCookieStorage = nil;
    config.URLCredentialStorage = nil;
    self.session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:nil];
    self.nextURL = self.templateRequest.URL;
    [self requestNext];
}

- (void)finish:(NSURL *)file error:(NSString *)error {
    if (!self.completion) return;
    [self.task cancel];
    [self.export cancelExport];
    [self.session invalidateAndCancel];
    self.session = nil;
    [self.video.writer closeAndReturnError:NULL];
    [self.audio.writer closeAndReturnError:NULL];
    if (file) {
        [NSFileManager.defaultManager removeItemAtURL:self.video.file error:NULL];
        [NSFileManager.defaultManager removeItemAtURL:self.audio.file error:NULL];
    } else if (self.directory) {
        [NSFileManager.defaultManager removeItemAtURL:self.directory error:NULL];
    }
    void (^completion)(NSURL *, NSString *) = self.completion;
    self.completion = nil;
    dispatch_async(dispatch_get_main_queue(), ^{ completion(file, error); });
}

- (NSData *)requestBody {
    NSData *original = self.templateRequest.HTTPBody;
    NSMutableIndexSet *removed = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(1, 4)];
    [removed addIndexesInRange:NSMakeRange(16, 4)];
    NSMutableData *body = YTLProtoWithoutFields(original, removed);
    NSMutableData *abr = YTLProtoWithoutFields(YTLProtoMessage(original, 1), [NSIndexSet indexSetWithIndex:28]);
    NSData *originalContext = YTLProtoMessage(original, 19);
    NSMutableData *context = YTLProtoWithoutFields(originalContext, [NSIndexSet indexSetWithIndex:3]);
    if (!body || !abr || !context) return nil;
    uint64_t time = self.video.complete ? self.audio.position : self.audio.complete ? self.video.position : MIN(self.video.position, self.audio.position);
    YTLWriteNumber(abr, 28, time);
    YTLWriteMessage(body, 1, abr);
    for (YTLSABRTrack *track in @[self.video, self.audio]) {
        if (track.initialized) YTLWriteMessage(body, 2, track.format);
        YTLWriteMessage(body, 3, track.bufferedRange);
    }
    YTLWriteNumber(body, 4, time);
    YTLWriteMessage(body, 16, self.audio.format);
    YTLWriteMessage(body, 17, self.video.format);
    YTLWriteMessage(context, 3, self.playbackCookie ?: YTLProtoMessage(originalContext, 3));
    YTLWriteMessage(body, 19, context);
    return body;
}

- (void)requestNext {
    if (!self.completion) return;
    if (YTLSABRURLExpired(self.nextURL)) {
        [self finish:nil error:@"VideoSABRSessionUnavailable"];
        return;
    }
    NSMutableURLRequest *request = [self.templateRequest mutableCopy];
    request.URL = self.nextURL;
    request.HTTPBody = [self requestBody];
    if (!request.HTTPBody.length) {
        [self finish:nil error:@"VideoSABRSessionUnavailable"];
        return;
    }
    self.task = [self.session downloadTaskWithRequest:request completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
        BOOL retry = YTLSABRShouldRetry(http, error);
        NSData *body = !error && http.statusCode == 200 && YTLSABRMediaURL(http.URL) && location ?
            [NSData dataWithContentsOfURL:location options:NSDataReadingMappedIfSafe error:NULL] : nil;
        dispatch_async(self.queue, ^{ [self receive:body retry:retry]; });
    }];
    [self.task resume];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler {
    // Protocol redirects are validated against the requested video below.
    completionHandler(nil);
}

- (YTLSABRTrack *)trackForItag:(uint64_t)itag format:(NSData *)format {
    for (YTLSABRTrack *track in @[self.video, self.audio]) {
        if (itag != YTLProtoUInt(track.format, 1)) continue;
        uint64_t revision = YTLProtoUInt(format, 2), expected = YTLProtoUInt(track.format, 2);
        NSString *tags = YTLProtoString(format, 3);
        if (revision && expected && revision != expected) continue;
        if (tags.length && ![tags isEqual:YTLProtoString(track.format, 3)]) continue;
        return track;
    }
    return nil;
}

- (NSString *)ingest:(NSData *)body {
    NSMutableDictionary<NSNumber *, YTLSABRSegment *> *pending = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, YTLSABRTrack *> *owners = [NSMutableDictionary dictionary];
    NSMutableArray *videoSegments = [NSMutableArray array], *audioSegments = [NSMutableArray array];
    const uint8_t *bytes = body.bytes;
    NSUInteger offset = 0;
    self.nextDelay = 0;
    while (offset < body.length) {
        uint64_t type, length;
        if (!YTLReadUMPNumber(bytes, body.length, &offset, &type) ||
            !YTLReadUMPNumber(bytes, body.length, &offset, &length) || length > body.length - offset) return @"VideoSABRIncomplete";
        const uint8_t *payload = bytes + offset;
        offset += (NSUInteger)length;
        if (type == 21 || type == 22) {
            NSUInteger mediaOffset = 0;
            uint64_t headerID;
            if (!YTLReadUMPNumber(payload, (NSUInteger)length, &mediaOffset, &headerID)) return @"VideoSABRIncomplete";
            YTLSABRSegment *segment = pending[@(headerID)];
            if (!segment) continue;
            if (type == 21) {
                [segment.data appendBytes:payload + mediaOffset length:(NSUInteger)length - mediaOffset];
            } else {
                if (!segment.data.length || (segment.length && segment.length != segment.data.length)) return @"VideoSABRIncomplete";
                NSMutableArray *segments = owners[@(headerID)] == self.video ? videoSegments : audioSegments;
                [segments addObject:segment];
                [pending removeObjectForKey:@(headerID)];
                [owners removeObjectForKey:@(headerID)];
            }
            continue;
        }
        NSData *message = [NSData dataWithBytesNoCopy:(void *)payload length:(NSUInteger)length freeWhenDone:NO];
        if (type == 20) {
            NSData *format = YTLProtoMessage(message, 13);
            uint64_t itag = YTLProtoUInt(message, 3) ?: YTLProtoUInt(format, 1);
            YTLSABRTrack *track = [self trackForItag:itag format:format];
            if (!track) continue;
            NSString *video = YTLProtoString(message, 2);
            if (video.length && ![video isEqual:self.videoID]) return @"VideoSABRSessionUnavailable";
            if (video.length) track.verifiedVideo = YES;
            NSNumber *headerID = YTLProtoNumber(message, 1);
            if (!headerID || pending[headerID] || YTLProtoUInt(message, 7) || YTLProtoUInt(message, 17)) return @"VideoSABRIncomplete";
            YTLSABRSegment *segment = [YTLSABRSegment new];
            segment.sequence = YTLProtoUInt(message, 9);
            segment.initialization = YTLProtoUInt(message, 8) != 0;
            NSData *timeRange = YTLProtoMessage(message, 15);
            segment.start = YTLProtoNumber(message, 11) ? YTLProtoUInt(message, 11) : YTLTimeInMilliseconds(timeRange, 1);
            segment.duration = YTLProtoUInt(message, 12) ?: YTLTimeInMilliseconds(timeRange, 2);
            segment.length = YTLProtoUInt(message, 14);
            segment.data = [NSMutableData data];
            pending[headerID] = segment;
            owners[headerID] = track;
        } else if (type == 42) {
            NSData *format = YTLProtoMessage(message, 2);
            YTLSABRTrack *track = [self trackForItag:YTLProtoUInt(format, 1) format:format];
            if (!track) continue;
            NSString *video = YTLProtoString(message, 1), *mime = YTLProtoString(message, 5);
            if (video.length && ![video isEqual:self.videoID]) return @"VideoSABRSessionUnavailable";
            if (mime.length && ![[mime componentsSeparatedByString:@";"].firstObject isEqual:track.mime]) return @"VideoSABRNoFormats";
            if (video.length) track.verifiedVideo = YES;
            track.endSequence = YTLProtoNumber(message, 4) ?: track.endSequence;
            track.endTime = YTLProtoUInt(message, 3) ?: track.endTime;
        } else if (type == 35) {
            self.playbackCookie = YTLProtoMessage(message, 7) ?: self.playbackCookie;
            self.nextDelay = (NSUInteger)MIN(YTLProtoUInt(message, 4), 15000);
        } else if (type == 43) {
            NSString *redirect = YTLProtoString(message, 1);
            NSURL *url = redirect.length ? [NSURL URLWithString:redirect] : nil;
            if (!YTLSABRMediaURL(url)) return @"VideoSABRSessionUnavailable";
            self.nextURL = url;
        } else if (type == 46 || (type == 58 && YTLProtoUInt(message, 1) >= 2)) {
            return @"VideoSABRSessionUnavailable";
        } else if (type == 44) {
            return @"VideoSABRIncomplete";
        }
    }
    if (pending.count || !YTLSABRFlushSegments(self.video, videoSegments) || !YTLSABRFlushSegments(self.audio, audioSegments)) {
        return @"VideoSABRIncomplete";
    }
    return nil;
}

- (void)receive:(NSData *)body retry:(BOOL)retry {
    if (!self.completion) return;
    self.task = nil;
    if (retry) {
        if (self.requestRetries == 3) {
            [self finish:nil error:@"VideoSABRNetworkFailed"];
            return;
        }
        // Preserve both tracks and retry the same round before advancing the playback position.
        int64_t delay = (int64_t)NSEC_PER_SEC << self.requestRetries;
        self.requestRetries++;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay), self.queue, ^{ [self requestNext]; });
        return;
    }
    self.requestRetries = 0;
    uint64_t previousVideo = self.video.position, previousAudio = self.audio.position;
    NSString *error = body.length ? [self ingest:body] : @"VideoSABRSessionUnavailable";
    if (error) {
        [self finish:nil error:error];
        return;
    }
    YTLVideoDownloadProgress progress = self.progress;
    if (progress) {
        double fraction = MIN(self.video.downloadFraction, self.audio.downloadFraction);
        dispatch_async(dispatch_get_main_queue(), ^{ progress(fraction); });
    }
    if (self.video.complete && self.audio.complete) {
        [self.video.writer closeAndReturnError:NULL];
        [self.audio.writer closeAndReturnError:NULL];
        NSURL *output = [self.directory URLByAppendingPathComponent:[NSString stringWithFormat:@"YouTube-%@.mp4", self.videoID]];
        // Fragmented inputs can report a longer duration than the verified media segments.
        uint64_t end = self.video.endTime ? MIN(self.video.position, self.video.endTime) : self.video.position;
        CMTime maximumDuration = CMTimeMake((int64_t)MIN(end, INT64_MAX), 1000);
        self.export = YTLCreateMP4Export(self.video.file, self.audio.file, output, maximumDuration);
        if (!self.export) {
            [self finish:nil error:@"VideoDownloadUnavailable"];
            return;
        }
        [self.export exportAsynchronouslyWithCompletionHandler:^{
            dispatch_async(self.queue, ^{
                BOOL saved = self.export.status == AVAssetExportSessionStatusCompleted;
                self.export = nil;
                [self finish:saved ? output : nil error:saved ? nil : @"VideoDownloadUnavailable"];
            });
        }];
        return;
    }
    self.stalledRounds = previousVideo == self.video.position && previousAudio == self.audio.position ? self.stalledRounds + 1 : 0;
    if (self.stalledRounds == 5) {
        [self finish:nil error:@"VideoSABRIncomplete"];
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)self.nextDelay * NSEC_PER_MSEC), self.queue, ^{ [self requestNext]; });
}
@end

dispatch_block_t YTLStartSABRDownload(NSURLRequest *request, NSString *videoID, NSInteger height, YTLVideoDownloadProgress progress,
                                      void (^completion)(NSURL *, NSString *)) {
    YTLSABRDownload *job = [YTLSABRDownload new];
    job.queue = dispatch_queue_create("com.dvntm.ytlite.sabr-download", DISPATCH_QUEUE_SERIAL);
    job.templateRequest = request;
    job.videoID = videoID;
    job.height = height;
    job.progress = progress;
    job.completion = completion;
    dispatch_async(job.queue, ^{ [job start]; });
    __weak YTLSABRDownload *active = job;
    return ^{
        YTLSABRDownload *current = active;
        if (current) dispatch_async(current.queue, ^{ [current finish:nil error:nil]; });
    };
}
