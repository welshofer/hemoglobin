#import "App.h"
#import "RenameReview.h"
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <libproc.h>
#import <mach/mach_time.h>
#import <sys/stat.h>

@interface HGBWindow (RefinementChecks)
- (void)refine;
@end

@class HGBCard;
@interface HGBBoard (ScrollChecks)
- (void)load:(HGBCard *)card;
@end

@interface CountedBoard : HGBBoard
@property (nonatomic) NSUInteger loads;
@end

@implementation CountedBoard
- (void)load:(HGBCard *)card {
    _loads++;
    [super load:card];
}
@end

static void Check(BOOL passed, NSString *reason) {
    if (!passed) [NSException raise:@"HemoglobinCheck" format:@"%@", reason];
}

static void WaitFor(BOOL (^ready)(void), NSString *action) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:12];
    while (!ready() && limit.timeIntervalSinceNow > 0) {
        @autoreleasepool {
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.002]];
        }
    }
    Check(ready(), [@"Timed out: " stringByAppendingString:action]);
}

// A deterministic nonuniform fixture makes clipping, rotation, and stale images visible.
static void Landscape(CGContextRef ctx, CGRect rect) {
    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx, rect);
    CGContextTranslateCTM(ctx, rect.origin.x, rect.origin.y);
    CGContextScaleCTM(ctx, rect.size.width / 1200, rect.size.height / 800);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGFloat sky[] = {1,0.63,0.39,1, 1,0.85,0.65,1, 0.33,0.58,0.72,1};
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, sky, NULL, 3);
    CGContextDrawLinearGradient(ctx, gradient, CGPointZero, CGPointMake(0, 800), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
    CGContextSetRGBFillColor(ctx, 1,0.94,0.78,1);
    CGContextFillEllipseInRect(ctx, CGRectMake(766,420,212,212));
    const CGFloat ridges[][3] = {{0.85,0.52,0.45}, {0.71,0.34,0.35}, {0.47,0.23,0.32},
                                {0.25,0.19,0.29}, {0.09,0.14,0.22}};
    for (int i = 0; i < 5; ++i) {
        CGContextSetRGBFillColor(ctx, ridges[i][0], ridges[i][1], ridges[i][2], 1);
        CGContextMoveToPoint(ctx, 0, 0);
        for (int x = 0; x <= 1200; x += 2) {
            double t = x / 170.0 + i * 1.79;
            double y = 418 - 77 * i + 78 * sin(t) + 31 * sin(2.63 * t) + 11 * cos(6.3 * t) + 3 * sin(17.9 * t);
            CGContextAddLineToPoint(ctx, x, y);
        }
        CGContextAddLineToPoint(ctx, 1200, 0);
        CGContextClosePath(ctx);
        CGContextFillPath(ctx);
    }
    CGContextRestoreGState(ctx);
}

static void Image(NSURL *url, UTType *type, size_t width, size_t height, NSUInteger orientation) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, width, height, 8, 0, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    Check(ctx != NULL, @"Image fixture allocation failed");
    Landscape(ctx, CGRectMake(0,0,width,height));
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)url,
        (__bridge CFStringRef)type.identifier, 1, NULL);
    Check(dest != NULL, @"Image fixture format unavailable");
    NSDictionary *props = @{(__bridge id)kCGImagePropertyOrientation: @(orientation)};
    CGImageDestinationAddImage(dest, image, (__bridge CFDictionaryRef)props);
    Check(CGImageDestinationFinalize(dest), @"Could not encode the test image");
    CFRelease(dest);
    CGImageRelease(image);
}

static void PDF(NSURL *url, int pages) {
    CGRect box = CGRectMake(0,0,612,792);
    CGContextRef ctx = CGPDFContextCreateWithURL((__bridge CFURLRef)url, &box, NULL);
    Check(ctx != NULL, @"Cannot create PDF");
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
    NSDictionary *body = @{NSFontAttributeName: [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightMedium],
                           NSForegroundColorAttributeName: NSColor.darkGrayColor};
    NSDictionary *heading = @{NSFontAttributeName: [NSFont systemFontOfSize:48 weight:NSFontWeightBold],
                              NSForegroundColorAttributeName: NSColor.blackColor};
    for (int i = 1; i <= pages; i++) {
        @autoreleasepool {
            CGPDFContextBeginPage(ctx, NULL);
            CGContextSetRGBFillColor(ctx, 0.99, 0.98, 0.95, 1);
            CGContextFillRect(ctx, box);
            [@"F I E L D   N O T E S     /     01" drawAtPoint:NSMakePoint(48, 724) withAttributes:body];
            [@"Light and terrain" drawAtPoint:NSMakePoint(46, 638) withAttributes:heading];
            if (i <= 20) Landscape(ctx, CGRectMake(48, 258, 516, 344));
            [[NSString stringWithFormat:@"RIDGELINES     /     %04d", i] drawAtPoint:NSMakePoint(48, 60) withAttributes:body];
            CGPDFContextEndPage(ctx);
        }
    }
    [NSGraphicsContext restoreGraphicsState];
    CGPDFContextClose(ctx);
    CGContextRelease(ctx);
}

// A cached AppKit view hierarchy omits PDFKit's composited tiles. Request only
// the test process's own window; never enumerate the desktop or other apps.
static SCContentFilter *WindowFilter(NSWindow *window) {
    window.alphaValue = 1;
    [window layoutIfNeeded];
    [window display];
    [CATransaction flush];
    CGWindowID identifier = (CGWindowID)window.windowNumber;
    __block SCWindow *match = nil;
    __block NSError *problem = nil;
    __block BOOL done = NO;
    [SCShareableContent getCurrentProcessShareableContentWithCompletionHandler:^(SCShareableContent *content, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            for (SCWindow *candidate in content.windows) {
                if (candidate.windowID == identifier && candidate.owningApplication.processID == getpid()) match = candidate;
            }
            problem = error;
            done = YES;
        });
    }];
    WaitFor(^BOOL{ return done; }, @"finding the test window");
    Check(match != nil, problem.localizedDescription ?: @"No visible test window");
    return [[SCContentFilter alloc] initWithDesktopIndependentWindow:match];
}

static NSBitmapImageRep *Capture(SCContentFilter *filter, NSSize size) {
    SCStreamConfiguration *config = [SCStreamConfiguration new];
    config.width = (NSUInteger)size.width;
    config.height = (NSUInteger)size.height;
    config.ignoreShadowsSingleWindow = YES;
    config.showsCursor = NO;
    __block NSBitmapImageRep *rep = nil;
    __block NSError *problem = nil;
    __block BOOL done = NO;
    [SCScreenshotManager captureImageWithFilter:filter configuration:config completionHandler:^(CGImageRef image, NSError *error) {
        NSBitmapImageRep *bitmap = image ? [[NSBitmapImageRep alloc] initWithCGImage:image] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            rep = bitmap;
            problem = error;
            done = YES;
        });
    }];
    WaitFor(^BOOL{ return done; }, @"reading the composited fixture");
    Check(rep != nil, problem.localizedDescription ?: @"Empty window capture");
    return rep;
}

// PDFKit can report a current page before any of its tiles have been painted.
// Look for the warm-colored ridges inside the document, outside the toolbar and sidebar.
static BOOL HasLandscape(NSBitmapImageRep *rep) {
    for (int x = 40; x <= 80; x += 5) {
        for (int y = 25; y <= 75; y += 5) {
            NSColor *c = [[rep colorAtX:rep.pixelsWide * x / 100 y:rep.pixelsHigh * y / 100]
                          colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            if (c.redComponent > 0.6 && c.redComponent - c.blueComponent > 0.23 && c.greenComponent > 0.2) return YES;
        }
    }
    return NO;
}

static void Snapshot(NSWindowController *controller, NSURL *destination, BOOL landscape) {
    SCContentFilter *filter = WindowFilter(controller.window);
    NSSize size = [controller.window convertRectToBacking:controller.window.frame].size;
    NSBitmapImageRep *rep = Capture(filter, size);
    for (int i = 0; landscape && !HasLandscape(rep) && i < 15; i++) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        rep = Capture(filter, size);
    }
    if (landscape) Check(HasLandscape(rep), [@"Missing rendered graphic in " stringByAppendingString:controller.window.title]);
    if (!destination) return;
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    Check(png.length > 1000 && [png writeToURL:destination atomically:YES], @"Cannot capture the test window");
}

static HGBAsset *ReadAt(HGBReader *reader, NSURL *url, HGBTarget target, HGBRead mode, BOOL shouldOpen) {
    __block HGBAsset *result = nil;
    __block NSError *problem = nil;
    __block BOOL done = NO;
    [reader read:url target:target mode:mode completion:^(HGBAsset *asset, NSError *error) {
        Check(NSThread.isMainThread, @"Reader completion changed threads");
        result = asset;
        problem = error;
        done = YES;
    }];
    WaitFor(^BOOL{ return done; }, url.lastPathComponent);
    Check(shouldOpen ? (result && !problem) : (!result && problem), problem.localizedDescription ?: url.lastPathComponent);
    return result;
}

static HGBAsset *Read(NSURL *url, HGBRead mode, BOOL shouldOpen) {
    HGBTarget target = mode == HGBThumbnail ? (HGBTarget){{112,112}, 2, 0} : (HGBTarget){{936,636}, 2, 0};
    return ReadAt([HGBReader new], url, target, mode, shouldOpen);
}

static void CheckCollection(NSURL *folder, NSURL *first, NSURL *second) {
    HGBReader *reader = [HGBReader new];
    __block BOOL stale = NO, finished = NO;
    [reader collect:@[folder] completion:^(NSArray *files, NSString *name, NSError *error) { stale = YES; }];
    [[reader valueForKey:@"display"] waitUntilAllOperationsAreFinished];
    [reader cancelAll];
    [reader collect:@[folder, second] completion:^(NSArray *files, NSString *name, NSError *error) {
        Check(!error && files.count == 2 && [HGBFileKey(files[0]) isEqual:HGBFileKey(first)] &&
              [HGBFileKey(files[1]) isEqual:HGBFileKey(second)], @"Shallow scan changed order or membership");
        finished = YES;
    }];
    WaitFor(^BOOL{ return finished; }, @"collecting after cancellation");
    Check(!stale, @"A cancelled collection delivered its queued result");
    finished = NO;
    [reader collect:@[[folder URLByAppendingPathComponent:@"absent.pdf"]]
         completion:^(NSArray *files, NSString *name, NSError *error) {
        Check(!files && error, @"Missing input was silently discarded");
        finished = YES;
    }];
    WaitFor(^BOOL{ return finished; }, @"missing input error");
}

static void CheckPhotoPreload(NSURL *photo) {
    HGBReader *reader = [HGBReader new];
    HGBTarget large = {{3200, 2200}, 2, 0};
    HGBTarget small = {{436, 336}, 2, 0};
    HGBAsset *neighbor = ReadAt(reader, photo, small, HGBPreload, YES);
    ReadAt(reader, photo, large, HGBPreload, NO);
    Check(ReadAt(reader, photo, small, HGBDisplay, YES) == neighbor, @"Lost the reusable adjacent preview");
    HGBAsset *visible = ReadAt(reader, photo, large, HGBDisplay, YES);
    Check(CGImageGetBytesPerRow(visible.image) * CGImageGetHeight(visible.image) > 48 * 1024 * 1024,
          @"The preload budget reduced visible photo detail");
}

static void CheckReplacedFile(NSURL *dir) {
    NSURL *file = [dir URLByAppendingPathComponent:@"Replaced.png"];
    Image(file, UTTypePNG, 320, 180, 1);
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDictionary *stamp = @{NSFileModificationDate: [NSDate dateWithTimeIntervalSince1970:1700000000]};
    Check([fm setAttributes:stamp ofItemAtPath:file.path error:nil], @"Cannot set the cache fixture date");
    NSDictionary *before = [fm attributesOfItemAtPath:file.path error:nil];
    HGBReader *reader = [HGBReader new];
    HGBTarget size = {{128, 128}, 1, 0};
    HGBAsset *frame = ReadAt(reader, file, size, HGBDisplay, YES);
    HGBAsset *thumb = ReadAt(reader, file, size, HGBThumbnail, YES);
    Check(ReadAt(reader, file, size, HGBDisplay, YES) == frame &&
          ReadAt(reader, file, size, HGBThumbnail, YES) == thumb, @"Unchanged images were not reused");
    Check([[NSMutableData dataWithLength:before.fileSize] writeToURL:file atomically:YES] &&
          [fm setAttributes:stamp ofItemAtPath:file.path error:nil], @"Cannot replace the cached image");
    NSDictionary *after = [fm attributesOfItemAtPath:file.path error:nil];
    Check(before.fileSystemFileNumber != after.fileSystemFileNumber && before.fileSize == after.fileSize &&
          [before.fileModificationDate isEqual:after.fileModificationDate], @"Replacement did not isolate file identity");
    ReadAt(reader, file, size, HGBDisplay, NO);
    ReadAt(reader, file, size, HGBThumbnail, NO);
}

static void CheckCachedFit(NSURL *photo) {
    HGBReader *reader = [HGBReader new];
    HGBTarget manual = {{936,636}, 2, 0.5};
    HGBAsset *detail = ReadAt(reader, photo, manual, HGBDisplay, YES);
    HGBTarget near = {{936,636}, 2, 0};
    HGBTarget small = {{436,336}, 2, 0};
    Check(![detail needsResamplingForTarget:near], @"A modest resize discarded useful detail");
    Check(![detail needsResamplingForTarget:(HGBTarget){{436,336}, 2, 0.1}], @"Manual zoom lost detail");
    Check([detail needsResamplingForTarget:small], @"An oversized cache entry was accepted for Fit");
    HGBAsset *fit = ReadAt(reader, photo, small, HGBDisplay, YES);
    hgb_Size pixels = detail.plan.pixels;
    uint64_t expected = hgb_decode(&pixels, 1, &small.viewport, small.density, 0, false).edge;
    Check(fit.plan.edge == expected && CGImageGetWidth(fit.image) == expected,
          @"Reading the same image at Fit retained the larger cached raster");
}

static void CheckLateFit(HGBWindow *image) {
    HGBAsset *detail = image.canvas.asset;
    [image fit:nil];
    // Start the delayed work now and hold its main-queue delivery until after the next zoom.
    [image refine];
    NSOperation *request = [image valueForKey:@"request"];
    Check(request != nil, @"No pending Fit read");
    [request waitUntilFinished];
    [image.canvas zoomTo:0.25];
    __block BOOL delivered = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ delivered = YES; });
    WaitFor(^BOOL{ return delivered; }, @"delivery of the superseded Fit result");
    Check(image.canvas.asset == detail && image.canvas.zoom == 0.25,
          @"A finished Fit read replaced the manual zoom's high-detail image");
}

static NSMenuItem *Command(hgb_Step direction) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Navigate" action:@selector(navigate:) keyEquivalent:@""];
    item.tag = direction;
    return item;
}

static void Choose(HGBWindow *window, NSString *name) {
    NSMenuItem *item = [[NSApp.mainMenu itemWithTitle:@"View"].submenu itemWithTitle:name];
    Check(item != nil && [window respondsToSelector:item.action], [@"Missing command: " stringByAppendingString:name]);
    Check([(id<NSMenuItemValidation>)window validateMenuItem:item], [@"Disabled command: " stringByAppendingString:name]);
    Check([NSApp sendAction:item.action to:window from:item], [@"Unhandled command: " stringByAppendingString:name]);
}

static NSToolbarItemGroup *LayoutButtons(HGBWindow *window) {
    NSArray<NSToolbarItem *> *items = window.window.toolbar.visibleItems;
    NSUInteger navigator = [[items valueForKey:@"itemIdentifier"] indexOfObject:@"Navigate"];
    Check(navigator != NSNotFound && navigator > 0,
          [NSString stringWithFormat:@"Missing navigator at %.0f pt: %@", NSWidth(window.window.frame),
           [items valueForKey:@"itemIdentifier"]]);
    NSToolbarItemGroup *group = (NSToolbarItemGroup *)items[navigator - 1];
    Check([group isKindOfClass:NSToolbarItemGroup.class], @"Layout group must sit immediately before navigation");
    Check(group.enabled && group.subitems.count == 4 && group.selectionMode == NSToolbarItemGroupSelectionModeSelectOne &&
          group.controlRepresentation == NSToolbarItemGroupControlRepresentationExpanded,
          @"Expected four direct, mutually exclusive toolbar layouts");
    return group;
}

