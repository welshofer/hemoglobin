#import "Canvas.h"
#import <QuartzCore/QuartzCore.h>

@interface HGBPaper : NSView
@end

@implementation HGBPaper {
    NSPoint _previous;
}

- (void)resetCursorRects {
    [self addCursorRect:self.visibleRect cursor:NSEqualRects(self.bounds, self.visibleRect)
        ? NSCursor.zoomInCursor : NSCursor.openHandCursor];
}

- (void)mouseDown:(NSEvent *)event {
    _previous = event.locationInWindow;
    if (event.clickCount == 2) [self.enclosingScrollView smartMagnifyWithEvent:event];
}

- (void)mouseDragged:(NSEvent *)event {
    [NSCursor.closedHandCursor set];
    NSPoint next = event.locationInWindow;
    NSPoint origin = self.visibleRect.origin;
    [self scrollPoint:NSMakePoint(origin.x + _previous.x - next.x, origin.y + _previous.y - next.y)];
    _previous = next;
}

- (void)mouseUp:(NSEvent *)event {
    [self.window invalidateCursorRectsForView:self];
}
@end

@implementation HGBCanvas {
    CALayer *_raster;
    hgb_Layout _geometry;
    double _requested;
    CGAffineTransform _orientation;
    NSSize _lastSize;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _orientation = CGAffineTransformIdentity;
        self.hasVerticalScroller = YES;
        self.hasHorizontalScroller = YES;
        self.autohidesScrollers = YES;
        self.drawsBackground = NO;
        self.automaticallyAdjustsContentInsets = NO;
        self.contentInsets = NSEdgeInsetsMake(0, 0, 0, 0);
        HGBPaper *paper = [[HGBPaper alloc] initWithFrame:self.bounds];
        paper.wantsLayer = YES;
        paper.layerContentsRedrawPolicy = NSViewLayerContentsRedrawNever;
        _raster = [CALayer layer];
        _raster.contentsGravity = kCAGravityResizeAspect;
        [paper.layer addSublayer:_raster];
        self.documentView = paper;
    }
    return self;
}

- (HGBTarget)target {
    NSSize size = self.contentView.bounds.size;
    // The decoder operates on the original, EXIF-oriented pixels rather than the rotated view.
    if (_orientation.a == 0) size = NSMakeSize(size.height, size.width);
    return (HGBTarget){{size.width, size.height}, self.window.backingScaleFactor ?: 1, _requested};
}

- (double)zoom {
    return _geometry.zoom;
}

- (double)orientedPixelWidth {
    return _orientation.a == 0 ? _asset.plan.pixels.h : _asset.plan.pixels.w;
}

- (void)displayAsset:(HGBAsset *)asset {
    BOOL replacing = _asset && asset && _asset.plan.pixels.w == asset.plan.pixels.w
        && _asset.plan.pixels.h == asset.plan.pixels.h;
    _asset = asset;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _raster.contents = (__bridge id)asset.image;
    if (!replacing) {
        _requested = 0;
        _orientation = CGAffineTransformIdentity;
        _geometry = (hgb_Layout){0};
        if (asset) [self zoomTo:0];
    }
    [CATransaction commit];
}

