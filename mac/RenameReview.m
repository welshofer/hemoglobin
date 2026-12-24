#import "RenameReview.h"
#import "Reader.h"

@interface HGBRenameReview () <NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation HGBRenameReview {
    NSURL *_folder;
    BOOL _scoped, _working, _finished;
    NSProgress *_progress;
    NSProgressIndicator *_indicator;
    NSTableView *_table;
    NSTextField *_status;
    NSStackView *_selection;
    NSButton *_apply, *_cancel, *_undo;
    NSButton *_proposalsOnly;
    NSArray<HGBRenameItem *> *_proposals;
    NSUInteger _selected;
}

- (instancetype)initWithFolder:(NSURL *)folder {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 980, 520)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:YES];
    if ((self = [super initWithWindow:window])) {
        window.title = @"Rename PDFs in Folder";
        window.subtitle = folder.path;
        window.minSize = NSMakeSize(820, 360);
        window.delegate = self;
        window.releasedWhenClosed = NO;
        window.restorable = NO;
        window.tabbingMode = NSWindowTabbingModeDisallowed;
        _folder = folder;
        _scoped = [folder startAccessingSecurityScopedResource];
        _progress = [NSProgress progressWithTotalUnitCount:-1];
        [self buildView];
        [window center];
        [self scan];
    }
    return self;
}

- (void)dealloc {
    if (_scoped) [_folder stopAccessingSecurityScopedResource];
}

- (BOOL)windowShouldClose:(NSWindow *)sender { return !_working; }

- (void)windowWillClose:(NSNotification *)notification {
    [_progress cancel];
    if (self.onClose) self.onClose();
}

- (void)buildView {
    NSView *root = self.window.contentView;
    _status = [NSTextField labelWithString:@"Reading PDF titles…"];
    _status.font = [NSFont systemFontOfSize:16 weight:NSFontWeightSemibold];
    _status.translatesAutoresizingMaskIntoConstraints = NO;
    NSTextField *hint = [NSTextField labelWithString:
        @"Check the proposed names. Files stay in this folder, and their contents never change."];
    hint.textColor = NSColor.secondaryLabelColor;
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    _indicator = [NSProgressIndicator new];
    _indicator.observedProgress = _progress;
    _indicator.translatesAutoresizingMaskIntoConstraints = NO;
    _proposalsOnly = [NSButton checkboxWithTitle:@"Show Proposals Only" target:self action:@selector(filterProposals:)];
    _proposalsOnly.hidden = YES;
    _proposalsOnly.translatesAutoresizingMaskIntoConstraints = NO;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 948, 350)];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSBezelBorder;
    _table = [[NSTableView alloc] initWithFrame:scroll.bounds];
    _table.usesAlternatingRowBackgroundColors = YES;
    _table.usesAutomaticRowHeights = YES;
    _table.rowHeight = 35;
    _table.allowsColumnReordering = NO;
    _table.columnAutoresizingStyle = NSTableViewSequentialColumnAutoresizingStyle;
    _table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
    NSArray *titles = @[@"", @"Current name", @"Proposed name", @"Source or status"];
    NSArray *widths = @[@32, @206, @450, @204];
    for (NSUInteger i = 0; i < titles.count; i++) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@(i).stringValue];
        column.title = titles[i];
        column.width = [widths[i] doubleValue];
        column.minWidth = i == 2 ? 285 : (i ? 125 : 32);
        column.resizingMask = i ? NSTableColumnUserResizingMask : NSTableColumnNoResizing;
        if (i == 2) column.resizingMask |= NSTableColumnAutoresizingMask;
        [_table addTableColumn:column];
    }
    _table.delegate = self;
    _table.dataSource = self;
    scroll.documentView = _table;
    NSMutableArray *buttons = [NSMutableArray array];
    for (NSString *title in @[@"Select All", @"arXiv Only", @"None"]) {
        NSButton *button = [NSButton buttonWithTitle:title target:self action:@selector(selectGroup:)];
        button.tag = buttons.count;
        [buttons addObject:button];
    }
    _selection = [NSStackView stackViewWithViews:buttons];
    _selection.hidden = YES;
    _selection.translatesAutoresizingMaskIntoConstraints = NO;
    _cancel = [NSButton buttonWithTitle:@"Cancel" target:self.window action:@selector(performClose:)];
    _cancel.keyEquivalent = @"\033";
    _undo = [NSButton buttonWithTitle:@"Undo Renames" target:self action:@selector(undoBatch:)];
    _undo.hidden = YES;
    _apply = [NSButton buttonWithTitle:@"Rename Selected" target:self action:@selector(renameSelected:)];
    _apply.enabled = NO;
    _apply.bezelColor = [NSColor colorWithSRGBRed:0.84 green:0.06 blue:0.24 alpha:1];
    NSStackView *actions = [NSStackView stackViewWithViews:@[_undo, _cancel, _apply]];
    actions.translatesAutoresizingMaskIntoConstraints = NO;
    for (NSView *child in @[_status, hint, _indicator, _proposalsOnly, scroll, _selection, actions]) [root addSubview:child];
    [NSLayoutConstraint activateConstraints:@[
        [_status.topAnchor constraintEqualToAnchor:root.topAnchor constant:16],
        [_status.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20],
        [hint.topAnchor constraintEqualToAnchor:_status.bottomAnchor constant:5],
        [hint.leadingAnchor constraintEqualToAnchor:_status.leadingAnchor],
        [_indicator.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-20],
        [_indicator.centerYAnchor constraintEqualToAnchor:_status.centerYAnchor],
        [_indicator.widthAnchor constraintEqualToConstant:190],
        [_proposalsOnly.trailingAnchor constraintEqualToAnchor:_indicator.trailingAnchor],
        [_proposalsOnly.centerYAnchor constraintEqualToAnchor:_status.centerYAnchor],
        [scroll.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:16],
        [scroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:16],
        [scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-16],
        [scroll.bottomAnchor constraintEqualToAnchor:actions.topAnchor constant:-16],
        [_selection.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],
        [_selection.centerYAnchor constraintEqualToAnchor:actions.centerYAnchor],
        [actions.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
        [actions.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-16]
    ]];
}