// Measure the symbol silhouette, independent of the user's accent color.
static CGFloat SymbolCoverage(NSImage *image) {
    NSBitmapImageRep *bitmap = [NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
    Check(bitmap.pixelsWide > 0 && bitmap.pixelsHigh > 0, @"Layout symbol did not render");
    CGFloat ink = 0;
    for (NSInteger y = 0; y < bitmap.pixelsHigh; y++)
        for (NSInteger x = 0; x < bitmap.pixelsWide; x++)
            ink += [bitmap colorAtX:x y:y].alphaComponent;
    return ink / (bitmap.pixelsWide * bitmap.pixelsHigh);
}

static void CheckLayout(HGBWindow *window, NSInteger selected) {
    NSToolbarItemGroup *buttons = LayoutButtons(window);
    NSArray *labels = @[@"Single", @"Continuous", @"Two Up", @"Contact Sheet"];
    CGFloat active = SymbolCoverage(buttons.subitems[selected].image);
    for (NSInteger i = 0; i < 4; i++) {
        Check([buttons isSelectedAtIndex:i] == (i == selected), @"Layout selection is out of sync");
        Check([buttons.subitems[i].image.accessibilityDescription isEqual:labels[i]], @"Each layout needs a named icon");
        if (i != selected) Check(active > SymbolCoverage(buttons.subitems[i].image) * 1.3,
                                 @"The selected layout needs a distinct filled icon, not just a tint");
    }
}

static void ClickLayout(HGBWindow *window, NSInteger segment) {
    NSToolbarItemGroup *buttons = LayoutButtons(window);
    Check(buttons.subitems[segment].enabled, @"Unavailable toolbar layout");
    buttons.selectedIndex = segment;
    Check([NSApp sendAction:buttons.action to:buttons.target from:buttons], @"Layout action was not handled");
    CheckLayout(window, segment);
}

static NSToolbarItem *Tool(HGBWindow *window, NSString *identifier) {
    for (NSToolbarItem *item in window.window.toolbar.visibleItems) {
        if ([item.itemIdentifier isEqual:identifier]) return item;
        if ([item isKindOfClass:NSToolbarItemGroup.class]) {
            for (NSToolbarItem *button in ((NSToolbarItemGroup *)item).subitems)
                if (button.visible && [button.itemIdentifier isEqual:identifier]) return button;
        }
    }
    Check(NO, [@"Missing visible toolbar item: " stringByAppendingString:identifier]);
    return nil;
}

static void InvokeTool(HGBWindow *window, NSString *identifier) {
    NSToolbarItem *item = Tool(window, identifier);
    Check(item.enabled && [NSApp sendAction:item.action to:item.target from:item],
          [@"Disabled or unhandled toolbar item: " stringByAppendingString:identifier]);
}

static void CheckToolbar(HGBWindow *window) {
    NSTextField *field = (NSTextField *)Tool(window, @"Position").view;
    Check([field isKindOfClass:NSTextField.class] && field.editable, @"Page number isn't editable");
    Check(!Tool(window, @"Previous").enabled && Tool(window, @"Next").enabled, @"Wrong first-page actions");
    InvokeTool(window, @"Next");
    Check(window.viewer.page == 1 && Tool(window, @"Previous").enabled, @"Next did not update navigation");
    [window goToNumber:nil];
    NSTextView *editor = (NSTextView *)field.currentEditor;
    Check(editor && [editor.string isEqualToString:@"2"], @"Command-L should select just the current page number");
    Check(![(id<NSMenuItemValidation>)window validateMenuItem:Command(hgb_Step_Previous)],
          @"Arrow keys navigated the document during a page edit");
    [editor insertText:@"1000" replacementRange:editor.selectedRange];
    [editor insertNewline:nil];
    WaitFor(^BOOL{ return window.viewer.page == 999; }, @"inline page jump");
    Check(!field.currentEditor && !Tool(window, @"Next").enabled && Tool(window, @"Previous").enabled,
          @"Page entry did not restore navigation at the end of the document");
    [window goToNumber:nil];
    editor = (NSTextView *)field.currentEditor;
    [editor insertText:@"42" replacementRange:editor.selectedRange];
    [editor doCommandBySelector:@selector(cancelOperation:)];
    Check(!field.currentEditor && window.viewer.page == 999, @"Cancelling a page edit moved the reader");
    [window goToNumber:nil];
    editor = (NSTextView *)field.currentEditor;
    [editor insertText:@"75" replacementRange:editor.selectedRange];
    [window.window makeFirstResponder:window.pdfView];
    Check([field.objectValue integerValue] == (NSInteger)window.viewer.page + 1,
          @"Leaving the page field displayed a page other than the one being read");
    for (NSString *invalid in @[@"0", @"1.5", @"1001", @"3 pages", @"-5", @"１００１", @"٣٫٥", @"7Ⅳ"]) {
        Check(![field.formatter getObjectValue:NULL forString:invalid errorDescription:nil], @"Invalid page accepted");
    }
    [window goToNumber:nil];
    editor = (NSTextView *)field.currentEditor;
    [editor insertText:@"２５" replacementRange:editor.selectedRange];
    [editor insertNewline:nil];
    WaitFor(^BOOL{ return window.viewer.page == 24; }, @"full-width page entry");
    NSNumber *mixed = nil;
    Check([field.formatter getObjectValue:&mixed forString:@"1٢" errorDescription:nil] && mixed.integerValue == 12,
          @"Page entry stopped at a change of decimal script");
    window.window.toolbar.visible = NO;
    [window goToNumber:nil];
    WaitFor(^BOOL{ return [window.window.attachedSheet.firstResponder isKindOfClass:NSTextView.class]; },
            @"page entry with a hidden toolbar");
    editor = (NSTextView *)window.window.attachedSheet.firstResponder;
    [editor selectAll:nil];
    [editor insertText:@"5" replacementRange:editor.selectedRange];
    [editor insertNewline:nil];
    WaitFor(^BOOL{ return !window.window.attachedSheet && window.viewer.page == 4; }, @"Return in Go to Page");
    window.window.toolbar.visible = YES;
    [window navigate:Command(hgb_Step_First)];
    NSMenuToolbarItem *scale = (NSMenuToolbarItem *)Tool(window, @"Zoom");
    Check([scale isKindOfClass:NSMenuToolbarItem.class] && scale.enabled && scale.showsIndicator &&
          [scale.title containsString:@"Fit"], @"Automatic zoom is not labeled");
    [window.window layoutIfNeeded];
    CGFloat beforeZoom = NSMinX([field convertRect:field.bounds toView:nil]);
    InvokeTool(window, @"ZoomIn");
    [window.window layoutIfNeeded];
    Check(!window.pdfView.autoScales && ![scale.title containsString:@"Fit"], @"Manual zoom reported as fit");
    CGFloat afterZoom = NSMinX([field convertRect:field.bounds toView:nil]);
    Check(fabs(afterZoom - beforeZoom) < 3,
          [NSString stringWithFormat:@"Zoom moved toolbar targets from %.1f to %.1f", beforeZoom, afterZoom]);
    InvokeTool(window, @"ZoomOut");
    NSMenuItem *preset = [scale.menu itemWithTitle:@"125%"];
    Check([NSApp sendAction:preset.action to:preset.target from:preset] &&
          fabs(window.pdfView.scaleFactor - 1.25) < 0.001, @"Zoom preset did not resize the PDF");
    NSMenuItem *custom = [scale.menu itemWithTitle:@"Custom Zoom…"];
    Check(custom && [NSApp sendAction:custom.action to:custom.target from:custom], @"No custom zoom command");
    WaitFor(^BOOL{ return [window.window.attachedSheet.firstResponder isKindOfClass:NSTextView.class]; }, @"zoom editor");
    editor = (NSTextView *)window.window.attachedSheet.firstResponder;
    NSNumber *percent = nil;
    Check([[(NSTextField *)editor.delegate formatter] getObjectValue:&percent forString:@"١٣٧" errorDescription:nil] &&
          percent.integerValue == 137, @"Custom Zoom rejected Arabic-Indic digits");
    [editor selectAll:nil];
    [editor insertText:@"137" replacementRange:editor.selectedRange];
    [editor insertNewline:nil];
    WaitFor(^BOOL{ return !window.window.attachedSheet && fabs(window.pdfView.scaleFactor - 1.37) < 0.001; }, @"137% zoom");
    Check([scale.title isEqual:@"137%"] && !window.pdfView.autoScales, @"The custom percentage did not update");
    NSMenuItem *fit = [scale.menu itemWithTitle:@"Zoom to Fit"];
    Check([NSApp sendAction:fit.action to:fit.target from:fit] && window.pdfView.autoScales &&
          [scale.title containsString:@"Fit"], @"The zoom menu could not return to fit");
    Check([(id<NSMenuItemValidation>)window validateMenuItem:fit] && fit.state == NSControlStateValueOn &&
          [(id<NSMenuItemValidation>)window validateMenuItem:preset] && preset.state == NSControlStateValueOff,
          @"Fixed and automatic zoom were both selected");
}

static void FindCommand(HGBWindow *pdf, NSString *name) {
    NSMenuItem *item = [[NSApp.mainMenu itemWithTitle:@"Edit"].submenu itemWithTitle:name];
    Check(item && [(id<NSMenuItemValidation>)pdf validateMenuItem:item] &&
          [NSApp sendAction:item.action to:pdf from:item], [@"Unavailable: " stringByAppendingString:name]);
}

static void CheckFindJump(HGBWindow *pdf) {
    FindCommand(pdf, @"Find Next");
    // Finish the page scan without letting its main-queue hit run before the user's jump.
    NSOperationQueue *queue = [pdf valueForKey:@"findQueue"];
    [queue waitUntilAllOperationsAreFinished];
    [pdf navigate:Command(hgb_Step_Last)];
    __block BOOL drained = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ drained = YES; });
    WaitFor(^BOOL{ return drained; }, @"queued match after jumping to the end");
    Check(pdf.viewer.page == 999 && !pdf.findStatus.stringValue.length && !pdf.pdfView.currentSelection &&
          [pdf.findField.stringValue isEqual:@"TERRAIN"], @"A queued Find result overrode Last");
    FindCommand(pdf, @"Find Previous");
    WaitFor(^BOOL{ return [pdf.findStatus.stringValue isEqual:@"Page 1000"]; }, @"searching from the jump destination");
    [pdf navigate:Command(hgb_Step_First)];
    FindCommand(pdf, @"Find Next");
    WaitFor(^BOOL{ return [pdf.findStatus.stringValue isEqual:@"Page 1"]; }, @"leaving the last match cursor");
}

static void CheckFind(HGBWindow *pdf, NSURL *dir, BOOL snapshots) {
    Choose(pdf, @"Single Page");
    [pdf actualSize:nil];
    [pdf navigate:Command(hgb_Step_First)];
    NSRect original = pdf.pdfView.frame;
    NSMenuItem *use = [[NSApp.mainMenu itemWithTitle:@"Edit"].submenu itemWithTitle:@"Use Selection for Find"];
    [pdf.pdfView clearSelection];
    Check([use.keyEquivalent isEqual:@"e"] && ![(id<NSMenuItemValidation>)pdf validateMenuItem:use],
          @"Command-E should require a PDF selection");
    PDFPage *first = [pdf.pdfView.document pageAtIndex:0];
    pdf.pdfView.currentSelection = [first selectionForRange:[first.string rangeOfString:@"terrain"]];
    FindCommand(pdf, @"Use Selection for Find");
    Check([pdf.findField.stringValue isEqual:@"terrain"] && pdf.viewer.page == 0 &&
          ![(id<NSMenuItemValidation>)pdf validateMenuItem:use], @"Selection was lost or Command-E stole field focus");
    FindCommand(pdf, @"Find Next");
    WaitFor(^BOOL{ return pdf.viewer.page == 1 && [pdf.pdfView.currentSelection.string isEqual:@"terrain"]; },
            @"advancing beyond selected text");
    FindCommand(pdf, @"Find Previous");
    WaitFor(^BOOL{ return pdf.viewer.page == 0; }, @"returning to the original selected text");
    [(NSTextView *)pdf.findField.currentEditor doCommandBySelector:@selector(cancelOperation:)];
    FindCommand(pdf, @"Find…");
    Check(pdf.findField.currentEditor && NSHeight(pdf.pdfView.frame) < NSHeight(original), @"Find should have keyboard focus and its own row");
    Check(NSWidth(pdf.findField.bounds) > 200, @"The Find field collapsed at a normal window size");
    NSTextView *editor = (NSTextView *)pdf.findField.currentEditor;
    [editor insertText:@"TERRAIN" replacementRange:editor.selectedRange];
    WaitFor(^BOOL{ return [pdf.findStatus.stringValue isEqual:@"Page 1"]; }, @"first text match");
    Check([pdf.pdfView.currentSelection.string isEqual:@"terrain"], @"Find did not select the matched text");
    NSMenuItem *matchCase = [pdf.findField.searchMenuTemplate itemWithTitle:@"Match Case"];
    id<NSMenuItemValidation> validator = (id<NSMenuItemValidation>)pdf;
    Check(matchCase && [validator validateMenuItem:matchCase] && matchCase.state == NSControlStateValueOff &&
          [NSApp sendAction:matchCase.action to:matchCase.target from:matchCase], @"Missing Match Case option");
    WaitFor(^BOOL{ return [pdf.findStatus.stringValue isEqual:@"No results"]; }, @"case-sensitive miss");
    Check(!pdf.pdfView.currentSelection.string.length && [validator validateMenuItem:matchCase] &&
          matchCase.state == NSControlStateValueOn && [NSApp sendAction:matchCase.action to:matchCase.target from:matchCase],
          @"Match Case did not track the exhausted search");
    WaitFor(^BOOL{ return [pdf.pdfView.currentSelection.string isEqual:@"terrain"]; }, @"retrying without Match Case");
    __weak PDFDocument *search;
    @autoreleasepool {
        search = [pdf valueForKey:@"searchDocument"];
        Check(search && search != pdf.pdfView.document, @"Search must not share the main reader's PDF");
        CheckFindJump(pdf);
        FindCommand(pdf, @"Find Next");
        WaitFor(^BOOL{ return pdf.viewer.page == 1 && [pdf.findStatus.stringValue isEqual:@"Page 2"]; }, @"next text match");
        Check(search && [pdf valueForKey:@"searchDocument"] == search, @"Find Next reopened the same file");
        if (snapshots) {
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.6]];
            Snapshot(pdf, [dir URLByAppendingPathComponent:@"Find.png"], YES);
        }
        FindCommand(pdf, @"Find Previous");
        WaitFor(^BOOL{ return pdf.viewer.page == 0 && [pdf.findStatus.stringValue isEqual:@"Page 1"]; }, @"previous text match");
        FindCommand(pdf, @"Find Previous");
        WaitFor(^BOOL{ return pdf.viewer.page == 999; }, @"backwards wrap");
        pdf.findField.stringValue = @"no such string in this book";
        FindCommand(pdf, @"Find Next");
        WaitFor(^BOOL{ return [pdf.findStatus.stringValue isEqual:@"No results"]; }, @"search miss");
    }
    Check(!pdf.pdfView.currentSelection.string.length, @"A miss kept the previous match highlighted");
    WaitFor(^BOOL{ return !search; }, @"release of exhausted search document");
    NSMenuItem *next = [[NSApp.mainMenu itemWithTitle:@"Edit"].submenu itemWithTitle:@"Find Next"];
    Check(![(id<NSMenuItemValidation>)pdf validateMenuItem:next], @"Find Next enabled for an exhausted query");
    [pdf findMatch:next];
    Check([pdf.findStatus.stringValue isEqual:@"No results"] && ![pdf valueForKey:@"search"],
          @"The same failed query restarted a full scan");
    pdf.findField.stringValue = @"";
    [pdf.findField sendAction:pdf.findField.action to:pdf.findField.target];
    Check(![pdf valueForKey:@"searchDocument"], @"An empty query kept a second PDF open");
    pdf.findField.stringValue = @"terrain";
    FindCommand(pdf, @"Find Next");
    WaitFor(^BOOL{ return [pdf.findStatus.stringValue isEqual:@"Page 1000"]; }, @"restarting a cleared search");
    FindCommand(pdf, @"Find…");
    [(NSTextView *)pdf.findField.currentEditor doCommandBySelector:@selector(cancelOperation:)];
    Check(!pdf.findField && ![pdf valueForKey:@"searchDocument"] &&
          NSEqualRects(pdf.pdfView.frame, original) && pdf.viewer.page == 999 &&
          pdf.mode == hgb_Mode_Single && pdf.pdfView.scaleFactor == 1, @"Closing Find changed reading state");
}

static CGFloat PageCenterX(PDFView *view, NSUInteger index) {
    PDFPage *page = [view.document pageAtIndex:index];
    return NSMidX([view convertRect:[page boundsForBox:view.displayBox] fromPage:page]);
}

static CGFloat PageGap(PDFView *view) {
    NSUInteger last = view.document.pageCount - 1;
    PDFPage *first = [view.document pageAtIndex:last - 1], *second = [view.document pageAtIndex:last];
    NSRect a = [view convertRect:[first boundsForBox:view.displayBox] fromPage:first];
    NSRect b = [view convertRect:[second boundsForBox:view.displayBox] fromPage:second];
    return fabs(NSMidY(a) - NSMidY(b)) - (NSHeight(a) + NSHeight(b)) / 2;
}

