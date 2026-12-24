#import "Window.h"
#import <QuartzCore/QuartzCore.h>

static NSColor *Ruby(void) {
    return [NSColor colorWithSRGBRed:0.84 green:0.06 blue:0.24 alpha:1];
}

static NSImage *Symbol(NSString *name, NSString *label) {
    return [NSImage imageWithSystemSymbolName:name accessibilityDescription:label];
}

void HGBAddModes(NSMenu *menu, id target) {
    NSArray *titles = @[@"Continuous Scroll", @"Single Page", @"Two Pages", @"Contact Sheet"];
    for (NSNumber *value in @[@(hgb_Mode_Contact), @(hgb_Mode_Continuous), @(hgb_Mode_Single), @(hgb_Mode_TwoPages)]) {
        NSInteger mode = value.integerValue;
        NSString *key = mode == hgb_Mode_Contact ? @"6" : @(mode + 1).stringValue;
        NSMenuItem *item = [menu addItemWithTitle:titles[mode] action:@selector(changeMode:) keyEquivalent:key];
        item.tag = mode;
        item.target = target;
        if (mode == hgb_Mode_Contact) {
            item.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
            [menu addItem:NSMenuItem.separatorItem];
        }
    }
}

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
    [self.request cancel];
    self.request = nil;
}
@end

@interface HGBWindow () <NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation, NSTableViewDataSource,
                         NSTableViewDelegate, PDFViewDelegate>
@end

@implementation HGBWindow {
    HGBReader *_reader;
    NSArray<NSURL *> *_files;
    NSMutableArray<NSURL *> *_access;
    NSOperation *_request;
    HGBAsset *_asset;
    NSView *_stage;
    NSStackView *_message;
    NSProgressIndicator *_spinner;
    NSView *_body;
    PDFThumbnailView *_pdfThumbs;
    NSScrollView *_fileScroll;
    NSTableView *_list;
    BOOL _showThumbnails;
    BOOL _changingMode;
    hgb_Mode _returnMode;
    NSUInteger _returnIndex;
    double _returnZoom;
    NSButton *_back, *_forward, *_position, *_minus, *_percent, *_plus, *_fit, *_sidebar, *_modes;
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
        window.title = @"Hemoglobin";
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
    _viewer = hgb_open(&_viewer, 0);
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_reader cancelAll];
    [_board removeFromSuperview];
    _board = nil;
    _pdfThumbs.PDFView = nil;
    _pdfView.document = nil;
    for (NSURL *url in _access) [url stopAccessingSecurityScopedResource];
    [_access removeAllObjects];
    if (self.onClose) self.onClose(self);
}

#pragma mark - Opening and presentation

- (void)openURLs:(NSArray<NSURL *> *)urls {
    _available = NO;
    [self clearMessage];
    for (NSURL *url in urls) {
        if ([url startAccessingSecurityScopedResource]) [_access addObject:url];
    }
    self.window.movableByWindowBackground = NO;
    self.window.titleVisibility = NSWindowTitleVisible;
    self.window.titlebarAppearsTransparent = NO;
    self.window.toolbarStyle = NSWindowToolbarStyleUnified;
    self.window.backgroundColor = NSColor.underPageBackgroundColor;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"Viewer"];
    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    self.window.toolbar = toolbar;
    [self updateControls];
    [_spinner startAnimation:nil];
    __weak HGBWindow *weakSelf = self;
    uint64_t ticket = _viewer.ticket;
    [_reader collect:urls completion:^(NSArray<NSURL *> *files, NSError *error) {
        HGBWindow *owner = weakSelf;
        if (!owner || owner.viewer.ticket != ticket) return;
        [owner start:files error:error];
    }];
}

- (void)start:(NSArray<NSURL *> *)files error:(NSError *)error {
    if (error) {
        [_spinner stopAnimation:nil];
        [self message:error.localizedDescription];
        return;
    }
    _files = files;
    _showThumbnails = files.count > 1;
    _viewer = hgb_open(&_viewer, files.count);
    [self readSelection];
}

- (HGBTarget)target {
    NSSize view = _body.bounds.size;
    return (HGBTarget){{MAX(view.width, 1), MAX(view.height, 1)}, self.window.backingScaleFactor ?: 1, 0};
}

