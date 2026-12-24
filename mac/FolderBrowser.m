#import "FolderBrowser.h"
#import "Selection.h"
#import "Topics.h"
#import <QuartzCore/QuartzCore.h>

static NSImage *Icon(NSString *symbol, NSString *name) {
    return [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:name];
}

static NSTextField *Caption(NSString *value, CGFloat size, NSFontWeight weight) {
    NSTextField *text = [NSTextField labelWithString:value];
    text.font = [NSFont systemFontOfSize:size weight:weight];
    text.lineBreakMode = NSLineBreakByTruncatingTail;
    text.translatesAutoresizingMaskIntoConstraints = NO;
    [text setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    return text;
}

static NSColor *Accent(void) {
    return [NSColor colorWithSRGBRed:0.88 green:0.12 blue:0.30 alpha:1];
}

static NSCollectionViewLayout *DocumentLayout(BOOL grid) {
    return [[NSCollectionViewCompositionalLayout alloc] initWithSectionProvider:
        ^NSCollectionLayoutSection *(NSInteger section, id<NSCollectionLayoutEnvironment> environment) {
        CGFloat width = MAX(1, environment.container.effectiveContentSize.width - 20);
        NSInteger columns = grid ? MAX(1, floor((width + 6) / 132)) : 1;
        CGFloat card = (width + 6) / columns - 6;
        CGFloat height = grid ? MIN(252, card * 1.1 + 66) : 72;
        NSCollectionLayoutSize *size = [NSCollectionLayoutSize
            sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:1]
            heightDimension:[NSCollectionLayoutDimension absoluteDimension:height]];
        NSCollectionLayoutGroup *group = [NSCollectionLayoutGroup horizontalGroupWithLayoutSize:size
            subitem:[NSCollectionLayoutItem itemWithLayoutSize:size] count:columns];
        group.interItemSpacing = [NSCollectionLayoutSpacing fixedSpacing:6];
        NSCollectionLayoutSection *rows = [NSCollectionLayoutSection sectionWithGroup:group];
        rows.contentInsets = NSDirectionalEdgeInsetsMake(4, 10, 12, 10);
        rows.interGroupSpacing = 6;
        return rows;
    }];
}

@interface HGBDocuments : NSCollectionView
@property (nonatomic, weak) HGBFolderBrowser *browser;
@end

@implementation HGBDocuments {
    NSMutableArray *_keyObservers;
}
- (void)refreshSelection {
    for (NSIndexPath *path in self.selectionIndexPaths) [self itemAtIndexPath:path].view.needsDisplay = YES;
}

- (void)keyDown:(NSEvent *)event {
    NSString *text = event.charactersIgnoringModifiers;
    unichar key = text.length ? [text characterAtIndex:0] : 0;
    NSEventModifierFlags modifiers = NSEventModifierFlagCommand | NSEventModifierFlagOption |
        NSEventModifierFlagControl | NSEventModifierFlagShift;
    if ((key == NSCarriageReturnCharacter || key == NSEnterCharacter) && !(event.modifierFlags & modifiers)) {
        void (^read)(void) = self.browser.onRead;
        if (read && self.selectionIndexPaths.count) read();
        else NSBeep();
        return;
    }
    [super keyDown:event];
}

- (BOOL)becomeFirstResponder {
    BOOL accepted = [super becomeFirstResponder];
    if (accepted) [self refreshSelection];
    return accepted;
}

- (BOOL)resignFirstResponder {
    BOOL accepted = [super resignFirstResponder];
    if (accepted) [self refreshSelection];
    return accepted;
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (id token in _keyObservers) [center removeObserver:token];
    _keyObservers = nil;
    if (!self.window) return;
    _keyObservers = [NSMutableArray array];
    __weak HGBDocuments *weakSelf = self;
    for (NSString *name in @[NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification]) {
        [_keyObservers addObject:[center addObserverForName:name object:self.window queue:nil
            usingBlock:^(NSNotification *note) { [weakSelf refreshSelection]; }]];
    }
    [self refreshSelection];
}

- (void)dealloc {
    for (id token in _keyObservers) [NSNotificationCenter.defaultCenter removeObserver:token];
}
@end