static void CheckPDFWidth(HGBWindow *pdf) {
    PDFView *view = pdf.pdfView;
    PDFPage *front = [view.document pageAtIndex:0];
    Choose(pdf, @"Actual Size");
    view.scaleFactor = 4;
    [view layoutSubtreeIfNeeded];
    NSView *document = view.documentView;
    [document scrollPoint:NSMakePoint(NSMaxX(document.bounds), NSMinY(document.visibleRect))];
    Check(NSMinX([view convertRect:[front boundsForBox:view.displayBox] fromPage:front]) < 0,
          @"Expected a clipped left edge before Zoom to Width");
    Choose(pdf, @"Zoom to Width");
    [view layoutSubtreeIfNeeded];
    NSRect page = [view convertRect:[front boundsForBox:view.displayBox] fromPage:front];
    CGFloat width = NSWidth([view convertRect:document.bounds fromView:document]);
    CGFloat available = NSWidth(document.enclosingScrollView.contentView.frame);
    Check(!view.autoScales && width <= available && width > available - 2 &&
          NSMinX(page) >= 0 && NSMaxX(page) <= NSWidth(view.bounds) &&
          NSHeight(page) > NSHeight(view.bounds) && pdf.viewer.page == 0, @"Width zoom clipped the PDF or left overflow");
    Choose(pdf, @"Zoom to Fit");
}

static void CheckPDFModes(HGBWindow *pdf, NSURL *dir, BOOL snapshots) {
    NSMenu *view = [NSApp.mainMenu itemWithTitle:@"View"].submenu;
    NSDictionary *bindings = @{@"Single Page": @"2", @"Two Pages": @"3", @"Continuous Scroll": @"1",
                               @"Contact Sheet": @"6", @"Actual Size": @"0", @"Zoom to Fit": @"9"};
    for (NSString *name in bindings) {
        NSMenuItem *item = [view itemWithTitle:name];
        NSEventModifierFlags expected = NSEventModifierFlagCommand;
        if ([name isEqualToString:@"Contact Sheet"]) expected |= NSEventModifierFlagOption;
        Check([item.keyEquivalent isEqual:bindings[name]] && item.keyEquivalentModifierMask == expected,
              [@"Unexpected shortcut: " stringByAppendingString:name]);
    }
    CheckLayout(pdf, 1);
    CheckToolbar(pdf);
    CheckPDFWidth(pdf);
    ClickLayout(pdf, 0);
    Check(pdf.pdfView.displayMode == kPDFDisplaySinglePage && pdf.pdfView.autoScales, @"Single page must fit");
    CheckPDFWidth(pdf);
    if (snapshots) Snapshot(pdf, [dir URLByAppendingPathComponent:@"Single.png"], YES);
    [pdf navigate:Command(hgb_Step_Next)];
    NSMenu *go = [NSApp.mainMenu itemWithTitle:@"Go"].submenu;
    NSMenuItem *back = [go itemWithTitle:@"Back"], *forward = [go itemWithTitle:@"Forward"];
    [pdf navigate:Command(hgb_Step_Last)];
    Check(pdf.viewer.page == 999 && back && forward && [(id<NSMenuItemValidation>)pdf validateMenuItem:back],
          @"Back not available after a distant jump");
    [NSApp sendAction:back.action to:pdf from:back];
    WaitFor(^BOOL{ return pdf.viewer.page == 1; }, @"Back to page 2");
    Check([(id<NSMenuItemValidation>)pdf validateMenuItem:forward], @"Forward not available after Back");
    [NSApp sendAction:forward.action to:pdf from:forward];
    WaitFor(^BOOL{ return pdf.viewer.page == 999; }, @"Forward to page 1000");
    [NSApp sendAction:back.action to:pdf from:back];
    WaitFor(^BOOL{ return pdf.viewer.page == 1; }, @"Back before changing layout");
    ClickLayout(pdf, 2);
    Check(pdf.pdfView.displayMode == kPDFDisplayTwoUp && !pdf.pdfView.displaysAsBook, @"Two pages must start with 1 and 2");
    Check([[(NSTextField *)Tool(pdf, @"Position").view stringValue] isEqual:@"1–2 of 1000"],
          @"The page field didn't reflect the current spread");
    WaitFor(^BOOL{ return pdf.pdfView.visiblePages.count == 2; }, @"second page of the first pair");
    if (snapshots) Snapshot(pdf, [dir URLByAppendingPathComponent:@"Two.png"], YES);
    Check(pdf.viewer.page == 1, @"Switching to a spread lost its right-hand page");
    Check(PageCenterX(pdf.pdfView, 0) < PageCenterX(pdf.pdfView, 1), @"Default spread direction changed");
    Choose(pdf, @"Show Spreads Right to Left");
    WaitFor(^BOOL{ return PageCenterX(pdf.pdfView, 0) > PageCenterX(pdf.pdfView, 1); }, @"right-to-left spread");
    Check(pdf.viewer.page == 1 && pdf.pdfView.autoScales, @"Reversing a spread changed page or Fit");
    Choose(pdf, @"Show Cover Page Separately");
    NSTextField *position = (NSTextField *)Tool(pdf, @"Position").view;
    Check(pdf.pdfView.displaysAsBook && pdf.viewer.page == 1 && [position.stringValue isEqual:@"2–3 of 1000"],
          @"Switching to a book lost the selected page or used the old pair");
    [pdf navigate:Command(hgb_Step_Previous)];
    WaitFor(^BOOL{ return pdf.pdfView.visiblePages.count == 1 &&
        pdf.pdfView.visiblePages.firstObject == [pdf.pdfView.document pageAtIndex:0]; }, @"separate cover");
    Check([position.stringValue isEqual:@"1 of 1000"], @"The cover was labeled as a pair");
    [pdf navigate:Command(hgb_Step_Next)];
    WaitFor(^BOOL{ return [pdf.pdfView.visiblePages containsObject:[pdf.pdfView.document pageAtIndex:2]]; },
            @"first book spread");
    Check(pdf.viewer.page == 1 && [position.stringValue isEqual:@"2–3 of 1000"], @"Skipped the first book spread");
    Check(PageCenterX(pdf.pdfView, 1) > PageCenterX(pdf.pdfView, 2), @"Cover alignment reset spread direction");
    Choose(pdf, @"Show Spreads Right to Left");
    WaitFor(^BOOL{ return PageCenterX(pdf.pdfView, 1) < PageCenterX(pdf.pdfView, 2); }, @"restored book direction");
    Choose(pdf, @"Show Cover Page Separately");
    Check(!pdf.pdfView.displaysAsBook && pdf.viewer.page == 1 && [position.stringValue isEqual:@"1–2 of 1000"],
          @"Switching off book layout moved the selected page");
    CheckLayout(pdf, 2);
    Choose(pdf, @"Single Page");
    CheckLayout(pdf, 0);
    Check(pdf.pdfView.currentPage == [pdf.pdfView.document pageAtIndex:1], @"Single page lost its location");
    Choose(pdf, @"Two Pages");
    [pdf navigate:Command(hgb_Step_Next)];
    Check(pdf.viewer.page == 2, @"Next did not advance by a spread");
    [pdf navigate:Command(hgb_Step_Previous)];
    Check(pdf.viewer.page == 0, @"Previous did not return to the first spread");
    Choose(pdf, @"Actual Size");
    ClickLayout(pdf, 1);
    Check(pdf.pdfView.displayMode == kPDFDisplaySinglePageContinuous && pdf.pdfView.scaleFactor == 1 &&
          !pdf.pdfView.autoScales, @"Manual zoom was lost when switching modes");
    [pdf navigate:Command(hgb_Step_Last)];
    PDFPage *endPage = [pdf.pdfView.document pageAtIndex:999];
    WaitFor(^BOOL{ return [pdf.pdfView.visiblePages containsObject:endPage]; }, @"last page before removing breaks");
    CGFloat gap = PageGap(pdf.pdfView);
    NSMenuItem *breaks = [view itemWithTitle:@"Show Page Breaks"];
    Choose(pdf, @"Show Page Breaks");
    WaitFor(^BOOL{ return [pdf.pdfView.visiblePages containsObject:endPage]; }, @"last page after removing breaks");
    Check(gap > 1 && fabs(PageGap(pdf.pdfView)) < 1 && pdf.viewer.page == 999,
          [NSString stringWithFormat:@"Page gap %.1f to %.1f, page %llu, top margin %.1f",
              gap, PageGap(pdf.pdfView), pdf.viewer.page, pdf.pdfView.pageBreakMargins.top]);
    Choose(pdf, @"Show Page Breaks");
    Check(fabs(PageGap(pdf.pdfView) - gap) < 1 && pdf.pdfView.scaleFactor == 1 && !pdf.pdfView.autoScales &&
          pdf.viewer.page == 999, @"Restoring the original PDF margins changed page or magnification");
    [pdf navigate:Command(hgb_Step_First)];
    Choose(pdf, @"Zoom to Fit");
    ClickLayout(pdf, 3);
    ClickLayout(pdf, 3);
    Check(![(id<NSMenuItemValidation>)pdf validateMenuItem:breaks], @"Page breaks enabled in Contact Sheet");
    Check(![(id<NSMenuItemValidation>)pdf validateMenuItem:back], @"Contact Sheet exposed hidden PDF history");
    Check(pdf.board.position.count == 1000 && pdf.pdfView.hidden, @"Sheet did not use the PDF page count");
    Snapshot(pdf, snapshots ? [dir URLByAppendingPathComponent:@"Contact.png"] : nil, YES);
    NSUInteger visible = pdf.board.documentView.subviews.count;
    Check(visible > 1 && visible < 100, @"Contact sheet eagerly materialized the entire PDF");
    [pdf.board.documentView scrollPoint:NSMakePoint(0, NSHeight(pdf.board.documentView.frame) * 0.5)];
    Choose(pdf, @"Zoom In");
    Check(NSMinY(pdf.board.documentVisibleRect) > NSHeight(pdf.board.documentView.frame) * 0.4,
          @"Scaling the sheet jumped back to an off-screen selection");
    [pdf navigate:Command(hgb_Step_Last)];
    Choose(pdf, @"Zoom In");
    Choose(pdf, @"Zoom In");
    Check(pdf.board.zoom > 1 && pdf.board.position.index == 999 && pdf.board.documentView.subviews.count < visible,
          @"Resizing the sheet lost the selected page or did not enlarge thumbnails");
    [pdf.board zoomTo:2.5];
    NSView *last = [pdf.board valueForKey:@"cards"][@999];
    NSImageView *preview = [last valueForKey:@"image"];
    WaitFor(^BOOL{ return [[last valueForKey:@"job"] isFinished]; }, @"large contact preview");
    __block BOOL delivered = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ delivered = YES; });
    WaitFor(^BOOL{ return delivered && preview.image.size.height > 200; }, @"large preview delivery");
    NSImage *largePreview = preview.image;
    [pdf.board zoomTo:0.5];
    Check(last == [pdf.board valueForKey:@"cards"][@999] && preview.image == largePreview,
          @"Shrinking replaced the visible card or blanked its preview");
    WaitFor(^BOOL{ return preview.image.size.height >= 64 &&
        preview.image.size.height < largePreview.size.height / 2; }, @"smaller visible page bitmap");
    [pdf.board zoomTo:2.5];
    WaitFor(^BOOL{ return preview.image.size.height == largePreview.size.height; }, @"restored page detail");
    Check(pdf.board.position.index == 999, @"Resizing the page preview moved the selection");
    Choose(pdf, @"Actual Size");
    [pdf.board selectIndex:0];
    NSView *firstCard = [pdf.board valueForKey:@"cards"][@0];
    NSView *secondCard = [pdf.board valueForKey:@"cards"][@1];
    Check(secondCard.accessibilityElement && [secondCard accessibilityPerformPress] && pdf.board.position.index == 1,
          @"Could not select a contact card via accessibility");
    [pdf.window makeFirstResponder:nil];
    [pdf.window displayIfNeeded];
    [CATransaction flush];
    for (NSView *card in pdf.board.documentView.subviews) {
        Check(card.accessibilitySelected == (card == secondCard) && card.layer.borderWidth == (card == secondCard ? 1 : 0),
              @"The inactive contact selection is missing or duplicated");
    }
    if (snapshots) Snapshot(pdf, [dir URLByAppendingPathComponent:@"ContactInactive.png"], YES);
    [pdf.window makeFirstResponder:pdf.board];
    [pdf.board selectIndex:0];
    [pdf.window displayIfNeeded];
    [CATransaction flush];
    Check(firstCard.accessibilitySelected && !secondCard.accessibilitySelected &&
          firstCard.layer.borderWidth == (pdf.window.keyWindow ? 2.5 : 1), @"Contact selection did not follow focus");
    [pdf.board selectIndex:999];
    Check(pdf.board.zoom == 1 && !pdf.board.fitting, @"Contact sheet scale did not reset");
    Choose(pdf, @"Zoom to Fit");
    Check(pdf.board.fitting, @"Contact sheet did not restore auto-fit");
    NSMenuItem *custom = [[[view itemWithTitle:@"Zoom Levels"] submenu] itemWithTitle:@"Custom Zoom…"];
    Check(custom && [NSApp sendAction:custom.action to:pdf from:custom], @"View menu lacks custom zoom");
    WaitFor(^BOOL{ return [pdf.window.attachedSheet.firstResponder isKindOfClass:NSTextView.class]; }, @"sheet zoom");
    NSTextField *zoomField = (NSTextField *)[(NSTextView *)pdf.window.attachedSheet.firstResponder delegate];
    Check(![zoomField.formatter getObjectValue:NULL forString:@"251" errorDescription:nil] &&
          ![zoomField.formatter getObjectValue:NULL forString:@"49" errorDescription:nil], @"Contact zoom range was ignored");
    [pdf.window endSheet:pdf.window.attachedSheet returnCode:NSAlertSecondButtonReturn];
    WaitFor(^BOOL{ return !pdf.window.attachedSheet; }, @"cancelling custom zoom");
    Check(pdf.board.fitting, @"Cancelling a custom zoom exited automatic fit");
    [pdf.board selectIndex:7];
    pdf.board.finish(NO);
    CheckLayout(pdf, 1);
    Check(!pdf.board && pdf.viewer.page == 7 && pdf.pdfView.autoScales &&
          pdf.pdfView.displayMode == kPDFDisplaySinglePageContinuous, @"Returning from a contact sheet changed the view or page");
    Choose(pdf, @"Contact Sheet");
    [pdf.board selectIndex:42];
    pdf.board.finish(YES);
    CheckLayout(pdf, 1);
    Check(pdf.viewer.page == 7 && !pdf.board, @"Escape did not restore the original selection");
    Choose(pdf, @"Single Page");
    PDFPage *page = [pdf.pdfView.document pageAtIndex:7];
    NSMenuItem *reveal = [[NSApp.mainMenu itemWithTitle:@"Edit"].submenu itemWithTitle:@"Jump to Selection"];
    [pdf.pdfView clearSelection];
    Check([reveal.keyEquivalent isEqual:@"j"] && ![(id<NSMenuItemValidation>)pdf validateMenuItem:reveal],
          @"Jump to Selection should require selected PDF text");
    Choose(pdf, @"Actual Size");
    pdf.pdfView.scaleFactor = 2;
    [pdf.pdfView goToRect:NSMakeRect(40, 30, 20, 20) onPage:page];
    pdf.pdfView.currentSelection = [page selectionForRange:[page.string rangeOfString:@"terrain"]];
    NSRect selection = [pdf.pdfView.currentSelection boundsForPage:page];
    BOOL (^textVisible)(void) = ^BOOL{
        return NSIntersectsRect(pdf.pdfView.visibleRect, [pdf.pdfView convertRect:selection fromPage:page]);
    };
    Check(!textVisible(), @"Selection must start offscreen");
    FindCommand(pdf, @"Jump to Selection");
    WaitFor(textVisible, @"revealing selected PDF text");
    Check(pdf.pdfView.scaleFactor == 2 && [pdf.pdfView.currentSelection.string isEqual:@"terrain"],
          @"Jump to Selection changed zoom or text");
    Choose(pdf, @"Zoom to Fit");
    double fit = pdf.pdfView.scaleFactor;
    Choose(pdf, @"Zoom to Selection");
    Check(pdf.pdfView.scaleFactor > fit, @"Zoom to Selection did not enlarge the selected text");
    Choose(pdf, @"Continuous Scroll");
    Choose(pdf, @"Zoom to Fit");
    NSRect original = pdf.window.frame;
    for (NSNumber *width in @[@900, @810, @(pdf.window.minSize.width)]) {
        NSRect frame = pdf.window.frame;
        frame.size.width = width.doubleValue;
        [pdf.window setFrame:frame display:YES];
        [pdf.window layoutIfNeeded];
        CheckLayout(pdf, 1);
        Check(Tool(pdf, @"Position").view.window == pdf.window && Tool(pdf, @"Next").enabled,
              @"The compact toolbar lost part of the page navigator");
        Check(Tool(pdf, @"Zoom").enabled && Tool(pdf, @"ZoomOut").enabled && Tool(pdf, @"ZoomIn").enabled,
              @"The compact toolbar lost a zoom control");
    }
    if (snapshots) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.25]];
        Snapshot(pdf, [dir URLByAppendingPathComponent:@"Compact.png"], NO);
    }
    NSRect frame = pdf.window.frame;
    frame.size.width = NSWidth(original);
    [pdf.window setFrame:frame display:YES];
    Check(NSHeight(pdf.window.frame) == NSHeight(original), @"Changing the toolbar layout grew the window");
}

