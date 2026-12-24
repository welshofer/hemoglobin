#import "Window.h"
#import "App.h"
#import <QuartzCore/QuartzCore.h>

static NSColor *Ruby(void) {
    return [NSColor colorWithSRGBRed:0.84 green:0.06 blue:0.24 alpha:1];
}

static NSImage *Symbol(NSString *name, NSString *label) {
    return [NSImage imageWithSystemSymbolName:name accessibilityDescription:label];
}

@interface HGBIntegerFormatter : NSFormatter
@property (nonatomic) uint64_t minimum;
@property (nonatomic) uint64_t count;
@end

@implementation HGBIntegerFormatter
- (NSString *)stringForObjectValue:(id)value { return [value description]; }

- (BOOL)getObjectValue:(id *)object forString:(NSString *)string errorDescription:(NSString **)error {
    NSString *text = [string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    uint64_t low = MAX(1, self.minimum);
    NSNumber *value = nil;
    if (text.length && text.length <= 18 &&
        [text rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound) {
        NSNumberFormatter *parser = [NSNumberFormatter new];
        parser.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        parser.allowsFloats = NO;
        NSRange range = NSMakeRange(0, text.length);
        if (![parser getObjectValue:&value forString:text range:&range error:nil] ||
            range.location || range.length != text.length) value = nil;
    }
    if (!value || value.unsignedLongLongValue < low || value.unsignedLongLongValue > self.count) {
        if (error) *error = [NSString stringWithFormat:@"Enter a whole number from %llu to %llu.", low, self.count];
        return NO;
    }
    if (object) *object = value;
    return YES;
}
@end

// Show the entire spread at rest; edit just the selected page or file number.
@interface HGBPositionFormatter : HGBIntegerFormatter
@property (nonatomic) hgb_Mode mode;
@property (nonatomic) BOOL separateCover;
@end

@implementation HGBPositionFormatter
- (NSString *)stringForObjectValue:(id)value {
    uint64_t number = [value longLongValue];
    if (!number || number > self.count) return @"—";
    hgb_Position pos = {number - 1, self.count, _separateCover};
    hgb_Span span = hgb_spread(&pos, _mode);
    if (span.end - span.start == 2)
        return [NSString stringWithFormat:@"%llu–%llu of %llu", span.start + 1, span.end, self.count];
    return [NSString stringWithFormat:@"%llu of %llu", number, self.count];
}

- (NSString *)editingStringForObjectValue:(id)value { return [value description]; }

@end

@interface HGBPDFView : PDFView
@end

@implementation HGBPDFView
- (void)drawPage:(PDFPage *)page toContext:(CGContextRef)context {
    // Tile draws can outlive a quick file switch. A PDFPage only weakly references its document.
    __attribute__((objc_precise_lifetime)) PDFDocument *owner = page.document;
    if (owner) [super drawPage:page toContext:context];
}
@end

static NSTextField *Label(NSString *text, CGFloat size, NSFontWeight weight) {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:size weight:weight];
    label.alignment = NSTextAlignmentCenter;
    label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    return label;
}

@interface HGBStage : NSView <NSDraggingDestination>
@end

@implementation HGBStage
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.wantsLayer = YES;
        [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    }
    return self;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    if (!(sender.draggingSourceOperationMask & NSDragOperationCopy)) return NSDragOperationNone;
    self.layer.borderColor = Ruby().CGColor;
    self.layer.borderWidth = 3;
    return NSDragOperationCopy;
}

- (void)draggingExited:(id<NSDraggingInfo>)sender {
    self.layer.borderWidth = 0;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    self.layer.borderWidth = 0;
    NSArray *files = [sender.draggingPasteboard readObjectsForClasses:@[NSURL.class]
        options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    if (!files.count) return NO;
    [NSApp.delegate application:NSApp openURLs:files];
    return YES;
}
@end

@interface HGBCell : NSTableCellView
@property (nonatomic, strong) NSOperation *request;
@property (nonatomic) NSUInteger reuseCount;
- (void)discardThumbnail;
@end

@implementation HGBCell
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.identifier = @"thumbnail";
        NSImageView *thumb = [[NSImageView alloc] initWithFrame:NSMakeRect(8, 28, frame.size.width - 16, 82)];
        thumb.imageScaling = NSImageScaleProportionallyDown;
        thumb.autoresizingMask = NSViewWidthSizable;
        [self addSubview:thumb];
        self.imageView = thumb;
        NSTextField *name = Label(@"", 11, NSFontWeightMedium);
        name.frame = NSMakeRect(5, 5, frame.size.width - 10, 17);
        name.autoresizingMask = NSViewWidthSizable;
        [self addSubview:name];
        self.textField = name;
    }
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [self discardThumbnail];
}

- (void)discardThumbnail {
    _reuseCount++;
    [self.request cancel];
    self.request = nil;
    self.imageView.image = nil;
}
@end

@interface HGBContents : NSViewController <NSOutlineViewDataSource, NSOutlineViewDelegate>
@property (nonatomic, strong) PDFOutline *root;
@property (nonatomic, copy) void (^openDestination)(PDFDestination *);
@end

@implementation HGBContents
- (void)loadView {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 316, 350)];
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    NSOutlineView *tree = [[NSOutlineView alloc] initWithFrame:scroll.bounds];
    tree.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    tree.headerView = nil;
    tree.rowHeight = 26;
    tree.style = NSTableViewStyleInset;
    tree.accessibilityLabel = @"Table of Contents";
    NSTableColumn *heading = [[NSTableColumn alloc] initWithIdentifier:@"Chapter"];
    heading.editable = NO;
    [tree addTableColumn:heading];
    tree.outlineTableColumn = heading;
    tree.delegate = self;
    tree.dataSource = self;
    tree.target = self;
    tree.action = tree.doubleAction = @selector(chooseChapter:);
    scroll.documentView = tree;
    [tree sizeLastColumnToFit];
    self.view = scroll;
}

- (NSInteger)outlineView:(NSOutlineView *)tree numberOfChildrenOfItem:(PDFOutline *)item {
    return (item ?: _root).numberOfChildren;
}

- (id)outlineView:(NSOutlineView *)tree child:(NSInteger)index ofItem:(PDFOutline *)item {
    return [(item ?: _root) childAtIndex:index];
}

- (BOOL)outlineView:(NSOutlineView *)tree isItemExpandable:(PDFOutline *)item {
    return item.numberOfChildren > 0;
}

- (NSView *)outlineView:(NSOutlineView *)tree viewForTableColumn:(NSTableColumn *)column item:(PDFOutline *)item {
    NSTextField *label = [tree makeViewWithIdentifier:column.identifier owner:self];
    if (!label) {
        label = [NSTextField labelWithString:@""];
        label.identifier = column.identifier;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
    }
    label.stringValue = item.label.length ? item.label : @"Untitled section";
    label.toolTip = label.stringValue;
    label.textColor = item.numberOfChildren || item.destination.page ? NSColor.labelColor : NSColor.disabledControlTextColor;
    return label;
}

- (void)chooseChapter:(NSOutlineView *)tree {
    if (tree.selectedRow < 0) return;
    PDFOutline *item = [tree itemAtRow:tree.selectedRow];
    PDFDestination *destination = item.destination;
    if (destination.page) _openDestination(destination);
    else if (item.numberOfChildren) {
        if ([tree isItemExpanded:item]) [tree collapseItem:item];
        else [tree expandItem:item];
    } else NSBeep();
}
@end

@interface HGBWindow () <NSWindowDelegate, NSToolbarDelegate, NSToolbarItemValidation, NSSearchFieldDelegate, NSPopoverDelegate,
                         NSMenuItemValidation, NSTableViewDataSource,
                         NSTableViewDelegate, PDFViewDelegate>
@end

@implementation HGBWindow {
    HGBReader *_reader;
    NSArray<NSURL *> *_files;
    NSMutableArray<NSURL *> *_access;
    NSOperation *_request;
    NSUInteger _canvasRevision;
    HGBAsset *_asset;
    NSView *_stage;
    NSStackView *_message;
    NSProgressIndicator *_spinner;
    NSView *_body;
    PDFThumbnailView *_pdfThumbs;
    NSPopover *_contents;
    NSStackView *_findBar;
    NSSegmentedControl *_findSteps;
    NSOperationQueue *_findQueue;
    PDFDocument *_searchDocument;
    NSProgress *_search;
    PDFSelection *_found;
    NSString *_query;
    BOOL _matchCase;
    NSUInteger _matchPage;
    NSRange _matchRange;
    NSScrollView *_fileScroll;
    NSTableView *_list;
    BOOL _showThumbnails;
    BOOL _changingMode;
    BOOL _rightToLeft;
    hgb_Mode _returnMode;
    NSUInteger _returnIndex;
    double _returnZoom;
    NSToolbarItem *_sidebar, *_back, *_forward;
    NSTextField *_position;
    NSLayoutConstraint *_positionWidth;
    NSMenuToolbarItem *_scale;
    NSToolbarItemGroup *_layouts;
    NSArray<NSImage *> *_layoutOutlines, *_layoutFills;
}

- (instancetype)init {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1024, 720)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                  NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:YES];
    if ((self = [super initWithWindow:window])) {
        window.delegate = self;
        window.releasedWhenClosed = NO;
        window.restorable = NO;
        window.minSize = NSMakeSize(620, 410);
        window.title = @"Open Document";
        window.titlebarAppearsTransparent = YES;
        window.titleVisibility = NSWindowTitleHidden;
        window.movableByWindowBackground = YES;
        window.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
        window.tabbingMode = NSWindowTabbingModeDisallowed;
        _stage = [[HGBStage alloc] initWithFrame:window.contentView.bounds];
        window.contentView = _stage;
        _body = [[NSView alloc] initWithFrame:_stage.bounds];
        _body.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [_stage addSubview:_body];
        _spinner = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0, 0, 24, 24)];
        _spinner.style = NSProgressIndicatorStyleSpinning;
        _spinner.displayedWhenStopped = NO;
        _spinner.translatesAutoresizingMaskIntoConstraints = NO;
        [_body addSubview:_spinner];
        [_spinner.centerXAnchor constraintEqualToAnchor:_body.centerXAnchor].active = YES;
        [_spinner.centerYAnchor constraintEqualToAnchor:_body.centerYAnchor].active = YES;
        _reader = [HGBReader new];
        _access = [NSMutableArray array];
        _available = YES;
        [window center];
    }
    return self;
}

