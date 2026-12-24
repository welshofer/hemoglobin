#import "Board.h"
#import "Selection.h"
#import <QuartzCore/QuartzCore.h>

@interface HGBRows : NSView
@end
@implementation HGBRows
- (BOOL)isFlipped { return YES; }
@end

@interface HGBCard : NSView
@property (nonatomic) NSUInteger index;
@property (nonatomic) NSUInteger requestedEdge;
@property (nonatomic) BOOL hasPreview;
@property (nonatomic, strong) NSOperation *job;
@property (nonatomic, strong) NSImageView *image;
@property (nonatomic, strong) NSTextField *label;
@end

@implementation HGBCard
- (instancetype)initWithTitle:(NSString *)title contact:(BOOL)contact {
    if ((self = [super initWithFrame:NSMakeRect(0, 0, 160, 180)])) {
        self.wantsLayer = YES;
        self.layer.cornerRadius = contact ? 9 : 0;
        self.toolTip = title;
        self.accessibilityLabel = title;
        _image = [[NSImageView alloc] initWithFrame:self.bounds];
        _image.imageScaling = NSImageScaleProportionallyUpOrDown;
        _image.image = [NSImage imageWithSystemSymbolName:@"ellipsis" accessibilityDescription:@"Loading"];
        [self addSubview:_image];
        if (contact) {
            self.accessibilityElement = YES;
            self.accessibilityRole = NSAccessibilityButtonRole;
            _label = [NSTextField labelWithString:title];
            _label.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightMedium];
            _label.alignment = NSTextAlignmentCenter;
            _label.lineBreakMode = NSLineBreakByTruncatingMiddle;
            [self addSubview:_label];
        }
    }
    return self;
}

- (BOOL)wantsUpdateLayer { return _label != nil; }

- (void)updateLayer {
    HGBUpdateSelection(self, self.enclosingScrollView);
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    if (_label) self.needsDisplay = YES;
}

- (BOOL)accessibilityPerformPress {
    HGBBoard *board = (HGBBoard *)self.enclosingScrollView;
    if (!_label || !board) return NO;
    [self.window makeFirstResponder:board];
    [board selectIndex:self.index];
    return YES;
}

- (void)layout {
    [super layout];
    NSSize size = self.bounds.size;
    _label.frame = NSMakeRect(6, 5, size.width - 12, 17);
    _image.frame = _label ? NSMakeRect(8, 28, size.width - 16, size.height - 36) : self.bounds;
}

- (NSView *)hitTest:(NSPoint)point {
    return [super hitTest:point] ? self : nil;
}

- (void)mouseDown:(NSEvent *)event {
    HGBBoard *board = (HGBBoard *)self.enclosingScrollView;
    [self.window makeFirstResponder:board];
    [board selectIndex:self.index];
    if (event.clickCount == 2 && board.finish) board.finish(NO);
}
@end

@implementation HGBBoard {
    NSArray<NSURL *> *_files;
    NSURL *_book;
    HGBReader *_reader;
    NSMutableDictionary<NSNumber *, HGBCard *> *_cards;
    NSMutableData *_geometry;
    hgb_Board _plan;
    hgb_Span _visible;
    NSSize _viewport;
    double _requested;
    BOOL _updating;
}

- (instancetype)initWithFrame:(NSRect)frame mode:(hgb_Mode)mode position:(hgb_Position)position
                        files:(NSArray<NSURL *> *)files book:(NSURL *)book {
    if ((self = [super initWithFrame:frame])) {
        _mode = mode;
        _position = position;
        _files = files;
        _book = book;
        _reader = [HGBReader new];
        _cards = [NSMutableDictionary dictionary];
        if (mode != hgb_Mode_Contact) _geometry = [NSMutableData dataWithLength:position.count * sizeof(hgb_Tile)];
        self.hasVerticalScroller = YES;
        self.hasHorizontalScroller = YES;
        self.autohidesScrollers = YES;
        self.automaticallyAdjustsContentInsets = NO;
        self.drawsBackground = NO;
        self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        self.documentView = [[HGBRows alloc] initWithFrame:self.bounds];
        self.contentView.postsBoundsChangedNotifications = YES;
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(scrolled:)
            name:NSViewBoundsDidChangeNotification object:self.contentView];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_reader cancelAll];
}

- (void)updateFiles:(NSArray<NSURL *> *)files book:(NSURL *)book {
    _files = files;
    _book = book;
    [_reader cancelAll];
    for (HGBCard *card in _cards.allValues) [card removeFromSuperview];
    [_cards removeAllObjects];
    [self refreshForScroll:NO];
}

- (BOOL)acceptsFirstResponder { return YES; }

- (void)refreshSelection:(NSNotification *)note {
    if (_mode == hgb_Mode_Contact) _cards[@(_position.index)].needsDisplay = YES;
}

- (BOOL)becomeFirstResponder {
    BOOL accepted = [super becomeFirstResponder];
    if (accepted) [self refreshSelection:nil];
    return accepted;
}

