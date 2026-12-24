#import "Reader.h"
#import "PDFRename.h"
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static const NSUInteger FrameBudget = 48 * 1024 * 1024;

static NSError *Problem(NSString *reason) {
    return [NSError errorWithDomain:@"com.welshofer.hemoglobin" code:1
                           userInfo:@{NSLocalizedDescriptionKey: reason}];
}

// Only the parent still exists under the same name after a move. Standardizing
// the vanished file itself leaves /var and /private/var paths unequal.
NSString *HGBFileKey(NSURL *file) {
    NSURL *parent = file.URLByDeletingLastPathComponent.URLByStandardizingPath;
    return [parent.path stringByAppendingPathComponent:file.lastPathComponent] ?: file.path;
}

static BOOL FirstOccurrence(NSMutableSet<NSString *> *seen, NSURL *url) {
    if (!seen) return YES;
    NSString *key = HGBFileKey(url);
    if ([seen containsObject:key]) return NO;
    [seen addObject:key];
    return YES;
}

// Only expand directories the user actually selected. Opening one photo is not
// permission to enumerate its siblings.
static NSArray<NSURL *> *Collect(NSArray<NSURL *> *inputs, NSProgress *scan, NSString **folder, NSError **error) {
    NSMutableArray<NSURL *> *files = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = inputs.count > 1 ? [NSMutableSet set] : nil;
    NSMutableDictionary<NSString *, NSNumber *> *formats = [NSMutableDictionary dictionary];
    for (NSURL *url in inputs) {
        if (scan.cancelled) return nil;
        if (!url.isFileURL) {
            *error = Problem(@"Choose a local image, PDF, or folder.");
            return nil;
        }
        NSNumber *directory = nil;
        if (![url getResourceValue:&directory forKey:NSURLIsDirectoryKey error:error]) return nil;
        if (!directory.boolValue) {
            if (FirstOccurrence(seen, url)) [files addObject:url];
            continue;
        }
        *folder = inputs.count == 1 ? url.lastPathComponent : @"Selected folders";
        __block NSError *scanError = nil;
        NSDirectoryEnumerator<NSURL *> *entries = [NSFileManager.defaultManager enumeratorAtURL:url
            includingPropertiesForKeys:@[NSURLIsRegularFileKey]
            options:NSDirectoryEnumerationSkipsHiddenFiles | NSDirectoryEnumerationSkipsSubdirectoryDescendants
            errorHandler:^BOOL(NSURL *entry, NSError *problem) {
                scanError = problem;
                return NO;
            }];
        if (!entries) {
            *error = scanError ?: Problem(@"The selected folder could not be read.");
            return nil;
        }
        NSMutableArray<NSURL *> *batch = [NSMutableArray array];
        while (!scan.cancelled) {
            @autoreleasepool {
                NSURL *entry = entries.nextObject;
                if (!entry) break;
                NSString *ext = entry.pathExtension.lowercaseString;
                if (!ext.length) continue;
                if (!formats[ext]) {
                    UTType *type = [UTType typeWithFilenameExtension:ext];
                    formats[ext] = @([type conformsToType:UTTypeImage] || [type conformsToType:UTTypePDF]);
                }
                if (!formats[ext].boolValue) continue;
                NSNumber *regular = nil;
                if (![entry getResourceValue:&regular forKey:NSURLIsRegularFileKey error:&scanError]) {
                    if (!scanError) scanError = Problem(@"A folder entry could not be inspected.");
                    break;
                }
                if (regular.boolValue && FirstOccurrence(seen, entry)) [batch addObject:entry];
            }
        }
        if (scan.cancelled) return nil;
        if (scanError) { *error = scanError; return nil; }
        [batch sortUsingComparator:^NSComparisonResult(NSURL *left, NSURL *right) {
            return [left.lastPathComponent localizedStandardCompare:right.lastPathComponent];
        }];
        [files addObjectsFromArray:batch];
    }
    if (files.count == 0) {
        *error = Problem(@"No images or PDFs were found. Subfolders are not searched.");
        return nil;
    }
    return files;
}

NSSize HGBPDFCropSize(PDFPage *page) {
    NSSize size = [page boundsForBox:kPDFDisplayBoxCropBox].size;
    return labs(page.rotation) % 180 == 90 ? NSMakeSize(size.height, size.width) : size;
}