- (void)showWindow:(id)sender {
    if (_available && !_message) [self message:nil];
    [super showWindow:sender];
}

- (void)message:(NSString *)error {
    [_message removeFromSuperview];
    NSImageView *mark = [NSImageView imageViewWithImage:error ?
        Symbol(@"exclamationmark.triangle", @"Unable to open") : NSApp.applicationIconImage];
    mark.imageScaling = NSImageScaleProportionallyUpOrDown;
    mark.contentTintColor = error ? NSColor.secondaryLabelColor : nil;
    CGFloat side = error ? 44 : 116;
    [mark.widthAnchor constraintEqualToConstant:side].active = YES;
    [mark.heightAnchor constraintEqualToConstant:side].active = YES;
    NSTextField *title = Label(error ? @"Couldn’t open document" : @"Hemoglobin", error ? 22 : 32, NSFontWeightSemibold);
    NSTextField *description = [NSTextField wrappingLabelWithString:error ?: @"Drop images, a PDF, or a folder here."];
    description.alignment = NSTextAlignmentCenter;
    description.font = [NSFont systemFontOfSize:14];
    description.textColor = NSColor.secondaryLabelColor;
    [description.widthAnchor constraintEqualToConstant:360].active = YES;
    NSButton *open = [NSButton buttonWithTitle:@"Open…" target:NSApp.delegate action:@selector(openDocument:)];
    open.bezelStyle = NSBezelStylePush;
    open.controlSize = NSControlSizeLarge;
    open.bezelColor = Ruby();
    open.image = Symbol(@"folder", @"Open");
    open.imagePosition = NSImageLeading;
    open.toolTip = @"Open files or a folder (⌘O)";
    [open.widthAnchor constraintEqualToConstant:136].active = YES;
    _message = [NSStackView stackViewWithViews:@[mark, title, description, open]];
    _message.orientation = NSUserInterfaceLayoutOrientationVertical;
    _message.alignment = NSLayoutAttributeCenterX;
    _message.spacing = 8;
    [_message setCustomSpacing:24 afterView:description];
    _message.translatesAutoresizingMaskIntoConstraints = NO;
    [_body addSubview:_message];
    [_message.centerXAnchor constraintEqualToAnchor:_body.centerXAnchor].active = YES;
    [_message.centerYAnchor constraintEqualToAnchor:_body.centerYAnchor constant:12].active = YES;
    [self.window setDefaultButtonCell:open.cell];
}

- (void)clearMessage {
    [self.window setDefaultButtonCell:nil];
    [_message removeFromSuperview];
    _message = nil;
}

- (void)windowWillClose:(NSNotification *)notification {
    [_contents close];
    [self removeFindBar];
    _viewer = hgb_open(&_viewer, 0);
    [_browser stop];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_reader cancelAll];
    [_board removeFromSuperview];
    _board = nil;
    // Disconnect the sidebar, but leave PDFView's document attached for pending visible-page analysis.
    _pdfThumbs.PDFView = nil;
    for (NSURL *url in _access) [url stopAccessingSecurityScopedResource];
    [_access removeAllObjects];
    if (self.onClose) self.onClose(self);
}

#pragma mark - Opening and presentation

- (void)updateToolbarStyle {
    NSWindow *window = self.window;
    NSRect frame = window.frame;
    NSWindowToolbarStyle style = NSWidth(frame) < 940 ? NSWindowToolbarStyleExpanded : NSWindowToolbarStyleUnified;
    if (window.toolbarStyle == style) return;
    // AppKit can resize the window to preserve the content height when the title changes rows.
    window.toolbarStyle = style;
    if (!NSEqualRects(window.frame, frame)) [window setFrame:frame display:NO];
}

- (void)windowDidResize:(NSNotification *)notification {
    if (self.window.toolbar) [self updateToolbarStyle];
}

- (void)prepareToOpen:(NSArray<NSURL *> *)urls {
    _available = NO;
    [self clearMessage];
    for (NSURL *url in urls) {
        if ([url startAccessingSecurityScopedResource]) [_access addObject:url];
    }
    self.window.movableByWindowBackground = NO;
    self.window.title = urls.count == 1 ? urls.firstObject.lastPathComponent : @"Open Files";
    self.window.titleVisibility = NSWindowTitleVisible;
    self.window.titlebarAppearsTransparent = NO;
    [self updateToolbarStyle];
    self.window.backgroundColor = NSColor.underPageBackgroundColor;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"Viewer"];
    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    self.window.toolbar = toolbar;
    [self updateControls];
    [_spinner startAnimation:nil];
}

- (void)openURLs:(NSArray<NSURL *> *)urls {
    [self prepareToOpen:urls];
    __weak HGBWindow *weakSelf = self;
    uint64_t ticket = _viewer.ticket;
    [_reader collect:urls completion:^(NSArray<NSURL *> *files, NSString *folder, NSError *error) {
        HGBWindow *owner = weakSelf;
        if (!owner || owner.viewer.ticket != ticket) return;
        [owner start:files folder:folder error:error];
    }];
}

- (void)start:(NSArray<NSURL *> *)files folder:(NSString *)folder error:(NSError *)error {
    if (error) {
        [_spinner stopAnimation:nil];
        [self message:error.localizedDescription];
        return;
    }
    if (folder) _browser = [[HGBFolderBrowser alloc] initWithFolder:folder files:files reader:_reader canvas:_body];
    if (_browser) {
        self.window.minSize = NSMakeSize(810, 460);
        NSRect frame = self.window.frame;
        NSRect screen = self.window.screen.visibleFrame;
        if (frame.size.width < 1240 && screen.size.width > frame.size.width && !(self.window.styleMask & NSWindowStyleMaskFullScreen)) {
            CGFloat width = MIN(1240, screen.size.width);
            frame.origin.x = MAX(NSMinX(screen), MIN(NSMidX(frame) - width / 2, NSMaxX(screen) - width));
            frame.size.width = width;
            [self.window setFrame:frame display:NO];
        }
        _browser.view.frame = _stage.bounds;
        _browser.view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [_stage addSubview:_browser.view];
        [_stage layoutSubtreeIfNeeded];
        __weak HGBWindow *weakSelf = self;
        _browser.onSelect = ^(NSArray<NSURL *> *visible, NSUInteger index) {
            [weakSelf browse:visible index:index];
        };
        _browser.onRead = ^{
            HGBWindow *owner = weakSelf;
            if (owner.viewer.kind == hgb_Kind_Loading) [owner.window makeFirstResponder:nil];
            else if (owner.viewer.kind == hgb_Kind_Failed) NSBeep();
            else [owner focusReader];
        };
    }
    _files = _browser ? _browser.files : files;
    _showThumbnails = _browser || _files.count > 1;
    _viewer = hgb_open(&_viewer, _files.count);
    [self readSelection];
}

- (void)browse:(NSArray<NSURL *> *)files index:(NSUInteger)index {
    if (index >= files.count) return;
    BOOL same = [_files[_viewer.file] isEqual:files[index]];
    _files = files;
    [self transition:hgb_filter(&_viewer, files.count, index, same)];
    if (same) [self updateControls];
}

- (void)updateFileNames:(NSDictionary<NSString *, NSURL *> *)moves {
    [_browser updateFileNames:moves];
    NSMutableArray *updated = nil;
    for (NSUInteger i = 0; i < _files.count; i++) {
        NSURL *newURL = moves[HGBFileKey(_files[i])];
        if (!newURL) continue;
        if (!updated) updated = _files.mutableCopy;
        updated[i] = newURL;
    }
    if (!updated) return;
    BOOL activeMoved = ![_files[_viewer.file] isEqual:updated[_viewer.file]];
    if (activeMoved) [self removeFindBar];
    _files = updated;
    [_reader cancelPreloads];
    _changingMode = YES;
    [_list reloadData];
    [self updateSidebar];
    [_board updateFiles:_files book:_asset.pdf ? _files[_viewer.file] : nil];
    _changingMode = NO;
    if (activeMoved && _viewer.kind == hgb_Kind_Loading) {
        [self readSelection];
    } else {
        [self updateControls];
    }
}

- (HGBTarget)target {
    NSSize view = _body.bounds.size;
    return (HGBTarget){{MAX(view.width, 1), MAX(view.height, 1)}, self.window.backingScaleFactor ?: 1, 0};
}

- (void)readSelection {
    [_contents close];
    [self removeFindBar];
    [_position abortEditing];
    [_board removeFromSuperview];
    _board = nil;
    [_request cancel];
    [_reader cancelPreloads];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [self clearMessage];
    _pdfThumbs.PDFView = nil;
    _pdfView.hidden = YES;
    _pdfView.document = nil;
    _canvas.hidden = YES;
    [_canvas displayAsset:nil];
    _asset = nil;
    NSURL *url = _files[_viewer.file];
    self.window.title = url.lastPathComponent;
    self.window.subtitle = @"";
    self.window.representedURL = url;
    [self updateSidebar];
    [self updateControls];
    uint64_t ticket = _viewer.ticket;
    __weak HGBWindow *weakSelf = self;
    _request = [_reader read:url target:self.target mode:HGBDisplay completion:^(HGBAsset *asset, NSError *error) {
        [weakSelf present:asset error:error ticket:ticket];
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        HGBWindow *owner = weakSelf;
        if (owner && owner.viewer.ticket == ticket && owner.viewer.kind == hgb_Kind_Loading)
            [owner->_spinner startAnimation:nil];
    });
}