// Cover, text and padding form a single target in either presentation.
@interface HGBCoverView : NSView
@property (nonatomic, copy) void (^activate)(void);
@end
@implementation HGBCoverView
- (BOOL)wantsUpdateLayer { return YES; }

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    self.needsDisplay = YES;
}

- (void)updateLayer {
    HGBUpdateSelection(self, self.enclosingScrollView.documentView);
}

- (NSView *)hitTest:(NSPoint)point { return [super hitTest:point] ? self : nil; }
- (void)mouseDown:(NSEvent *)event {
    [self.window makeFirstResponder:self.enclosingScrollView.documentView];
    if (_activate) _activate();
}
- (BOOL)accessibilityPerformPress {
    if (!_activate) return NO;
    _activate();
    return YES;
}
@end

@interface HGBCover : NSCollectionViewItem
@property (nonatomic, strong) NSOperation *request;
@property (nonatomic, readonly) NSUInteger generation;
@property (nonatomic) BOOL grid;
- (void)discardCover;
- (void)describe:(NSURL *)url info:(HGBPaperInfo *)info;
@end

@implementation HGBCover {
    NSTextField *_detail;
}

- (void)loadView {
    self.view = [[HGBCoverView alloc] initWithFrame:NSMakeRect(0, 0, 140, 210)];
    self.view.accessibilityElement = YES;
    self.view.accessibilityRole = NSAccessibilityButtonRole;
    self.view.wantsLayer = YES;
    self.view.layer.cornerRadius = 9;
    NSImageView *image = [NSImageView new];
    image.imageScaling = NSImageScaleProportionallyUpOrDown;
    image.wantsLayer = YES;
    image.layer.shadowOpacity = 0.18;
    image.layer.shadowRadius = 3;
    image.layer.shadowOffset = CGSizeMake(0, -1);
    [self.view addSubview:image];
    self.imageView = image;
    NSTextField *title = [NSTextField wrappingLabelWithString:@""];
    title.maximumNumberOfLines = 2;
    title.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.view addSubview:title];
    self.textField = title;
    _detail = [NSTextField labelWithString:@""];
    _detail.font = [NSFont systemFontOfSize:11];
    _detail.textColor = NSColor.secondaryLabelColor;
    _detail.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [self.view addSubview:_detail];
}

- (void)setSelected:(BOOL)selected {
    [super setSelected:selected];
    self.view.accessibilitySelected = selected;
    self.view.needsDisplay = YES;
}

- (void)describe:(NSURL *)url info:(HGBPaperInfo *)info {
    NSString *base = url.lastPathComponent.stringByDeletingPathExtension;
    NSMutableArray *description = [NSMutableArray array];
    if (info.title.length) [description addObject:info.title];
    if (info.author.length) [description addObject:info.author];
    [description addObject:url.lastPathComponent];
    self.view.toolTip = [description componentsJoinedByString:@"\n"];
    self.textField.stringValue = info.title ?: base;
    _detail.stringValue = info.detail ?: url.pathExtension.uppercaseString;
    if (!_grid && info.title && ![info.title isEqual:base]) {
        _detail.stringValue = [NSString stringWithFormat:@"%@  ·  %@", info.detail, url.lastPathComponent];
    }
    self.view.accessibilityLabel = self.view.toolTip;
    self.view.needsLayout = YES;
}

- (void)viewDidLayout {
    [super viewDidLayout];
    CGFloat width = NSWidth(self.view.bounds), height = NSHeight(self.view.bounds);
    CGFloat inset = _grid ? 7 : 64;
    CGFloat textWidth = MAX(1, width - inset - 7);
    self.imageView.frame = _grid ? NSMakeRect(10, 62, MAX(1, width - 20), MAX(1, height - 74))
                                 : NSMakeRect(9, 8, 44, height - 16);
    self.textField.font = [NSFont systemFontOfSize:_grid ? 12 : 13 weight:NSFontWeightMedium];
    self.textField.alignment = _detail.alignment = _grid ? NSTextAlignmentCenter : NSTextAlignmentLeft;
    CGFloat textHeight = MIN(_grid ? 32 : 35, ceil([self.textField.cell cellSizeForBounds:NSMakeRect(0, 0, textWidth, 64)].height));
    CGFloat baseline = _grid ? 8 + (32 - textHeight) / 2 : (height - textHeight - 19) / 2;
    self.textField.frame = NSMakeRect(inset, baseline + 19, textWidth, textHeight);
    _detail.frame = NSMakeRect(inset, baseline, textWidth, 15);
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.selected = NO;
    [self discardCover];
}