@implementation HGBAsset {
    NSDate *_modified;
    NSNumber *_device, *_fileNumber;
    NSString *_downloadName, *_paperTitle;
}

- (void)dealloc {
    if (_image) CGImageRelease(_image);
}

- (NSUInteger)rasterBytes {
    return _image ? CGImageGetBytesPerRow(_image) * CGImageGetHeight(_image) : 0;
}

- (NSString *)titleForDownload:(NSURL *)file {
    return [_downloadName isEqualToString:file.lastPathComponent] ? _paperTitle : nil;
}

- (BOOL)needsResamplingForTarget:(HGBTarget)target exactFit:(BOOL)exactFit {
    if (!_image) return NO;
    uint64_t edge = hgb_decode(&_plan.pixels, 1, &target.viewport, target.density, target.zoom, false).edge;
    if (!edge || edge == _plan.edge) return NO;
    // Fitted gallery tiles supply an explicit zoom computed from the entire row.
    return edge > _plan.edge || exactFit || (target.zoom == 0 && edge <= _plan.edge / 2);
}

- (BOOL)needsResamplingForTarget:(HGBTarget)target {
    return [self needsResamplingForTarget:target exactFit:NO];
}

- (BOOL)matches:(NSDictionary *)attributes {
    return [_device isEqual:attributes[NSFileSystemNumber]] &&
        [_fileNumber isEqual:attributes[NSFileSystemFileNumber]] &&
        _bytes == attributes.fileSize && [_modified isEqual:attributes.fileModificationDate];
}

- (CGImageRef)renderSVG:(NSURL *)url target:(HGBTarget)target thumbnail:(BOOL)thumb CF_RETURNS_RETAINED {
    NSImage *vector = [[NSImage alloc] initWithContentsOfURL:url];
    hgb_Size raw = {vector.size.width, vector.size.height};
    _plan = hgb_decode(&raw, 1, &target.viewport, target.density, target.zoom, thumb);
    if (!_plan.edge) return NULL;
    double scale = _plan.edge / MAX(raw.w, raw.h);
    size_t w = MAX(1, lround(raw.w * scale)), h = MAX(1, lround(raw.h * scale));
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL, w, h, 8, 0, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) return NULL;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:context flipped:NO];
    [vector drawInRect:NSMakeRect(0, 0, w, h)];
    [NSGraphicsContext restoreGraphicsState];
    CGImageRef raster = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return raster;
}

- (BOOL)renderPage:(PDFPage *)page target:(HGBTarget)target error:(NSError **)error {
    NSSize size = HGBPDFCropSize(page);
    _plan.pixels = (hgb_Size){size.width * target.density, size.height * target.density};
    _plan.edge = _plan.limit = hgb_thumb_edge(&target.viewport, target.density);
    if (!page || !_plan.edge) {
        *error = Problem(@"This PDF page is unavailable.");
        return NO;
    }
    CGFloat side = _plan.edge / target.density;
    NSImage *cover = [page thumbnailOfSize:NSMakeSize(side, side) forBox:kPDFDisplayBoxCropBox];
    NSRect rect = NSMakeRect(0, 0, _plan.edge, _plan.edge);
    CGImageRef raster = [cover CGImageForProposedRect:&rect context:nil hints:nil];
    if (!raster) {
        *error = Problem(@"Could not render the PDF page.");
        return NO;
    }
    _image = CGImageRetain(raster);
    return YES;
}

