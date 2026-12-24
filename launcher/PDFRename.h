#import <Foundation/Foundation.h>

typedef uint64_t (*HGBNameMaker)(const uint8_t *, size_t, const uint8_t *, size_t, uint8_t *, size_t);

@class PDFDocument;
FOUNDATION_EXPORT NSString *HGBPaperFilename(PDFDocument *pdf, NSString *identifier, HGBNameMaker maker, BOOL *fromHeading);
FOUNDATION_EXPORT NSString *HGBArXivID(NSString *stem, BOOL *download);

typedef NS_ENUM(NSUInteger, HGBNameState) {
    HGBNameSkipped, HGBNameReady, HGBNameRenamed, HGBNameFailed, HGBNameRestored
};

@interface HGBRenameItem : NSObject
@property (nonatomic, readonly) NSURL *original;
@property (nonatomic, readonly) NSURL *proposed;
@property (nonatomic, readonly) NSString *reason;
@property (nonatomic, readonly) HGBNameState state;
@property (nonatomic, readonly) BOOL arxivDownload;
@property (nonatomic, readonly) BOOL canUndo;
@property (nonatomic) BOOL selected;
@end

@interface HGBPaperBatch : NSObject
@property (nonatomic, readonly) NSArray<HGBRenameItem *> *papers;
+ (instancetype)scan:(NSURL *)folder arxivOnly:(BOOL)only namer:(HGBNameMaker)namer
            progress:(NSProgress *)progress error:(NSError **)error;
- (void)applySelected;
- (void)undoRenames;
@end