static void CheckRecycledThumbnail(HGBWindow *window) {
    NSTableView *list = [window valueForKey:@"list"];
    NSTableCellView *cell = (NSTableCellView *)[list.delegate tableView:list viewForTableColumn:list.tableColumns.firstObject row:0];
    NSOperation *job = [cell valueForKey:@"request"];
    Check(job != nil, @"Missing gallery thumbnail request");
    [job waitUntilFinished];
    [cell prepareForReuse];
    NSImage *replacement = [[NSImage alloc] initWithSize:NSMakeSize(10, 10)];
    cell.imageView.image = replacement;
    cell.toolTip = @"Next file";
    __block BOOL drained = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ drained = YES; });
    WaitFor(^BOOL{ return drained; }, @"delivery of old thumbnail");
    Check(cell.imageView.image == replacement && [cell.toolTip isEqual:@"Next file"],
          @"A completed thumbnail request wrote into a reused row");
}

static void CheckHiddenThumbnails(HGBWindow *gallery) {
    NSTableView *list = [gallery valueForKey:@"list"];
    uint64_t ticket = gallery.viewer.ticket;
    [list reloadData];
    NSTableCellView *old = [list viewAtColumn:0 row:0 makeIfNecessary:YES];
    NSOperation *job = [old valueForKey:@"request"];
    Check(job && old.imageView.image, @"No visible file row to hide");
    [job waitUntilFinished];
    [gallery toggleThumbnails:nil];
    __block BOOL drained = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ drained = YES; });
    WaitFor(^BOOL{ return drained; }, @"old sidebar completion");
    Check(!list.numberOfRows && !old.imageView.image && ![old valueForKey:@"request"],
          @"A hidden gallery retained a thumbnail or an active request");
    [gallery toggleThumbnails:nil];
    WaitFor(^BOOL{
        NSTableCellView *current = [list viewAtColumn:0 row:0 makeIfNecessary:NO];
        NSSize size = current.imageView.image.size;
        return size.height >= 112 && size.height == 2 * size.width;
    }, @"restoring the EXIF-oriented sidebar preview");
    Check(list.numberOfRows == 2 && list.selectedRow == 0 && gallery.viewer.ticket == ticket,
          @"Restoring thumbnails reopened a file or lost selection");
}

static void CheckFileModes(HGBWindow *gallery) {
    Choose(gallery, @"Contact Sheet");
    Check(gallery.board.position.count == 2 && gallery.board.position.index == 0, @"File sheet used the wrong collection");
    [gallery navigate:Command(hgb_Step_Next)];
    Choose(gallery, @"Two Pages");
    Check(gallery.board.position.index == 1 && gallery.board.documentView.subviews.count == 2, @"Missing paired image");
    Choose(gallery, @"Continuous Scroll");
    Check(gallery.board.mode == hgb_Mode_Continuous, @"Missing file strip");
    Choose(gallery, @"Contact Sheet");
    Choose(gallery, @"Contact Sheet");
    Check(gallery.board.mode == hgb_Mode_Continuous && gallery.board.position.index == 1, @"Contact toggle lost the strip");
    Choose(gallery, @"Single Page");
    WaitFor(^BOOL{ return gallery.viewer.kind == hgb_Kind_Image; }, @"single photo after strip");
    Check(!gallery.board && gallery.viewer.file == 1 && gallery.canvas.asset.plan.pixels.w == 320,
          @"The selected file did not open");
    [gallery navigate:Command(hgb_Step_First)];
    WaitFor(^BOOL{ return gallery.viewer.kind == hgb_Kind_Image; }, @"return to first file");
}

static HGBWindow *Open(NSArray<NSURL *> *urls, hgb_Kind expected) {
    HGBWindow *window = [HGBWindow new];
    // PDFKit does not schedule tiles for a completely transparent window.
    if (expected != hgb_Kind_Pdf) window.window.alphaValue = 0;
    [window openURLs:urls];
    [window showWindow:nil];
    WaitFor(^BOOL{ return window.viewer.kind == expected; }, urls.firstObject.lastPathComponent);
    [window.window layoutIfNeeded];
    [window.window display];
    [CATransaction flush];
    return window;
}

static void CheckFittedGallery(NSURL *photo, NSURL *other) {
    HGBWindow *gallery = Open(@[photo, other], hgb_Kind_Image);
    [gallery.window setContentSize:NSMakeSize(900, 570)];
    for (NSString *mode in @[@"Two Pages", @"Continuous Scroll"]) {
        Choose(gallery, mode);
        [gallery.board zoomTo:0.5];
        NSView *card = [gallery.board valueForKey:@"cards"][@0];
        NSImageView *tile = [card valueForKey:@"image"];
        WaitFor(^BOOL{ return tile.image.size.width == 3072; }, @"cached gallery preview");
        Choose(gallery, @"Actual Size");
        WaitFor(^BOOL{ return tile.image.size.width > 4900; }, @"pixel-scale gallery detail");
        CGFloat detail = tile.image.size.width;
        NSOperation *detailJob = [card valueForKey:@"job"];
        [gallery.board zoomTo:0.1];
        Check(detailJob && [card valueForKey:@"job"] == detailJob && [gallery.board valueForKey:@"cards"][@0] == card &&
              tile.image.size.width == detail && !gallery.board.fitting, @"Manual zoom replaced gallery detail");
        Choose(gallery, @"Zoom to Fit");
        Check([card valueForKey:@"job"] != detailJob && tile.image.size.width == detail,
              @"Fit did not request smaller detail while keeping the current image");
        WaitFor(^BOOL{ return tile.image.size.width > 100 && tile.image.size.width < detail / 2; }, @"gallery refit");
        Check(gallery.board.position.index == 0 && gallery.board.fitting, @"Refit lost the current photo");
        Choose(gallery, @"Actual Size");
        WaitFor(^BOOL{ return tile.image.size.width == detail; }, @"restoring fitted tile detail");
        Choose(gallery, @"Zoom to Fit");
    }
    [gallery close];
}