- (BOOL)readURL:(NSURL *)url attributes:(NSDictionary *)attributes target:(HGBTarget)target
           mode:(HGBRead)mode error:(NSError **)error {
    _bytes = attributes.fileSize;
    _modified = attributes.fileModificationDate;
    _device = attributes[NSFileSystemNumber];
    _fileNumber = attributes[NSFileSystemFileNumber];
    _format = url.pathExtension.uppercaseString;
    if ([_format isEqualToString:@"PDF"]) {
        _pdf = [[PDFDocument alloc] initWithURL:url];
        if (_pdf.isLocked) {
            *error = Problem(@"This PDF is locked. Open an unlocked copy to view it.");
            return NO;
        }
        _pages = _pdf.pageCount;
        if (!_pages) {
            *error = Problem(@"Could not read any pages from this PDF.");
            return NO;
        }
        if (mode == HGBThumbnail) {
            BOOL ok = [self renderPage:[_pdf pageAtIndex:0] target:target error:error];
            _pdf = nil; // A cached cover must not retain the document.
            return ok;
        }
        BOOL download;
        HGBArXivID(url.lastPathComponent.stringByDeletingPathExtension, &download);
        if (download) {
            _downloadName = url.lastPathComponent;
            _paperTitle = [HGBPaperFilename(_pdf, @"", hgb_paper_name, NULL) stringByDeletingPathExtension];
        }
        return YES;
    }

    BOOL thumb = mode == HGBThumbnail;
    if ([_format isEqualToString:@"SVG"]) {
        if (_bytes > 16 * 1024 * 1024) {
            *error = Problem(@"SVG previews are limited to 16 MiB of source.");
            return NO;
        }
        _image = [self renderSVG:url target:target thumbnail:thumb];
    } else {
        NSDictionary *options = @{(__bridge id)kCGImageSourceShouldCache: @NO};
        CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, (__bridge CFDictionaryRef)options);
        if (!source || !CGImageSourceGetCount(source)) {
            if (source) CFRelease(source);
            *error = Problem(@"The file is damaged or not a supported image.");
            return NO;
        }
        NSDictionary *props = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
        if (!thumb) {
            NSString *model = props[(__bridge id)kCGImagePropertyColorModel];
            NSString *profile = props[(__bridge id)kCGImagePropertyProfileName];
            if ([model isKindOfClass:NSString.class] && model.length <= 64) _colorModel = model.copy;
            if ([profile isKindOfClass:NSString.class] && profile.length <= 256) _colorProfile = profile.copy;
        }
        hgb_Size raw = {[props[(__bridge id)kCGImagePropertyPixelWidth] doubleValue],
                        [props[(__bridge id)kCGImagePropertyPixelHeight] doubleValue]};
        uint32_t orientation = [props[(__bridge id)kCGImagePropertyOrientation] unsignedIntValue];
        _plan = hgb_decode(&raw, orientation, &target.viewport, target.density, target.zoom, thumb);
        if (_plan.edge) {
            if (mode == HGBPreload) {
                // Estimate an RGBA frame before ImageIO allocates it. Actual row stride still gates admission.
                double shortEdge = ceil(_plan.edge * MIN(raw.w, raw.h) / MAX(raw.w, raw.h));
                if (_plan.edge * shortEdge * 4 > FrameBudget) {
                    CFRelease(source);
                    *error = Problem(@"This preview exceeds the preload budget.");
                    return NO;
                }
            }
            NSDictionary *decode = @{
                (__bridge id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
                (__bridge id)kCGImageSourceCreateThumbnailWithTransform: @YES,
                (__bridge id)kCGImageSourceShouldCacheImmediately: @YES,
                (__bridge id)kCGImageSourceThumbnailMaxPixelSize: @(_plan.edge)
            };
            _image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)decode);
        }
        CFRelease(source);
    }
    if (!_image) {
        *error = Problem(_plan.edge ? @"The image could not be decoded." :
            @"Missing or unsupported image dimensions. Images must be at most 512 megapixels and 1,000,000 pixels per side.");
        return NO;
    }
    if (!_format.length) _format = @"Image";
    return YES;
}
@end

@implementation HGBReader {
    NSProgress *_collection;
    NSOperationQueue *_display;
    NSOperationQueue *_background;
    NSCache<NSURL *, HGBAsset *> *_frames;
    NSCache<NSArray *, HGBAsset *> *_thumbs;
    PDFDocument *_book;
    NSMutableArray<NSOperation *> *_preloads;
}

- (instancetype)init {
    if ((self = [super init])) {
        _display = [NSOperationQueue new];
        _display.qualityOfService = NSQualityOfServiceUserInitiated;
        _display.maxConcurrentOperationCount = 1;
        _background = [NSOperationQueue new];
        _background.qualityOfService = NSQualityOfServiceUtility;
        _background.maxConcurrentOperationCount = 1;
        _frames = [NSCache new];
        _frames.countLimit = 3;
        _frames.totalCostLimit = FrameBudget;
        _thumbs = [NSCache new];
        _thumbs.countLimit = 96;
        _thumbs.totalCostLimit = 12 * 1024 * 1024;
        _preloads = [NSMutableArray array];
    }
    return self;
}

