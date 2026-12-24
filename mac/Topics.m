#import "Topics.h"
#import "Reader.h"
#import "PDFRename.h"
#include <sys/stat.h>

@implementation HGBCategory
+ (instancetype)named:(NSString *)name symbol:(NSString *)symbol members:(NSIndexSet *)members {
    HGBCategory *category = [self new];
    category->_name = name;
    category->_symbol = symbol;
    category->_members = members.copy;
    return category;
}
@end

@interface HGBPosting : NSObject
@property (nonatomic, strong) NSMutableIndexSet *members;
@property (nonatomic) uint64_t weight;
@property (nonatomic) uint64_t rank;
@property (nonatomic) BOOL declared;
@end
@implementation HGBPosting
@end

static NSString *Prefix(NSString *text, NSUInteger length) {
    if (![text isKindOfClass:NSString.class]) return @"";
    if (text.length <= length) return text;
    return [text substringToIndex:[text rangeOfComposedCharacterSequenceAtIndex:length].location];
}

static NSString *ArXivSubject(NSString *text) {
    static NSRegularExpression *stamp;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        stamp = [NSRegularExpression regularExpressionWithPattern:
            @"arxiv:\\s*(?:[0-9]{4}\\.[0-9]{4,5}|[a-z.-]+/[0-9]{7})(?:v[0-9]+)?\\s*\\[([a-z][a-z0-9.-]{1,23})\\]"
            options:NSRegularExpressionCaseInsensitive error:nil];
    });
    NSTextCheckingResult *match = [stamp firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    return match ? [text substringWithRange:[match rangeAtIndex:1]] : nil;
}

static NSString *Metadata(NSDictionary *attributes, NSString *subject) {
    NSMutableArray<NSString *> *labels = [NSMutableArray array];
    if (subject) [labels addObject:subject];
    id keywords = attributes[PDFDocumentKeywordsAttribute];
    if ([keywords isKindOfClass:NSString.class]) keywords = @[keywords];
    if ([keywords isKindOfClass:NSArray.class]) {
        for (id part in keywords) {
            if (labels.count >= 16) break;
            if ([part isKindOfClass:NSString.class]) [labels addObject:Prefix(part, 512)];
        }
    }
    NSString *description = attributes[PDFDocumentSubjectAttribute];
    if ([description isKindOfClass:NSString.class] && description.length <= 72) [labels addObject:description];
    NSString *joined = [labels componentsJoinedByString:@"\n"];
    return Prefix([[joined componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",;|"]]
                   componentsJoinedByString:@"\n"], 1024);
}