- (void)discardCover {
    _generation++;
    [_request cancel];
    _request = nil;
    self.imageView.image = nil;
}
@end

@interface HGBFolderBrowser () <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate,
                                NSCollectionViewDataSource, NSCollectionViewDelegate>
@end

@implementation HGBFolderBrowser {
    HGBReader *_reader;
    NSArray<NSURL *> *_allFiles;
    NSArray<NSURL *> *_results;
    NSArray<NSURL *> *_sorted;
    NSArray<HGBCategory *> *_groups;
    NSMutableDictionary<NSURL *, HGBPaperInfo *> *_info;
    NSProgress *_progress;
    NSProgressIndicator *_bar;
    NSTextField *_status, *_heading, *_matchCount;
    NSStackView *_noMatches;
    NSUInteger _group, _selected;
    NSInteger _topicsHeading;
    BOOL _syncing;
    BOOL _coversSuspended;
}

- (instancetype)initWithFolder:(NSString *)name files:(NSArray<NSURL *> *)files
                        reader:(HGBReader *)reader canvas:(NSView *)canvas {
    if (!(self = [super initWithNibName:nil bundle:nil])) return nil;
    NSMutableIndexSet *pdfs = [NSMutableIndexSet indexSet], *images = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < files.count; i++) {
        BOOL pdf = [files[i].pathExtension.lowercaseString isEqualToString:@"pdf"];
        [(pdf ? pdfs : images) addIndex:i];
    }
    if (!pdfs.count) return nil;
    _reader = reader;
    _allFiles = files;
    _info = [NSMutableDictionary dictionary];
    _topicsHeading = -1;
    _groups = @[[HGBCategory named:@"All PDFs" symbol:@"doc.on.doc" members:pdfs]];
    if (images.count) _groups = [_groups arrayByAddingObject:[HGBCategory named:@"Images" symbol:@"photo" members:images]];
    _files = [files objectsAtIndexes:pdfs];
    [canvas removeFromSuperview];
    [self addPane:[self categoryPane:name] minimum:176 maximum:320 fraction:0.17];
    [self addPane:[self documentPane] minimum:214 maximum:620 fraction:0.27];
    [self addPane:canvas minimum:360 maximum:NSSplitViewItemUnspecifiedDimension fraction:0];
    self.splitView.vertical = YES;
    self.splitView.dividerStyle = NSSplitViewDividerStyleThin;
    [self refreshCategories];
    [self refreshDocuments:0];
    [self indexFolder];
    return self;
}

- (void)addPane:(NSView *)pane minimum:(CGFloat)minimum maximum:(CGFloat)maximum fraction:(CGFloat)fraction {
    NSViewController *controller = [NSViewController new];
    controller.view = pane;
    NSSplitViewItem *item = [NSSplitViewItem splitViewItemWithViewController:controller];
    item.minimumThickness = minimum;
    item.maximumThickness = maximum;
    if (fraction) {
        item.preferredThicknessFraction = fraction;
        // Stay above the canvas on window resize, but below the divider drag priority.
        item.holdingPriority = NSLayoutPriorityDragThatCannotResizeWindow - 1;
        item.canCollapse = YES;
        item.canCollapseFromWindowResize = NO;
        item.collapseBehavior = NSSplitViewItemCollapseBehaviorPreferResizingSiblingsWithFixedSplitView;
    }
    [self addSplitViewItem:item];
}