- (void)scan {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        HGBPaperBatch *batch = [HGBPaperBatch scan:self->_folder arxivOnly:NO namer:hgb_paper_name
                                         progress:self->_progress error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->_progress.cancelled) return;
            self->_indicator.hidden = YES;
            self->_batch = batch;
            if (!batch || !batch.papers.count) {
                self->_status.stringValue = error.localizedDescription ?: @"No PDFs found in this folder.";
                self->_apply.hidden = YES;
                self->_cancel.title = @"Close";
                return;
            }
            self->_selection.hidden = NO;
            BOOL arxiv = NO;
            NSMutableArray *ready = [NSMutableArray array];
            for (HGBRenameItem *row in batch.papers) {
                if (row.arxivDownload) arxiv = YES;
                if (row.state == HGBNameReady) [ready addObject:row];
            }
            self->_proposals = ready;
            self->_proposalsOnly.hidden = !ready.count || ready.count == batch.papers.count;
            [self selectGroup:self->_selection.arrangedSubviews[arxiv ? 1 : 0]];
        });
    });
}

- (NSArray<HGBRenameItem *> *)rows {
    return _proposalsOnly.state == NSControlStateValueOn ? _proposals : _batch.papers;
}

- (void)filterProposals:(id)sender {
    [_table reloadData];
    [self showCount];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return _working ? 0 : self.rows.count; }

- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)index {
    HGBRenameItem *paper = self.rows[index];
    NSInteger field = column.identifier.integerValue;
    if (field == 0) {
        NSButton *check = [table makeViewWithIdentifier:column.identifier owner:self];
        if (!check) {
            check = [NSButton checkboxWithTitle:@"" target:self action:@selector(toggle:)];
            check.identifier = column.identifier;
        }
        check.accessibilityLabel = [@"Rename " stringByAppendingString:paper.original.lastPathComponent];
        check.enabled = !_finished && paper.state == HGBNameReady;
        check.state = paper.selected ? NSControlStateValueOn : NSControlStateValueOff;
        return check;
    }
    NSTableCellView *cell = [table makeViewWithIdentifier:column.identifier owner:self];
    if (!cell) {
        cell = [NSTableCellView new];
        cell.identifier = column.identifier;
        NSTextField *label = [NSTextField wrappingLabelWithString:@""];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.lineBreakMode = NSLineBreakByCharWrapping;
        [cell addSubview:label];
        cell.textField = label;
        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor],
            [label.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor],
            [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            [label.topAnchor constraintGreaterThanOrEqualToAnchor:cell.topAnchor constant:7],
            [cell.heightAnchor constraintGreaterThanOrEqualToConstant:34]
        ]];
    }
    NSTextField *label = cell.textField;
    label.stringValue = field == 1 ? paper.original.lastPathComponent :
        (field == 2 ? (paper.proposed.lastPathComponent ?: @"—") : paper.reason);
    label.toolTip = label.stringValue;
    label.textColor = field == 3 && paper.state == HGBNameFailed ? NSColor.systemRedColor :
        (field == 3 || paper.state == HGBNameSkipped ? NSColor.secondaryLabelColor : NSColor.labelColor);
    return cell;
}

- (void)selectGroup:(NSButton *)sender {
    _selected = 0;
    for (HGBRenameItem *paper in _batch.papers) {
        paper.selected = paper.state == HGBNameReady && (sender.tag == 0 || (sender.tag == 1 && paper.arxivDownload));
        if (paper.selected) _selected++;
    }
    [_table reloadData];
    [self showCount];
}

- (void)toggle:(NSButton *)sender {
    NSInteger row = [_table rowForView:sender];
    if (_working || _finished || row < 0 || (NSUInteger)row >= self.rows.count) return;
    HGBRenameItem *paper = self.rows[row];
    BOOL selected = sender.state == NSControlStateValueOn;
    if (paper.state != HGBNameReady || paper.selected == selected) return;
    paper.selected = selected;
    if (paper.selected) _selected++; else _selected--;
    [self showCount];
}

- (void)showCount {
    _status.stringValue = [NSString stringWithFormat:@"%lu of %lu selected", _selected, self.rows.count];
    _apply.title = [NSString stringWithFormat:@"Rename %lu PDF%@", _selected, _selected == 1 ? @"" : @"s"];
    _apply.enabled = _selected > 0;
}

- (void)renameSelected:(id)sender { [self move:NO]; }
- (void)undoBatch:(id)sender { [self move:YES]; }

- (void)move:(BOOL)undo {
    if (_working || !_batch || (undo ? !_finished : (_finished || !_selected))) return;
    _working = YES;
    _proposalsOnly.hidden = YES;
    _proposalsOnly.state = NSControlStateValueOff;
    _proposals = nil;
    _selection.hidden = _undo.hidden = _apply.hidden = YES;
    _cancel.enabled = NO;
    _status.stringValue = undo ? @"Restoring names…" : @"Renaming PDFs…";
    [_table reloadData];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (undo) [self->_batch undoRenames]; else [self->_batch applySelected];
        NSMutableDictionary *moves = [NSMutableDictionary dictionary];
        NSUInteger failures = 0;
        BOOL canUndo = NO;
        for (HGBRenameItem *paper in self->_batch.papers) {
            if (paper.state == HGBNameFailed) failures++;
            if (paper.canUndo) canUndo = YES;
            if (paper.state != (undo ? HGBNameRestored : HGBNameRenamed)) continue;
            NSURL *old = undo ? paper.proposed : paper.original;
            moves[HGBFileKey(old)] = undo ? paper.original : paper.proposed;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_working = NO;
            self->_finished = YES;
            self->_status.stringValue = [NSString stringWithFormat:@"%lu %@, %lu failed", moves.count,
                undo ? @"restored" : @"renamed", failures];
            self->_cancel.title = @"Done";
            self->_cancel.enabled = YES;
            self->_undo.hidden = !canUndo;
            [self->_table reloadData];
            if (self.onMove && moves.count) self.onMove(moves);
        });
    });
}
@end