- (void)present:(HGBAsset *)asset error:(NSError *)error ticket:(uint64_t)ticket {
    hgb_Kind kind = asset.pdf ? hgb_Kind_Pdf : (asset.image ? hgb_Kind_Image : hgb_Kind_Failed);
    hgb_Viewer next = hgb_finish(&_viewer, ticket, kind, asset.pages);
    if (next.kind == hgb_Kind_Loading || _viewer.kind != hgb_Kind_Loading) return;
    _viewer = next;
    _asset = asset;
    [_spinner stopAnimation:nil];
    if (_viewer.kind == hgb_Kind_Failed) {
        [self message:error.localizedDescription ?: @"The file cannot be displayed."];
    } else if (_viewer.kind == hgb_Kind_Pdf) {
        [self showPDF:asset.pdf];
    } else {
        if (!_canvas) {
            _canvas = [[HGBCanvas alloc] initWithFrame:_body.bounds];
            _canvas.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            __weak HGBWindow *weakSelf = self;
            _canvas.didZoom = ^{ [weakSelf canvasChanged]; };
            [_body addSubview:_canvas];
        }
        _canvas.hidden = NO;
        [_canvas displayAsset:asset];
        if (!_browser.hasBrowserFocus) [self.window makeFirstResponder:_canvas];
        [self preloadNeighbors];
    }
    [self updateSidebar];
    [self updateControls];
}

- (void)preloadNeighbors {
    HGBTarget target = self.target;
    for (NSNumber *direction in @[@(hgb_Step_NextFile), @(hgb_Step_PreviousFile)]) {
        hgb_Viewer adjacent = hgb_step(&_viewer, direction.unsignedCharValue);
        if (adjacent.file == _viewer.file) continue;
        NSURL *url = _files[adjacent.file];
        if (![url.pathExtension.lowercaseString isEqualToString:@"pdf"]) {
            [_reader read:url target:target mode:HGBPreload completion:nil];
        }
    }
}

- (void)canvasChanged {
    if (_board || _viewer.kind != hgb_Kind_Image) return;
    [self updateControls];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refine) object:nil];
    // Cancellation alone cannot revoke a finished read awaiting delivery on the main queue.
    _canvasRevision++;
    [_request cancel];
    if ([_asset needsResamplingForTarget:_canvas.target]) {
        [self performSelector:@selector(refine) withObject:nil afterDelay:0.09];
    }
}

- (void)refine {
    uint64_t ticket = _viewer.ticket;
    NSUInteger revision = _canvasRevision;
    __weak HGBWindow *weakSelf = self;
    HGBTarget target = _canvas.target;
    HGBRead mode = target.zoom == 0 ? HGBRefit : HGBDisplay;
    _request = [_reader read:_files[_viewer.file] target:target mode:mode completion:^(HGBAsset *asset, NSError *error) {
        HGBWindow *owner = weakSelf;
        if (!owner || owner.viewer.ticket != ticket || owner.board || owner->_canvasRevision != revision) return;
        if (!asset.image) {
            owner.window.subtitle = error.localizedDescription ?: @"Could not resize the preview.";
            return;
        }
        owner->_asset = asset;
        [owner.canvas displayAsset:asset];
        [owner updateControls];
    }];
}

static const NSEdgeInsets PDFMargins = {9, 18, 9, 18};

- (void)showPDF:(PDFDocument *)document {
    if (!_pdfView) {
        _pdfView = [[HGBPDFView alloc] initWithFrame:_body.bounds];
        _pdfView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _pdfView.delegate = self;
        _pdfView.displaysPageBreaks = YES;
        _pdfView.pageBreakMargins = PDFMargins;
        _pdfView.backgroundColor = NSColor.underPageBackgroundColor;
        [_body addSubview:_pdfView];
        for (NSString *name in @[PDFViewPageChangedNotification, PDFViewScaleChangedNotification]) {
            [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(pdfChanged:) name:name object:_pdfView];
        }
    }
    _changingMode = YES;
    _pdfView.hidden = NO;
    _pdfView.document = document;
    _pdfView.minScaleFactor = 0.05;
    _pdfView.maxScaleFactor = 32;
    [self displayPDFMode:_viewer.pdf_mode index:0 zoom:0];
}

- (void)displayPDFMode:(hgb_Mode)mode index:(NSUInteger)index zoom:(double)zoom {
    _changingMode = YES;
    _viewer.pdf_mode = mode;
    _viewer.page = index;
    _pdfView.hidden = NO;
    _pdfView.displaysAsBook = mode == hgb_Mode_TwoPages && _viewer.separate_cover;
    _pdfView.displayMode = mode == hgb_Mode_TwoPages ? kPDFDisplayTwoUp :
        (mode == hgb_Mode_Single ? kPDFDisplaySinglePage : kPDFDisplaySinglePageContinuous);
    BOOL rtl = mode == hgb_Mode_TwoPages && _rightToLeft;
    if (_pdfView.displaysRTL != rtl) {
        _pdfView.displaysRTL = rtl;
        // Changing direction alone does not invalidate PDFKit's existing spread.
        [_pdfView layoutDocumentView];
    }
    _pdfView.autoScales = zoom == 0;
    if (zoom > 0) _pdfView.scaleFactor = zoom;
    [_pdfView goToPage:[_asset.pdf pageAtIndex:index]];
    if (index == 0) [self revealPDFStart];
    _changingMode = NO;
    if (!_browser.hasBrowserFocus) [self.window makeFirstResponder:_pdfView];
}

- (IBAction)toggleCover:(id)sender {
    if (![self enabled:@selector(toggleCover:) tag:0]) return;
    _viewer.separate_cover = !_viewer.separate_cover;
    [self displayPDFMode:_viewer.pdf_mode index:_viewer.page zoom:self.fitting ? 0 : self.zoom];
    [self updateControls];
}

- (IBAction)toggleRightToLeft:(id)sender {
    if (![self enabled:@selector(toggleRightToLeft:) tag:0]) return;
    _rightToLeft = !_rightToLeft;
    [self displayPDFMode:_viewer.pdf_mode index:_viewer.page zoom:self.fitting ? 0 : self.zoom];
    [self updateControls];
}

- (IBAction)togglePageBreaks:(id)sender {
    if (![self enabled:@selector(togglePageBreaks:) tag:0]) return;
    PDFPage *page = [_asset.pdf pageAtIndex:_viewer.page];
    NSPoint center = NSMakePoint(NSMidX(_pdfView.bounds), NSMidY(_pdfView.bounds));
    NSPoint anchor = [_pdfView convertPoint:center toPage:page];
    _changingMode = YES;
    _pdfView.displaysPageBreaks = !_pdfView.displaysPageBreaks;
    if (_pdfView.displaysPageBreaks) _pdfView.pageBreakMargins = PDFMargins;
    [_pdfView layoutDocumentView];
    NSView *document = _pdfView.documentView;
    NSPoint point = [document convertPoint:[_pdfView convertPoint:anchor fromPage:page] fromView:_pdfView];
    NSRect visible = document.visibleRect;
    [document scrollPoint:NSMakePoint(point.x - NSWidth(visible) / 2, point.y - NSHeight(visible) / 2)];
    _changingMode = NO;
    [self updateControls];
}

- (void)revealPDFStart {
    [_pdfView layoutSubtreeIfNeeded];
    NSView *document = _pdfView.documentView;
    NSRect visible = document.visibleRect;
    CGFloat y = document.isFlipped ? NSMinY(document.bounds) : NSMaxY(document.bounds) - NSHeight(visible);
    [document scrollPoint:NSMakePoint(NSMinX(visible), y)];
}

- (void)pdfChanged:(NSNotification *)notification {
    if (_board || _changingMode || _viewer.kind != hgb_Kind_Pdf || !_pdfView.currentPage) return;
    NSUInteger page = [_asset.pdf indexForPage:_pdfView.currentPage];
    hgb_Position position = hgb_position(&_viewer, false);
    hgb_Span shown = hgb_spread(&position, _viewer.pdf_mode);
    // PDFKit can report either visible page, not necessarily the one the user chose.
    if (page < shown.start || page >= shown.end) _viewer = hgb_jump(&_viewer, page, false);
    [self updateControls];
}

- (void)PDFViewWillClickOnLink:(PDFView *)sender withURL:(NSURL *)url {
    if (![@[@"https", @"http"] containsObject:url.scheme.lowercaseString]) {
        NSBeep();
        return;
    }
    NSAlert *prompt = [NSAlert new];
    prompt.messageText = @"Open this link in your browser?";
    prompt.informativeText = url.absoluteString;
    [prompt addButtonWithTitle:@"Cancel"];
    [prompt addButtonWithTitle:@"Open Link"];
    [prompt beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse result) {
        if (result == NSAlertSecondButtonReturn && ![NSWorkspace.sharedWorkspace openURL:url]) NSBeep();
    }];
}

#pragma mark - Presentation

- (hgb_Mode)mode {
    return _board ? _board.mode : (_viewer.kind == hgb_Kind_Pdf ? _viewer.pdf_mode : hgb_Mode_Single);
}

- (hgb_Position)position {
    return _board ? _board.position : hgb_position(&_viewer, false);
}

- (IBAction)changeMode:(id)sender {
    if (sender == _layouts && _layouts.selectedIndex < 0) return;
    hgb_Mode mode = sender == _layouts ? _layouts.subitems[_layouts.selectedIndex].tag : [sender tag];
    if (![self enabled:@selector(changeMode:) tag:mode]) return;
    if (mode == self.mode) {
        if ([sender isKindOfClass:NSMenuItem.class] && mode == hgb_Mode_Contact) [self finishBoard:NO];
        return;
    }
    [_position abortEditing];
    if (mode == hgb_Mode_Contact) {
        [_contents close];
        [self removeFindBar];
        _returnMode = self.mode;
        _returnIndex = self.position.index;
        _returnZoom = self.fitting ? 0 : self.zoom;
    }
    double zoom = self.mode == hgb_Mode_Contact ? _returnZoom : (self.fitting ? 0 : self.zoom);
    [self showMode:mode index:self.position.index zoom:mode == hgb_Mode_Contact ? 0 : zoom];
}

