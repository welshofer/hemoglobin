#import "App.h"
#import "RenameReview.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSMenu *Menu(NSMenu *bar, NSString *title) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:title];
    [bar addItemWithTitle:title action:nil keyEquivalent:@""].submenu = menu;
    return menu;
}

static NSMenuItem *Step(NSMenu *menu, NSString *title, unichar key, hgb_Step direction, NSEventModifierFlags flags) {
    NSMenuItem *item = [menu addItemWithTitle:title action:@selector(navigate:)
                               keyEquivalent:[NSString stringWithCharacters:&key length:1]];
    item.keyEquivalentModifierMask = flags;
    item.tag = direction;
    return item;
}

static void FileStep(NSMenu *menu, NSString *title, unichar arrow, unichar pageKey, hgb_Step direction) {
    Step(menu, title, arrow, direction, NSEventModifierFlagOption);
    NSMenuItem *alias = Step(menu, title, pageKey, direction, NSEventModifierFlagOption);
    alias.hidden = YES;
    alias.allowsKeyEquivalentWhenHidden = YES;
}

@implementation HGBApp {
    NSMutableArray<HGBWindow *> *_windows;
    HGBRenameReview *_review;
}

- (instancetype)init {
    if ((self = [super init])) _windows = [NSMutableArray array];
    return self;
}