- (BOOL)resignFirstResponder {
    BOOL accepted = [super resignFirstResponder];
    if (accepted) [self refreshSelection:nil];
    return accepted;
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (_mode != hgb_Mode_Contact) return;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSString *name in @[NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification]) {
        [center removeObserver:self name:name object:nil];
        if (self.window) [center addObserver:self selector:@selector(refreshSelection:) name:name object:self.window];
    }
    [self refreshSelection:nil];
}

- (BOOL)fitting { return _requested == 0; }
- (double)zoom {
    if (_mode == hgb_Mode_Continuous && _plan.range.end)
        return ((const hgb_Tile *)_geometry.bytes)[_position.index].zoom;
    return _plan.zoom;
}

- (NSRect)frameFor:(NSUInteger)index {
    hgb_Rect r = _mode == hgb_Mode_Contact ? hgb_card(&_plan, index) : ((const hgb_Tile *)_geometry.bytes)[index].rect;
    NSRect frame = NSMakeRect(r.x, r.y, r.w, r.h);
    return _mode == hgb_Mode_Contact ? NSInsetRect(frame, 4, 4) : frame;
}

- (NSUInteger)anchorAt:(NSPoint)point {
    hgb_Span row = hgb_visible(&_plan, point.y, 1, _geometry.bytes, _geometry.length / sizeof(hgb_Tile));
    if (row.start >= _position.count) return _position.count - 1;
    for (NSUInteger i = row.start; i < row.end; i++) {
        if (NSMaxX([self frameFor:i]) >= point.x) return i;
    }
    return row.end > row.start ? row.end - 1 : row.start;
}

- (void)arrange:(BOOL)center anchor:(NSPoint)anchor {
    NSSize size = self.contentView.bounds.size;
    if (_updating || !self.window || size.width <= 0 || size.height <= 0) return;
    _updating = YES;
    NSRect old = self.documentVisibleRect;
    center = center || !_plan.range.end;
    NSPoint point = NSMakePoint(NSMinX(old) + anchor.x, NSMinY(old) + anchor.y);
    NSUInteger index = center ? _position.index : [self anchorAt:point];
    NSRect before = [self frameFor:index];
    CGFloat u = (point.x - NSMinX(before)) / MAX(1, NSWidth(before));
    CGFloat v = (point.y - NSMinY(before)) / MAX(1, NSHeight(before));
    _viewport = size;
    hgb_Size viewport = {size.width, size.height};
    _plan = hgb_arrange(&_position, _mode, &viewport, self.window.backingScaleFactor, _requested,
                        _geometry.mutableBytes, _geometry.length / sizeof(hgb_Tile));
    [self.documentView setFrameSize:NSMakeSize(_plan.canvas.w, _plan.canvas.h)];
    NSRect selected = [self frameFor:index];
    CGFloat x = center ? NSMidX(selected) - size.width * 0.5 : NSMinX(selected) + u * NSWidth(selected) - anchor.x;
    CGFloat y = center ? NSMidY(selected) - size.height * 0.5 : NSMinY(selected) + v * NSHeight(selected) - anchor.y;
    if (center && _mode == hgb_Mode_Continuous) y = NSMinY(selected) - 16;
    [self.documentView scrollPoint:NSMakePoint(x, y)];
    [self refreshForScroll:NO];
    _updating = NO;
    if (self.didChange) self.didChange();
}

- (void)reflow {
    NSSize size = self.contentView.bounds.size;
    [self arrange:NO anchor:NSMakePoint(size.width * 0.5, size.height * 0.5)];
}

- (void)layout {
    [super layout];
    if (!NSEqualSizes(self.contentView.bounds.size, _viewport)) [self reflow];
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self reflow];
}

- (void)zoomTo:(double)zoom {
    _requested = zoom;
    if (_mode == hgb_Mode_Contact && _plan.range.end &&
        NSIntersectsRect([self frameFor:_position.index], self.documentVisibleRect)) {
        [self arrange:YES anchor:NSZeroPoint];
    } else {
        [self reflow];
    }
}