- (void)finishBoard:(BOOL)cancelled {
    BOOL contact = _board.mode == hgb_Mode_Contact;
    NSUInteger index = cancelled ? (contact ? _returnIndex : _viewer.file) : _board.position.index;
    double zoom = contact ? _returnZoom : (_board.fitting ? 0 : _board.zoom);
    [self showMode:contact ? _returnMode : hgb_Mode_Single index:index zoom:zoom];
}

- (void)showMode:(hgb_Mode)mode index:(NSUInteger)index zoom:(double)zoom {
    _changingMode = YES;
    [_board removeFromSuperview];
    _board = nil;
    BOOL pdf = _viewer.kind == hgb_Kind_Pdf;
    if (mode == hgb_Mode_Contact || (!pdf && mode != hgb_Mode_Single)) {
        [_reader cancelPreloads];
        [_request cancel];
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refine) object:nil];
        _pdfView.hidden = YES;
        _canvas.hidden = YES;
        hgb_Position position = hgb_position(&_viewer, false);
        position.index = index;
        _board = [[HGBBoard alloc] initWithFrame:_body.bounds mode:mode position:position files:_files
                                           book:pdf ? _files[_viewer.file] : nil];
        __weak HGBWindow *weakSelf = self;
        _board.didChange = ^{ [weakSelf boardChanged]; };
        _board.finish = ^(BOOL cancel) { [weakSelf finishBoard:cancel]; };
        [_body addSubview:_board];
        [self updateSidebar];
        [_board zoomTo:zoom];
        [self.window makeFirstResponder:_board];
    } else if (pdf) {
        [self updateSidebar];
        [self displayPDFMode:mode index:index zoom:zoom];
    } else if (index != _viewer.file) {
        [self transition:hgb_jump(&_viewer, index, true)];
    } else {
        _canvas.hidden = NO;
        [self updateSidebar];
        [_canvas zoomTo:zoom];
        [self.window makeFirstResponder:_canvas];
        [self preloadNeighbors];
    }
    _changingMode = NO;
    [self updateControls];
}

- (NSUInteger)fileIndex {
    return _board && !_asset.pdf ? _board.position.index : _viewer.file;
}

- (void)boardChanged {
    if (_browser && !_asset.pdf) [_browser selectDocument:self.fileIndex];
    if (!_fileScroll.hidden && _list && (NSUInteger)_list.selectedRow != self.fileIndex) {
        [_list selectRowIndexes:[NSIndexSet indexSetWithIndex:self.fileIndex] byExtendingSelection:NO];
        [_list scrollRowToVisible:self.fileIndex];
    }
    [self updateControls];
}

#pragma mark - Thumbnails

- (void)makeFileList {
    _fileScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 170, _stage.bounds.size.height)];
    _fileScroll.hasVerticalScroller = YES;
    _fileScroll.autohidesScrollers = YES;
    _fileScroll.autoresizingMask = NSViewHeightSizable;
    _list = [[NSTableView alloc] initWithFrame:_fileScroll.bounds];
    _list.style = NSTableViewStyleSourceList;
    _list.headerView = nil;
    _list.rowHeight = 118;
    _list.allowsEmptySelection = NO;
    _list.allowsMultipleSelection = NO;
    _list.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"File"];
    column.resizingMask = NSTableColumnAutoresizingMask;
    column.width = 148;
    [_list addTableColumn:column];
    _list.dataSource = self;
    _list.delegate = self;
    _fileScroll.documentView = _list;
    [_stage addSubview:_fileScroll];
    [_list reloadData];
}

- (void)updateSidebar {
    if (_browser) {
        if (!_showThumbnails && _browser.hasBrowserFocus) [self focusReader];
        _browser.browserVisible = _showThumbnails;
        [_browser selectDocument:self.fileIndex];
        return;
    }
    BOOL sidebar = _showThumbnails && self.mode != hgb_Mode_Contact;
    BOOL files = sidebar && _viewer.files > 1;
    BOOL pages = sidebar && !files && _viewer.kind == hgb_Kind_Pdf;
    if (files && !_list) [self makeFileList];
    if (pages && !_pdfThumbs) {
        _pdfThumbs = [[PDFThumbnailView alloc] initWithFrame:NSMakeRect(0, 0, 170, _stage.bounds.size.height)];
        _pdfThumbs.autoresizingMask = NSViewHeightSizable;
        _pdfThumbs.thumbnailSize = NSMakeSize(122, 146);
        _pdfThumbs.maximumNumberOfColumns = 1;
        _pdfThumbs.allowsDragging = NO;
        [_stage addSubview:_pdfThumbs];
    }
    _pdfThumbs.PDFView = pages ? _pdfView : nil;
    if (_fileScroll && _fileScroll.hidden == files) {
        if (!files && self.window.firstResponder == _list) [self focusReader];
        BOOL changing = _changingMode;
        _changingMode = YES;
        _fileScroll.hidden = !files;
        [_list reloadData];
        _changingMode = changing;
    }
    _pdfThumbs.hidden = !pages;
    CGFloat inset = files || pages ? 170 : 0;
    _body.frame = NSMakeRect(inset, 0, _stage.bounds.size.width - inset, _stage.bounds.size.height);
    if (files && _list.selectedRow != (NSInteger)self.fileIndex) {
        [_list selectRowIndexes:[NSIndexSet indexSetWithIndex:self.fileIndex] byExtendingSelection:NO];
        [_list scrollRowToVisible:self.fileIndex];
    }
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return _fileScroll.hidden ? 0 : _files.count;
}

- (void)tableView:(NSTableView *)tableView didRemoveRowView:(NSTableRowView *)rowView forRow:(NSInteger)row {
    HGBCell *cell = [rowView viewAtColumn:0];
    [cell discardThumbnail];
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    HGBCell *cell = [tableView makeViewWithIdentifier:@"thumbnail" owner:self];
    if (!cell) cell = [[HGBCell alloc] initWithFrame:NSMakeRect(0, 0, column.width, tableView.rowHeight)];
    NSURL *url = _files[row];
    cell.textField.stringValue = url.lastPathComponent;
    cell.toolTip = url.lastPathComponent;
    BOOL pdf = [url.pathExtension.lowercaseString isEqualToString:@"pdf"];
    cell.imageView.image = Symbol(pdf ? @"doc.richtext" : @"photo", pdf ? @"PDF" : @"Image");
    __weak HGBCell *weakCell = cell;
    NSUInteger reuseCount = cell.reuseCount;
    HGBTarget thumb = {{112, 112}, self.window.backingScaleFactor ?: 1, 0};
    cell.request = [_reader read:url target:thumb mode:HGBThumbnail completion:^(HGBAsset *asset, NSError *error) {
        HGBCell *target = weakCell;
        if (!target || target.reuseCount != reuseCount) return;
        if (asset.image) {
            target.imageView.image = [[NSImage alloc] initWithCGImage:asset.image size:NSZeroSize];
        } else {
            target.imageView.image = Symbol(@"exclamationmark.triangle", error.localizedDescription);
            target.toolTip = error.localizedDescription;
        }
    }];
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if (_changingMode || _list.selectedRow < 0 || (NSUInteger)_list.selectedRow == self.fileIndex) return;
    if (_board) [_board selectIndex:_list.selectedRow];
    else [self transition:hgb_jump(&_viewer, _list.selectedRow, true)];
}

- (IBAction)setSidebar:(id)sender {
    if (!_browser && self.mode == hgb_Mode_Contact) [self finishBoard:NO];
    if (_showThumbnails != ([sender tag] == 1)) [self toggleThumbnails:sender];
}

- (IBAction)toggleThumbnails:(id)sender {
    if (!_browser && self.mode == hgb_Mode_Contact) {
        [self finishBoard:NO];
        if (_showThumbnails) return;
    }
    NSView *document = _pdfView.documentView;
    BOOL atTop = _asset.pdf && !_viewer.page && (document.isFlipped
        ? NSMinY(document.visibleRect) <= NSMinY(document.bounds) + 1
        : NSMaxY(document.visibleRect) >= NSMaxY(document.bounds) - 1);
    _showThumbnails = !_showThumbnails;
    [self updateSidebar];
    if (atTop) [self revealPDFStart];
    [self updateControls];
}

#pragma mark - Commands

- (IBAction)openSeparately:(id)sender {
    if (![self enabled:@selector(openSeparately:) tag:0]) return;
    NSURL *file = _files[self.fileIndex];
    // Files from an enumerated folder may rely on the user's grant for that folder.
    NSURL *parent = file.URLByDeletingLastPathComponent;
    NSURL *scope = nil;
    for (NSURL *url in _access) {
        if (![url.path isEqual:parent.path]) continue;
        if (![url startAccessingSecurityScopedResource]) { NSBeep(); return; }
        scope = url;
        break;
    }
    HGBWindow *reader = [(HGBApp *)NSApp.delegate makeWindow];
    if (scope) [reader->_access addObject:scope];
    [reader prepareToOpen:@[file]];
    [reader start:@[file] folder:nil error:nil];
    [reader showWindow:sender];
}

- (IBAction)showContents:(id)sender {
    if (_contents.shown) { [_contents close]; return; }
    if (![self enabled:@selector(showContents:) tag:0]) return;
    HGBContents *contents = [HGBContents new];
    contents.root = _asset.pdf.outlineRoot;
    __weak HGBWindow *weakSelf = self;
    contents.openDestination = ^(PDFDestination *destination) {
        HGBWindow *owner = weakSelf;
        PDFPage *page = destination.page;
        if (!owner || owner.board || !page.document || page.document != owner.pdfView.document) return;
        NSUInteger index = [page.document indexForPage:page];
        if (index >= owner.viewer.pages) { NSBeep(); return; }
        PDFDestination *target = destination.copy;
        target.zoom = kPDFDestinationUnspecifiedValue;
        [owner->_contents close];
        [owner leaveFindLocation];
        owner->_viewer = hgb_jump(&owner->_viewer, index, false);
        [owner.pdfView goToDestination:target];
        [owner updateControls];
        [owner focusReader];
    };
    _contents = [NSPopover new];
    _contents.delegate = self;
    _contents.behavior = NSPopoverBehaviorTransient;
    _contents.contentViewController = contents;
    [_contents showRelativeToRect:NSMakeRect(12, NSMaxY(_pdfView.bounds) - 2, 1, 1)
                           ofView:_pdfView preferredEdge:NSRectEdgeMinY];
    [contents.view.window makeFirstResponder:((NSScrollView *)contents.view).documentView];
}

