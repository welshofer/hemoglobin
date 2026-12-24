#import "PDFRename.h"
#import <AppKit/AppKit.h>
#import <PDFKit/PDFKit.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

NSString *HGBArXivID(NSString *stem, BOOL *download) {
    static NSRegularExpression *bare, *suffix;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // YYMM.NNNN[N]vN, or the pre-2007 archive/YYMMNNN with a filename-safe separator.
        NSString *month = @"(?:0[1-9]|1[0-2])";
        // Don't treat arbitrary names such as invoice-0012345 as legacy archive IDs.
        NSString *archive = @"(?:astro-ph|cond-mat|cs|gr-qc|hep-(?:ex|lat|ph|th)|math(?:-ph|\\.[a-z]{2})?|"
                             "nlin|nucl-(?:ex|th)|physics|q-bio|quant-ph)";
        NSString *pattern = [NSString stringWithFormat:
            @"((?:[0-9]{2}%@\\.[0-9]{4,5}|%@[-_]?(?:9[1-9]|0[0-7])%@[0-9]{3})(?:v[1-9][0-9]*)?)",
            month, archive, month];
        bare = [NSRegularExpression regularExpressionWithPattern:
            [NSString stringWithFormat:@"^(?:arxiv[ :._-]*)?%@(?: *\\([0-9]+\\))?$", pattern]
            options:NSRegularExpressionCaseInsensitive error:nil];
        suffix = [NSRegularExpression regularExpressionWithPattern:
            [NSString stringWithFormat:@" \\[arXiv %@\\]$", pattern] options:NSRegularExpressionCaseInsensitive error:nil];
    });
    NSRange range = NSMakeRange(0, stem.length);
    NSTextCheckingResult *match = [bare firstMatchInString:stem options:0 range:range];
    if (download) *download = match != nil;
    if (!match) match = [suffix firstMatchInString:stem options:0 range:range];
    return match ? [[stem substringWithRange:[match rangeAtIndex:1]] stringByReplacingOccurrencesOfString:@"_" withString:@"-"] : @"";
}