- (void)load:(HGBCard *)card {
    NSUInteger index = card.index;
    NSURL *url = _book ?: _files[index];
    BOOL contact = _mode == hgb_Mode_Contact;
    BOOL cover = [url.pathExtension.lowercaseString isEqualToString:@"pdf"];
    NSSize size = card.bounds.size;
    HGBTarget target = {{size.width, size.height}, self.window.backingScaleFactor, 0};
    HGBRead mode = _book ? HGBPage : (contact || cover ? HGBThumbnail : HGBDisplay);
    uint64_t edge = hgb_thumb_edge(&target.viewport, target.density);
    if (mode == HGBDisplay) {
        hgb_Tile tile = ((const hgb_Tile *)_geometry.bytes)[index];
        target.zoom = tile.pixels.w ? tile.zoom : _requested;
        edge = tile.pixels.w ? hgb_decode(&tile.pixels, 1, &target.viewport, target.density, target.zoom, false).edge : 1;
    }
    BOOL shrink = (contact || (mode == HGBDisplay && self.fitting)) && edge && edge <= card.requestedEdge / 2;
    if (card.requestedEdge >= edge && !shrink) return;
    if (shrink && mode == HGBDisplay) mode = HGBRefit;
    [card.job cancel];
    card.requestedEdge = edge;
    __weak HGBCard *weakCard = card;
    __weak HGBBoard *weakSelf = self;
    card.job = [_reader read:url page:_book ? index : 0 target:target mode:mode completion:^(HGBAsset *asset, NSError *error) {
        HGBBoard *board = weakSelf;
        HGBCard *tile = weakCard;
        if (!board || !tile || tile.requestedEdge != edge) return;
        if (!asset.image) {
            if (!shrink || !tile.hasPreview) {
                tile.hasPreview = NO;
                tile.image.image = [NSImage imageWithSystemSymbolName:@"exclamationmark.triangle"
                                               accessibilityDescription:error.localizedDescription];
            }
            tile.toolTip = error.localizedDescription;
            return;
        }
        tile.toolTip = tile.accessibilityLabel;
        tile.image.image = [[NSImage alloc] initWithCGImage:asset.image size:NSZeroSize];
        tile.hasPreview = YES;
        tile.requestedEdge = MAX(tile.requestedEdge, asset.plan.edge);
        if (!contact) {
            hgb_Tile *tiles = board->_geometry.mutableBytes;
            if (tiles[index].pixels.w != asset.plan.pixels.w || tiles[index].pixels.h != asset.plan.pixels.h) {
                tiles[index].pixels = asset.plan.pixels;
                [board reflow];
            } else if (mode == HGBDisplay && board.fitting && edge <= asset.plan.edge / 2) {
                // A returning card can display the cached image while it requests a smaller one.
                [board load:tile];
            }
        }
    }];
}

- (void)refreshForScroll:(BOOL)scrollOnly {
    NSRect rect = self.documentVisibleRect;
    hgb_Span visible = hgb_visible(&_plan, NSMinY(rect), rect.size.height, _geometry.bytes,
                                   _geometry.length / sizeof(hgb_Tile));
    if (scrollOnly && visible.start == _visible.start && visible.end == _visible.end) return;
    _visible = visible;
    for (NSNumber *key in _cards.allKeys) {
        if (key.unsignedLongValue >= visible.start && key.unsignedLongValue < visible.end) continue;
        [_cards[key].job cancel];
        [_cards[key] removeFromSuperview];
        [_cards removeObjectForKey:key];
    }
    for (NSUInteger i = visible.start; i < visible.end; i++) {
        HGBCard *card = _cards[@(i)];
        if (scrollOnly && card) continue;
        if (!card) {
            NSString *title = _book ? [NSString stringWithFormat:@"%lu", i + 1] : _files[i].lastPathComponent;
            card = [[HGBCard alloc] initWithTitle:title contact:_mode == hgb_Mode_Contact];
            card.index = i;
            _cards[@(i)] = card;
            [self.documentView addSubview:card];
        }
        card.frame = [self frameFor:i];
        if (_mode == hgb_Mode_Contact && card.accessibilitySelected != (i == _position.index)) {
            card.accessibilitySelected = i == _position.index;
            card.needsDisplay = YES;
        }
        [self load:card];
    }
}

- (void)scrolled:(NSNotification *)notification {
    if (_updating || !_plan.range.end || !self.window) return;
    if (_mode == hgb_Mode_Continuous) {
        hgb_Span center = hgb_visible(&_plan, NSMidY(self.documentVisibleRect), 1, _geometry.bytes, _position.count);
        if (center.start < center.end && center.start != _position.index) {
            _position.index = center.start;
            if (self.didChange) self.didChange();
        }
    }
    [self refreshForScroll:YES];
}

- (void)selectIndex:(NSUInteger)index {
    if (index >= _position.count) return;
    _position.index = index;
    if (_mode != hgb_Mode_Contact) {
        [self arrange:YES anchor:NSZeroPoint];
        return;
    }
    [self.documentView scrollRectToVisible:[self frameFor:index]];
    [self refreshForScroll:NO];
    if (self.didChange) self.didChange();
}

- (void)keyDown:(NSEvent *)event {
    NSString *text = event.charactersIgnoringModifiers;
    unichar key = text.length ? [text characterAtIndex:0] : 0;
    if (key == NSCarriageReturnCharacter || key == NSEnterCharacter || key == 27) {
        if (self.finish) self.finish(key == 27);
    } else if (_mode == hgb_Mode_Contact && (key == NSUpArrowFunctionKey || key == NSDownArrowFunctionKey)) {
        if (key == NSUpArrowFunctionKey) {
            if (_position.index >= _plan.columns) [self selectIndex:_position.index - _plan.columns];
        } else {
            [self selectIndex:MIN(_position.count - 1, _position.index + _plan.columns)];
        }
    } else {
        [super keyDown:event];
    }
}

- (void)magnifyWithEvent:(NSEvent *)event {
    NSPoint point = [self.documentView convertPoint:event.locationInWindow fromView:nil];
    NSPoint offset = self.documentVisibleRect.origin;
    _requested = self.zoom * MAX(0.1, 1 + event.magnification);
    [self arrange:NO anchor:NSMakePoint(point.x - offset.x, point.y - offset.y)];
}
@end