- (void)popoverDidClose:(NSNotification *)notification {
    if (notification.object == _contents) _contents = nil;
}

static void InfoRow(NSGridView *grid, NSString *name, id value) {
    if (![value isKindOfClass:NSString.class] || ![value length]) return;
    NSTextField *key = [NSTextField labelWithString:name];
    key.textColor = NSColor.secondaryLabelColor;
    key.alignment = NSTextAlignmentRight;
    NSTextField *text = [NSTextField labelWithString:value];
    text.selectable = YES;
    text.lineBreakMode = NSLineBreakByTruncatingMiddle;
    text.toolTip = value;
    [text.widthAnchor constraintEqualToConstant:220].active = YES;
    [grid addRowWithViews:@[key, text]];
}

- (IBAction)showInformation:(id)sender {
    if (![self enabled:@selector(showInformation:) tag:0]) return;
    NSGridView *grid = [NSGridView new];
    grid.rowSpacing = 8;
    grid.columnSpacing = 12;
    InfoRow(grid, @"Name", _files[_viewer.file].lastPathComponent);
    InfoRow(grid, @"Kind", _asset.format);
    InfoRow(grid, @"File size", [NSByteCountFormatter stringFromByteCount:_asset.bytes countStyle:NSByteCountFormatterCountStyleFile]);
    PDFDocument *pdf = _asset.pdf;
    if (pdf) {
        NSDictionary *metadata = pdf.documentAttributes;
        InfoRow(grid, @"Title", metadata[PDFDocumentTitleAttribute]);
        InfoRow(grid, @"Author", metadata[PDFDocumentAuthorAttribute]);
        InfoRow(grid, @"Pages", @(_asset.pages).stringValue);
        NSUInteger index = self.position.index;
        PDFPage *page = [pdf pageAtIndex:index];
        if (page) {
            NSSize size = HGBPDFCropSize(page);
            InfoRow(grid, [NSString stringWithFormat:@"Page %lu", index + 1],
                    [NSString stringWithFormat:@"%g × %g pt", size.width, size.height]);
            InfoRow(grid, @"Rotation", [NSString stringWithFormat:@"%ld°", (long)page.rotation]);
        }
        InfoRow(grid, @"Copy text", pdf.allowsCopying ? @"Allowed" : @"Restricted");
        InfoRow(grid, @"Printing", pdf.allowsPrinting ? @"Allowed" : @"Restricted");
    } else {
        hgb_Size pixels = _asset.plan.pixels;
        InfoRow(grid, @"Dimensions", [NSString stringWithFormat:@"%.0f × %.0f pixels", pixels.w, pixels.h]);
        InfoRow(grid, @"Color model", _asset.colorModel);
        InfoRow(grid, @"Color profile", _asset.colorProfile);
        InfoRow(grid, @"Preview", [NSString stringWithFormat:@"%zu × %zu pixels",
            CGImageGetWidth(_asset.image), CGImageGetHeight(_asset.image)]);
        InfoRow(grid, @"Preview bitmap", [NSByteCountFormatter stringFromByteCount:_asset.rasterBytes
            countStyle:NSByteCountFormatterCountStyleMemory]);
    }
    [grid columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
    [grid setFrameSize:grid.fittingSize];
    NSAlert *sheet = [NSAlert new];
    sheet.messageText = @"File Information";
    sheet.icon = Symbol(pdf ? @"doc.richtext" : @"photo", _asset.format);
    sheet.accessoryView = grid;
    [sheet addButtonWithTitle:@"Done"];
    [sheet beginSheetModalForWindow:self.window completionHandler:nil];
}

- (void)transition:(hgb_Viewer)next {
    BOOL newFile = next.ticket != _viewer.ticket;
    BOOL newPage = next.page != _viewer.page;
    _viewer = next;
    if (newFile) {
        [self readSelection];
    } else if (newPage) {
        [self leaveFindLocation];
        [_pdfView goToPage:[_asset.pdf pageAtIndex:next.page]];
        [self updateControls];
    }
}

- (IBAction)visitHistory:(id)sender {
    if (![self enabled:@selector(visitHistory:) tag:[sender tag]]) return;
    [self leaveFindLocation];
    if ([sender tag]) [_pdfView goForward:sender];
    else [_pdfView goBack:sender];
}

- (IBAction)navigate:(id)sender {
    hgb_Step step = (hgb_Step)[sender tag];
    if ([self movesBoard:step]) [_board selectIndex:[self boardDestination:step]];
    else [self transition:hgb_step(&_viewer, step)];
}

- (BOOL)movesBoard:(hgb_Step)step {
    return _board && (!_asset.pdf || (step != hgb_Step_NextFile && step != hgb_Step_PreviousFile));
}

- (NSUInteger)boardDestination:(hgb_Step)step {
    hgb_Position pos = _board.position;
    BOOL fileStep = step == hgb_Step_NextFile || step == hgb_Step_PreviousFile;
    return hgb_advance(&pos, fileStep ? hgb_Mode_Single : self.mode, step);
}

- (void)goToIndex:(NSUInteger)index {
    if (index >= self.position.count) { NSBeep(); return; }
    if (_board) [_board selectIndex:index];
    else [self transition:hgb_jump(&_viewer, index, false)];
}

- (void)focusReader {
    NSView *reader = _board ?: (_asset.pdf ? (NSView *)_pdfView : _canvas);
    [self.window makeFirstResponder:reader];
}

- (void)commitNumber:(NSTextField *)field {
    NSInteger number = field.integerValue;
    [self focusReader];
    [self goToIndex:number - 1];
    [self updateControls];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)editor doCommandBySelector:(SEL)command {
    if (control == _findField) {
        if (command == @selector(cancelOperation:)) {
            [self dismissFind:nil];
            return YES;
        }
        if (command == @selector(insertNewline:)) {
            [self searchBackwards:(NSApp.currentEvent.modifierFlags & NSEventModifierFlagShift) != 0];
            return YES;
        }
        return NO;
    }
    if (control != _position || command != @selector(cancelOperation:)) return NO;
    [_position abortEditing];
    [self focusReader];
    [self updateControls];
    return YES;
}

- (BOOL)control:(NSControl *)control didFailToFormatString:(NSString *)string errorDescription:(NSString *)error {
    NSBeep();
    [control.currentEditor selectAll:nil];
    if (error) NSAccessibilityPostNotificationWithUserInfo(control, NSAccessibilityAnnouncementRequestedNotification,
        @{NSAccessibilityAnnouncementKey: error, NSAccessibilityPriorityKey: @(NSAccessibilityPriorityHigh)});
    return NO;
}

- (IBAction)goToNumber:(id)sender {
    hgb_Position pos = self.position;
    if (pos.count < 2) return;
    if (self.window.toolbar.visible && _position.window && !_position.hiddenOrHasHiddenAncestor &&
        [self.window makeFirstResponder:_position]) {
        [_position selectText:nil];
        return;
    }
    // The Go menu and Command-L must still work with the toolbar hidden.
    NSString *title = _viewer.kind == hgb_Kind_Pdf ? @"Go to page" : @"Go to file";
    [self promptForNumber:title value:pos.index + 1 minimum:1 maximum:pos.count button:@"Go"
        completion:^(NSUInteger value) { [self goToIndex:value - 1]; }];
}

- (void)promptForNumber:(NSString *)title value:(NSUInteger)value minimum:(NSUInteger)low
                maximum:(NSUInteger)high button:(NSString *)button completion:(void (^)(NSUInteger))completion {
    NSAlert *alert = [NSAlert new];
    alert.messageText = title;
    alert.informativeText = [NSString stringWithFormat:@"Enter a whole number from %lu to %lu.", low, high];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 240, 24)];
    field.integerValue = value;
    HGBIntegerFormatter *number = [HGBIntegerFormatter new];
    number.minimum = low;
    number.count = high;
    field.formatter = number;
    field.delegate = self;
    field.accessibilityLabel = title;
    alert.accessoryView = field;
    field.target = [alert addButtonWithTitle:button];
    field.action = @selector(performClick:);
    [alert addButtonWithTitle:@"Cancel"];
    alert.window.initialFirstResponder = field;
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse result) {
        if (result != NSAlertFirstButtonReturn) return;
        NSInteger input = field.integerValue;
        if (input < (NSInteger)low || input > (NSInteger)high) { NSBeep(); return; }
        completion(input);
    }];
}

#pragma mark - PDF Find

- (IBAction)sortDocuments:(id)sender {
    _browser.sortOrder = [sender tag];
}

- (IBAction)filterDocuments:(id)sender {
    if (!_browser) return;
    if (!_showThumbnails) [self toggleThumbnails:sender];
    [self.window makeFirstResponder:_browser.filterField];
    [_browser.filterField selectText:nil];
}

