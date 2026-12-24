#import "App.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSMenu *Menu(NSMenu *bar, NSString *title) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:title];
    [bar addItemWithTitle:title action:nil keyEquivalent:@""].submenu = menu;
    return menu;
}

static void Step(NSMenu *menu, NSString *title, unichar key, hgb_Step direction, NSEventModifierFlags flags) {
    NSMenuItem *item = [menu addItemWithTitle:title action:@selector(navigate:)
                               keyEquivalent:[NSString stringWithCharacters:&key length:1]];
    item.keyEquivalentModifierMask = flags;
    item.tag = direction;
}

@implementation HGBApp {
    NSMutableArray<HGBWindow *> *_windows;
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
    [file addItem:NSMenuItem.separatorItem];
    [file addItemWithTitle:@"Close Window" action:@selector(performClose:) keyEquivalent:@"w"];

    NSMenu *edit = Menu(bar, @"Edit");
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];

    NSMenu *view = Menu(bar, @"View");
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
    HGBAddModes(view, nil);
    [view addItem:NSMenuItem.separatorItem];
    [view addItemWithTitle:@"Actual Size" action:@selector(actualSize:) keyEquivalent:@"0"];
    [view addItemWithTitle:@"Zoom to Fit" action:@selector(fit:) keyEquivalent:@"9"];
    [view addItemWithTitle:@"Zoom In" action:@selector(zoomIn:) keyEquivalent:@"+"];
    NSMenuItem *alternate = [view addItemWithTitle:@"Zoom In" action:@selector(zoomIn:) keyEquivalent:@"="];
    alternate.hidden = YES;
    alternate.allowsKeyEquivalentWhenHidden = YES;
    [view addItemWithTitle:@"Zoom Out" action:@selector(zoomOut:) keyEquivalent:@"-"];
    [view addItemWithTitle:@"Zoom to Selection" action:@selector(zoomToSelection:) keyEquivalent:@"*"];
    [view addItem:NSMenuItem.separatorItem];
    [view addItemWithTitle:@"Toggle Toolbar" action:@selector(toggleToolbarShown:) keyEquivalent:@"t"]
        .keyEquivalentModifierMask = optionCommand;
    [view addItemWithTitle:@"Enter Full Screen" action:@selector(toggleFullScreen:) keyEquivalent:@"f"]
        .keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagControl;

    NSMenu *go = Menu(bar, @"Go");
    Step(go, @"Previous", NSLeftArrowFunctionKey, hgb_Step_Previous, 0);
    Step(go, @"Next", NSRightArrowFunctionKey, hgb_Step_Next, 0);
    Step(go, @"First", NSHomeFunctionKey, hgb_Step_First, 0);
    Step(go, @"Last", NSEndFunctionKey, hgb_Step_Last, 0);
    [go addItemWithTitle:@"Go to File or Page…" action:@selector(goToNumber:) keyEquivalent:@"l"];
    [go addItem:NSMenuItem.separatorItem];
    Step(go, @"Previous File", NSLeftArrowFunctionKey, hgb_Step_PreviousFile, NSEventModifierFlagOption);
    Step(go, @"Next File", NSRightArrowFunctionKey, hgb_Step_NextFile, NSEventModifierFlagOption);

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