- (void)collect:(NSArray<NSURL *> *)urls completion:(void (^)(NSArray<NSURL *> *, NSString *, NSError *))completion {
    if (!_collection) _collection = [NSProgress discreteProgressWithTotalUnitCount:-1];
    NSProgress *scan = _collection;
    [_display addOperationWithBlock:^{
        @autoreleasepool {
            NSError *error = nil;
            NSString *folder = nil;
            NSArray *files = Collect(urls, scan, &folder, &error);
            if (scan.cancelled) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!scan.cancelled) completion(files, folder, error);
            });
        }
    }];
}

- (NSOperation *)read:(NSURL *)url target:(HGBTarget)target mode:(HGBRead)mode completion:(HGBCompletion)completion {
    return [self read:url page:0 target:target mode:mode completion:completion];
}

// Only the serial thumbnail queue touches this document. PDFView retains a
// different instance on the main thread, so browsing never races its renderer.
- (BOOL)render:(HGBAsset *)asset page:(NSUInteger)index inBook:(NSURL *)url target:(HGBTarget)target error:(NSError **)error {
    if (![_book.documentURL isEqual:url]) _book = [[PDFDocument alloc] initWithURL:url];
    PDFPage *page = index < _book.pageCount ? [_book pageAtIndex:index] : nil;
    return [asset renderPage:page target:target error:error];
}

- (NSOperation *)read:(NSURL *)url page:(NSUInteger)page target:(HGBTarget)target mode:(HGBRead)mode
           completion:(HGBCompletion)completion {
    BOOL thumbnail = mode == HGBThumbnail || mode == HGBPage;
    NSCache *cache = _frames;
    id key = url;
    if (thumbnail) {
        cache = _thumbs;
        key = @[url, @(page), @(hgb_thumb_edge(&target.viewport, target.density))];
    }
    NSBlockOperation *job = [NSBlockOperation new];
    __weak NSOperation *weakJob = job;
    __weak HGBReader *weakSelf = self;
    [job addExecutionBlock:^{
        @autoreleasepool {
            NSOperation *operation = weakJob;
            NSError *error = nil;
            HGBAsset *asset = [cache objectForKey:key];
            if (mode == HGBPage) {
                if (!asset && !operation.cancelled) {
                    asset = [HGBAsset new];
                    if (![weakSelf render:asset page:page inBook:url target:target error:&error]) asset = nil;
                }
            } else {
                NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:&error];
                if (!attrs || ![attrs.fileType isEqualToString:NSFileTypeRegular]) {
                    asset = nil;
                    if (!error) error = Problem(@"Choose a regular image or PDF file.");
                } else if (!operation.cancelled && (![asset matches:attrs] ||
                           (!thumbnail && [asset needsResamplingForTarget:target exactFit:mode == HGBRefit]))) {
                    asset = [HGBAsset new];
                    if (![asset readURL:url attributes:attrs target:target mode:mode error:&error]) asset = nil;
                }
            }
            if (asset.image && !operation.cancelled) {
                NSUInteger cost = asset.rasterBytes;
                if (cost <= cache.totalCostLimit) [cache setObject:asset forKey:key cost:cost];
            }
            if (completion && !operation.cancelled) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!operation.cancelled) completion(asset, error);
                });
            }
        }
    }];
    if (mode == HGBPreload) {
        job.queuePriority = NSOperationQueuePriorityLow;
        [_preloads addObject:job];
    }
    NSOperationQueue *queue = (mode == HGBDisplay || mode == HGBRefit) ? _display : _background;
    [queue addOperation:job];
    return job;
}

- (void)cancelPreloads {
    for (NSOperation *operation in _preloads) [operation cancel];
    [_preloads removeAllObjects];
}

- (void)cancelAll {
    [_collection cancel];
    _collection = nil;
    [_display cancelAllOperations];
    [_background cancelAllOperations];
    [self cancelPreloads];
    [_frames removeAllObjects];
    [_thumbs removeAllObjects];
}
@end
