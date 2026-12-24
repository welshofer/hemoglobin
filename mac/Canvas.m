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
    NSSize _lastSize;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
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
    return (HGBTarget){{size.width, size.height}, self.window.backingScaleFactor ?: 1, _requested};
}

- (double)zoom {
    return _geometry.zoom;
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
        _geometry = (hgb_Layout){0};
        if (asset) [self zoomTo:0];
    }
    [CATransaction commit];
}

- (void)setZoom:(double)zoom around:(NSPoint)anchor {
    if (!_asset) return;
    HGBTarget t = self.target;
    hgb_Size pixels = _asset.plan.pixels;
    NSRect visible = self.contentView.bounds;
    hgb_Point point = {visible.origin.x + anchor.x, visible.origin.y + anchor.y};
    hgb_Point at = hgb_focus(&_geometry, &point);
    hgb_Point cursor = {anchor.x, anchor.y};
    hgb_Layout next = hgb_layout(&pixels, &t.viewport, t.density, zoom, &at, &cursor);
    if (!next.zoom) return; // The clip view may still be collapsed during window layout.
    _geometry = next;
    _requested = zoom > 0 ? next.zoom : 0;
    _lastSize = visible.size;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self.documentView setFrameSize:NSMakeSize(MAX(next.image.w, t.viewport.w), MAX(next.image.h, t.viewport.h))];
    _raster.frame = CGRectMake(next.origin.x, next.origin.y, next.image.w, next.image.h);
    _raster.magnificationFilter = next.zoom >= 4 ? kCAFilterNearest : kCAFilterLinear;
    [self.contentView scrollToPoint:NSMakePoint(next.scroll.x, next.scroll.y)];
    [self reflectScrolledClipView:self.contentView];
    [CATransaction commit];
    [self.window invalidateCursorRectsForView:self.documentView];
    if (self.didZoom) self.didZoom();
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