- (NSView *)categoryPane:(NSString *)name {
    NSVisualEffectView *pane = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 210, 680)];
    pane.material = NSVisualEffectMaterialSidebar;
    pane.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    NSImageView *folder = [NSImageView imageViewWithImage:Icon(@"folder.fill", @"Folder")];
    folder.contentTintColor = Accent();
    folder.translatesAutoresizingMaskIntoConstraints = NO;
    NSTextField *title = Caption(name, 15, NSFontWeightSemibold);
    title.toolTip = name;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:pane.bounds];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.drawsBackground = NO;
    _categories = [[NSTableView alloc] initWithFrame:scroll.bounds];
    _categories.style = NSTableViewStyleSourceList;
    _categories.backgroundColor = NSColor.clearColor;
    _categories.accessibilityLabel = @"Folder categories";
    _categories.headerView = nil;
    _categories.rowHeight = 32;
    _categories.allowsEmptySelection = NO;
    _categories.floatsGroupRows = NO;
    _categories.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"category"];
    column.width = pane.bounds.size.width - 24;
    column.resizingMask = NSTableColumnAutoresizingMask;
    [_categories addTableColumn:column];
    _categories.delegate = self;
    _categories.dataSource = self;
    scroll.documentView = _categories;
    [_categories sizeLastColumnToFit];
    _status = Caption(@"Finding topics…", 11, NSFontWeightRegular);
    _status.textColor = NSColor.secondaryLabelColor;
    _bar = [NSProgressIndicator new];
    _bar.translatesAutoresizingMaskIntoConstraints = NO;
    _bar.controlSize = NSControlSizeSmall;
    for (NSView *v in @[folder, title, scroll, _status, _bar]) [pane addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [folder.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor constant:16],
        [folder.topAnchor constraintEqualToAnchor:pane.topAnchor constant:19],
        [folder.widthAnchor constraintEqualToConstant:18],
        [folder.heightAnchor constraintEqualToConstant:18],
        [title.leadingAnchor constraintEqualToAnchor:folder.trailingAnchor constant:8],
        [title.centerYAnchor constraintEqualToAnchor:folder.centerYAnchor],
        [title.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor constant:-12],
        [scroll.topAnchor constraintEqualToAnchor:pane.topAnchor constant:53],
        [scroll.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:_status.topAnchor constant:-6],
        [_status.leadingAnchor constraintEqualToAnchor:folder.leadingAnchor],
        [_status.trailingAnchor constraintEqualToAnchor:title.trailingAnchor],
        [_status.bottomAnchor constraintEqualToAnchor:pane.bottomAnchor constant:-19],
        [_bar.leadingAnchor constraintEqualToAnchor:_status.leadingAnchor],
        [_bar.trailingAnchor constraintEqualToAnchor:_status.trailingAnchor],
        [_bar.topAnchor constraintEqualToAnchor:_status.bottomAnchor constant:2]
    ]];
    return pane;
}