static void CheckContents(HGBWindow *reader) {
    NSMenuItem *command = [[NSApp.mainMenu itemWithTitle:@"Go"].submenu itemWithTitle:@"Table of Contents"];
    id<NSMenuItemValidation> validator = (id<NSMenuItemValidation>)reader;
    Check(command && ![validator validateMenuItem:command], @"The unoutlined sample should not offer chapters");
    Choose(reader, @"Single Page");
    reader.pdfView.scaleFactor = 2;
    PDFDocument *doc = reader.pdfView.document;
    PDFOutline *root = [PDFOutline new], *part = [PDFOutline new], *chapter = [PDFOutline new];
    part.label = @"Part One";
    chapter.label = @"Second chapter";
    chapter.destination = [[PDFDestination alloc] initWithPage:[doc pageAtIndex:25] atPoint:NSMakePoint(0, 780)];
    PDFOutline *section = [PDFOutline new];
    section.label = @"A second section";
    section.destination = [[PDFDestination alloc] initWithPage:[doc pageAtIndex:25] atPoint:NSMakePoint(60, 80)];
    section.destination.zoom = 0.5;
    PDFOutline *external = [PDFOutline new];
    external.label = @"Website";
    external.action = [[PDFActionURL alloc] initWithURL:[NSURL URLWithString:@"https://example.invalid/"]];
    [part insertChild:chapter atIndex:0];
    [part insertChild:section atIndex:1];
    [root insertChild:part atIndex:0];
    [root insertChild:external atIndex:1];
    doc.outlineRoot = root;
    Check([validator validateMenuItem:command] && [NSApp sendAction:command.action to:reader from:command],
          @"Missing contents command for an outlined PDF");
    NSPopover *popup = [reader valueForKey:@"contents"];
    NSOutlineView *tree = (NSOutlineView *)[(NSScrollView *)popup.contentViewController.view documentView];
    Check(tree.numberOfRows == 2 && [tree itemAtRow:0] == part, @"Incorrect top-level outline");
    uint64_t page = reader.viewer.page;
    double zoom = reader.pdfView.scaleFactor;
    [tree selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    [tree sendAction:tree.action to:tree.target];
    Check(reader.viewer.page == page && !reader.window.attachedSheet, @"External action was dispatched");
    [tree expandItem:part];
    Check([tree itemAtRow:1] == chapter, @"Chapter was not available under its parent");
    [tree selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    [tree sendAction:tree.action to:tree.target];
    WaitFor(^BOOL{ return !popup.shown && reader.viewer.page == 25; }, @"chapter page");
    Check(reader.pdfView.scaleFactor == zoom, @"Chapter navigation reset manual scale");
    BOOL (^sectionVisible)(void) = ^BOOL{
        NSPoint point = [reader.pdfView convertPoint:section.destination.point fromPage:section.destination.page];
        return NSPointInRect(point, NSInsetRect(reader.pdfView.visibleRect, -1, -1));
    };
    Check(!sectionVisible(), @"The second section should initially be below the viewport");
    [NSApp sendAction:command.action to:reader from:command];
    popup = [reader valueForKey:@"contents"];
    tree = (NSOutlineView *)[(NSScrollView *)popup.contentViewController.view documentView];
    [tree expandItem:part];
    [tree selectRowIndexes:[NSIndexSet indexSetWithIndex:[tree rowForItem:section]] byExtendingSelection:NO];
    [tree sendAction:tree.action to:tree.target];
    WaitFor(sectionVisible, @"same-page outline destination");
    Check(reader.viewer.page == 25 && reader.pdfView.scaleFactor == zoom && section.destination.zoom == 0.5,
          @"Outline navigation changed the PDF zoom or destination");
}

static void CheckBoardScrolling(NSURL *book) {
    NSRect frame = NSMakeRect(0, 0, 500, 300);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    CountedBoard *board = [[CountedBoard alloc] initWithFrame:frame mode:hgb_Mode_Contact
        position:(hgb_Position){0, 1000, false} files:@[book] book:book];
    window.contentView = board;
    [board zoomTo:1];
    [window layoutIfNeeded];
    NSSet *before = [NSSet setWithArray:board.documentView.subviews];
    Check(before.count > 1 && board.loads >= before.count, @"Contact board did not bind the initial rows");
    board.loads = 0;
    [board.documentView scrollPoint:NSMakePoint(0, 1)];
    Check(NSMinY(board.documentVisibleRect) > 0 && !board.loads, @"Fine scrolling rebound unchanged cards");
    [board.documentView scrollPoint:NSMakePoint(0, 210)];
    NSMutableSet *entering = [NSMutableSet setWithArray:board.documentView.subviews];
    [entering minusSet:before];
    Check(entering.count && entering.count < before.count && board.loads == entering.count,
          @"Scrolling across a row rebound retained cards");
    [board selectIndex:996];
    unichar key = NSDownArrowFunctionKey;
    NSString *down = [NSString stringWithCharacters:&key length:1];
    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagFunction
        timestamp:0 windowNumber:window.windowNumber context:nil characters:down charactersIgnoringModifiers:down
        isARepeat:NO keyCode:125];
    [board keyDown:event];
    Check(board.position.index == 998, @"Down did not retain the column");
    board.loads = 0;
    [board keyDown:event];
    Check(board.position.index == 998 && !board.loads, @"Down moved sideways or reloaded the last row");
    board.loads = 0;
    [board zoomTo:1.25];
    Check(board.loads >= board.documentView.subviews.count && board.loads > 0, @"Zoom skipped visible card layout");
    [window close];
}

static void CheckPDFClose(NSURL *book) {
    __weak PDFDocument *released;
    @autoreleasepool {
        HGBWindow *reader = Open(@[book], hgb_Kind_Pdf);
        [reader toggleThumbnails:nil];
        [reader navigate:Command(hgb_Step_Last)];
        PDFView *pendingView = reader.pdfView;
        released = pendingView.document;
        PDFPage *lastPage = [pendingView.document pageAtIndex:999];
        [reader close];
        Check(pendingView.document && pendingView.document == lastPage.document,
              @"Closing detached the document from a PDF view still processing a visible page");
    }
    WaitFor(^BOOL{ return released == nil; }, @"release of the closed PDF after pending work");
}

static NSURL *Paper(NSURL *folder, NSString *name, NSString *metadata, NSArray<NSString *> *heading) {
    NSURL *url = [folder URLByAppendingPathComponent:name];
    NSDictionary *info = @{(__bridge id)kCGPDFContextTitle: metadata};
    CGRect page = CGRectMake(0, 0, 612, 792);
    CGContextRef ctx = CGPDFContextCreateWithURL((__bridge CFURLRef)url, &page, (__bridge CFDictionaryRef)info);
    Check(ctx != NULL, @"Cannot create paper fixture");
    CGPDFContextBeginPage(ctx, NULL);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
    if (heading.count) {
        NSDictionary *small = @{NSFontAttributeName: [NSFont fontWithName:@"Helvetica" size:10]};
        NSDictionary *title = @{NSFontAttributeName: [NSFont fontWithName:@"Helvetica-Bold" size:20]};
        [@"arXiv:2406.12345v2 [cs.CV]" drawAtPoint:NSMakePoint(54, 750) withAttributes:small];
        CGFloat y = 691;
        for (NSString *line in heading) {
            [line drawAtPoint:NSMakePoint(54, y) withAttributes:title];
            y -= 24;
        }
        [@"Example Author" drawAtPoint:NSMakePoint(54, y - 32) withAttributes:small];
        [@"Abstract" drawAtPoint:NSMakePoint(54, y - 58) withAttributes:small];
        [@"An unrelated section" drawAtPoint:NSMakePoint(54, 170) withAttributes:title];
    }
    [NSGraphicsContext restoreGraphicsState];
    CGPDFContextEndPage(ctx);
    CGPDFContextClose(ctx);
    CGContextRelease(ctx);
    return url;
}

static NSString *RunCLI(NSArray<NSString *> *arguments, int expected) {
    NSTask *process = [NSTask new];
    process.executableURL = [NSURL fileURLWithPath:@"target/Hemoglobin.app/Contents/MacOS/hgb"];
    process.arguments = arguments;
    NSPipe *pipe = [NSPipe pipe];
    process.standardOutput = pipe;
    process.standardError = pipe;
    NSError *problem = nil;
    Check([process launchAndReturnError:&problem], problem.localizedDescription);
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
    [process waitUntilExit];
    NSString *report = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    Check(process.terminationReason == NSTaskTerminationReasonExit && process.terminationStatus == expected,
          [NSString stringWithFormat:@"hgb %@: %@", arguments, report]);
    return report;
}

static NSButton *Button(NSView *view, NSString *title) {
    if ([view isKindOfClass:NSButton.class] && [[(NSButton *)view title] isEqualToString:title]) return (NSButton *)view;
    for (NSView *child in view.subviews) {
        NSButton *found = Button(child, title);
        if (found) return found;
    }
    return nil;
}

static BOOL HasText(NSView *view, NSString *text) {
    if ([view isKindOfClass:NSTextField.class] && [[(NSTextField *)view stringValue] isEqual:text]) return YES;
    for (NSView *child in view.subviews) if (HasText(child, text)) return YES;
    return NO;
}

static void CheckInformation(HGBWindow *reader, NSString *detail) {
    NSMenuItem *item = [[NSApp.mainMenu itemWithTitle:@"File"].submenu itemWithTitle:@"File Information…"];
    uint64_t page = reader.viewer.page;
    double scale = reader.viewer.kind == hgb_Kind_Pdf ? reader.pdfView.scaleFactor : reader.canvas.zoom;
    Check(item && [(id<NSMenuItemValidation>)reader validateMenuItem:item] &&
          [NSApp sendAction:item.action to:reader from:item], @"File Information unavailable");
    WaitFor(^BOOL{ return reader.window.attachedSheet != nil; }, @"file information sheet");
    NSView *view = reader.window.attachedSheet.contentView;
    Check(HasText(view, reader.window.representedURL.lastPathComponent) && HasText(view, detail),
          @"File Information is missing the active document's metadata");
    if (reader.viewer.kind == hgb_Kind_Image) {
        CGImageRef raster = reader.canvas.asset.image;
        NSUInteger cost = CGImageGetBytesPerRow(raster) * CGImageGetHeight(raster);
        Check(HasText(view, @"RGB") && HasText(view, @"Color profile") && HasText(view, @"Preview bitmap") &&
              HasText(view, [NSByteCountFormatter stringFromByteCount:cost countStyle:NSByteCountFormatterCountStyleMemory]),
              @"The sRGB photo inspector lost source color or reported the wrong bitmap cost");
    } else {
        Check(!HasText(view, @"Preview bitmap"), @"PDF information reported a photo bitmap");
    }
    [Button(view, @"Done") performClick:nil];
    WaitFor(^BOOL{ return !reader.window.attachedSheet; }, @"dismissing information");
    Check(reader.viewer.page == page && scale == (reader.viewer.kind == hgb_Kind_Pdf ? reader.pdfView.scaleFactor : reader.canvas.zoom),
          @"File Information changed the reading position or zoom");
}

static void CheckPageInformation(NSURL *dir) {
    NSURL *seed = [dir URLByAppendingPathComponent:@"Two Pages.pdf"];
    PDF(seed, 2);
    PDFDocument *doc = [[PDFDocument alloc] initWithURL:seed];
    PDFPage *second = [doc pageAtIndex:1];
    [second setBounds:NSMakeRect(30, 40, 300, 450) forBox:kPDFDisplayBoxCropBox];
    second.rotation = 90;
    NSURL *file = [dir URLByAppendingPathComponent:@"Rotated Page.pdf"];
    Check([doc writeToURL:file], @"Cannot write mixed page fixture");
    HGBWindow *reader = Open(@[file], hgb_Kind_Pdf);
    CheckInformation(reader, @"612 × 792 pt");
    Choose(reader, @"Contact Sheet");
    [reader.board selectIndex:1];
    CheckInformation(reader, @"450 × 300 pt");
    Check(reader.viewer.page == 0 && reader.board.position.index == 1, @"Inspector changed the active page");
    [reader close];
}

static void CheckRenames(NSURL *dir, BOOL snapshots) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *folder = [dir URLByAppendingPathComponent:@"Research Papers" isDirectory:YES];
    NSURL *nested = [folder URLByAppendingPathComponent:@"Subfolder" isDirectory:YES];
    Check([fm createDirectoryAtURL:nested withIntermediateDirectories:YES attributes:nil error:nil], @"Cannot make paper folder");
    NSURL *sub = Paper(nested, @"2402.01001.pdf", @"Nested Paper", @[]);
    NSURL *hidden = Paper(folder, @".2402.01002.pdf", @"Hidden Paper", @[]);
    NSURL *first = Paper(folder, @"2406.12345v2.pdf", @"Untitled", @[@"Light and Terrain:", @"A Field Guide"]);
    NSURL *second = Paper(folder, @"1706.03762v5.PDF", @"The Geometry of Light", @[@"Different Heading"]);
    NSURL *other = Paper(folder, @"a1b2c3.pdf", @"Sensing the Atmosphere", @[]);
    NSURL *blank = Paper(folder, @"2401.00223.pdf", @"main.tex", @[]);
    NSURL *copy1 = Paper(folder, @"draft.pdf", @"Repeated Name", @[]);
    NSURL *copy2 = Paper(folder, @"duplicate.pdf", @"Repeated Name", @[]);
    NSURL *occupied = Paper(folder, @"Keep This File.pdf", @"Keep This File", @[]);
    NSURL *conflict = Paper(folder, @"old.pdf", @"Keep This File", @[]);
    NSURL *symlink = [folder URLByAppendingPathComponent:@"2401.22222.pdf"];
    // Blood refuses symlinks anywhere in a workspace, including retained --samples.
    if (!snapshots) Check([fm createSymbolicLinkAtURL:symlink withDestinationURL:sub error:nil], @"Cannot create fixture link");
    NSData *bytes = [NSData dataWithContentsOfURL:first];
    NSString *filename = @"Light and Terrain - A Field Guide [arXiv 2406.12345v2].pdf";
    NSURL *to = [folder URLByAppendingPathComponent:filename];
    NSString *preview = RunCLI(@[@"rename-pdfs", folder.path], 0);
    Check([preview containsString:filename] && [preview containsString:@"The Geometry of Light [arXiv 1706.03762v5].pdf"] &&
          [preview containsString:@"Same name proposed twice"] && [preview containsString:@"Name already in use"] &&
          [preview containsString:@"No reliable title"] && ![preview containsString:@"Nested Paper"] &&
          ![preview containsString:@"Hidden Paper"], [@"Unexpected rename preview: " stringByAppendingString:preview]);
    Check([fm fileExistsAtPath:first.path] && ![fm fileExistsAtPath:to.path], @"Dry run modified a file");
    RunCLI(@[@"rename-pdfs", @"--apply"], 2);
    RunCLI(@[@"rename-pdfs", @"--apply", folder.path, nested.path], 2);
    RunCLI(@[@"rename-pdfs", @"--apply", first.path], 1);

    HGBWindow *reading = Open(@[first], hgb_Kind_Pdf);
    Check([reading.window.title isEqual:first.lastPathComponent] &&
          [reading.window.subtitle hasPrefix:@"Light and Terrain - A Field Guide"] &&
          [HGBFileKey(reading.window.representedURL) isEqual:HGBFileKey(first)],
          @"A heading did not identify the original download in the reader");
    HGBRenameReview *review = [[HGBRenameReview alloc] initWithFolder:folder];
    __block NSUInteger moves = 0;
    review.onMove = ^(NSDictionary<NSString *,NSURL *> *urls) {
        [reading updateFileNames:urls];
        moves += urls.count;
    };
    [review showWindow:nil];
    WaitFor(^BOOL{ return review.batch != nil; }, @"reviewing paper names");
    NSView *view = review.window.contentView;
    Check(Button(view, @"Rename 2 PDFs").enabled, @"Only eligible arXiv downloads should start checked");
    NSTableView *table = [review valueForKey:@"table"];
    NSButton *proposals = Button(view, @"Show Proposals Only");
    [proposals performClick:nil];
    Check(table.numberOfRows == 3 && HasText(view, @"2 of 3 selected"), @"Review did not isolate eligible proposals");
    for (NSInteger row = 0; row < table.numberOfRows; row++) {
        NSButton *check = [table viewAtColumn:0 row:row makeIfNecessary:YES];
        if (check.state == NSControlStateValueOff) [check performClick:nil];
    }
    [proposals performClick:nil];
    Check(table.numberOfRows == (NSInteger)review.batch.papers.count && Button(view, @"Rename 3 PDFs").enabled &&
          [fm fileExistsAtPath:first.path] && !moves, @"Filtering changed the files or lost a selected proposal");
    for (HGBRenameItem *paper in review.batch.papers)
        Check(paper.selected == (paper.state == HGBNameReady), @"Filtered checkbox changed an unrelated row");
    [Button(view, @"None") performClick:nil];
    Check(!Button(view, @"Rename 0 PDFs").enabled, @"No selection should disable apply");
    [Button(view, @"Select All") performClick:nil];
    Check(Button(view, @"Rename 3 PDFs").enabled, @"Non-arXiv candidates were not offered");
    [Button(view, @"arXiv Only") performClick:nil];
    [proposals performClick:nil];
    if (snapshots) {
        review.window.subtitle = folder.lastPathComponent;
        Snapshot(review, [dir URLByAppendingPathComponent:@"Rename.png"], NO);
    }
    [Button(view, @"Rename 2 PDFs") performClick:nil];
    WaitFor(^BOOL{ return moves == 2; }, @"applying reviewed names");
    Check(proposals.hidden && table.numberOfRows == (NSInteger)review.batch.papers.count,
          @"A filtered review hid rename outcomes");
    Check([bytes isEqualToData:[NSData dataWithContentsOfURL:to]], @"The PDF contents changed");
    Check([reading.window.title isEqualToString:filename],
          [NSString stringWithFormat:@"Expected %@ in viewer, got %@ (%@)", filename, reading.window.title, reading.window.representedURL]);
    Check([reading.window.subtitle hasPrefix:@"PDF"], @"Renamed paper still duplicated its title in the subtitle");
    [Button(view, @"Undo Renames") performClick:nil];
    WaitFor(^BOOL{ return moves == 4; }, @"undoing reviewed names");
    Check([reading.window.title isEqualToString:first.lastPathComponent] && [fm fileExistsAtPath:first.path],
          @"Undo did not restore the name in the window and on disk");
    Check([reading.window.subtitle hasPrefix:@"Light and Terrain - A Field Guide"], @"Undo lost the download title");
    [review close];
    [reading close];
    NSString *result = RunCLI(@[@"rename-pdfs", @"--arxiv-only", @"--apply", folder.path], 0);
    Check([result containsString:@"2 renamed"] && ![fm fileExistsAtPath:first.path] && ![fm fileExistsAtPath:second.path] &&
          [bytes isEqualToData:[NSData dataWithContentsOfURL:to]], result);
    Check([RunCLI(@[@"rename-pdfs", folder.path], 0) containsString:@"1 proposed"], @"Generated names were not stable");
    if (!snapshots) Check([fm destinationOfSymbolicLinkAtPath:symlink.path error:nil] != nil, @"Symlink moved");
    for (NSURL *kept in @[hidden, sub, other, copy1, copy2, blank, occupied, conflict])
        Check([fm fileExistsAtPath:kept.path], @"An unrelated file moved");

    NSURL *changed = Paper(nested, @"changed.pdf", @"Earlier Title", @[]);
    NSURL *blocked = Paper(nested, @"blocked.pdf", @"Late Conflict", @[]);
    NSError *error = nil;
    HGBPaperBatch *batch = [HGBPaperBatch scan:nested arxivOnly:NO namer:hgb_paper_name progress:nil error:&error];
    Check(batch && batch.papers.count == 3, @"Cannot scan conflict fixtures");
    for (HGBRenameItem *paper in batch.papers) if ([paper.original.lastPathComponent isEqual:sub.lastPathComponent]) paper.selected = NO;
    NSURL *late = [nested URLByAppendingPathComponent:@"Late Conflict.pdf"];
    NSData *replacement = [@"New contents" dataUsingEncoding:NSUTF8StringEncoding];
    Check([replacement writeToURL:changed atomically:YES] && [replacement writeToURL:late atomically:YES], @"Cannot change fixtures");
    [batch applySelected];
    Check([replacement isEqualToData:[NSData dataWithContentsOfURL:late]] && [fm fileExistsAtPath:blocked.path] &&
          [replacement isEqualToData:[NSData dataWithContentsOfURL:changed]] && [fm fileExistsAtPath:sub.path],
          @"Stale file, unselected entry, or destination changed during review");
    for (HGBRenameItem *paper in batch.papers) if (![paper.original.lastPathComponent isEqual:sub.lastPathComponent])
        Check(paper.state == HGBNameFailed, @"A stale or conflicting rename did not report a failure");

    NSURL *oldID = Paper(nested, @"hep-th_9901001v3.pdf", @"Time and Space", @[]);
    NSURL *invoice = Paper(nested, @"invoice-0012345.pdf", @"Payment Summary", @[]);
    HGBPaperBatch *traditional = [HGBPaperBatch scan:nested arxivOnly:YES namer:hgb_paper_name progress:nil error:&error];
    Check(traditional.papers.count == 2, @"The arXiv-only filter matched an unrelated number");
    [traditional applySelected];
    NSURL *book = [nested URLByAppendingPathComponent:@"Time and Space [arXiv hep-th-9901001v3].pdf"];
    Check([fm fileExistsAtPath:book.path] && [fm fileExistsAtPath:invoice.path] && ![fm fileExistsAtPath:oldID.path],
          @"Legacy arXiv ID was lost or a non-paper was renamed");
    Check([replacement writeToURL:oldID atomically:YES], @"Could not occupy the old name");
    [traditional undoRenames];
    Check([fm fileExistsAtPath:book.path] && [replacement isEqualToData:[NSData dataWithContentsOfURL:oldID]] &&
          [fm fileExistsAtPath:sub.path], @"Undo replaced a file or failed to restore an independent name");

    NSURL *legacy = [dir URLByAppendingPathComponent:@"Legacy titles" isDirectory:YES];
    Check([fm createDirectoryAtURL:legacy withIntermediateDirectories:NO attributes:nil error:nil], @"Cannot create title fixtures");
    NSURL *opaque = Paper(legacy, @"hep-th_9901001v3.pdf", @" hep-th/9901001v3 ", @[@"Boundary Conditions"]);
    Paper(legacy, @"quant-ph_0001234.pdf", @"quant-ph/0001234", @[@"quant-ph-0001234"]);
    Paper(legacy, @"2406.00420.pdf", @"Revisiting hep-th-9901001v3", @[]);
    NSString *names = RunCLI(@[@"rename-pdfs", @"--arxiv-only", legacy.path], 0);
    Check([names containsString:@"Boundary Conditions [arXiv hep-th-9901001v3].pdf"] &&
          [names containsString:@"No reliable title"] &&
          [names containsString:@"Revisiting hep-th-9901001v3 [arXiv 2406.00420].pdf"] &&
          [fm fileExistsAtPath:opaque.path], [@"Unexpected identifier-only title handling: " stringByAppendingString:names]);
}

static void FieldGuide(NSURL *url, NSString *title, NSString *subject, NSUInteger edition) {
    CGRect box = CGRectMake(0, 0, 612, 792);
    NSDictionary *info = @{(__bridge id)kCGPDFContextTitle: title, (__bridge id)kCGPDFContextSubject: subject,
                           (__bridge id)kCGPDFContextAuthor: edition == 9 ? @"A. Rivera" : @"Field Notes Group"};
    CGContextRef ctx = CGPDFContextCreateWithURL((__bridge CFURLRef)url, &box, (__bridge CFDictionaryRef)info);
    Check(ctx != NULL, @"Cannot write folder fixture");
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
    NSColor *ink = [NSColor colorWithCalibratedWhite:0.12 alpha:1];
    NSDictionary *caption = @{NSFontAttributeName: [NSFont fontWithName:@"Menlo" size:12], NSForegroundColorAttributeName:ink};
    NSDictionary *heading = @{NSFontAttributeName: [NSFont fontWithName:@"HelveticaNeue-Bold" size:40], NSForegroundColorAttributeName:ink};
    for (NSUInteger page = 1; page <= edition + 3; ++page) {
        CGPDFContextBeginPage(ctx, NULL);
        CGContextSetRGBFillColor(ctx, 0.99, 0.98, 0.95, 1);
        CGContextFillRect(ctx, box);
        [[NSString stringWithFormat:@"F I E L D   N O T E S     /     %02lu", edition]
            drawAtPoint:NSMakePoint(46, 722) withAttributes:caption];
        [title drawAtPoint:NSMakePoint(44, 630) withAttributes:heading];
        CGRect art = CGRectMake(46, 224, 520, 355);
        if (edition == 1) {
            Landscape(ctx, art);
        } else {
            CGContextSaveGState(ctx);
            CGContextClipToRect(ctx, art);
            NSColor *shade = [NSColor colorWithCalibratedHue:fmod(edition * 0.367, 1.0) saturation:0.56 brightness:0.68 alpha:1];
            CGContextSetFillColorWithColor(ctx, shade.CGColor);
            CGContextFillRect(ctx, art);
            CGContextSetRGBStrokeColor(ctx, 1, 1, 0.93, 0.74);
            CGContextSetLineWidth(ctx, 2);
            for (NSUInteger i = 0; i < 32; i++) {
                double r = 18 + 11 * i;
                CGContextStrokeEllipseInRect(ctx, CGRectMake(120 + (edition * 61) % 320 - r, 250 + (edition * 33) % 240 - r,
                                                              2 * r, 1.5 * r + i * 3));
            }
            CGContextRestoreGState(ctx);
        }
        [subject.uppercaseString drawAtPoint:NSMakePoint(46, 72) withAttributes:caption];
        [[NSString stringWithFormat:@"%02lu", page] drawAtPoint:NSMakePoint(540, 72) withAttributes:caption];
        CGPDFContextEndPage(ctx);
    }
    [NSGraphicsContext restoreGraphicsState];
    CGPDFContextClose(ctx);
    CGContextRelease(ctx);
}