- (void)applicationWillFinishLaunching:(NSNotification *)notification {
    NSMenu *bar = [NSMenu new];
    NSMenu *app = Menu(bar, @"Hemoglobin");
    [app addItemWithTitle:@"About Hemoglobin" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [app addItem:NSMenuItem.separatorItem];
    [app addItemWithTitle:@"Hide Hemoglobin" action:@selector(hide:) keyEquivalent:@"h"];
    [app addItemWithTitle:@"Hide Others" action:@selector(hideOtherApplications:) keyEquivalent:@"h"]
        .keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
    [app addItemWithTitle:@"Show All" action:@selector(unhideAllApplications:) keyEquivalent:@""];
    [app addItem:NSMenuItem.separatorItem];
    [app addItemWithTitle:@"Quit Hemoglobin" action:@selector(terminate:) keyEquivalent:@"q"];

    NSMenu *file = Menu(bar, @"File");
    [file addItemWithTitle:@"New Window" action:@selector(newDocument:) keyEquivalent:@"n"].target = self;
    [file addItemWithTitle:@"Open…" action:@selector(openDocument:) keyEquivalent:@"o"].target = self;
    [file addItemWithTitle:@"Open File in New Window" action:@selector(openSeparately:) keyEquivalent:@"o"]
        .keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
    [file addItemWithTitle:@"File Information…" action:@selector(showInformation:) keyEquivalent:@"i"];
    [file addItemWithTitle:@"Rename PDFs in Folder…" action:@selector(renamePDFs:) keyEquivalent:@""].target = self;
    [file addItem:NSMenuItem.separatorItem];
    [file addItemWithTitle:@"Close Window" action:@selector(performClose:) keyEquivalent:@"w"];

    NSMenu *edit = Menu(bar, @"Edit");
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    [edit addItem:NSMenuItem.separatorItem];
    [edit addItemWithTitle:@"Find…" action:@selector(findInPDF:) keyEquivalent:@"f"];
    [edit addItemWithTitle:@"Use Selection for Find" action:@selector(findPDFSelection:) keyEquivalent:@"e"];
    [edit addItemWithTitle:@"Jump to Selection" action:@selector(revealPDFSelection:) keyEquivalent:@"j"];
    [edit addItemWithTitle:@"Filter Documents…" action:@selector(filterDocuments:) keyEquivalent:@"f"]
        .keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    [edit addItemWithTitle:@"Find Next" action:@selector(findMatch:) keyEquivalent:@"g"];
    NSMenuItem *previous = [edit addItemWithTitle:@"Find Previous" action:@selector(findMatch:) keyEquivalent:@"g"];
    previous.tag = -1;
    previous.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;

    NSMenu *view = Menu(bar, @"View");
    NSMenu *order = Menu(view, @"Sort Documents By");
    for (NSString *title in @[@"Original Order", @"Filename", @"Title", @"Most Pages", @"Fewest Pages"]) {
        NSInteger index = order.numberOfItems;
        [order addItemWithTitle:title action:@selector(sortDocuments:) keyEquivalent:@""].tag = index;
    }
    NSEventModifierFlags optionCommand = NSEventModifierFlagCommand | NSEventModifierFlagOption;
    NSMenuItem *hide = [view addItemWithTitle:@"Hide Sidebar" action:@selector(setSidebar:) keyEquivalent:@"1"];
    hide.keyEquivalentModifierMask = optionCommand;
    NSMenuItem *thumbs = [view addItemWithTitle:@"Thumbnails" action:@selector(setSidebar:) keyEquivalent:@"2"];
    thumbs.tag = 1;
    thumbs.keyEquivalentModifierMask = optionCommand;
    NSMenuItem *toggle = [view addItemWithTitle:@"Toggle Thumbnails" action:@selector(toggleThumbnails:) keyEquivalent:@"s"];
    toggle.keyEquivalentModifierMask = optionCommand;
    toggle.hidden = YES;
    toggle.allowsKeyEquivalentWhenHidden = YES;
    [view addItem:NSMenuItem.separatorItem];
    [view addItemWithTitle:@"Continuous Scroll" action:@selector(changeMode:) keyEquivalent:@"1"].tag = hgb_Mode_Continuous;
    [view addItemWithTitle:@"Single Page" action:@selector(changeMode:) keyEquivalent:@"2"].tag = hgb_Mode_Single;
    [view addItemWithTitle:@"Two Pages" action:@selector(changeMode:) keyEquivalent:@"3"].tag = hgb_Mode_TwoPages;
    NSMenuItem *sheet = [view addItemWithTitle:@"Contact Sheet" action:@selector(changeMode:) keyEquivalent:@"6"];
    sheet.tag = hgb_Mode_Contact;
    sheet.keyEquivalentModifierMask = optionCommand;
    [view addItemWithTitle:@"Show Page Breaks" action:@selector(togglePageBreaks:) keyEquivalent:@""];
    [view addItemWithTitle:@"Show Cover Page Separately" action:@selector(toggleCover:) keyEquivalent:@""];
    [view addItemWithTitle:@"Show Spreads Right to Left" action:@selector(toggleRightToLeft:) keyEquivalent:@""];
    [view addItem:NSMenuItem.separatorItem];
    [view addItemWithTitle:@"Actual Size" action:@selector(actualSize:) keyEquivalent:@"0"];
    [view addItemWithTitle:@"Zoom to Fit" action:@selector(fit:) keyEquivalent:@"9"];
    [view addItemWithTitle:@"Zoom to Width" action:@selector(zoomToWidth:) keyEquivalent:@""];
    [view addItemWithTitle:@"Zoom In" action:@selector(zoomIn:) keyEquivalent:@"+"];
    NSMenuItem *alternate = [view addItemWithTitle:@"Zoom In" action:@selector(zoomIn:) keyEquivalent:@"="];
    alternate.hidden = YES;
    alternate.allowsKeyEquivalentWhenHidden = YES;
    [view addItemWithTitle:@"Zoom Out" action:@selector(zoomOut:) keyEquivalent:@"-"];
    [view addItemWithTitle:@"Zoom Levels" action:nil keyEquivalent:@""].submenu = [HGBWindow zoomLevels];
    [view addItemWithTitle:@"Zoom to Selection" action:@selector(zoomToSelection:) keyEquivalent:@"*"];
    [view addItem:NSMenuItem.separatorItem];
    [view addItemWithTitle:@"Rotate Right" action:@selector(rotateImage:) keyEquivalent:@"r"].tag = 1;
    [view addItemWithTitle:@"Rotate Left" action:@selector(rotateImage:) keyEquivalent:@"r"]
        .keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    [view addItemWithTitle:@"Flip Horizontal" action:@selector(flipImage:) keyEquivalent:@""].tag = 1;
    [view addItemWithTitle:@"Flip Vertical" action:@selector(flipImage:) keyEquivalent:@""];
    [view addItemWithTitle:@"Reset Image Orientation" action:@selector(resetImageOrientation:) keyEquivalent:@""];
    [view addItem:NSMenuItem.separatorItem];
    [view addItemWithTitle:@"Toggle Toolbar" action:@selector(toggleToolbarShown:) keyEquivalent:@"t"]
        .keyEquivalentModifierMask = optionCommand;
    [view addItemWithTitle:@"Enter Full Screen" action:@selector(toggleFullScreen:) keyEquivalent:@"f"]
        .keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagControl;

    NSMenu *go = Menu(bar, @"Go");
    [go addItemWithTitle:@"Back" action:@selector(visitHistory:) keyEquivalent:@"["];
    [go addItemWithTitle:@"Forward" action:@selector(visitHistory:) keyEquivalent:@"]"].tag = 1;
    [go addItem:NSMenuItem.separatorItem];
    Step(go, @"Previous", NSLeftArrowFunctionKey, hgb_Step_Previous, 0);
    Step(go, @"Next", NSRightArrowFunctionKey, hgb_Step_Next, 0);
    Step(go, @"First", NSHomeFunctionKey, hgb_Step_First, 0);
    Step(go, @"Last", NSEndFunctionKey, hgb_Step_Last, 0);
    [go addItemWithTitle:@"Go to File or Page…" action:@selector(goToNumber:) keyEquivalent:@"l"];
    [go addItemWithTitle:@"Table of Contents" action:@selector(showContents:) keyEquivalent:@"3"]
        .keyEquivalentModifierMask = optionCommand;
    [go addItem:NSMenuItem.separatorItem];
    FileStep(go, @"Previous File", NSLeftArrowFunctionKey, NSPageUpFunctionKey, hgb_Step_PreviousFile);
    FileStep(go, @"Next File", NSRightArrowFunctionKey, NSPageDownFunctionKey, hgb_Step_NextFile);

    NSMenu *window = Menu(bar, @"Window");
    [window addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [window addItemWithTitle:@"Zoom" action:@selector(performZoom:) keyEquivalent:@""];
    [window addItem:NSMenuItem.separatorItem];
    [window addItemWithTitle:@"Bring All to Front" action:@selector(arrangeInFront:) keyEquivalent:@""];
    NSApp.mainMenu = bar;
    NSApp.windowsMenu = window;
}

- (HGBWindow *)makeWindow {
    HGBWindow *controller = [HGBWindow new];
    __weak HGBApp *weakSelf = self;
    controller.onClose = ^(HGBWindow *closed) {
        HGBApp *owner = weakSelf;
        if (owner) [owner->_windows removeObject:closed];
    };
    if (_windows.count) {
        NSRect previous = _windows.lastObject.window.frame;
        [controller.window cascadeTopLeftFromPoint:NSMakePoint(NSMinX(previous) + 20, NSMaxY(previous) - 20)];
    }
    [_windows addObject:controller];
    return controller;
}

- (IBAction)newDocument:(id)sender {
    [[self makeWindow] showWindow:sender];
}

- (IBAction)openDocument:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowedContentTypes = @[UTTypeImage, UTTypePDF, UTTypeFolder];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = YES;
    panel.allowsMultipleSelection = YES;
    [panel beginWithCompletionHandler:^(NSModalResponse response) {
        if (response == NSModalResponseOK) [self application:NSApp openURLs:panel.URLs];
    }];
}

- (void)renamePDFs:(id)sender {
    if (_review) { [_review showWindow:nil]; return; }
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowedContentTypes = @[UTTypeFolder];
    panel.canChooseDirectories = YES;
    panel.canChooseFiles = NO;
    panel.canCreateDirectories = NO;
    panel.prompt = @"Review Names";
    panel.message = @"Choose a folder to preview new PDF names. Nothing changes until you confirm.";
    if ([panel runModal] != NSModalResponseOK) return;
    _review = [[HGBRenameReview alloc] initWithFolder:panel.URL];
    __weak HGBApp *weakSelf = self;
    _review.onMove = ^(NSDictionary<NSString *, NSURL *> *urls) {
        HGBApp *app = weakSelf;
        if (app) for (HGBWindow *window in app->_windows) [window updateFileNames:urls];
    };
    _review.onClose = ^{
        HGBApp *app = weakSelf;
        if (app) app->_review = nil;
    };
    [_review showWindow:nil];
}

- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls {
    if (!urls.count) return;
    HGBWindow *controller = nil;
    for (HGBWindow *candidate in _windows.reverseObjectEnumerator) {
        if (candidate.available) { controller = candidate; break; }
    }
    if (!controller) controller = [self makeWindow];
    [controller openURLs:urls];
    [controller showWindow:nil];
}

- (BOOL)applicationShouldOpenUntitledFile:(NSApplication *)sender { return NO; }

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    if (!_windows.count) [self newDocument:nil];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)visible {
    if (!visible) {
        if (_windows.count) [_windows.lastObject showWindow:nil];
        else [self newDocument:nil];
    }
    return YES;
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { return YES; }
@end