- (NSView *)documentPane {
    NSVisualEffectView *pane = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 336, 680)];
    pane.material = NSVisualEffectMaterialContentBackground;
    pane.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    _heading = Caption(@"All PDFs", 14, NSFontWeightSemibold);
    _matchCount = Caption(@"", 11, NSFontWeightMedium);
    _matchCount.textColor = NSColor.secondaryLabelColor;
    [_matchCount setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh
                                          forOrientation:NSLayoutConstraintOrientationHorizontal];
    _presentation = [NSSegmentedControl segmentedControlWithImages:
        @[Icon(@"square.grid.2x2", @"Grid"), Icon(@"list.bullet", @"List")]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(changePresentation:)];
    _presentation.selectedSegment = 0;
    _presentation.accessibilityLabel = @"Document presentation";
    [_presentation setToolTip:@"Show covers" forSegment:0];
    [_presentation setToolTip:@"Show list" forSegment:1];
    _presentation.translatesAutoresizingMaskIntoConstraints = NO;
    _filterField = [NSSearchField new];
    _filterField.placeholderString = @"Filter documents";
    _filterField.accessibilityLabel = @"Filter by title, author or filename";
    _filterField.toolTip = _filterField.accessibilityLabel;
    _filterField.translatesAutoresizingMaskIntoConstraints = NO;
    _filterField.target = self;
    _filterField.action = @selector(filterChanged:);
    _filterField.delegate = self;
    _filterField.sendsSearchStringImmediately = YES;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:pane.bounds];
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.drawsBackground = NO;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    HGBDocuments *documents = [[HGBDocuments alloc] initWithFrame:scroll.bounds];
    documents.browser = self;
    _documents = documents;
    _documents.collectionViewLayout = DocumentLayout(YES);
    _documents.backgroundColors = @[NSColor.clearColor];
    _documents.autoresizingMask = NSViewWidthSizable;
    _documents.selectable = YES;
    _documents.allowsMultipleSelection = NO;
    _documents.allowsEmptySelection = NO;
    _documents.accessibilityLabel = @"Documents";
    [_documents registerClass:HGBCover.class forItemWithIdentifier:@"cover"];
    _documents.dataSource = self;
    _documents.delegate = self;
    scroll.documentView = _documents;
    NSTextField *hint = Caption(@"Try a title, author or filename.", 12, NSFontWeightRegular);
    hint.textColor = NSColor.secondaryLabelColor;
    NSButton *clear = [NSButton buttonWithTitle:@"Clear Filter" target:self action:@selector(clearFilter:)];
    _noMatches = [NSStackView stackViewWithViews:@[
        Caption(@"No Matches", 15, NSFontWeightSemibold), hint, clear
    ]];
    _noMatches.orientation = NSUserInterfaceLayoutOrientationVertical;
    _noMatches.alignment = NSLayoutAttributeCenterX;
    _noMatches.spacing = 6;
    [_noMatches setCustomSpacing:14 afterView:hint];
    _noMatches.translatesAutoresizingMaskIntoConstraints = NO;
    [pane addSubview:scroll];
    [pane addSubview:_noMatches];
    [pane addSubview:_heading];
    [pane addSubview:_matchCount];
    [pane addSubview:_presentation];
    [pane addSubview:_filterField];
    [NSLayoutConstraint activateConstraints:@[
        [_heading.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor constant:16],
        [_heading.centerYAnchor constraintEqualToAnchor:pane.topAnchor constant:28],
        [_presentation.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor constant:-12],
        [_presentation.centerYAnchor constraintEqualToAnchor:_heading.centerYAnchor],
        [_matchCount.leadingAnchor constraintEqualToAnchor:_heading.trailingAnchor constant:6],
        [_matchCount.firstBaselineAnchor constraintEqualToAnchor:_heading.firstBaselineAnchor],
        [_matchCount.trailingAnchor constraintLessThanOrEqualToAnchor:_presentation.leadingAnchor constant:-8],
        [_noMatches.centerXAnchor constraintEqualToAnchor:scroll.centerXAnchor],
        [_noMatches.centerYAnchor constraintEqualToAnchor:scroll.centerYAnchor],
        [_noMatches.widthAnchor constraintLessThanOrEqualToAnchor:scroll.widthAnchor constant:-16],
        [scroll.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor],
        [_filterField.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor constant:12],
        [_filterField.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor constant:-12],
        [_filterField.topAnchor constraintEqualToAnchor:pane.topAnchor constant:52],
        [scroll.topAnchor constraintEqualToAnchor:_filterField.bottomAnchor constant:8],
        [scroll.bottomAnchor constraintEqualToAnchor:pane.bottomAnchor]
    ]];
    return pane;
}

- (BOOL)hasBrowserFocus {
    if (_filterField.currentEditor) return YES;
    NSResponder *active = self.view.window.firstResponder;
    if (![active isKindOfClass:NSView.class]) return NO;
    return [(NSView *)active isDescendantOf:_categories] || [(NSView *)active isDescendantOf:_documents];
}

- (BOOL)browserVisible {
    return !self.splitViewItems[0].collapsed || !self.splitViewItems[1].collapsed;
}

- (void)setBrowserVisible:(BOOL)visible {
    if (visible == self.browserVisible) return;
    _coversSuspended = YES;
    for (HGBCover *cell in _documents.visibleItems) [cell discardCover];
    self.splitViewItems[0].collapsed = !visible;
    self.splitViewItems[1].collapsed = !visible;
    [self.view layoutSubtreeIfNeeded];
    if (visible) {
        _coversSuspended = NO;
        [self refreshDocuments:_selected];
    }
}

#pragma mark - Folder analysis