static NSString *Name(HGBNameMaker maker, NSString *candidate, NSString *identifier) {
    if (![candidate isKindOfClass:NSString.class] || !candidate.length || candidate.length > 4096) return nil;
    // Older papers can use the archive/number itself as their PDF title.
    NSString *trimmed = [candidate stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    BOOL identifierOnly;
    HGBArXivID([trimmed stringByReplacingOccurrencesOfString:@"/" withString:@"-"], &identifierOnly);
    if (identifierOnly) return nil;
    NSData *title = [candidate.precomposedStringWithCanonicalMapping dataUsingEncoding:NSUTF8StringEncoding];
    NSData *number = [identifier dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t output[NAME_MAX];
    uint64_t length = maker(title.bytes, title.length, number.bytes, number.length, output, sizeof output);
    if (length == 0 || length > sizeof output) return nil;
    return [[NSString alloc] initWithBytes:output length:length encoding:NSUTF8StringEncoding];
}

// Rank the opening lines by their height, not by extraction order:
// arXiv often draws a rotated identifier ahead of the actual title.
static NSString *Heading(PDFPage *page) {
    if (!page || page.numberOfCharacters > 100000) return nil;
    NSString *text = page.string;
    if (!text.length) return nil;
    NSRect sheet = [page boundsForBox:kPDFDisplayBoxCropBox];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSMutableArray<NSNumber *> *sizes = [NSMutableArray array];
    __block CGFloat largest = 0;
    __block NSUInteger start = 0;
    [text enumerateSubstringsInRange:NSMakeRange(0, MIN(text.length, 6000))
        options:NSStringEnumerationByLines usingBlock:^(NSString *line, NSRange range, NSRange enclosing, BOOL *stop) {
        NSString *trimmed = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!trimmed.length) return;
        NSString *lower = trimmed.lowercaseString;
        if ([lower isEqualToString:@"abstract"] || [lower hasPrefix:@"abstract:"] ||
            [lower hasPrefix:@"abstract "] || [lower isEqualToString:@"introduction"] || lines.count >= 18) {
            *stop = YES;
            return;
        }
        if ([lower containsString:@"arxiv:"] || [lower hasPrefix:@"arxiv preprint"] ||
            [lower hasPrefix:@"doi:"] || [lower hasPrefix:@"https://"] || [lower hasPrefix:@"preprint "] ||
            [lower hasPrefix:@"published as "] || [lower hasPrefix:@"accepted at "]) return;
        NSRect bounds = [[page selectionForRange:range] boundsForPage:page];
        if (NSHeight(bounds) > NSWidth(bounds) || NSMaxY(bounds) < NSMidY(sheet)) return;
        double size = NSHeight(bounds);
        if (size > largest && [trimmed rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location != NSNotFound) {
            largest = size;
            start = lines.count;
        }
        [sizes addObject:@(size)];
        [lines addObject:trimmed];
    }];
    if (largest < 14 || start > 5) return nil;
    NSUInteger first = start, end = start + 1;
    while (first && sizes[first - 1].doubleValue >= largest * 0.93) first--;
    while (end < sizes.count && sizes[end].doubleValue >= largest * 0.93) end++;
    if (end - first > 4 || (first == 0 && end == lines.count && lines.count > 1)) return nil;
    NSString *title = [[lines subarrayWithRange:NSMakeRange(first, end - first)] componentsJoinedByString:@" "];
    return title.length <= 450 ? title : nil;
}

NSString *HGBPaperFilename(PDFDocument *pdf, NSString *identifier, HGBNameMaker maker, BOOL *fromHeading) {
    NSString *name = Name(maker, pdf.documentAttributes[PDFDocumentTitleAttribute], identifier);
    if (fromHeading) *fromHeading = !name;
    return name ?: (pdf.allowsCopying ? Name(maker, Heading([pdf pageAtIndex:0]), identifier) : nil);
}

static BOOL SameTime(struct timespec a, struct timespec b) {
    return a.tv_sec == b.tv_sec && a.tv_nsec == b.tv_nsec;
}

static BOOL SameFile(struct stat a, struct stat b) {
    return S_ISREG(b.st_mode) && a.st_dev == b.st_dev && a.st_ino == b.st_ino && a.st_size == b.st_size &&
        SameTime(a.st_mtimespec, b.st_mtimespec) && SameTime(a.st_ctimespec, b.st_ctimespec);
}

@implementation HGBRenameItem {
    struct stat _identity;
}

- (void)skip:(NSString *)reason {
    _state = HGBNameSkipped;
    _selected = NO;
    _reason = reason;
}

- (void)fail:(NSString *)reason {
    _state = HGBNameFailed;
    _selected = NO;
    _reason = reason;
}

- (instancetype)initWithFile:(NSURL *)url directory:(int)fd arxivOnly:(BOOL)only namer:(HGBNameMaker)maker {
    if (!(self = [super init])) return nil;
    _original = url;
    NSString *file = url.lastPathComponent;
    NSString *identifier = HGBArXivID(file.stringByDeletingPathExtension, &_arxivDownload);
    if (only && !_arxivDownload) return nil;
    if (fstatat(fd, file.fileSystemRepresentation, &_identity, AT_SYMLINK_NOFOLLOW) != 0) {
        [self fail:@(strerror(errno))];
        return self;
    }
    if (!S_ISREG(_identity.st_mode)) {
        [self skip:@"Not a regular file"];
        return self;
    }
    if (_identity.st_flags & SF_DATALESS) {
        [self skip:@"Not downloaded"];
        return self;
    }
    PDFDocument *pdf = [[PDFDocument alloc] initWithURL:url];
    if (!pdf || pdf.isLocked || !pdf.pageCount) {
        [self skip:pdf.isLocked ? @"Locked PDF" : @"Unreadable PDF"];
        return self;
    }
    BOOL fromHeading;
    NSString *next = HGBPaperFilename(pdf, identifier, maker, &fromHeading);
    _reason = fromHeading ? @"Page 1 heading" : @"PDF title";
    if (!next) {
        [self skip:@"No reliable title"];
        return self;
    }
    if ([next caseInsensitiveCompare:file] == NSOrderedSame) {
        [self skip:@"Already named"];
        return self;
    }
    _proposed = [url.URLByDeletingLastPathComponent URLByAppendingPathComponent:next isDirectory:NO];
    struct stat occupied;
    if (fstatat(fd, next.fileSystemRepresentation, &occupied, AT_SYMLINK_NOFOLLOW) == 0) {
        [self skip:@"Name already in use"];
    } else if (errno != ENOENT) {
        [self fail:@(strerror(errno))];
    } else {
        _state = HGBNameReady;
        _selected = YES;
    }
    return self;
}

- (void)moveIn:(int)fd undo:(BOOL)undo {
    if (undo ? !_canUndo : (_state != HGBNameReady || !_selected)) return;
    _canUndo = NO;
    NSString *from = (undo ? _proposed : _original).lastPathComponent;
    NSString *to = (undo ? _original : _proposed).lastPathComponent;
    struct stat current;
    if (fstatat(fd, from.fileSystemRepresentation, &current, AT_SYMLINK_NOFOLLOW) != 0) {
        [self fail:@(strerror(errno))];
        return;
    }
    if (!SameFile(_identity, current)) {
        [self fail:@"File changed since review"];
        return;
    }
    // The preview's collision check is advisory. Never fall back to replacing a file.
    if (renameatx_np(fd, from.fileSystemRepresentation, fd, to.fileSystemRepresentation,
                     RENAME_EXCL | RENAME_NOFOLLOW_ANY) != 0) {
        [self fail:@(strerror(errno))];
        return;
    }
    _state = undo ? HGBNameRestored : HGBNameRenamed;
    _reason = undo ? @"Restored" : @"Renamed";
    _selected = NO;
    if (!undo) {
        if (fstatat(fd, to.fileSystemRepresentation, &current, AT_SYMLINK_NOFOLLOW) == 0 &&
            _identity.st_dev == current.st_dev && _identity.st_ino == current.st_ino &&
            _identity.st_size == current.st_size && SameTime(_identity.st_mtimespec, current.st_mtimespec)) {
            _identity = current;
            _canUndo = YES;
        } else {
            _reason = @"Renamed; cannot verify for undo";
        }
    }
}
@end

@implementation HGBPaperBatch {
    int _directory;
}

- (instancetype)init {
    if ((self = [super init])) _directory = -1;
    return self;
}

- (void)dealloc {
    if (_directory >= 0) close(_directory);
}

+ (instancetype)scan:(NSURL *)folder arxivOnly:(BOOL)only namer:(HGBNameMaker)maker
            progress:(NSProgress *)progress error:(NSError **)error {
    HGBPaperBatch *batch = [self new];
    int fd = open(folder.fileSystemRepresentation, O_DIRECTORY | O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
    if (fd == -1) {
        *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
        return nil;
    }
    batch->_directory = fd;
    NSArray<NSURL *> *files = [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder
        includingPropertiesForKeys:@[] options:NSDirectoryEnumerationSkipsHiddenFiles error:error];
    if (!files) return nil;
    NSMutableArray<HGBRenameItem *> *papers = [NSMutableArray array];
    NSCountedSet<NSString *> *targets = [NSCountedSet set];
    progress.totalUnitCount = files.count;
    for (NSURL *url in files) {
        @autoreleasepool {
            if (progress.cancelled) {
                *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
                return nil;
            }
            progress.completedUnitCount++;
            if ([url.pathExtension caseInsensitiveCompare:@"pdf"] != NSOrderedSame) continue;
            HGBRenameItem *paper = [[HGBRenameItem alloc] initWithFile:url directory:fd arxivOnly:only namer:maker];
            if (!paper) continue;
            if (paper.state == HGBNameReady) [targets addObject:paper.proposed.lastPathComponent.lowercaseString];
            [papers addObject:paper];
        }
    }
    for (HGBRenameItem *paper in papers) {
        if (paper.state == HGBNameReady && [targets countForObject:paper.proposed.lastPathComponent.lowercaseString] > 1)
            [paper skip:@"Same name proposed twice"];
    }
    [papers sortUsingComparator:^NSComparisonResult(HGBRenameItem *a, HGBRenameItem *b) {
        return [a.original.lastPathComponent localizedStandardCompare:b.original.lastPathComponent];
    }];
    batch->_papers = papers;
    return batch;
}

- (void)applySelected {
    for (HGBRenameItem *paper in _papers) {
        if (paper.state == HGBNameReady && !paper.selected) [paper skip:@"Not selected"];
        else [paper moveIn:_directory undo:NO];
    }
}

- (void)undoRenames {
    for (HGBRenameItem *paper in _papers) [paper moveIn:_directory undo:YES];
}
@end

static NSString *Quoted(NSString *value) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingFragmentsAllowed error:nil];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

uint8_t hgb_rename_pdfs(const uint8_t *bytes, size_t length, bool apply, bool only, HGBNameMaker maker) {
    @autoreleasepool {
        NSString *path = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
        if (!path.length) { fprintf(stderr, "hgb: invalid folder path\n"); return 2; }
        NSError *error = nil;
        HGBPaperBatch *batch = [HGBPaperBatch scan:[NSURL fileURLWithPath:path isDirectory:YES]
            arxivOnly:only namer:maker progress:nil error:&error];
        if (!batch) {
            fprintf(stderr, "hgb: cannot scan %s: %s\n", Quoted(path).UTF8String, error.localizedDescription.UTF8String);
            return 1;
        }
        if (apply) [batch applySelected];
        NSUInteger matched = 0, skipped = 0, failed = 0;
        for (HGBRenameItem *paper in batch.papers) {
            @autoreleasepool {
                NSString *source = Quoted(paper.original.lastPathComponent);
                if (paper.state == HGBNameReady || paper.state == HGBNameRenamed) {
                    printf("%s %s -> %s%s\n", apply ? "Renamed" : "Would rename", source.UTF8String,
                           Quoted(paper.proposed.lastPathComponent).UTF8String,
                           apply ? "" : [NSString stringWithFormat:@" (%@)", paper.reason].UTF8String);
                    matched++;
                } else if (paper.state == HGBNameFailed) {
                    fprintf(stderr, "Failed %s: %s\n", source.UTF8String, paper.reason.UTF8String);
                    failed++;
                } else {
                    printf("Skipped %s: %s\n", source.UTF8String, paper.reason.UTF8String);
                    skipped++;
                }
            }
        }
        printf("%lu %s, %lu skipped, %lu failed.%s\n", matched, apply ? "renamed" : "proposed", skipped, failed,
               apply ? "" : " Preview only. Use --apply to rename.");
        return failed ? 1 : 0;
    }
}