static void SelectCategory(HGBFolderBrowser *browser, NSString *name) {
    NSTableView *table = browser.categories;
    for (NSInteger i = 0; i < table.numberOfRows; i++) {
        NSTableCellView *row = [table viewAtColumn:0 row:i makeIfNecessary:YES];
        if ([row isKindOfClass:NSTableCellView.class] && [row.textField.stringValue isEqualToString:name]) {
            [table selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
            return;
        }
    }
    Check(NO, [@"Missing category: " stringByAppendingString:name]);
}

static void ClickDocument(HGBFolderBrowser *browser, NSUInteger index) {
    NSIndexPath *path = [NSIndexPath indexPathForItem:index inSection:0];
    NSCollectionView *view = browser.documents;
    [view.window layoutIfNeeded];
    [view layoutSubtreeIfNeeded];
    NSCollectionViewItem *item = [view itemAtIndexPath:path];
    Check(item != nil, @"Expected a visible document");
    NSPoint center = NSMakePoint(NSMidX(item.view.bounds), NSMidY(item.view.bounds));
    NSPoint point = [item.view convertPoint:center toView:nil];
    NSEvent * (^click)(NSEventType) = ^(NSEventType type) {
        return [NSEvent mouseEventWithType:type location:point modifierFlags:0
            timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:view.window.windowNumber
            context:nil eventNumber:1 clickCount:1 pressure:1];
    };
    // The test app is an inactive accessory. Start at the hit view so the window
    // doesn't consume the click to activate the test app over the user's app.
    NSView *hit = [view.window.contentView hitTest:point];
    [hit mouseDown:click(NSEventTypeLeftMouseDown)];
    [hit mouseUp:click(NSEventTypeLeftMouseUp)];
    Check([view.selectionIndexPaths containsObject:path],
          [NSString stringWithFormat:@"Click failed at %@; target=%@ key=%d selected=%@",
              NSStringFromPoint(point), [view.window.contentView hitTest:point], view.window.isKeyWindow, view.selectionIndexPaths]);
}

static void CheckBrowserSelection(HGBWindow *reader) {
    NSCollectionView *documents = reader.browser.documents;
    [reader.window layoutIfNeeded];
    [reader.window displayIfNeeded];
    [CATransaction flush];
    NSUInteger marked = 0;
    for (NSCollectionViewItem *item in documents.visibleItems) {
        BOOL current = [documents indexPathForItem:item].item == (NSInteger)reader.viewer.file;
        Check(item.view.accessibilitySelected == current && (item.view.layer.borderWidth > 0) == current,
              @"A reused cover lost or duplicated the current document marker");
        if (current) marked++;
    }
    Check(marked == 1, @"Selected document was not visible");
}

static NSMenuItem *FileShortcut(unichar key) {
    NSString *symbol = [NSString stringWithCharacters:&key length:1];
    for (NSMenuItem *item in [NSApp.mainMenu itemWithTitle:@"Go"].submenu.itemArray) {
        if ([item.keyEquivalent isEqual:symbol] && item.keyEquivalentModifierMask == NSEventModifierFlagOption &&
            (!item.hidden || item.allowsKeyEquivalentWhenHidden)) return item;
    }
    Check(NO, @"Missing Option-Page document shortcut");
    return nil;
}

static void CheckBrowser(NSURL *dir, BOOL snapshots) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *folder = [dir URLByAppendingPathComponent:@"Field Library" isDirectory:YES];
    Check([fm createDirectoryAtURL:folder withIntermediateDirectories:NO attributes:nil error:nil], @"Cannot make library");
    NSArray *titles = @[@"Light and Terrain", @"The Tidal Cycle", @"Lenses in Winter", @"A Forest at Dawn",
                        @"Glacier Survey", @"Glacier Retreat", @"The Open Sea", @"Soil and Roots", @"Distant Horizons"];
    NSArray *subjects = @[@"Photography", @"Oceanography", @"Photography", @"Ecology", @"", @"",
                          @"Oceanography", @"Ecology", @""];
    for (NSUInteger i = 0; i < titles.count; i++) {
        NSString *name = [NSString stringWithFormat:@"%02lu - %@.pdf", i + 1, titles[i]];
        if (i == 8) name = @"2410.01234v2.pdf";
        FieldGuide([folder URLByAppendingPathComponent:name], titles[i], subjects[i], i + 1);
    }
    Image([folder URLByAppendingPathComponent:@"000.png"], UTTypePNG, 600, 400, 1);
    Paper(folder, @".hidden.pdf", @"Hidden", @[]);
    HGBWindow *reader = Open(@[folder], hgb_Kind_Pdf);
    HGBFolderBrowser *browser = reader.browser;
    Check(browser.splitView.arrangedSubviews.count == 3 && browser.files.count == titles.count &&
          [browser.documents numberOfItemsInSection:0] == (NSInteger)titles.count, @"Folder did not open in three panes with All PDFs");
    Check([[(NSTextField *)Tool(reader, @"Position").view stringValue] isEqual:@"1 of 4"],
          @"A folder's file count was shown instead of the PDF page count");
    Check([reader.pdfView isDescendantOf:browser.splitView.arrangedSubviews[2]] &&
          [browser.documents isDescendantOf:browser.splitView.arrangedSubviews[1]] &&
          [browser.categories isDescendantOf:browser.splitView.arrangedSubviews[0]], @"Pane order or PDF canvas is wrong");
    WaitFor(^BOOL{ return !browser.indexing; }, @"building automatic topics");
    Check([[reader.pdfView.document pageAtIndex:0].string containsString:titles[0]], @"The first PDF was not displayed");
    CheckInformation(reader, titles[0]);
    uint64_t filterTicket = reader.viewer.ticket;
    NSMenu *sort = [[NSApp.mainMenu itemWithTitle:@"View"].submenu itemWithTitle:@"Sort Documents By"].submenu;
    for (NSString *order in @[@"Title", @"Fewest Pages", @"Most Pages"]) {
        NSMenuItem *item = [sort itemWithTitle:order];
        Check(item && [NSApp sendAction:item.action to:reader from:item] &&
              [(id<NSMenuItemValidation>)reader validateMenuItem:item] && item.state == NSControlStateValueOn,
              @"The sort menu did not reflect the new order");
        NSInteger row = browser.documents.selectionIndexPaths.anyObject.item;
        Check(reader.viewer.ticket == filterTicket && (item.tag == HGBTitle ? row > 0 :
              row == (item.tag == HGBMostPages ? 8 : 0)), @"Sorting moved the reader or used lexicographic page counts");
    }
    FindCommand(reader, @"Filter Documents…");
    NSTextView *filter = (NSTextView *)browser.filterField.currentEditor;
    Check(filter != nil && browser.hasBrowserFocus, @"Document filter not focused");
    [filter insertText:@"distant horizons" replacementRange:filter.selectedRange];
    WaitFor(^BOOL{ return [browser.documents numberOfItemsInSection:0] == 1; }, @"filter by metadata title");
    NSView *pane = browser.filterField.superview;
    Check(HasText(pane, @"1 of 9"), @"Missing document filter count");
    Check(!browser.documents.selectionIndexPaths.count && reader.viewer.ticket == filterTicket,
          @"Filtering the pane changed the open document");
    [filter selectAll:nil];
    [filter insertText:@"nothing matches" replacementRange:filter.selectedRange];
    WaitFor(^BOOL{ return ![browser.documents numberOfItemsInSection:0]; }, @"empty filter");
    Check(reader.viewer.ticket == filterTicket, @"An empty filter discarded the reader");
    NSButton *clear = Button(pane, @"Clear Filter");
    Check(clear && !clear.hiddenOrHasHiddenAncestor && HasText(pane, @"All PDFs") && HasText(pane, @"0 of 9"),
          @"The empty results pane lost its category or recovery action");
    if (snapshots) Snapshot(reader, [dir URLByAppendingPathComponent:@"EmptyFilter.png"], YES);
    [clear performClick:nil];
    Check(clear.hiddenOrHasHiddenAncestor && !browser.filterField.stringValue.length &&
          [browser.documents numberOfItemsInSection:0] == 9 && reader.viewer.ticket == filterTicket &&
          browser.documents.selectionIndexPaths.anyObject.item == 8, @"Clearing the filter lost the sorted selection");
    FindCommand(reader, @"Filter Documents…");
    filter = (NSTextView *)browser.filterField.currentEditor;
    [filter selectAll:nil];
    [filter insertText:@"RIVERA" replacementRange:filter.selectedRange];
    WaitFor(^BOOL{ return [browser.documents numberOfItemsInSection:0] == 1 &&
        browser.documents.visibleItems.count == 1; }, @"filter by PDF author");
    NSView *match = browser.documents.visibleItems.firstObject.view;
    Check([match.accessibilityLabel containsString:@"A. Rivera"] && [match.toolTip containsString:@"2410.01234v2.pdf"] &&
          reader.viewer.ticket == filterTicket, @"Author filter lost metadata, filename or reader");
    NSOperation *coverJob = [browser.documents.visibleItems.firstObject valueForKey:@"request"];
    [filter selectAll:nil];
    [filter insertText:@"2410.01234" replacementRange:filter.selectedRange];
    [browser.filterField sendAction:browser.filterField.action to:browser.filterField.target];
    WaitFor(^BOOL{ return [browser.documents numberOfItemsInSection:0] == 1; }, @"filter by filename");
    [browser.documents layoutSubtreeIfNeeded];
    Check(coverJob && browser.documents.visibleItems.firstObject.view == match &&
          [browser.documents.visibleItems.firstObject valueForKey:@"request"] == coverJob,
          @"An equivalent filter replaced its visible thumbnail");
    [filter selectAll:nil];
    [filter insertText:@"lenses in winter" replacementRange:filter.selectedRange];
    WaitFor(^BOOL{ return [browser.documents.visibleItems.firstObject.representedObject isEqual:browser.files[2]]; },
            @"different single-result filter");
    [filter selectAll:nil];
    [filter insertText:@"2410.01234" replacementRange:filter.selectedRange];
    WaitFor(^BOOL{ return [browser.documents.visibleItems.firstObject.representedObject isEqual:browser.files[8]]; },
            @"restoring the opaque filename");
    browser.presentation.selectedSegment = 1;
    [browser.presentation sendAction:browser.presentation.action to:browser.presentation.target];
    Check([browser.documents numberOfItemsInSection:0] == 1, @"List mode lost the document filter");
    [filter doCommandBySelector:@selector(insertNewline:)];
    Check(reader.viewer.file == 8, [NSString stringWithFormat:@"Expected original index 8, got %llu after %@",
          reader.viewer.file, browser.filterField.stringValue]);
    WaitFor(^BOOL{ return reader.viewer.kind == hgb_Kind_Pdf && reader.viewer.file == 8; }, @"open filtered result");
    Check([reader.window.title isEqual:@"2410.01234v2.pdf"] && [reader.window.subtitle hasPrefix:titles[8]] &&
          [reader.window.subtitle containsString:@"File 9 of 9"], @"Missing filtered download title or file position");
    if (snapshots) Snapshot(reader, [dir URLByAppendingPathComponent:@"PaperTitle.png"], NO);
    uint64_t resultTicket = reader.viewer.ticket;
    NSMenuItem *nextPage = [[NSApp.mainMenu itemWithTitle:@"Go"].submenu itemWithTitle:@"Next"];
    Check(browser.hasBrowserFocus && ![(id<NSMenuItemValidation>)reader validateMenuItem:nextPage],
          @"The page shortcut took over document browsing");
    [browser.documents keyDown:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0
        timestamp:0 windowNumber:reader.window.windowNumber context:nil characters:@"\r" charactersIgnoringModifiers:@"\r"
        isARepeat:NO keyCode:36]];
    Check(!browser.hasBrowserFocus && [(id<NSMenuItemValidation>)reader validateMenuItem:nextPage] &&
          [NSApp sendAction:nextPage.action to:reader from:nextPage], @"Return did not hand navigation to the reader");
    Check(reader.viewer.page == 1 && reader.viewer.ticket == resultTicket && [browser.documents numberOfItemsInSection:0] == 1,
          @"Keyboard handoff reopened the paper or cleared the filter");
    NSMenuItem *filename = [sort itemWithTitle:@"Filename"];
    [NSApp sendAction:filename.action to:reader from:filename];
    FindCommand(reader, @"Filter Documents…");
    [(NSTextView *)browser.filterField.currentEditor doCommandBySelector:@selector(cancelOperation:)];
    Check([browser.documents numberOfItemsInSection:0] == (NSInteger)titles.count &&
          browser.documents.selectionIndexPaths.anyObject.item == 8, @"Clearing the filter lost the selected document");
    NSURL *original = browser.files[8], *moved = [folder URLByAppendingPathComponent:@"00 - Horizons.pdf"];
    Check([fm moveItemAtURL:original toURL:moved error:nil], @"Cannot move the sort fixture");
    [reader updateFileNames:@{HGBFileKey(original): moved}];
    Check(browser.documents.selectionIndexPaths.count == 1 && browser.documents.selectionIndexPaths.anyObject.item == 0 &&
          reader.viewer.file == 8, @"Filename order did not follow a live rename");
    Check([fm moveItemAtURL:moved toURL:original error:nil], @"Cannot restore the sort fixture");
    [reader updateFileNames:@{HGBFileKey(moved): original}];
    Check(browser.documents.selectionIndexPaths.anyObject.item == 8, @"Filename order did not follow Undo");
    browser.sortOrder = HGBMostPages;
    SelectCategory(browser, @"Ecology");
    WaitFor(^BOOL{ return reader.viewer.kind == hgb_Kind_Pdf; }, @"opening the longest ecology paper");
    Check(reader.viewer.file == 1 && [reader.window.title containsString:titles[7]] &&
          browser.documents.selectionIndexPaths.count == 1 && browser.documents.selectionIndexPaths.anyObject.item == 0,
          @"A sorted topic opened source index zero instead of its first displayed result");
    [reader navigate:Command(hgb_Step_Next)];
    uint64_t sortedTicket = reader.viewer.ticket;
    SelectCategory(browser, @"All PDFs");
    Check(reader.viewer.file == 7 && reader.viewer.page == 1 && reader.viewer.ticket == sortedTicket &&
          browser.documents.selectionIndexPaths.anyObject.item == 1, @"A sorted category change lost the current paper");
    browser.sortOrder = HGBOriginalOrder;
    SelectCategory(browser, @"Photography");
    WaitFor(^BOOL{ return reader.viewer.kind == hgb_Kind_Pdf && reader.viewer.file == 0; }, @"restoring first document");
    SelectCategory(browser, @"All PDFs");
    browser.presentation.selectedSegment = 0;
    [browser.presentation sendAction:browser.presentation.action to:browser.presentation.target];
    WaitFor(^BOOL{ return browser.documents.visibleItems.count > 1; }, @"visible cover grid");
    CheckBrowserSelection(reader);
    if (snapshots) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.25]];
        Snapshot(reader, [dir URLByAppendingPathComponent:@"Folder.png"], YES);
    }
    [reader navigate:Command(hgb_Step_Next)];
    [reader actualSize:nil];
    uint64_t ticket = reader.viewer.ticket;
    SelectCategory(browser, @"Photography");
    Check(browser.files.count == 2 && reader.viewer.files == 2 && reader.viewer.ticket == ticket &&
          reader.viewer.page == 1 && !reader.pdfView.autoScales, @"Filtering reopened or reset the current PDF");
    [reader fit:nil];
    if (snapshots) Snapshot(reader, [dir URLByAppendingPathComponent:@"Topic.png"], YES);
    FindCommand(reader, @"Find…");
    NSMenuItem *nextFile = FileShortcut(NSPageDownFunctionKey);
    NSMenuItem *previousFile = FileShortcut(NSPageUpFunctionKey);
    Check(![(id<NSMenuItemValidation>)reader validateMenuItem:nextFile], @"File shortcut stole a Find editing key");
    reader.findField.stringValue = @"terrain";
    FindCommand(reader, @"Find Next");
    ClickDocument(browser, 1);
    WaitFor(^BOOL{ return reader.viewer.kind == hgb_Kind_Pdf && reader.viewer.file == 1; }, @"click on filtered cover");
    Check(!reader.findField && !reader.pdfView.currentSelection.string.length && reader.viewer.page == 0,
          @"A pending query followed the old document into the new one");
    Check(![(id<NSMenuItemValidation>)reader validateMenuItem:nextFile] &&
          [(id<NSMenuItemValidation>)reader validateMenuItem:previousFile] &&
          [NSApp sendAction:previousFile.action to:reader from:previousFile], @"Option-Page Up failed at filter end");
    WaitFor(^BOOL{ return reader.viewer.kind == hgb_Kind_Pdf && reader.viewer.file == 0; }, @"previous filtered PDF");
    [reader navigate:Command(hgb_Step_Next)];
    ticket = reader.viewer.ticket;
    browser.presentation.selectedSegment = 1;
    [browser.presentation sendAction:browser.presentation.action to:browser.presentation.target];
    Check(reader.viewer.ticket == ticket && reader.viewer.page == 1 && [browser.documents numberOfItemsInSection:0] == 2,
          @"List view lost the selection or filter");
    Check(![(id<NSMenuItemValidation>)reader validateMenuItem:previousFile] &&
          [(id<NSMenuItemValidation>)reader validateMenuItem:nextFile] &&
          [NSApp sendAction:nextFile.action to:reader from:nextFile], @"Option-Page Down failed at filter start");
    WaitFor(^BOOL{ return reader.viewer.kind == hgb_Kind_Pdf && reader.viewer.file == 1; }, @"next filtered PDF");
    Check([reader.window.title containsString:titles[2]] && browser.documents.selectionIndexPaths.anyObject.item == 1,
          @"File navigation escaped the filter or missed the selection");
    NSMenuItem *separate = [[NSApp.mainMenu itemWithTitle:@"File"].submenu itemWithTitle:@"Open File in New Window"];
    ticket = reader.viewer.ticket;
    Check(separate && [(id<NSMenuItemValidation>)reader validateMenuItem:separate] &&
          [NSApp sendAction:separate.action to:reader from:separate], @"Cannot open a separate reader");
    HGBWindow *other = [[(HGBApp *)NSApp.delegate valueForKey:@"windows"] lastObject];
    WaitFor(^BOOL{ return other.viewer.kind == hgb_Kind_Pdf; }, @"opening the selected paper separately");
    Check(!other.browser && other.viewer.files == 1 && [other.window.representedURL isEqual:browser.files[1]] &&
          ![(id<NSMenuItemValidation>)other validateMenuItem:separate], @"New reader opened the wrong file or folder");
    [other navigate:Command(hgb_Step_Next)];
    Check(other.viewer.page == 1 && reader.viewer.page == 0 && reader.viewer.ticket == ticket && reader.viewer.file == 1,
          @"Navigating the new window changed its source");
    [other close];
    SelectCategory(browser, @"All PDFs");
    Check(reader.viewer.file == 2 && reader.viewer.files == titles.count, @"All PDFs did not keep the selected document");
    CheckBrowserSelection(reader);
    if (snapshots) {
        reader.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
        Snapshot(reader, [dir URLByAppendingPathComponent:@"List.png"], NO);
    }
    SelectCategory(browser, @"Glacier");
    WaitFor(^BOOL{ return reader.viewer.kind == hgb_Kind_Pdf && [reader.window.title containsString:@"Survey"]; },
            @"recurring title topic");
    Check(browser.files.count == 2 && reader.viewer.file == 0, @"Topic did not open its first matching PDF");
    ClickDocument(browser, 1);
    WaitFor(^BOOL{ return reader.viewer.kind == hgb_Kind_Pdf && [reader.window.title containsString:@"Retreat"]; },
            @"reading the selected list item");
    CheckBrowserSelection(reader);
    CGFloat readingWidth = NSWidth(reader.pdfView.frame);
    NSCollectionView *documents = browser.documents;
    NSIndexPath *path = documents.selectionIndexPaths.anyObject;
    NSCollectionViewItem *cover = [documents itemAtIndexPath:path];
    [documents.delegate collectionView:documents willDisplayItem:cover forRepresentedObjectAtIndexPath:path];
    NSOperation *request = [cover valueForKey:@"request"];
    Check(request != nil, @"No folder cover request");
    [request waitUntilFinished];
    [documents.delegate collectionView:documents didEndDisplayingItem:cover forRepresentedObjectAtIndexPath:path];
    __block BOOL drained = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ drained = YES; });
    WaitFor(^BOOL{ return drained; }, @"late folder cover");
    Check(!cover.imageView.image && ![cover valueForKey:@"request"] && [cover.representedObject isEqual:browser.files[1]],
          @"A late cover repopulated a retired cell with the same URL");
    [documents.delegate collectionView:documents willDisplayItem:cover forRepresentedObjectAtIndexPath:path];
    ticket = reader.viewer.ticket;
    InvokeTool(reader, @"Sidebar");
    [reader.window layoutIfNeeded];
    Check(!cover.imageView.image && ![cover valueForKey:@"request"], @"Collapsed browser kept a cover alive");
    Check(!browser.browserVisible && !reader.pdfView.hidden && NSWidth(reader.pdfView.frame) > readingWidth + 200,
          @"Hiding the folder did not expand the PDF");
    InvokeTool(reader, @"Sidebar");
    Check(browser.browserVisible && reader.viewer.file == 1, @"Showing the folder moved the selection");
    WaitFor(^BOOL{ return [documents itemAtIndexPath:path].imageView.image.size.height > 40; }, @"restored folder cover");
    Check(reader.viewer.ticket == ticket, @"Restoring a cover reopened the document");
    [reader.window layoutIfNeeded];
    [browser.splitView adjustSubviews];
    CGFloat divider = NSMinX(browser.splitView.arrangedSubviews[2].frame);
    CGFloat delta = NSWidth(browser.splitView.arrangedSubviews[2].frame) > 430 ? 40 : -40;
    [browser.splitView setPosition:divider + delta ofDividerAtIndex:1];
    [reader.window layoutIfNeeded];
    Check(fabs(NSMinX(browser.splitView.arrangedSubviews[2].frame) - divider) > 10 && reader.viewer.file == 1,
          [NSString stringWithFormat:@"Divider %.1f + %.1f; panes %@, %@, %@; selection %llu", divider, delta,
           NSStringFromRect(browser.splitView.arrangedSubviews[0].frame), NSStringFromRect(browser.splitView.arrangedSubviews[1].frame),
           NSStringFromRect(browser.splitView.arrangedSubviews[2].frame), reader.viewer.file]);
    [reader.window setContentSize:NSMakeSize(860, 550)];
    [reader.window layoutIfNeeded];
    Check(NSWidth(reader.pdfView.frame) >= 360 && NSWidth(browser.documents.enclosingScrollView.frame) >= 214,
          @"Narrow window clipped the reader or documents");
    Choose(reader, @"Contact Sheet");
    Check(reader.board.position.count == reader.viewer.pages && browser.files.count == 2,
          @"The reader's contact sheet replaced the folder browser");
    Choose(reader, @"Two Pages");
    SelectCategory(browser, @"Images");
    WaitFor(^BOOL{ return reader.viewer.kind == hgb_Kind_Image; }, @"mixed-folder images");
    SelectCategory(browser, @"Ecology");
    SelectCategory(browser, @"arXiv");
    WaitFor(^BOOL{ return reader.viewer.kind == hgb_Kind_Pdf && [reader.window.title isEqual:@"2410.01234v2.pdf"]; },
            @"rapid topic changes");
    Check(reader.viewer.files == 1 && reader.pdfView.displayMode == kPDFDisplayTwoUp, @"Lost PDF layout or subset");
    CheckLayout(reader, 2);
    [reader close];

    NSURL *single = [folder URLByAppendingPathComponent:@"One Paper" isDirectory:YES];
    Check([fm createDirectoryAtURL:single withIntermediateDirectories:NO attributes:nil error:nil], @"Single PDF fixture folder");
    NSURL *paper = Paper(single, @"2406.12345v2.pdf", @"Untitled", @[@"Measuring Light"]);
    HGBWindow *singleReader = Open(@[single], hgb_Kind_Pdf);
    WaitFor(^BOOL{ return !singleReader.browser.indexing; }, @"single-document arXiv subject");
    SelectCategory(singleReader.browser, @"Computer Vision");
    Check(singleReader.browser.files.count == 1, @"A single PDF in a folder lost its subject");
    NSURL *renamed = [single URLByAppendingPathComponent:@"Measuring Light [arXiv 2406.12345v2].pdf"];
    Check([fm moveItemAtURL:paper toURL:renamed error:nil], @"Cannot rename sample");
    [singleReader updateFileNames:@{HGBFileKey(paper): renamed}];
    SelectCategory(singleReader.browser, @"All PDFs");
    Check([singleReader.browser.files.firstObject.lastPathComponent isEqual:renamed.lastPathComponent] &&
          [singleReader.window.title isEqual:renamed.lastPathComponent], @"The browser restored an old filename");
    [singleReader close];

    NSURL *terms = [dir URLByAppendingPathComponent:@"Mixed Terms" isDirectory:YES];
    Check([fm createDirectoryAtURL:terms withIntermediateDirectories:NO attributes:nil error:nil], @"Topic fixtures");
    NSURL *singular = Paper(terms, @"01.pdf", @"Your Agent Handbook", @[]);
    NSURL *plural = Paper(terms, @"02.pdf", @"Building Your Agents", @[]);
    Paper(terms, @"03.pdf", @"Light and Terrain", @[]);
    HGBWindow *topics = Open(@[terms], hgb_Kind_Pdf);
    WaitFor(^BOOL{ return !topics.browser.indexing; }, @"combined agent topic");
    SelectCategory(topics.browser, @"Agents");
    NSArray<NSURL *> *matches = topics.browser.files;
    Check(matches.count == 2 && [HGBFileKey(matches[0]) isEqual:HGBFileKey(singular)] &&
          [HGBFileKey(matches[1]) isEqual:HGBFileKey(plural)],
          [NSString stringWithFormat:@"Wrong Agent/Agents topic membership: %@", matches]);
    [topics close];
}