- (void)indexFolder {
    [_progress cancel];
    NSIndexSet *pdfs = _groups.firstObject.members;
    NSArray *files = _allFiles;
    NSProgress *progress = [NSProgress progressWithTotalUnitCount:pdfs.count];
    _progress = progress;
    _bar.observedProgress = progress;
    _bar.hidden = NO;
    _status.stringValue = @"Finding topics…";
    _indexing = YES;
    __weak HGBFolderBrowser *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSArray *groups = HGBIndexTopics(files, pdfs, progress, ^(NSDictionary *batch) {
            dispatch_async(dispatch_get_main_queue(), ^{
                HGBFolderBrowser *owner = weakSelf;
                if (!owner || progress.cancelled) return;
                [owner->_info addEntriesFromDictionary:batch];
                for (HGBCover *cell in owner.documents.visibleItems) {
                    NSURL *url = cell.representedObject;
                    if (batch[url]) [cell describe:url info:batch[url]];
                }
            });
        });
        dispatch_async(dispatch_get_main_queue(), ^{
            HGBFolderBrowser *owner = weakSelf;
            if (owner && !progress.cancelled) [owner finishIndex:groups];
        });
    });
}

- (void)finishIndex:(NSArray<HGBCategory *> *)groups {
    _indexing = NO;
    _bar.hidden = YES;
    _status.stringValue = @"No shared topics yet";
    for (HGBCategory *group in groups) {
        if ([group.symbol isEqualToString:@"tag"]) {
            _topicsHeading = _groups.count + [groups indexOfObject:group];
            _status.stringValue = @"";
            break;
        }
    }
    _groups = [_groups arrayByAddingObjectsFromArray:groups];
    [self refreshCategories];
    _sorted = nil;
    if (_filterField.stringValue.length || _sortOrder != HGBOriginalOrder) [self refreshDocuments:_selected];
}

- (void)stop {
    [_progress cancel];
    self.onSelect = nil;
    self.onRead = nil;
}

- (void)updateFileNames:(NSDictionary<NSString *,NSURL *> *)moves {
    NSMutableArray *updated = nil;
    for (NSUInteger i = 0; i < _allFiles.count; i++) {
        NSURL *old = _allFiles[i];
        NSURL *url = moves[HGBFileKey(old)];
        if (!url) continue;
        if (!updated) updated = _allFiles.mutableCopy;
        updated[i] = url;
        if (_info[old]) {
            _info[url] = _info[old];
            [_info removeObjectForKey:old];
        }
    }
    if (!updated) return;
    _allFiles = updated;
    _files = [_allFiles objectsAtIndexes:_groups[_group].members];
    _sorted = nil;
    [self refreshDocuments:_selected];
    if (_indexing) [self indexFolder];
}

#pragma mark - Category navigation