- (IBAction)findInPDF:(id)sender {
    if (![self enabled:@selector(findInPDF:) tag:0]) return;
    if (!_findBar) {
        _findField = [NSSearchField new];
        _findField.placeholderString = @"Find in PDF";
        _findField.accessibilityLabel = @"Find in PDF";
        _findField.delegate = self;
        _findField.sendsSearchStringImmediately = YES;
        _findField.target = self;
        _findField.action = @selector(queryChanged:);
        NSMenu *options = [[NSMenu alloc] initWithTitle:@"Find Options"];
        [options addItemWithTitle:@"Match Case" action:@selector(toggleMatchCase:) keyEquivalent:@""].target = self;
        _findField.searchMenuTemplate = options;
        _findStatus = Label(@"", 11, NSFontWeightRegular);
        _findStatus.textColor = NSColor.secondaryLabelColor;
        [_findStatus.widthAnchor constraintEqualToConstant:86].active = YES;
        _findSteps = [NSSegmentedControl segmentedControlWithImages:
            @[Symbol(@"chevron.up", @"Previous match"), Symbol(@"chevron.down", @"Next match")]
            trackingMode:NSSegmentSwitchTrackingMomentary target:self action:@selector(findMatch:)];
        [_findSteps setToolTip:@"Find Previous (⇧⌘G)" forSegment:0];
        [_findSteps setToolTip:@"Find Next (⌘G)" forSegment:1];
        _findSteps.enabled = NO;
        NSButton *done = [NSButton buttonWithTitle:@"Done" target:self action:@selector(dismissFind:)];
        _findBar = [NSStackView stackViewWithViews:@[_findField, _findStatus, _findSteps, done]];
        _findBar.edgeInsets = NSEdgeInsetsMake(0, 10, 0, 10);
        _findBar.spacing = 6;
        _findBar.detachesHiddenViews = NO;
        _findBar.distribution = NSStackViewDistributionFill;
        _findBar.translatesAutoresizingMaskIntoConstraints = NO;
        [_findField setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        [_findField setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        [_body addSubview:_findBar];
        [NSLayoutConstraint activateConstraints:@[
            [_findBar.leadingAnchor constraintEqualToAnchor:_body.leadingAnchor],
            [_findBar.trailingAnchor constraintEqualToAnchor:_body.trailingAnchor],
            [_findBar.topAnchor constraintEqualToAnchor:_body.topAnchor],
            [_findBar.heightAnchor constraintEqualToConstant:40]
        ]];
        _pdfView.frame = NSMakeRect(0, 0, NSWidth(_body.bounds), NSHeight(_body.bounds) - 40);
        [_body layoutSubtreeIfNeeded];
    }
    [self.window makeFirstResponder:_findField];
    [_findField selectText:nil];
}

- (IBAction)findPDFSelection:(id)sender {
    if (![self enabled:@selector(findPDFSelection:) tag:0]) return;
    PDFSelection *selection = _pdfView.currentSelection;
    PDFPage *page = selection.pages.firstObject;
    NSString *text = selection.string;
    if (!text.length) { NSBeep(); return; }
    [self cancelSearch];
    [self findInPDF:sender];
    _query = text.copy;
    _findField.stringValue = _query;
    [_findField selectText:nil];
    _found = selection;
    _matchPage = [_asset.pdf indexForPage:page];
    _matchRange = [selection rangeAtIndex:0 onPage:page];
    _findSteps.enabled = YES;
    _findStatus.stringValue = [NSString stringWithFormat:@"Page %lu", _matchPage + 1];
}

- (void)cancelSearch {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(findMatch:) object:nil];
    [_search cancel];
    _search = nil;
    [_findQueue cancelAllOperations];
}

- (void)clearMatch {
    if (_found && _pdfView.currentSelection == _found) [_pdfView clearSelection];
    _found = nil;
    _findStatus.stringValue = @"";
}

- (void)leaveFindLocation {
    if (!_findBar) return;
    // A completed miss applies to the entire document, not just the page we left.
    if (_found || _search) [self clearMatch];
    [self cancelSearch];
}

- (void)removeFindBar {
    if (!_findBar) return;
    [self cancelSearch];
    [self clearMatch];
    _query = nil;
    _searchDocument = nil;
    _findField.delegate = nil;
    [_findField abortEditing];
    [_findBar removeFromSuperview];
    _findBar = nil;
    _findField = nil;
    _matchCase = NO;
    _findSteps = nil;
    _findStatus = nil;
    _pdfView.frame = _body.bounds;
}

- (void)dismissFind:(id)sender {
    [self removeFindBar];
    [self focusReader];
}

- (void)toggleMatchCase:(id)sender {
    if (!_findField) return;
    _matchCase = !_matchCase;
    _findField.placeholderString = _matchCase ? @"Find (Match Case)" : @"Find in PDF";
    _query = nil;
    [self queryChanged:_findField];
}

- (void)queryChanged:(NSSearchField *)sender {
    if (sender != _findField || [_query isEqual:sender.stringValue]) return;
    [self cancelSearch];
    [self clearMatch];
    _query = sender.stringValue.copy;
    _findSteps.enabled = _query.length > 0;
    if (_query.length) [self performSelector:@selector(findMatch:) withObject:nil afterDelay:0.18];
    else _searchDocument = nil;
}

- (IBAction)findMatch:(id)sender {
    [self searchBackwards:sender == _findSteps ? _findSteps.selectedSegment == 0 : [sender tag] < 0];
}

- (void)searchBackwards:(BOOL)backwards {
    if (!_findField || !_asset.pdf.allowsCopying || _board) return;
    [self queryChanged:_findField];
    [self cancelSearch];
    if (!_findSteps.enabled) return;
    if (!_findQueue) {
        _findQueue = [NSOperationQueue new];
        _findQueue.maxConcurrentOperationCount = 1;
        _findQueue.qualityOfService = NSQualityOfServiceUserInitiated;
    }
    _findStatus.stringValue = @"Searching…";
    NSProgress *task = [NSProgress progressWithTotalUnitCount:_viewer.pages];
    _search = task;
    NSURL *url = _files[_viewer.file];
    NSString *query = _query;
    NSStringCompareOptions comparison = _matchCase ? 0 : NSCaseInsensitiveSearch;
    NSUInteger start = _found ? _matchPage : _viewer.page;
    NSRange last = _found ? _matchRange : NSMakeRange(NSNotFound, 0);
    PDFDocument *existing = _searchDocument;
    __weak HGBWindow *weakSelf = self;
    [_findQueue addOperationWithBlock:^{
        // Only the serial search queue reads pages from this document, never the displayed PDF.
        PDFDocument *document = existing ?: [[PDFDocument alloc] initWithURL:url];
        NSUInteger count = document.pageCount;
        NSUInteger index = start;
        NSRange hit = NSMakeRange(NSNotFound, 0);
        BOOL readable = document.allowsCopying && start < count;
        for (NSUInteger step = 0; readable && step < count + (last.location != NSNotFound); step++) {
            @autoreleasepool {
                if (task.cancelled) return;
                index = (start + (backwards ? count - step : step)) % count;
                NSString *text = [document pageAtIndex:index].string;
                if (!text.length) continue;
                NSRange range = NSMakeRange(0, text.length);
                if (!step && last.location != NSNotFound && NSMaxRange(last) <= text.length) {
                    range = backwards ? NSMakeRange(0, last.location) :
                        NSMakeRange(NSMaxRange(last), text.length - NSMaxRange(last));
                }
                hit = [text rangeOfString:query options:comparison | (backwards ? NSBackwardsSearch : 0)
                                    range:range];
                if (hit.location != NSNotFound) break;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            HGBWindow *owner = weakSelf;
            if (!owner || owner->_search != task || task.cancelled) return;
            [owner clearMatch];
            owner->_search = nil;
            owner->_searchDocument = nil;
            if (!readable || index >= owner.viewer.pages) {
                owner.findStatus.stringValue = @"Unavailable";
            } else if (hit.location == NSNotFound) {
                // Both directions wrap: no match means the entire document has been searched.
                owner->_findSteps.enabled = NO;
                owner.findStatus.stringValue = @"No results";
            } else {
                PDFPage *page = [owner.pdfView.document pageAtIndex:index];
                PDFSelection *selection = NSMaxRange(hit) <= page.numberOfCharacters ? [page selectionForRange:hit] : nil;
                if (!selection.string.length || [selection.string compare:query options:comparison] != NSOrderedSame) {
                    owner.findStatus.stringValue = @"Unavailable";
                    return;
                }
                owner->_searchDocument = document;
                owner->_matchPage = index;
                owner->_matchRange = hit;
                [owner goToIndex:index];
                [owner.pdfView setCurrentSelection:selection animate:YES];
                owner->_found = owner.pdfView.currentSelection;
                [owner.pdfView scrollSelectionToVisible:nil];
                owner.findStatus.stringValue = [NSString stringWithFormat:@"Page %lu", index + 1];
            }
        });
    }];
}

#pragma mark - Zoom

- (double)zoom {
    if (_board) return _board.zoom;
    return _viewer.kind == hgb_Kind_Pdf ? _pdfView.scaleFactor : _canvas.zoom;
}

- (BOOL)fitting {
    if (_board) return _board.fitting;
    return _asset.pdf ? _pdfView.autoScales : (_asset.image && _canvas.target.zoom == 0);
}

- (void)zoomTo:(double)zoom {
    if (_board) {
        [_board zoomTo:zoom];
    } else if (_viewer.kind == hgb_Kind_Pdf) {
        _pdfView.autoScales = zoom == 0;
        if (zoom > 0) _pdfView.scaleFactor = zoom;
    } else if (_viewer.kind == hgb_Kind_Image) {
        [_canvas zoomTo:zoom];
    }
    [self updateControls];
}

- (IBAction)zoomIn:(id)sender { [self zoomTo:hgb_zoom_step(self.zoom, true)]; }
- (IBAction)zoomOut:(id)sender { [self zoomTo:hgb_zoom_step(self.zoom, false)]; }
- (IBAction)actualSize:(id)sender { [self zoomTo:1]; }
- (IBAction)fit:(id)sender { [self zoomTo:0]; }

- (IBAction)zoomToWidth:(id)sender {
    if (![self enabled:@selector(zoomToWidth:) tag:0]) return;
    double zoom;
    if (_asset.pdf) {
        // PDFKit scales the gutters and padding along with the page. Allow a point for rounding.
        [_pdfView layoutSubtreeIfNeeded];
        NSView *document = _pdfView.documentView;
        CGFloat width = NSWidth(document.bounds);
        CGFloat available = NSWidth(document.enclosingScrollView.contentView.frame) - 1;
        zoom = width > 0 ? available / width : 0;
    } else {
        NSSize area = _canvas.contentView.bounds.size;
        hgb_Size viewport = {area.width, area.height};
        zoom = hgb_width_zoom(_canvas.orientedPixelWidth, &viewport, _canvas.target.density);
    }
    if (zoom <= 0) { NSBeep(); return; }
    [self zoomTo:MIN(self.maximumZoom, MAX(self.minimumZoom, zoom))];
}

- (IBAction)rotateImage:(id)sender {
    if ([self enabled:@selector(rotateImage:) tag:0]) [_canvas rotateClockwise:[sender tag] == 1];
}

- (IBAction)flipImage:(id)sender {
    if ([self enabled:@selector(flipImage:) tag:0]) [_canvas flipHorizontally:[sender tag] == 1];
}

- (IBAction)resetImageOrientation:(id)sender {
    if ([self enabled:@selector(resetImageOrientation:) tag:0]) [_canvas resetOrientation];
}

- (IBAction)revealPDFSelection:(id)sender {
    if ([self enabled:@selector(revealPDFSelection:) tag:0]) [_pdfView scrollSelectionToVisible:sender];
}

- (IBAction)zoomToSelection:(id)sender {
    PDFSelection *selection = _pdfView.currentSelection;
    PDFPage *page = selection.pages.firstObject;
    if (_board || !_asset.pdf || !page) return;
    NSRect box = [selection boundsForPage:page];
    NSRect displayed = [_pdfView convertRect:box fromPage:page];
    if (NSIsEmptyRect(displayed)) return;
    NSSize room = NSInsetRect(_pdfView.bounds, 24, 24).size;
    [self zoomTo:self.zoom * MIN(room.width / displayed.size.width, room.height / displayed.size.height)];
    [_pdfView goToRect:box onPage:page];
}

+ (NSMenu *)zoomLevels {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Zoom Levels"];
    for (NSNumber *value in @[@25, @50, @75, @100, @125, @150, @200, @250, @400]) {
        NSString *label = [NSString stringWithFormat:@"%@%%", value];
        NSMenuItem *item = [menu addItemWithTitle:label action:@selector(applyPercent:) keyEquivalent:@""];
        item.tag = value.integerValue;
    }
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Custom Zoom…" action:@selector(customZoom:) keyEquivalent:@""];
    return menu;
}

- (double)minimumZoom {
    return self.mode == hgb_Mode_Contact ? 0.5 : (_board ? 0.01 : (_asset.pdf ? 0.05 : 0.0001));
}

- (double)maximumZoom {
    return self.mode == hgb_Mode_Contact ? 2.5 : (_board ? 8 : 32);
}

- (void)customZoom:(id)sender {
    if (!_asset || self.window.attachedSheet) return;
    NSUInteger low = ceil(self.minimumZoom * 100), high = self.maximumZoom * 100;
    NSUInteger percent = MIN(high, MAX(low, (NSUInteger)round(self.zoom * 100)));
    [self promptForNumber:@"Zoom percentage" value:percent minimum:low maximum:high button:@"Zoom"
        completion:^(NSUInteger value) { [self zoomTo:value / 100.0]; }];
}

- (void)applyPercent:(NSMenuItem *)sender { [self zoomTo:sender.tag / 100.0]; }

- (BOOL)enabled:(SEL)action tag:(NSInteger)tag {
    if (action == @selector(zoomToWidth:)) return _asset && !_board && self.mode != hgb_Mode_TwoPages;
    if (action == @selector(toggleCover:) || action == @selector(toggleRightToLeft:))
        return _asset.pdf && self.mode == hgb_Mode_TwoPages && !_position.currentEditor;
    if (action == @selector(togglePageBreaks:)) return !_board && _asset.pdf;
    if (action == @selector(openSeparately:))
        return _asset && (_browser || _files.count > 1) && self.fileIndex < _files.count && !self.window.attachedSheet;
    if (action == @selector(filterDocuments:)) return _browser != nil;
    if (action == @selector(rotateImage:) || action == @selector(flipImage:))
        return !_board && _viewer.kind == hgb_Kind_Image;
    if (action == @selector(resetImageOrientation:))
        return !_board && _viewer.kind == hgb_Kind_Image && _canvas.hasOrientationChange;
    if (action == @selector(showContents:)) return !_board && _asset.pdf.outlineRoot.numberOfChildren > 0;
    if (action == @selector(showInformation:)) return _asset && (!_board || _asset.pdf) && !self.window.attachedSheet;
    if (action == @selector(visitHistory:))
        return !_board && _asset.pdf && !_position.currentEditor && !_findField.currentEditor &&
            (tag ? _pdfView.canGoForward : _pdfView.canGoBack);
    if (action == @selector(findInPDF:)) return !_board && _asset.pdf.allowsCopying;
    if (action == @selector(findPDFSelection:)) {
        if (_board || !_asset.pdf.allowsCopying || _position.currentEditor ||
            _findField.currentEditor || _browser.hasBrowserFocus) return NO;
        PDFSelection *selection = _pdfView.currentSelection;
        PDFPage *page = selection.pages.firstObject;
        return selection.pages.count == 1 && page.document == _asset.pdf &&
            [selection numberOfTextRangesOnPage:page] == 1 && [selection rangeAtIndex:0 onPage:page].length;
    }
    if (action == @selector(findMatch:))
        return !_board && _asset.pdf.allowsCopying && _findField.stringValue.length &&
            (_findSteps.enabled || ![_query isEqual:_findField.stringValue]);
    if (action == @selector(navigate:)) {
        if ([self movesBoard:(hgb_Step)tag]) return [self boardDestination:(hgb_Step)tag] != _board.position.index;
        hgb_Viewer next = hgb_step(&_viewer, (hgb_Step)tag);
        return next.file != _viewer.file || next.page != _viewer.page;
    }
    if (action == @selector(goToNumber:)) return self.position.count > 1;
    if (action == @selector(toggleThumbnails:) || action == @selector(setSidebar:))
        return _browser || _viewer.files > 1 || _viewer.kind == hgb_Kind_Pdf;
    if (action == @selector(changeMode:))
        return _asset && (tag == hgb_Mode_Single || tag == hgb_Mode_Contact || _asset.pdf || _viewer.files > 1);
    if (action == @selector(customZoom:)) return _asset && !self.window.attachedSheet;
    if (action == @selector(applyPercent:))
        return _asset && tag >= self.minimumZoom * 100 && tag <= self.maximumZoom * 100;
    if (action == @selector(revealPDFSelection:) || action == @selector(zoomToSelection:)) {
        if (action == @selector(revealPDFSelection:) && (_position.currentEditor || _findField.currentEditor ||
            _browser.hasBrowserFocus || _search)) return NO;
        return !_board && _asset.pdf && _pdfView.currentSelection.pages.count > 0;
    }
    if (action == @selector(zoomIn:) || action == @selector(zoomOut:) ||
        action == @selector(actualSize:) || action == @selector(fit:)) {
        if (!_asset) return NO;
        if (action == @selector(zoomIn:)) return self.zoom < self.maximumZoom;
        if (action == @selector(zoomOut:)) return self.zoom > self.minimumZoom;
    }
    return YES;
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(toggleCover:)) item.state = _asset.pdf && _viewer.separate_cover;
    if (item.action == @selector(toggleRightToLeft:)) item.state = _asset.pdf && _rightToLeft;
    if (item.action == @selector(togglePageBreaks:)) item.state = _asset.pdf && _pdfView.displaysPageBreaks;
    if (item.action == @selector(toggleMatchCase:)) {
        item.state = _matchCase;
        return _findField != nil;
    }
    if (item.action == @selector(sortDocuments:)) {
        item.state = _browser && _browser.sortOrder == item.tag;
        return _browser != nil;
    }
    if (item.action == @selector(changeMode:)) item.state = _asset && self.mode == item.tag;
    if (item.action == @selector(setSidebar:)) {
        if (item.tag == 1) item.title = _browser ? @"Folder Browser" : @"Thumbnails";
        item.state = (_browser || self.mode != hgb_Mode_Contact) && _showThumbnails == item.tag;
    }
    if (item.action == @selector(navigate:) && (_position.currentEditor || _findField.currentEditor || _browser.filterField.currentEditor ||
        (!item.keyEquivalentModifierMask && _browser.hasBrowserFocus))) return NO;
    if (item.action == @selector(applyPercent:))
        item.state = _asset && !self.fitting && fabs(self.zoom * 100 - item.tag) < 0.01;
    if (item.action == @selector(fit:)) item.state = self.fitting;
    if (item.action == @selector(actualSize:)) item.state = _asset && !self.fitting && fabs(self.zoom - 1) < 0.0001;
    return [self enabled:item.action tag:item.tag];
}

