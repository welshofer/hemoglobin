#import "Reader.h"

typedef NS_ENUM(NSInteger, HGBDocumentOrder) { HGBOriginalOrder, HGBFilename, HGBTitle, HGBMostPages, HGBFewestPages };

@interface HGBFolderBrowser : NSSplitViewController
@property (nonatomic, readonly) NSTableView *categories;
@property (nonatomic, readonly) NSCollectionView *documents;
@property (nonatomic, readonly) NSSearchField *filterField;
@property (nonatomic, readonly) NSSegmentedControl *presentation;
@property (nonatomic, readonly) NSArray<NSURL *> *files;
@property (nonatomic, readonly) BOOL indexing;
@property (nonatomic, readonly) BOOL hasBrowserFocus;
@property (nonatomic) BOOL browserVisible;
@property (nonatomic) HGBDocumentOrder sortOrder;
@property (nonatomic, copy) void (^onSelect)(NSArray<NSURL *> *files, NSUInteger index);
@property (nonatomic, copy) void (^onRead)(void);
- (instancetype)initWithFolder:(NSString *)name files:(NSArray<NSURL *> *)files
                        reader:(HGBReader *)reader canvas:(NSView *)canvas;
- (void)selectDocument:(NSUInteger)index;
- (void)updateFileNames:(NSDictionary<NSString *, NSURL *> *)moves;
- (void)stop;
@end
