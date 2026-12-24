#import <AppKit/AppKit.h>
#import "PDFRename.h"

@interface HGBRenameReview : NSWindowController
@property (nonatomic, readonly) HGBPaperBatch *batch;
@property (nonatomic, copy) void (^onClose)(void);
@property (nonatomic, copy) void (^onMove)(NSDictionary<NSString *, NSURL *> *urls);
- (instancetype)initWithFolder:(NSURL *)folder;
@end