static void BundleSize(NSURL *bundle) {
    NSDirectoryEnumerator *contents = [NSFileManager.defaultManager enumeratorAtURL:bundle
        includingPropertiesForKeys:@[] options:0 errorHandler:^BOOL(NSURL *url, NSError *error) {
            Check(NO, error.localizedDescription);
            return NO;
        }];
    uint64_t logical = 0, allocated = 0;
    for (NSURL *file in contents) {
        struct stat info;
        if (lstat(file.fileSystemRepresentation, &info) != 0)
            Check(NO, [NSString stringWithFormat:@"Cannot measure %@: %s", file.path, strerror(errno)]);
        if (!S_ISREG(info.st_mode)) continue;
        logical += info.st_size;
        allocated += info.st_blocks * 512;
    }
    Check(logical > 0, [@"Empty or missing application: " stringByAppendingString:bundle.path]);
    printf("%s: %.2f MB bundle, %.2f MB allocated\n", bundle.lastPathComponent.UTF8String, logical / 1e6, allocated / 1e6);
}

// Window visibility is not first paint. Only read bounds, never another app's pixels.
static CGSize WindowSize(pid_t pid) {
    NSArray *info = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    for (NSDictionary *item in info) {
        if ([item[(__bridge id)kCGWindowOwnerPID] intValue] != pid ||
            [item[(__bridge id)kCGWindowLayer] intValue] != 0) continue;
        CGRect frame;
        if (CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)item[(__bridge id)kCGWindowBounds], &frame)
            && frame.size.width >= 240 && frame.size.height >= 180) return frame.size;
    }
    return CGSizeZero;
}

enum { Trials = 5 };
typedef struct {
    double window[Trials], memory[Trials], peak[Trials], cpu[Trials];
    CGSize first[Trials], sampled[Trials];
} LaunchSamples;

static double Median(double values[Trials]) {
    qsort_b(values, Trials, sizeof(double), ^int(const void *a, const void *b) {
        double x = *(const double *)a, y = *(const double *)b;
        return (x > y) - (x < y);
    });
    return values[Trials / 2];
}

static void MeasureLaunch(NSURL *bundle, NSURL *file, LaunchSamples *samples, int trial) {
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    NSArray<NSRunningApplication *> *previous = workspace.runningApplications;
    NSWorkspaceOpenConfiguration *config = [NSWorkspaceOpenConfiguration configuration];
    config.activates = NO;
    config.addsToRecentItems = NO;
    config.createsNewApplicationInstance = YES;
    config.promptsUserIfNeeded = NO;
    config.arguments = @[@"-ApplePersistenceIgnoreState", @"YES"];
    __block NSRunningApplication *instance = nil;
    __block NSError *problem = nil;
    double start = CACurrentMediaTime();
    [workspace openURLs:@[file] withApplicationAtURL:bundle configuration:config
        completionHandler:^(NSRunningApplication *app, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                instance = app;
                problem = error;
            });
        }];
    WaitFor(^BOOL{ return instance || problem; }, bundle.lastPathComponent);
    Check(instance != nil, problem.localizedDescription ?: @"Application launch failed");
    Check(instance.processIdentifier > 0 && ![previous containsObject:instance] &&
          [instance.bundleURL.URLByResolvingSymlinksInPath.path isEqualToString:bundle.URLByResolvingSymlinksInPath.path],
          @"Launch Services did not return a fresh instance of the requested application; left it alone");
    @try {
        pid_t pid = instance.processIdentifier;
        __block CGSize first = CGSizeZero;
        WaitFor(^BOOL{
            CGSize current = WindowSize(pid);
            if (!first.width) first = current;
            return current.width > 0;
        }, @"new application window");
        double elapsed = (CACurrentMediaTime() - start) * 1000;
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2]];
        CGSize size = WindowSize(pid);
        Check(!instance.terminated && size.width > 0, @"The benchmark window closed before sampling");
        struct rusage_info_v4 usage = {0};
        if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&usage) != 0)
            Check(NO, [NSString stringWithFormat:@"Cannot measure %@: %s", bundle.lastPathComponent, strerror(errno)]);
        mach_timebase_info_data_t clock;
        Check(mach_timebase_info(&clock) == KERN_SUCCESS, @"Cannot read the Mach timebase");
        double cpu = (usage.ri_user_time + usage.ri_system_time) * (double)clock.numer / clock.denom / 1e6;
        double memory = usage.ri_phys_footprint / 1e6;
        double peak = usage.ri_lifetime_max_phys_footprint / 1e6;
        printf("  %-7s %-15s %8.1f %9.1f %9.1f %9.1f   %gx%g -> %gx%g\n",
               trial < 0 ? "warmup" : "sample", bundle.lastPathComponent.UTF8String, elapsed, memory, peak, cpu,
               first.width, first.height, size.width, size.height);
        if (trial >= 0) {
            samples->first[trial] = first;
            samples->sampled[trial] = size;
            samples->window[trial] = elapsed;
            samples->memory[trial] = memory;
            samples->peak[trial] = peak;
            samples->cpu[trial] = cpu;
        }
    } @finally {
        if (!instance.terminated) [instance terminate];
        WaitFor(^BOOL{ return instance.terminated; }, @"closing the test instance");
    }
}

static void Benchmark(NSURL *dir) {
    NSURL *photo = [dir URLByAppendingPathComponent:@"Alpenglow.jpg"];
    NSURL *book = [dir URLByAppendingPathComponent:@"Field Notes.pdf"];
    Image(photo, UTTypeJPEG, 6000, 4000, 1);
    PDF(book, 1000);
    NSURL *hgb = [NSURL fileURLWithPath:@"target/Hemoglobin.app" isDirectory:YES].absoluteURL;
    NSURL *preview = [NSURL fileURLWithPath:@"/System/Applications/Preview.app" isDirectory:YES];
    NSArray<NSURL *> *apps = @[hgb, preview];
    for (NSURL *app in apps) BundleSize(app);
    puts("Fresh processes, OS caches not cleared. Main process sampled 2 s after first normal window (not first paint).");
    for (NSURL *url in @[photo, book]) {
        printf("\n%s\n  run     app             win (ms)  mem (MB) peak (MB)  CPU (ms)  first visible -> sampled (pt)\n",
               url.lastPathComponent.UTF8String);
        LaunchSamples samples[2] = {0};
        for (int i = -1; i < Trials; ++i) {
            @autoreleasepool {
                int first = i % 2 ? 1 : 0;
                MeasureLaunch(apps[first], url, &samples[first], i);
                MeasureLaunch(apps[1 - first], url, &samples[1 - first], i);
            }
        }
        int matched = 0, differingBounds = 0;
        for (int i = 0; i < Trials; ++i) {
            if (CGSizeEqualToSize(samples[0].sampled[i], samples[1].sampled[i])) matched++;
            for (int app = 0; app < 2; ++app)
                if (!CGSizeEqualToSize(samples[app].first[i], samples[app].sampled[i])) differingBounds++;
        }
        printf("  First visible bounds differed from sampled in %d/%d runs (may include opening animation).\n",
               differingBounds, 2 * Trials);
        printf("  Equal window sizes at memory sampling: %d/%d pairs.\n", matched, Trials);
        if (matched < Trials) puts("  Different window sizes: medians are not a size-matched comparison.");
        for (NSUInteger i = 0; i < apps.count; i++) {
            LaunchSamples *s = &samples[i];
            printf("  median  %-15s %8.1f %9.1f %9.1f %9.1f\n", apps[i].lastPathComponent.UTF8String,
                   Median(s->window), Median(s->memory), Median(s->peak), Median(s->cpu));
        }
        for (int i = 0; i < 3; ++i) {
            @autoreleasepool {
                double start = CACurrentMediaTime();
                HGBWindow *window = Open(@[url], url == photo ? hgb_Kind_Image : hgb_Kind_Pdf);
                double loaded = CACurrentMediaTime();
                Snapshot(window, nil, YES);
                printf("  in-process Hemoglobin: ready %.1f, pixels confirmed by %.1f (includes capture)\n",
                       (loaded - start) * 1000, (CACurrentMediaTime() - start) * 1000);
                [window close];
            }
        }
    }
}

