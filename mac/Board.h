#import "Reader.h"

/// Virtual contact sheet for PDF pages or files, and continuous/paired image layouts.
@interface HGBBoard : NSScrollView
@property (nonatomic, readonly) hgb_Mode mode;
@property (nonatomic, readonly) hgb_Position position;
@property (nonatomic, readonly) double zoom;
@property (nonatomic, readonly) BOOL fitting;
@property (nonatomic, copy) void (^didChange)(void);
@property (nonatomic, copy) void (^finish)(BOOL cancelled);
- (instancetype)initWithFrame:(NSRect)frame mode:(hgb_Mode)mode position:(hgb_Position)position
                        files:(NSArray<NSURL *> *)files book:(NSURL *)book;
- (void)selectIndex:(NSUInteger)index;
- (void)updateFiles:(NSArray<NSURL *> *)files book:(NSURL *)book;
- (void)zoomTo:(double)zoom;
@end