#pragma mark - Toolbar

static NSToolbarItem *ToolbarButton(NSString *identifier, NSString *label, NSString *symbol, id target, SEL action) {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.label = label;
    item.paletteLabel = label;
    item.image = Symbol(symbol, label);
    item.target = target;
    item.action = action;
    return item;
}

static NSToolbarItemGroup *ToolbarPair(NSString *identifier, NSString *label, NSToolbarItem *first, NSToolbarItem *second) {
    NSToolbarItemGroup *group = [[NSToolbarItemGroup alloc] initWithItemIdentifier:identifier];
    group.label = label;
    group.controlRepresentation = NSToolbarItemGroupControlRepresentationExpanded;
    group.subitems = @[first, second];
    return group;
}

- (BOOL)validateToolbarItem:(NSToolbarItem *)item {
    if (item == _layouts) return _asset != nil;
    return [self enabled:item.action tag:item.tag];
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    // Let the variable-width zoom title grow into the flexible space, not move the buttons.
    return @[@"Sidebar", @"Open", NSToolbarFlexibleSpaceItemIdentifier,
             @"Zoom", @"ZoomSteps", NSToolbarSpaceItemIdentifier,
             @"Layout", @"Navigate", @"Position"];
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}

- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)identifier
  willBeInsertedIntoToolbar:(BOOL)flag {
    NSToolbarItem *item;
    if ([identifier isEqualToString:@"Sidebar"]) {
        _sidebar = ToolbarButton(identifier, @"Toggle Sidebar", @"sidebar.leading", self, @selector(toggleThumbnails:));
        _sidebar.navigational = YES;
        return _sidebar;
    } else if ([identifier isEqualToString:@"Open"]) {
        item = ToolbarButton(identifier, @"Open", @"folder", NSApp.delegate, @selector(openDocument:));
        item.toolTip = @"Open files or a folder (⌘O)";
        item.navigational = YES;
        return item;
    } else if ([identifier isEqualToString:@"Layout"]) {
        NSArray *labels = @[@"Single", @"Continuous", @"Two Up", @"Contact Sheet"];
        NSArray<NSString *> *symbols = @[@"rectangle.portrait", @"rectangle.grid.1x2", @"rectangle.split.2x1", @"square.grid.2x2"];
        NSMutableArray *outlines = [NSMutableArray array], *fills = [NSMutableArray array];
        // The native toolbar selection is subtle. A solid glyph also reads without color.
        NSColor *accent = [NSColor.controlAccentColor colorWithSystemEffect:NSColorSystemEffectDeepPressed];
        NSImageSymbolConfiguration *tint = [NSImageSymbolConfiguration configurationWithPaletteColors:@[accent]];
        for (NSUInteger i = 0; i < symbols.count; i++) {
            [outlines addObject:Symbol(symbols[i], labels[i])];
            NSImage *filled = Symbol([symbols[i] stringByAppendingString:@".fill"], labels[i]);
            [fills addObject:[filled imageWithSymbolConfiguration:tint]];
        }
        _layoutOutlines = outlines;
        _layoutFills = fills;
        _layouts = [NSToolbarItemGroup groupWithItemIdentifier:identifier images:_layoutOutlines
            selectionMode:NSToolbarItemGroupSelectionModeSelectOne labels:labels target:self action:@selector(changeMode:)];
        _layouts.controlRepresentation = NSToolbarItemGroupControlRepresentationExpanded;
        _layouts.label = @"Document Layout";
        const hgb_Mode modes[] = {hgb_Mode_Single, hgb_Mode_Continuous, hgb_Mode_TwoPages, hgb_Mode_Contact};
        NSArray *shortcuts = @[@"⌘2", @"⌘1", @"⌘3", @"⌥⌘6"];
        for (NSUInteger i = 0; i < _layouts.subitems.count; i++) {
            NSToolbarItem *layout = _layouts.subitems[i];
            layout.target = self;
            layout.action = @selector(changeMode:);
            layout.tag = modes[i];
            layout.toolTip = [NSString stringWithFormat:@"%@ (%@)", layout.label, shortcuts[i]];
        }
        item = _layouts;
        item.visibilityPriority = NSToolbarItemVisibilityPriorityHigh;
    } else if ([identifier isEqualToString:@"Zoom"]) {
        _scale = [[NSMenuToolbarItem alloc] initWithItemIdentifier:identifier];
        _scale.showsIndicator = YES;
        _scale.autovalidates = NO;
        _scale.label = @"Zoom Levels";
        _scale.visibilityPriority = NSToolbarItemVisibilityPriorityLow;
        _scale.toolTip = @"Choose a zoom level or fit to the window";
        NSMenu *menu = [HGBWindow zoomLevels];
        [menu insertItem:NSMenuItem.separatorItem atIndex:0];
        [menu insertItemWithTitle:@"Zoom to Width" action:@selector(zoomToWidth:) keyEquivalent:@"" atIndex:0];
        [menu insertItemWithTitle:@"Zoom to Fit" action:@selector(fit:) keyEquivalent:@"9" atIndex:0];
        for (NSMenuItem *preset in menu.itemArray) if (!preset.separatorItem) preset.target = self;
        _scale.menu = menu;
        item = _scale;
    } else if ([identifier isEqualToString:@"ZoomSteps"]) {
        NSToolbarItem *out = ToolbarButton(@"ZoomOut", @"Zoom Out", @"minus.magnifyingglass", self, @selector(zoomOut:));
        NSToolbarItem *in = ToolbarButton(@"ZoomIn", @"Zoom In", @"plus.magnifyingglass", self, @selector(zoomIn:));
        out.toolTip = @"Zoom Out (⌘−)";
        in.toolTip = @"Zoom In (⌘+)";
        item = ToolbarPair(identifier, @"Zoom", out, in);
    } else if ([identifier isEqualToString:@"Navigate"]) {
        _back = ToolbarButton(@"Previous", @"Previous", @"chevron.backward", self, @selector(navigate:));
        _forward = ToolbarButton(@"Next", @"Next", @"chevron.forward", self, @selector(navigate:));
        _back.tag = hgb_Step_Previous;
        _forward.tag = hgb_Step_Next;
        item = ToolbarPair(identifier, @"Navigation", _back, _forward);
        item.visibilityPriority = NSToolbarItemVisibilityPriorityHigh;
    } else if ([identifier isEqualToString:@"Position"]) {
        _position = [NSTextField textFieldWithString:@""];
        _position.bezelStyle = NSTextFieldRoundedBezel;
        _position.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
        _position.alignment = NSTextAlignmentCenter;
        _position.delegate = self;
        _position.target = self;
        _position.action = @selector(commitNumber:);
        _positionWidth = [_position.widthAnchor constraintEqualToConstant:64];
        _positionWidth.active = YES;
        item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
        item.label = @"Go to File or Page";
        item.autovalidates = NO;
        item.view = _position;
        item.visibilityPriority = NSToolbarItemVisibilityPriorityHigh;
        item.menuFormRepresentation = [[NSMenuItem alloc] initWithTitle:@"Go to File or Page…"
                                                                 action:@selector(goToNumber:) keyEquivalent:@"l"];
    } else {
        return nil;
    }
    item.paletteLabel = item.label;
    return item;
}