static void Run(NSURL *dir, BOOL snapshots) {
    NSFileManager *fm = NSFileManager.defaultManager;
    CheckBrowser(dir, snapshots);
    CheckPageInformation(dir);
    CheckRenames(dir, snapshots);
    if (snapshots) {
        NSApp.applicationIconImage = [[NSImage alloc] initWithContentsOfFile:@"target/Hemoglobin.app/Contents/Resources/Hemoglobin.icns"];
        HGBWindow *welcome = [HGBWindow new];
        welcome.window.alphaValue = 0;
        [welcome showWindow:nil];
        Snapshot(welcome, [dir URLByAppendingPathComponent:@"Welcome.png"], NO);
        [welcome close];
    }
    NSURL *photo = [dir URLByAppendingPathComponent:@"Alpenglow.jpg"];
    NSURL *book = [dir URLByAppendingPathComponent:@"Field Notes.pdf"];
    Image(photo, UTTypeJPEG, 6000, 4000, 1);
    PDF(book, 1000);
    NSURL *set = [dir URLByAppendingPathComponent:@"Set" isDirectory:YES];
    Check([fm createDirectoryAtURL:set withIntermediateDirectories:NO attributes:nil error:nil], @"Cannot create folder");
    NSURL *rotated = [set URLByAppendingPathComponent:@"frame 2.jpeg"];
    NSURL *second = [set URLByAppendingPathComponent:@"frame 10.png"];
    Image(rotated, UTTypeJPEG, 160, 80, 6);
    Image(second, UTTypePNG, 320, 240, 1);
    Image([set URLByAppendingPathComponent:@".hidden.png"], UTTypePNG, 48, 48, 1);
    Check([@"ignored" writeToURL:[set URLByAppendingPathComponent:@"notes.txt"] atomically:YES
                            encoding:NSUTF8StringEncoding error:nil], @"Cannot write sibling");
    Check([fm createDirectoryAtURL:[set URLByAppendingPathComponent:@"sub.png"] withIntermediateDirectories:NO
                        attributes:nil error:nil], @"Cannot create misleading subfolder");
    Image([set URLByAppendingPathComponent:@"sub.png/inside.png"], UTTypePNG, 48, 48, 1);
    CheckCollection(set, rotated, second);
    NSURL *bad = [dir URLByAppendingPathComponent:@"broken.png"];
    Check([@"not an image" writeToURL:bad atomically:YES encoding:NSUTF8StringEncoding error:nil], @"Cannot write invalid file");
    HGBAsset *thumb = Read(photo, HGBThumbnail, YES);
    Check(CGImageGetWidth(thumb.image) <= 224 && CGImageGetHeight(thumb.image) <= 224, @"Full-size thumbnail");
    HGBAsset *cover = Read(book, HGBThumbnail, YES);
    Check(cover.image && !cover.pdf && CGImageGetHeight(cover.image) <= 224, @"PDF cover retained a live document");
    HGBAsset *fitted = Read(photo, HGBDisplay, YES);
    Check(fitted.plan.pixels.w == 6000 && CGImageGetWidth(fitted.image) >= 1800 &&
          CGImageGetWidth(fitted.image) < 2000, @"24 MP photo wasn't sampled to the Retina viewport");
    @autoreleasepool { CheckPhotoPreload(photo); }
    @autoreleasepool { CheckFittedGallery(photo, second); }
    CheckCachedFit(photo);
    CheckReplacedFile(dir);
    HGBAsset *oriented = Read(rotated, HGBDisplay, YES);
    Check(oriented.plan.pixels.w == 80 && oriented.plan.pixels.h == 160 &&
          CGImageGetWidth(oriented.image) == 80 && CGImageGetHeight(oriented.image) == 160, @"EXIF orientation failed");
    Read(bad, HGBDisplay, NO);
    Read([dir URLByAppendingPathComponent:@"missing.jpg"], HGBDisplay, NO);
    Read(set, HGBDisplay, NO);
    Read([NSURL fileURLWithPath:@"mac/Icon.svg"], HGBDisplay, YES);
    for (UTType *type in @[UTTypeTIFF, UTTypeGIF, UTTypeHEIC]) {
        NSURL *url = [dir URLByAppendingPathComponent:[@"sample." stringByAppendingString:type.preferredFilenameExtension]];
        Image(url, type, 256, 192, 1);
        Check(Read(url, HGBDisplay, YES).image != NULL, @"Missing ImageIO raster");
    }

    HGBWindow *gallery = Open(@[set, second], hgb_Kind_Image);
    Check(gallery.browser == nil, @"An image-only directory lost its photo gallery");
    Check(gallery.viewer.files == 2 && [gallery.window.title isEqual:@"frame 2.jpeg"],
          [NSString stringWithFormat:@"Expected two distinct files starting with frame 2.jpeg; got %llu starting with %@",
              gallery.viewer.files, gallery.window.title]);
    CheckRecycledThumbnail(gallery);
    CheckHiddenThumbnails(gallery);
    CheckFileModes(gallery);
    [gallery actualSize:nil];
    HGBAsset *exif = gallery.canvas.asset;
    Choose(gallery, @"Rotate Left");
    Choose(gallery, @"Flip Horizontal");
    Choose(gallery, @"Reset Image Orientation");
    NSMenuItem *reset = [[NSApp.mainMenu itemWithTitle:@"View"].submenu itemWithTitle:@"Reset Image Orientation"];
    Check(![(id<NSMenuItemValidation>)gallery validateMenuItem:reset] && gallery.canvas.asset == exif &&
          gallery.canvas.target.zoom == 1 && gallery.canvas.orientedPixelWidth == 80 &&
          CGAffineTransformIsIdentity([[gallery.canvas valueForKey:@"raster"] affineTransform]),
          @"Reset lost manual zoom, replaced the EXIF image or left a user transform");
    Choose(gallery, @"Flip Vertical");
    Choose(gallery, @"Rotate Right");
    [gallery navigate:Command(hgb_Step_Next)];
    [gallery navigate:Command(hgb_Step_Previous)];
    WaitFor(^BOOL{ return gallery.viewer.kind == hgb_Kind_Image; }, @"rapid file changes");
    Check(gallery.viewer.file == 0 && gallery.canvas.asset.plan.pixels.w == 80, @"Stale image won the race");
    Check(gallery.canvas.target.viewport.w == NSWidth(gallery.canvas.contentView.bounds), @"User rotation followed a different file");
    Check(CGAffineTransformIsIdentity([[gallery.canvas valueForKey:@"raster"] affineTransform]),
          @"An image reflection followed the next file");
    [gallery navigate:Command(hgb_Step_Last)];
    WaitFor(^BOOL{ return gallery.viewer.kind == hgb_Kind_Image; }, @"last file");
    Check(gallery.canvas.asset.plan.pixels.w == 320, @"File navigation failed");
    [gallery close];

    HGBWindow *recover = Open(@[bad, second], hgb_Kind_Failed);
    CheckRecycledThumbnail(recover);
    [recover navigate:Command(hgb_Step_Next)];
    WaitFor(^BOOL{ return recover.viewer.kind == hgb_Kind_Image; }, @"navigation after a bad file");
    Check(recover.canvas.asset.plan.pixels.w == 320, @"Failed to recover after decoder error");
    [recover close];

    HGBWindow *mixed = Open(@[photo, book, rotated, second], hgb_Kind_Image);
    if (snapshots) Snapshot(mixed, [dir URLByAppendingPathComponent:@"Gallery.png"], YES);
    [mixed navigate:Command(hgb_Step_Next)];
    WaitFor(^BOOL{ return mixed.viewer.kind == hgb_Kind_Pdf; }, @"image to PDF");
    [mixed navigate:Command(hgb_Step_Next)];
    Check(mixed.viewer.file == 1 && mixed.viewer.page == 1, @"A PDF page step changed the file");
    [mixed navigate:Command(hgb_Step_NextFile)];
    WaitFor(^BOOL{ return mixed.viewer.kind == hgb_Kind_Image; }, @"PDF to image");
    Check(mixed.viewer.file == 2 && mixed.canvas.asset.plan.pixels.w == 80 && !mixed.pdfView.document,
          @"A file step retained the previous PDF");
    [mixed close];

    HGBWindow *image = Open(@[photo], hgb_Kind_Image);
    CheckLayout(image, 0);
    Check(!LayoutButtons(image).subitems[1].enabled && !LayoutButtons(image).subitems[2].enabled,
          @"Single photo must not offer multi-file layouts");
    Check(image.canvas.zoom > 0 && image.canvas.zoom < 1, @"Image did not fit");
    Snapshot(image, snapshots ? [dir URLByAppendingPathComponent:@"Image.png"] : nil, YES);
    CheckInformation(image, @"6000 × 4000 pixels");
    NSData *originalPhoto = [NSData dataWithContentsOfURL:photo];
    double landscapeZoom = image.canvas.zoom;
    HGBAsset *landscape = image.canvas.asset;
    CALayer *raster = [image.canvas valueForKey:@"raster"];
    CGPoint marker = CGPointMake(2, 1);
    Choose(image, @"Flip Horizontal");
    Check(CGPointEqualToPoint(CGPointApplyAffineTransform(marker, raster.affineTransform), CGPointMake(-2, 1)) &&
          raster.contents == (__bridge id)landscape.image, @"Horizontal flip replaced or misoriented the raster");
    if (snapshots) Snapshot(image, [dir URLByAppendingPathComponent:@"Mirrored.png"], YES);
    Choose(image, @"Rotate Right");
    Check(CGPointEqualToPoint(CGPointApplyAffineTransform(marker, raster.affineTransform), CGPointMake(1, 2)),
          @"Clockwise rotation of a reflected image used the source axes");
    Choose(image, @"Flip Vertical");
    Choose(image, @"Rotate Left");
    Check(CGAffineTransformIsIdentity(raster.affineTransform) && image.canvas.asset == landscape &&
          image.canvas.zoom == landscapeZoom, @"Flip and rotate composition changed the fitted image");
    Choose(image, @"Rotate Right");
    Check(image.canvas.zoom < landscapeZoom && image.canvas.target.zoom == 0 &&
          image.canvas.target.viewport.w == NSHeight(image.canvas.contentView.bounds) && image.canvas.asset == landscape,
          @"Rotating a fitted image should reuse its pixels and swap the fit dimensions");
    if (snapshots) Snapshot(image, [dir URLByAppendingPathComponent:@"Rotated.png"], YES);
    NSMenuItem *widthItem = [((NSMenuToolbarItem *)Tool(image, @"Zoom")).menu itemWithTitle:@"Zoom to Width"];
    Check(widthItem && [NSApp sendAction:widthItem.action to:widthItem.target from:widthItem] &&
          fabs(NSWidth(raster.frame) - NSWidth(image.canvas.contentView.bounds) + 36) < 1 &&
          NSHeight(raster.frame) > NSHeight(image.canvas.contentView.bounds), @"Photo width zoom ignored rotation");
    Choose(image, @"Zoom to Fit");
    Choose(image, @"Rotate Left");
    Check(image.canvas.zoom == landscapeZoom && [originalPhoto isEqualToData:[NSData dataWithContentsOfURL:photo]],
          @"Rotation round trip changed Fit or the original file");
    uint64_t edge = image.canvas.asset.plan.edge;
    [image.canvas zoomTo:0.5];
    WaitFor(^BOOL{ return image.canvas.asset.plan.edge > edge; }, @"intermediate cacheable zoom");
    uint64_t intermediate = image.canvas.asset.plan.edge;
    [image actualSize:nil];
    Check(image.canvas.zoom == 1 && image.canvas.documentVisibleRect.size.width < image.canvas.documentView.frame.size.width,
          @"Actual size was not pannable");
    WaitFor(^BOOL{ return image.canvas.asset.plan.edge > intermediate; }, @"higher-detail decode after zoom");
    uint64_t detailedEdge = image.canvas.asset.plan.edge;
    NSSize unturned = image.canvas.documentView.frame.size;
    Choose(image, @"Rotate Left");
    Check(image.canvas.zoom == 1 && NSWidth(image.canvas.documentView.frame) == unturned.height &&
          NSHeight(image.canvas.documentView.frame) == unturned.width, @"Rotation lost true-pixel geometry");
    Choose(image, @"Rotate Right");
    size_t detailedBytes = CGImageGetBytesPerRow(image.canvas.asset.image) * CGImageGetHeight(image.canvas.asset.image);
    [image zoomIn:nil];
    Check(image.canvas.zoom > 1, @"Zoom in failed");
    [image fit:nil];
    Check(image.canvas.target.zoom == 0 && image.canvas.zoom < 1, @"Fit did not reset manual zoom");
    WaitFor(^BOOL{ return image.canvas.asset.plan.edge == edge; }, @"release of excess detail after Fit");
    Check(CGImageGetBytesPerRow(image.canvas.asset.image) * CGImageGetHeight(image.canvas.asset.image) < detailedBytes / 2,
          @"The fit bitmap retained most of the high-resolution pixels");
    Snapshot(image, nil, YES);
    [image actualSize:nil];
    WaitFor(^BOOL{ return image.canvas.asset.plan.edge == detailedEdge; }, @"restoring detail after Fit");
    CheckLateFit(image);
    [image close];

    HGBWindow *pdf = Open(@[book], hgb_Kind_Pdf);
    Check(pdf.browser == nil, @"Opening one PDF must not scan its folder");
    Check(pdf.viewer.pages == 1000 && pdf.pdfView.autoScales, @"PDF did not open at fit width");
    Check([[pdf.pdfView.document pageAtIndex:0].string containsString:@"terrain"], @"PDF text missing");
    [pdf toggleThumbnails:nil];
    Snapshot(pdf, snapshots ? [dir URLByAppendingPathComponent:@"PDF.png"] : nil, YES);
    NSView *document = pdf.pdfView.documentView;
    CGFloat topGap = document.isFlipped ? NSMinY(document.visibleRect) - NSMinY(document.bounds)
                                       : NSMaxY(document.bounds) - NSMaxY(document.visibleRect);
    Check(topGap <= 1, @"Opening PDF thumbnails clipped the top of the first page");
    CheckPDFModes(pdf, dir, snapshots);
    [pdf navigate:Command(hgb_Step_Last)];
    WaitFor(^BOOL{ return [pdf.pdfView.document indexForPage:pdf.pdfView.currentPage] == 999; }, @"last page");
    [pdf.pdfView goToPage:[pdf.pdfView.document pageAtIndex:6]];
    WaitFor(^BOOL{ return pdf.viewer.page == 6; }, @"native PDF scrolling to page 7");
    [pdf actualSize:nil];
    Check(!pdf.pdfView.autoScales && pdf.pdfView.scaleFactor == 1, @"PDF actual size failed");
    CheckInformation(pdf, @"1000");
    CheckContents(pdf);
    [pdf fit:nil];
    Check(pdf.pdfView.autoScales, @"PDF fit did not track width");
    CheckFind(pdf, dir, snapshots);
    [pdf close];
    CheckPDFClose(book);
    CheckBoardScrolling(book);
    Check(!blood_last_trap_code(), @"Blood runtime reported a trap");
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        BOOL samples = argc == 3 && !strcmp(argv[1], "--samples");
        BOOL benchmark = argc == 2 && !strcmp(argv[1], "--benchmark");
        if (argc > 1 && !samples && !benchmark) {
            fprintf(stderr, "Usage: target/Checks [--samples NEW_DIRECTORY | --benchmark]\n");
            return 2;
        }
        NSApplication *application = NSApplication.sharedApplication;
        [application setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [application finishLaunching];
        HGBApp *app = [HGBApp new];
        application.delegate = app;
        [app applicationWillFinishLaunching:[NSNotification notificationWithName:NSApplicationWillFinishLaunchingNotification
                                                                          object:application]];
        NSFileManager *fm = NSFileManager.defaultManager;
        NSURL *dir = samples ? [NSURL fileURLWithPath:@(argv[2]) isDirectory:YES]
            : [fm.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        NSError *error = nil;
        if (![fm createDirectoryAtURL:dir withIntermediateDirectories:NO attributes:nil error:&error]) {
            fprintf(stderr, "%s\n", error.localizedDescription.UTF8String);
            return 1;
        }
        int status = 0;
        @try {
            if (benchmark) {
                Benchmark(dir);
            } else {
                Run(dir, samples);
                puts("Passed: folder categories, grid/list, reader selection, rename and undo, CLI, gallery, zoom, four modes and 1,000-page PDF");
            }
        } @catch (NSException *exception) {
            if (![exception.name isEqualToString:@"HemoglobinCheck"]) @throw;
            fprintf(stderr, "Check failed: %s\n", exception.reason.UTF8String);
            status = 1;
        } @finally {
            if (!samples && ![fm removeItemAtURL:dir error:&error]) {
                fprintf(stderr, "%s\n", error.localizedDescription.UTF8String);
                status = 1;
            }
        }
        return status;
    }
}