- (void)refreshCategories {
    _syncing = YES;
    [_categories reloadData];
    NSInteger row = _group + (_topicsHeading >= 0 && (NSInteger)_group >= _topicsHeading);
    [_categories selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    _syncing = NO;
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table {
    return _groups.count + (_topicsHeading >= 0);
}

- (BOOL)tableView:(NSTableView *)table isGroupRow:(NSInteger)row { return row == _topicsHeading; }
- (BOOL)tableView:(NSTableView *)table shouldSelectRow:(NSInteger)row { return row != _topicsHeading; }

- (NSUInteger)groupForRow:(NSInteger)row {
    return row - (_topicsHeading >= 0 && row > _topicsHeading);
}

- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (row == _topicsHeading) return Caption(@"Topics", 12, NSFontWeightSemibold);
    HGBCategory *group = _groups[[self groupForRow:row]];
    NSTableCellView *cell = [NSTableCellView new];
    NSImageView *icon = [NSImageView imageViewWithImage:Icon(group.symbol, group.name)];
    icon.contentTintColor = [group.symbol isEqualToString:@"tag"] ? NSColor.secondaryLabelColor : Accent();
    NSTextField *name = Caption(group.name, 13, NSFontWeightRegular);
    NSTextField *count = Caption(@(group.members.count).stringValue, 11, NSFontWeightMedium);
    count.textColor = NSColor.secondaryLabelColor;
    count.alignment = NSTextAlignmentRight;
    [name setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [count setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *rowView = [NSStackView stackViewWithViews:@[icon, name, count]];
    rowView.spacing = 8;
    rowView.distribution = NSStackViewDistributionFill;
    rowView.detachesHiddenViews = NO;
    rowView.translatesAutoresizingMaskIntoConstraints = NO;
    [cell addSubview:rowView];
    cell.textField = name;
    cell.imageView = icon;
    cell.toolTip = group.name;
    [NSLayoutConstraint activateConstraints:@[
        [icon.widthAnchor constraintEqualToConstant:17],
        [rowView.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor],
        [rowView.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-3],
        [rowView.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor]
    ]];
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    NSInteger row = _categories.selectedRow;
    if (_syncing || row < 0 || row == _topicsHeading) return;
    NSUInteger index = [self groupForRow:row];
    if (index == _group) return;
    NSURL *current = _files[_selected];
    _filterField.stringValue = @"";
    _group = index;
    _files = [_allFiles objectsAtIndexes:_groups[index].members];
    _sorted = nil;
    [self refreshDocuments:[_files indexOfObject:current]];
    if (self.onSelect) self.onSelect(_files, _selected);
}

#pragma mark - Grid and list

- (void)filterChanged:(id)sender {
    [self refreshDocuments:_selected filterOnly:YES];
}

- (void)clearFilter:(id)sender {
    _filterField.stringValue = @"";
    [self refreshDocuments:_selected];
    [self.view.window makeFirstResponder:_documents];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)editor doCommandBySelector:(SEL)command {
    if (control != _filterField) return NO;
    if (command == @selector(cancelOperation:)) {
        [self clearFilter:control];
        return YES;
    } else if (command == @selector(insertNewline:)) {
        if (!_results.count) { NSBeep(); return YES; }
        [self chooseDocument:0];
    } else return NO;
    [self.view.window makeFirstResponder:_documents];
    return YES;
}

- (void)changePresentation:(id)sender {
    _documents.collectionViewLayout = DocumentLayout(_presentation.selectedSegment == 0);
    [self refreshDocuments:_selected];
}

- (void)setSortOrder:(HGBDocumentOrder)order {
    if (order == _sortOrder) return;
    _sortOrder = order;
    _sorted = nil;
    [self refreshDocuments:_selected];
}

- (NSComparisonResult)compareFile:(NSURL *)a with:(NSURL *)b {
    HGBPaperInfo *left = _info[a], *right = _info[b];
    if (_sortOrder == HGBTitle) {
        NSComparisonResult result = [(left.title ?: a.lastPathComponent) localizedStandardCompare:(right.title ?: b.lastPathComponent)];
        if (result != NSOrderedSame) return result;
    } else if ((_sortOrder == HGBMostPages || _sortOrder == HGBFewestPages) && left.pageCount != right.pageCount) {
        if (!left.pageCount) return NSOrderedDescending;
        if (!right.pageCount) return NSOrderedAscending;
        BOOL first = _sortOrder == HGBMostPages ? left.pageCount > right.pageCount : left.pageCount < right.pageCount;
        return first ? NSOrderedAscending : NSOrderedDescending;
    }
    return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
}

- (void)refreshDocuments:(NSUInteger)index {
    [self refreshDocuments:index filterOnly:NO];
}

- (void)refreshDocuments:(NSUInteger)index filterOnly:(BOOL)filterOnly {
    NSString *query = [_filterField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!_sorted && _sortOrder != HGBOriginalOrder) {
        _sorted = [_files sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
            return [self compareFile:a with:b];
        }];
    }
    NSArray<NSURL *> *results = _sorted ?: _files;
    if (query.length) {
        NSMutableArray *matches = [NSMutableArray array];
        for (NSURL *file in results) {
            HGBPaperInfo *info = _info[file];
            if ([file.lastPathComponent localizedStandardContainsString:query] ||
                [info.title localizedStandardContainsString:query] ||
                [info.author localizedStandardContainsString:query]) [matches addObject:file];
        }
        results = matches;
    }
    _matchCount.stringValue = query.length ?
        [NSString stringWithFormat:@"%lu of %lu", results.count, _files.count] : @"";
    _noMatches.hidden = results.count != 0;
    if (filterOnly && [_results isEqualToArray:results]) return;
    _results = results;
    _heading.stringValue = _groups[_group].name;
    _heading.toolTip = _groups[_group].name;
    _syncing = YES;
    _documents.allowsEmptySelection = query.length > 0;
    [_documents reloadData];
    _syncing = NO;
    [self selectDocument:index == NSNotFound ? [self sourceIndexForRow:0] : index];
}

- (NSUInteger)sourceIndexForRow:(NSUInteger)row {
    if (row >= _results.count) return NSNotFound;
    return _results == _files ? row : [_files indexOfObject:_results[row]];
}

- (void)selectDocument:(NSUInteger)index {
    if (index >= _files.count) return;
    _selected = index;
    // Sorting and filtering change only presentation; the reader indexes the full category.
    NSUInteger row = _results == _files ? index : [_results indexOfObject:_files[index]];
    _syncing = YES;
    _documents.allowsEmptySelection = row == NSNotFound;
    _documents.selectionIndexPaths = row == NSNotFound ? [NSSet set] :
        [NSSet setWithObject:[NSIndexPath indexPathForItem:row inSection:0]];
    if (row != NSNotFound && self.browserVisible && _documents.window)
        [_documents scrollToItemsAtIndexPaths:_documents.selectionIndexPaths
                                scrollPosition:NSCollectionViewScrollPositionNearestHorizontalEdge];
    _syncing = NO;
}

- (NSInteger)collectionView:(NSCollectionView *)view numberOfItemsInSection:(NSInteger)section { return _results.count; }

- (NSCollectionViewItem *)collectionView:(NSCollectionView *)view itemForRepresentedObjectAtIndexPath:(NSIndexPath *)path {
    HGBCover *item = [view makeItemWithIdentifier:@"cover" forIndexPath:path];
    NSURL *url = _results[path.item];
    item.representedObject = url;
    item.grid = _presentation.selectedSegment == 0;
    [item describe:url info:_info[url]];
    __weak HGBFolderBrowser *weakSelf = self;
    __weak HGBCover *weakItem = item;
    ((HGBCoverView *)item.view).activate = ^{
        HGBFolderBrowser *owner = weakSelf;
        HGBCover *clicked = weakItem;
        if (!owner || !clicked) return;
        NSIndexPath *current = [owner.documents indexPathForItem:clicked];
        if (current) [owner chooseDocument:current.item];
    };
    return item;
}

- (void)collectionView:(NSCollectionView *)view willDisplayItem:(NSCollectionViewItem *)item
    forRepresentedObjectAtIndexPath:(NSIndexPath *)path {
    HGBCover *cell = (HGBCover *)item;
    NSURL *url = cell.representedObject;
    [cell describe:url info:_info[url]];
    [cell discardCover];
    if (_coversSuspended) return;
    NSUInteger generation = cell.generation;
    cell.imageView.image = Icon(@"doc", url.lastPathComponent);
    CGFloat edge = cell.grid ? 192 : 56;
    HGBTarget target = {{edge, edge}, view.window.backingScaleFactor ?: 2, 0};
    __weak HGBCover *weakCell = cell;
    cell.request = [_reader read:url target:target mode:HGBThumbnail completion:^(HGBAsset *asset, NSError *error) {
        HGBCover *current = weakCell;
        if (current.generation != generation || ![current.representedObject isEqual:url]) return;
        if (asset.image) current.imageView.image = [[NSImage alloc] initWithCGImage:asset.image size:NSZeroSize];
        else {
            current.imageView.image = Icon(@"exclamationmark.triangle", error.localizedDescription);
            current.view.toolTip = error.localizedDescription;
        }
    }];
}

- (void)collectionView:(NSCollectionView *)view didEndDisplayingItem:(NSCollectionViewItem *)item
    forRepresentedObjectAtIndexPath:(NSIndexPath *)path {
    [(HGBCover *)item discardCover];
}

- (void)chooseDocument:(NSUInteger)row {
    if (_syncing) return;
    NSUInteger index = [self sourceIndexForRow:row];
    if (index == _selected || index == NSNotFound) return;
    [self selectDocument:index];
    if (self.onSelect) self.onSelect(_files, _selected);
}

- (void)collectionView:(NSCollectionView *)view didSelectItemsAtIndexPaths:(NSSet<NSIndexPath *> *)paths {
    if (paths.count) [self chooseDocument:paths.anyObject.item];
}
@end
