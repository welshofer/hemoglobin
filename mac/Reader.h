#import <AppKit/AppKit.h>
#import <PDFKit/PDFKit.h>
#import "HGB.h"

FOUNDATION_EXPORT NSString *HGBFileKey(NSURL *file);
FOUNDATION_EXPORT NSSize HGBPDFCropSize(PDFPage *page);

typedef struct {
    hgb_Size viewport;
    double density;
    double zoom;
} HGBTarget;

typedef NS_ENUM(NSUInteger, HGBRead) { HGBDisplay, HGBPreload, HGBThumbnail, HGBPage, HGBRefit };

@interface HGBAsset : NSObject
@property (nonatomic, readonly) CGImageRef image;
@property (nonatomic, readonly) hgb_Decode plan;
@property (nonatomic, readonly) PDFDocument *pdf;
@property (nonatomic, readonly) NSUInteger pages;
@property (nonatomic, readonly) unsigned long long bytes;
@property (nonatomic, readonly) NSUInteger rasterBytes;
@property (nonatomic, readonly) NSString *colorModel;
@property (nonatomic, readonly) NSString *colorProfile;
@property (nonatomic, readonly) NSString *format;
- (NSString *)titleForDownload:(NSURL *)file;
- (BOOL)needsResamplingForTarget:(HGBTarget)target;
@end

typedef void (^HGBCompletion)(HGBAsset *asset, NSError *error);

@interface HGBReader : NSObject
- (void)collect:(NSArray<NSURL *> *)urls completion:(void (^)(NSArray<NSURL *> *, NSString *folder, NSError *))completion;
- (NSOperation *)read:(NSURL *)url target:(HGBTarget)target mode:(HGBRead)mode completion:(HGBCompletion)completion;
- (NSOperation *)read:(NSURL *)url page:(NSUInteger)page target:(HGBTarget)target mode:(HGBRead)mode
           completion:(HGBCompletion)completion;
- (void)cancelPreloads;
- (void)cancelAll;
@end
