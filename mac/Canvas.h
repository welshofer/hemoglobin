#import "Reader.h"

@interface HGBCanvas : NSScrollView
@property (nonatomic, readonly) HGBAsset *asset;
@property (nonatomic, readonly) HGBTarget target;
@property (nonatomic, readonly) double zoom;
@property (nonatomic, readonly) double orientedPixelWidth;
@property (nonatomic, copy) void (^didZoom)(void);
- (void)displayAsset:(HGBAsset *)asset;
- (void)zoomTo:(double)zoom;
- (void)rotateClockwise:(BOOL)clockwise;
- (void)flipHorizontally:(BOOL)horizontal;
@property (nonatomic, readonly) BOOL hasOrientationChange;
- (void)resetOrientation;
@end