- (void)readSelection {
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
        [self.window makeFirstResponder:_canvas];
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
    if ([_asset needsDetail:_canvas.target]) {
        [self performSelector:@selector(refine) withObject:nil afterDelay:0.09];
    }
}

- (void)refine {
    [_request cancel];
    uint64_t ticket = _viewer.ticket;
    __weak HGBWindow *weakSelf = self;
    _request = [_reader read:_files[_viewer.file] target:_canvas.target mode:HGBDisplay completion:^(HGBAsset *asset, NSError *error) {
        HGBWindow *owner = weakSelf;
        if (!owner || owner.viewer.ticket != ticket) return;
        if (!asset.image) {
            owner.window.subtitle = error.localizedDescription ?: @"Could not load more detail.";
            return;
        }
        owner->_asset = asset;
        [owner.canvas displayAsset:asset];
        [owner updateControls];
    }];
}

- (void)showPDF:(PDFDocument *)document {
    if (!_pdfView) {
        _pdfView = [[PDFView alloc] initWithFrame:_body.bounds];
        _pdfView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _pdfView.delegate = self;
        _pdfView.displaysAsBook = NO;
        _pdfView.displaysPageBreaks = YES;
        _pdfView.pageBreakMargins = NSEdgeInsetsMake(9, 18, 9, 18);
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
    _pdfView.displayMode = mode == hgb_Mode_TwoPages ? kPDFDisplayTwoUp :
        (mode == hgb_Mode_Single ? kPDFDisplaySinglePage : kPDFDisplaySinglePageContinuous);
    _pdfView.autoScales = zoom == 0;
    if (zoom > 0) _pdfView.scaleFactor = zoom;
    [_pdfView goToPage:[_asset.pdf pageAtIndex:index]];
    if (index == 0) [self revealPDFStart];
    _changingMode = NO;
    [self.window makeFirstResponder:_pdfView];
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
    // PDFKit reports the left page of a spread, even if the user selected its right page.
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

- (void)showModes:(NSButton *)sender {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"View"];
    HGBAddModes(menu, self);
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(sender.bounds) + 3) inView:sender];
}

- (IBAction)changeMode:(id)sender {
    hgb_Mode mode = (hgb_Mode)[sender tag];
    if (![self enabled:@selector(changeMode:) tag:mode]) return;
    if (mode == self.mode) {
        if (mode == hgb_Mode_Contact) [self finishBoard:NO];
        return;
    }
    if (mode == hgb_Mode_Contact) {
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
    _fileScroll.hidden = !files;
    _pdfThumbs.hidden = !pages;
    CGFloat inset = files || pages ? 170 : 0;
    _body.frame = NSMakeRect(inset, 0, _stage.bounds.size.width - inset, _stage.bounds.size.height);
    if (files && _list.selectedRow != (NSInteger)self.fileIndex) {
        [_list selectRowIndexes:[NSIndexSet indexSetWithIndex:self.fileIndex] byExtendingSelection:NO];
        [_list scrollRowToVisible:self.fileIndex];
    }
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return _files.count;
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
    HGBTarget thumb = {{112, 112}, self.window.backingScaleFactor ?: 1, 0};
    cell.request = [_reader read:url target:thumb mode:HGBThumbnail completion:^(HGBAsset *asset, NSError *error) {
        HGBCell *target = weakCell;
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
    if (self.mode == hgb_Mode_Contact) [self finishBoard:NO];
    if (_showThumbnails != ([sender tag] == 1)) [self toggleThumbnails:sender];
}

- (IBAction)toggleThumbnails:(id)sender {
    if (self.mode == hgb_Mode_Contact) {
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

- (void)transition:(hgb_Viewer)next {
    BOOL newFile = next.ticket != _viewer.ticket;
    BOOL newPage = next.page != _viewer.page;
    _viewer = next;
    if (newFile) {
        [self readSelection];
    } else if (newPage) {
        [_pdfView goToPage:[_asset.pdf pageAtIndex:next.page]];
        [self updateControls];
    }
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

- (IBAction)goToNumber:(id)sender {
    hgb_Position pos = self.position;
    if (pos.count < 2) return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = _viewer.kind == hgb_Kind_Pdf ? @"Go to page" : @"Go to file";
    alert.informativeText = [NSString stringWithFormat:@"Enter a number from 1 to %llu.", pos.count];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 240, 24)];
    field.integerValue = pos.index + 1;
    NSNumberFormatter *number = [NSNumberFormatter new];
    number.minimum = @1;
    number.maximum = @(pos.count);
    number.allowsFloats = NO;
    field.formatter = number;
    alert.accessoryView = field;
    [alert addButtonWithTitle:@"Go"];
    [alert addButtonWithTitle:@"Cancel"];
    alert.window.initialFirstResponder = field;
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse result) {
        if (result != NSAlertFirstButtonReturn) return;
        if (field.integerValue < 1 || field.integerValue > (NSInteger)pos.count) { NSBeep(); return; }
        if (self->_board) [self->_board selectIndex:field.integerValue - 1];
        else [self transition:hgb_jump(&self->_viewer, field.integerValue - 1, false)];
    }];
}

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

- (void)chooseScale:(NSButton *)sender {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Scale"];
    for (NSNumber *value in @[@25, @50, @75, @100, @125, @150, @200, @250, @400]) {
        if (self.mode == hgb_Mode_Contact && (value.intValue < 50 || value.intValue > 250)) continue;
        NSString *label = [NSString stringWithFormat:@"%@%%", value];
        NSMenuItem *item = [menu addItemWithTitle:label action:@selector(applyPercent:) keyEquivalent:@""];
        item.target = self;
        item.tag = value.integerValue;
        item.state = !self.fitting && lround(self.zoom * 100) == item.tag ? NSControlStateValueOn : NSControlStateValueOff;
    }
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Zoom to Fit" action:@selector(fit:) keyEquivalent:@"9"].target = self;
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(sender.bounds) + 3) inView:sender];
}