- (void)updateControls {
    hgb_Position pos = self.position;
    BOOL pdf = _viewer.kind == hgb_Kind_Pdf;
    BOOL spread = self.mode == hgb_Mode_TwoPages;
    NSString *unit = pdf ? (spread ? @"spread" : @"page") : (spread ? @"pair" : @"file");
    _back.toolTip = [NSString stringWithFormat:@"Previous %@ (←)", unit];
    _forward.toolTip = [NSString stringWithFormat:@"Next %@ (→)", unit];
    _position.accessibilityLabel = pdf ? @"Page number" : @"File number";
    _position.cell.accessibilityLabel = _position.accessibilityLabel;
    _position.toolTip = pdf ? @"Go to page (⌘L)" : @"Go to file (⌘L)";
    _position.enabled = [self enabled:@selector(goToNumber:) tag:0];
    if (_position && !_position.currentEditor) {
        HGBPositionFormatter *formatter = _position.formatter;
        // NSCell caches formatted values. The number can stay at 1 while its
        // meaning changes from file to page, or from a single page to a spread.
        if (!formatter || formatter.count != pos.count || formatter.mode != self.mode ||
            formatter.separateCover != pos.separate_cover) {
            formatter = [HGBPositionFormatter new];
            formatter.count = pos.count;
            formatter.mode = self.mode;
            formatter.separateCover = pos.separate_cover;
            _position.formatter = formatter;
            NSString *widest = pos.count > 1 ? [NSString stringWithFormat:@"%llu–%llu of %llu",
                pos.count - 1, pos.count, pos.count] : @"1 of 1";
            CGFloat width = [widest sizeWithAttributes:@{NSFontAttributeName: _position.font}].width;
            _positionWidth.constant = MAX(64, ceil(width) + 16);
        }
        _position.objectValue = @(pos.count ? pos.index + 1 : 0);
    }
    NSString *percent = self.zoom < 0.005 ? @"<1%" : [NSString stringWithFormat:@"%.0f%%", self.zoom * 100];
    _scale.enabled = _asset != nil;
    _scale.title = !_asset ? @"—" : (self.fitting ? [@"Fit · " stringByAppendingString:percent] : percent);
    BOOL shown = _showThumbnails && (_browser || self.mode != hgb_Mode_Contact);
    _sidebar.toolTip = [NSString stringWithFormat:@"%@ %@ (⌥⌘S)", shown ? @"Hide" : @"Show",
                        _browser ? @"folder browser" : @"thumbnails"];
    NSInteger selection = -1;
    for (NSUInteger i = 0; i < _layouts.subitems.count; i++) {
        NSToolbarItem *layout = _layouts.subitems[i];
        BOOL active = _asset && layout.tag == self.mode;
        NSImage *icon = active ? _layoutFills[i] : _layoutOutlines[i];
        if (layout.image != icon) layout.image = icon;
        if (active) selection = i;
    }
    if (_layouts.selectedIndex != selection) _layouts.selectedIndex = selection;
    [self.window.toolbar validateVisibleItems];
    if (!_asset) return;
    NSURL *url = _files[self.fileIndex];
    if (![self.window.representedURL isEqual:url]) {
        self.window.title = url.lastPathComponent;
        self.window.representedURL = url;
    }
    if (_board) {
        self.window.subtitle = self.mode == hgb_Mode_Contact ? @"Contact Sheet" :
            (self.mode == hgb_Mode_TwoPages ? @"Two Pages" : @"Continuous Scroll");
        return;
    }
    NSString *size = [NSByteCountFormatter stringFromByteCount:_asset.bytes countStyle:NSByteCountFormatterCountStyleFile];
    if (_asset.pdf) {
        NSString *file = _viewer.files > 1 ? [NSString stringWithFormat:@"   ·   File %llu of %llu",
            _viewer.file + 1, _viewer.files] : @"";
        NSString *title = [_asset titleForDownload:url];
        NSString *details = [NSString stringWithFormat:@"PDF   ·   %@%@", size, file];
        self.window.subtitle = title.length ? [NSString stringWithFormat:@"%@   ·   %@", title, details] : details;
    } else {
        hgb_Decode plan = _asset.plan;
        BOOL reduced = plan.limit < MAX(plan.pixels.w, plan.pixels.h) * MIN(1.0, self.zoom);
        self.window.subtitle = [NSString stringWithFormat:@"%@   ·   %.0f × %.0f   ·   %@%@",
            _asset.format, plan.pixels.w, plan.pixels.h, size, reduced ? @"   ·   Reduced preview" : @""];
    }
}
@end