@implementation HGBPaperInfo
- (instancetype)initWithURL:(NSURL *)url index:(NSUInteger)index postings:(NSMutableDictionary<NSString *, HGBPosting *> *)postings
                      arxiv:(NSMutableIndexSet *)arxiv {
    if (!(self = [super init])) return nil;
    NSString *stem = url.lastPathComponent.stringByDeletingPathExtension;
    NSString *identifier = HGBArXivID(stem, NULL);
    if (identifier.length) [arxiv addIndex:index];
    struct stat info;
    if (lstat(url.fileSystemRepresentation, &info) != 0 || !S_ISREG(info.st_mode)) {
        _detail = @"Unavailable";
    } else if (info.st_flags & SF_DATALESS) {
        _detail = @"Not downloaded";
    }
    PDFDocument *pdf = _detail ? nil : [[PDFDocument alloc] initWithURL:url];
    if (!pdf || pdf.isLocked || !pdf.pageCount) {
        _unavailable = YES;
        if (!_detail) _detail = pdf.isLocked ? @"Locked" : @"Unreadable";
        return self;
    }
    _title = [HGBPaperFilename(pdf, @"", hgb_paper_name, NULL) stringByDeletingPathExtension];
    NSDictionary *attributes = pdf.documentAttributes;
    _author = [Prefix(attributes[PDFDocumentAuthorAttribute], 512)
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    _pageCount = pdf.pageCount;
    _detail = _pageCount == 1 ? @"1 page" : [NSString stringWithFormat:@"%lu pages", _pageCount];
    NSMutableString *excerpt = [NSMutableString string];
    if (pdf.allowsCopying) {
        for (NSUInteger p = 0; p < MIN(pdf.pageCount, 2) && excerpt.length < 4096; ++p) {
            PDFPage *page = [pdf pageAtIndex:p];
            if (page.numberOfCharacters > 100000) continue;
            [excerpt appendString:Prefix(page.string, 4096 - excerpt.length)];
            if (excerpt.length < 4096) [excerpt appendString:@"\n"];
        }
    }
    NSString *subject = ArXivSubject(excerpt);
    if (subject) [arxiv addIndex:index];
    NSData *title = [Prefix(_title ?: stem, 512) dataUsingEncoding:NSUTF8StringEncoding];
    NSData *tags = [Metadata(attributes, subject) dataUsingEncoding:NSUTF8StringEncoding];
    NSData *text = [excerpt dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t names[16 * 72];
    // Blood validates bool fields on entry, including those in mutable output slices.
    hgb_Term terms[16] = {0};
    uint64_t count = hgb_terms(title.bytes, title.length, tags.bytes, tags.length, text.bytes, text.length,
                               names, sizeof names, terms, 16);
    if (blood_last_trap_code()) {
        NSLog(@"Topic extraction failed: %s", blood_last_trap_msg());
        _detail = @"Topic analysis failed";
        return self;
    }
    for (NSUInteger i = 0; i < count; ++i) {
        hgb_Term term = terms[i];
        NSString *key = [[NSString alloc] initWithBytes:names + term.offset length:term.length encoding:NSUTF8StringEncoding];
        HGBPosting *posting = postings[key];
        if (!posting) {
            posting = [HGBPosting new];
            posting.members = [NSMutableIndexSet indexSet];
            postings[key] = posting;
        }
        [posting.members addIndex:index];
        posting.weight += term.weight;
        posting.declared |= term.explicit_;
    }
    return self;
}
@end

static NSArray<HGBCategory *> *Categories(NSDictionary<NSString *, HGBPosting *> *postings, NSIndexSet *pdfs,
                                          NSIndexSet *arxiv, NSIndexSet *unavailable) {
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    for (NSString *key in postings) {
        HGBPosting *p = postings[key];
        p.rank = hgb_topic_rank(pdfs.count, p.members.count, p.weight, p.declared);
        if (p.rank) [keys addObject:key];
    }
    [keys sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        uint64_t x = postings[a].rank, y = postings[b].rank;
        return x == y ? [a compare:b] : (x > y ? NSOrderedAscending : NSOrderedDescending);
    }];
    NSMutableArray<HGBCategory *> *topics = [NSMutableArray array];
    NSMutableIndexSet *other = pdfs.mutableCopy;
    [other removeIndexes:unavailable];
    for (NSString *key in keys) {
        HGBPosting *posting = postings[key];
        BOOL redundant = NO;
        for (HGBCategory *prior in topics) {
            if ([prior.members isEqualToIndexSet:posting.members] &&
                (!posting.declared || [prior.name.lowercaseString containsString:key])) {
                redundant = YES;
                break;
            }
        }
        if (redundant) continue;
        [other removeIndexes:posting.members];
        [topics addObject:[HGBCategory named:key.localizedCapitalizedString symbol:@"tag" members:posting.members]];
        if (topics.count == 18) break;
    }
    NSMutableArray<HGBCategory *> *groups = [NSMutableArray array];
    if (arxiv.count) [groups addObject:[HGBCategory named:@"arXiv" symbol:@"text.book.closed" members:arxiv]];
    if (unavailable.count)
        [groups addObject:[HGBCategory named:@"Unavailable" symbol:@"exclamationmark.circle" members:unavailable]];
    if (other.count && topics.count)
        [groups addObject:[HGBCategory named:@"Uncategorized" symbol:@"tray" members:other]];
    [groups addObjectsFromArray:topics];
    return groups;
}

NSArray<HGBCategory *> *HGBIndexTopics(NSArray<NSURL *> *files, NSIndexSet *pdfs, NSProgress *progress,
                                      void (^publish)(NSDictionary<NSURL *, HGBPaperInfo *> *)) {
    NSMutableDictionary *postings = [NSMutableDictionary dictionary];
    NSMutableDictionary *batch = [NSMutableDictionary dictionary];
    NSMutableIndexSet *arxiv = [NSMutableIndexSet indexSet], *unavailable = [NSMutableIndexSet indexSet];
    for (NSUInteger i = pdfs.firstIndex; i != NSNotFound; i = [pdfs indexGreaterThanIndex:i]) {
        @autoreleasepool {
            if (progress.cancelled) return nil;
            HGBPaperInfo *item = [[HGBPaperInfo alloc] initWithURL:files[i] index:i postings:postings arxiv:arxiv];
            batch[files[i]] = item;
            if (item.unavailable) [unavailable addIndex:i];
            if (batch.count == 16 || i == pdfs.lastIndex) {
                progress.completedUnitCount += batch.count;
                publish(batch.copy);
                [batch removeAllObjects];
            }
        }
    }
    return progress.cancelled ? nil : Categories(postings, pdfs, arxiv, unavailable);
}