- (void)applyPercent:(NSMenuItem *)sender { [self zoomTo:sender.tag / 100.0]; }

- (BOOL)enabled:(SEL)action tag:(NSInteger)tag {
    if (action == @selector(navigate:)) {
        if ([self movesBoard:(hgb_Step)tag]) return [self boardDestination:(hgb_Step)tag] != _board.position.index;
        hgb_Viewer next = hgb_step(&_viewer, (hgb_Step)tag);
        return next.file != _viewer.file || next.page != _viewer.page;
    }
    if (action == @selector(goToNumber:)) return self.position.count > 1;
    if (action == @selector(toggleThumbnails:) || action == @selector(setSidebar:))
        return _viewer.files > 1 || _viewer.kind == hgb_Kind_Pdf;
    if (action == @selector(changeMode:))
        return _asset && (tag == hgb_Mode_Single || tag == hgb_Mode_Contact || _asset.pdf || _viewer.files > 1);
    if (action == @selector(zoomToSelection:)) return !_board && _asset.pdf && _pdfView.currentSelection.pages.count > 0;
    if (action == @selector(zoomIn:) || action == @selector(zoomOut:) ||
        action == @selector(actualSize:) || action == @selector(fit:) || action == @selector(chooseScale:) ||
        action == @selector(showModes:)) {
        if (!_asset) return NO;
        if (action == @selector(zoomIn:)) return self.zoom < (self.mode == hgb_Mode_Contact ? 2.5 : (_board ? 8 : 32));
        if (action == @selector(zoomOut:))
            return self.zoom > (self.mode == hgb_Mode_Contact ? 0.5 : (_board ? 0.01 : (_asset.pdf ? 0.05 : 0.0001)));
    }
    return YES;
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(changeMode:)) item.state = _asset && self.mode == item.tag;
    if (item.action == @selector(setSidebar:)) item.state = self.mode != hgb_Mode_Contact && _showThumbnails == item.tag;
    if (item.action == @selector(fit:)) item.state = self.fitting;
    if (item.action == @selector(actualSize:)) item.state = _asset && !self.fitting && fabs(self.zoom - 1) < 0.0001;
    return [self enabled:item.action tag:item.tag];
}

#pragma mark - Toolbar