- (void)setZoom:(double)zoom around:(NSPoint)anchor transform:(CGAffineTransform)change {
    if (!_asset) return;
    hgb_Size pixels = _asset.plan.pixels;
    NSRect visible = self.contentView.bounds;
    hgb_Size viewport = {visible.size.width, visible.size.height};
    // Only exact quarter turns and reflections are composed, so each axis is 0 or +/-1.
    CGAffineTransform orientation = CGAffineTransformConcat(_orientation, change);
    BOOL swap = orientation.a == 0;
    if (swap) pixels = (hgb_Size){pixels.h, pixels.w};
    hgb_Point point = {visible.origin.x + anchor.x, visible.origin.y + anchor.y};
    hgb_Point at = hgb_focus(&_geometry, &point);
    CGPoint focus = CGPointApplyAffineTransform(CGPointMake(at.x - 0.5, at.y - 0.5), change);
    at = (hgb_Point){focus.x + 0.5, focus.y + 0.5};
    hgb_Point cursor = {anchor.x, anchor.y};
    hgb_Layout next = hgb_layout(&pixels, &viewport, self.target.density, zoom, &at, &cursor);
    if (!next.zoom) return; // The clip view may still be collapsed during window layout.
    _orientation = orientation;
    _geometry = next;
    _requested = zoom > 0 ? next.zoom : 0;
    _lastSize = visible.size;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self.documentView setFrameSize:NSMakeSize(MAX(next.image.w, viewport.w), MAX(next.image.h, viewport.h))];
    _raster.bounds = swap ? CGRectMake(0, 0, next.image.h, next.image.w) : CGRectMake(0, 0, next.image.w, next.image.h);
    _raster.position = CGPointMake(next.origin.x + next.image.w * 0.5, next.origin.y + next.image.h * 0.5);
    _raster.affineTransform = orientation;
    _raster.magnificationFilter = next.zoom >= 4 ? kCAFilterNearest : kCAFilterLinear;
    [self.contentView scrollToPoint:NSMakePoint(next.scroll.x, next.scroll.y)];
    [self reflectScrolledClipView:self.contentView];
    [CATransaction commit];
    [self.window invalidateCursorRectsForView:self.documentView];
    if (self.didZoom) self.didZoom();
}

- (void)setZoom:(double)zoom around:(NSPoint)anchor {
    [self setZoom:zoom around:anchor transform:CGAffineTransformIdentity];
}

- (void)transformImage:(CGAffineTransform)change {
    NSSize area = self.contentView.bounds.size;
    [self setZoom:_requested around:NSMakePoint(area.width * 0.5, area.height * 0.5) transform:change];
}

- (void)rotateClockwise:(BOOL)clockwise {
    CGFloat sign = clockwise ? 1 : -1;
    [self transformImage:CGAffineTransformMake(0, -sign, sign, 0, 0, 0)];
}

- (void)flipHorizontally:(BOOL)horizontal {
    [self transformImage:CGAffineTransformMakeScale(horizontal ? -1 : 1, horizontal ? 1 : -1)];
}

- (BOOL)hasOrientationChange { return !CGAffineTransformIsIdentity(_orientation); }

- (void)resetOrientation {
    [self transformImage:CGAffineTransformInvert(_orientation)];
}

- (void)zoomTo:(double)zoom {
    NSSize area = self.contentView.bounds.size;
    [self setZoom:zoom around:NSMakePoint(area.width * 0.5, area.height * 0.5)];
}

- (void)layout {
    [super layout];
    if (_asset && !NSEqualSizes(self.contentView.bounds.size, _lastSize)) [self zoomTo:_requested];
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self zoomTo:_requested];
}

- (NSPoint)anchor:(NSEvent *)event {
    NSPoint point = [self.contentView convertPoint:event.locationInWindow fromView:nil];
    NSPoint origin = self.contentView.bounds.origin;
    return NSMakePoint(point.x - origin.x, point.y - origin.y);
}

- (void)magnifyWithEvent:(NSEvent *)event {
    [self setZoom:self.zoom * MAX(0.1, 1 + event.magnification) around:[self anchor:event]];
}

- (void)smartMagnifyWithEvent:(NSEvent *)event {
    double toggle = _requested ? 0 : (self.zoom < 1 ? 1 : 2);
    [self setZoom:toggle around:[self anchor:event]];
}

- (void)scrollWheel:(NSEvent *)event {
    if (event.modifierFlags & NSEventModifierFlagOption) {
        double amount = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.008 : 0.12);
        [self setZoom:self.zoom * exp(fmax(-1, fmin(1, amount))) around:[self anchor:event]];
    } else {
        [super scrollWheel:event];
    }
}
@end