- (NSButton *)button:(NSString *)icon title:(NSString *)title action:(SEL)action width:(CGFloat)width {
    NSButton *button = icon ? [NSButton buttonWithImage:Symbol(icon, title) target:self action:action] :
        [NSButton buttonWithTitle:@"" target:self action:action];
    button.bordered = NO;
    button.toolTip = title;
    button.accessibilityLabel = title;
    button.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
    [button.widthAnchor constraintEqualToConstant:width].active = YES;
    [button.heightAnchor constraintEqualToConstant:26].active = YES;
    return button;
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    return @[@"Browse", NSToolbarFlexibleSpaceItemIdentifier, @"Navigate", @"Zoom"];
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}

- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)identifier
  willBeInsertedIntoToolbar:(BOOL)flag {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.label = identifier;
    item.autovalidates = NO;
    NSArray *buttons;
    if ([identifier isEqualToString:@"Browse"]) {
        _sidebar = [self button:@"sidebar.left" title:@"Thumbnails (⌥⌘S)" action:@selector(toggleThumbnails:) width:30];
        NSButton *open = [self button:@"folder" title:@"Open… (⌘O)" action:@selector(openDocument:) width:30];
        open.target = NSApp.delegate;
        _modes = [self button:@"rectangle.grid.2x2" title:@"View mode" action:@selector(showModes:) width:30];
        buttons = @[_sidebar, open, _modes];
        item.navigational = YES;
    } else if ([identifier isEqualToString:@"Navigate"]) {
        _back = [self button:@"chevron.left" title:@"Previous (←)" action:@selector(navigate:) width:26];
        _back.tag = hgb_Step_Previous;
        _position = [self button:nil title:@"Go to file or page (⌘L)" action:@selector(goToNumber:) width:114];
        _forward = [self button:@"chevron.right" title:@"Next (→)" action:@selector(navigate:) width:26];
        _forward.tag = hgb_Step_Next;
        buttons = @[_back, _position, _forward];
    } else {
        _minus = [self button:@"minus" title:@"Zoom out (⌘−)" action:@selector(zoomOut:) width:26];
        _percent = [self button:nil title:@"Choose scale (⌘0 for actual size)" action:@selector(chooseScale:) width:55];
        _plus = [self button:@"plus" title:@"Zoom in (⌘+)" action:@selector(zoomIn:) width:26];
        _fit = [self button:@"arrow.up.left.and.arrow.down.right" title:@"Zoom to fit (⌘9)" action:@selector(fit:) width:30];
        buttons = @[_minus, _percent, _plus, _fit];
    }
    NSStackView *group = [NSStackView stackViewWithViews:buttons];
    group.spacing = 1;
    item.view = group;
    [self updateControls];
    return item;
}

- (void)updateControls {
    hgb_Position pos = self.position;
    hgb_Span span = hgb_spread(&pos, self.mode);
    if (span.end - span.start == 2)
        _position.title = [NSString stringWithFormat:@"%llu–%llu / %llu", span.start + 1, span.end, pos.count];
    else _position.title = pos.count ? [NSString stringWithFormat:@"%llu / %llu", pos.index + 1, pos.count] : @"—";
    _percent.title = _asset ? (self.zoom < 0.005 ? @"<1%" : [NSString stringWithFormat:@"%.0f%%", self.zoom * 100]) : @"—";
    _sidebar.contentTintColor = _showThumbnails && self.mode != hgb_Mode_Contact ? Ruby() : nil;
    _fit.contentTintColor = self.fitting ? Ruby() : nil;
    _modes.contentTintColor = self.mode == hgb_Mode_Contact ? Ruby() : nil;
    if (_back && _minus && _sidebar) {
        for (NSButton *button in @[_back, _position, _forward, _minus, _percent, _plus, _fit, _sidebar, _modes])
            button.enabled = [self enabled:button.action tag:button.tag];
    }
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
        self.window.subtitle = [NSString stringWithFormat:@"PDF   ·   %@%@", size, file];
    } else {
        hgb_Decode plan = _asset.plan;
        BOOL reduced = plan.limit < MAX(plan.pixels.w, plan.pixels.h) * MIN(1.0, self.zoom);
        self.window.subtitle = [NSString stringWithFormat:@"%@   ·   %.0f × %.0f   ·   %@%@",
            _asset.format, plan.pixels.w, plan.pixels.h, size, reduced ? @"   ·   Reduced preview" : @""];
    }
}
@end
