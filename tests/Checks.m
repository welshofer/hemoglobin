#import "App.h"
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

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

static void Snapshot(HGBWindow *controller, NSURL *destination, BOOL landscape) {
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

static HGBAsset *Read(NSURL *url, HGBRead mode, BOOL shouldOpen) {
    HGBReader *reader = [HGBReader new];
    __block HGBAsset *result = nil;
    __block NSError *problem = nil;
    __block BOOL done = NO;
    HGBTarget target = mode == HGBThumbnail ? (HGBTarget){{112,112}, 2, 0} : (HGBTarget){{936,636}, 2, 0};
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
    Choose(pdf, @"Single Page");
    Check(pdf.pdfView.displayMode == kPDFDisplaySinglePage && pdf.pdfView.autoScales, @"Single page must fit");
    if (snapshots) Snapshot(pdf, [dir URLByAppendingPathComponent:@"Single.png"], YES);
    [pdf navigate:Command(hgb_Step_Next)];
    Choose(pdf, @"Two Pages");
    Check(pdf.pdfView.displayMode == kPDFDisplayTwoUp && !pdf.pdfView.displaysAsBook, @"Two pages must start with 1 and 2");
    WaitFor(^BOOL{ return pdf.pdfView.visiblePages.count == 2; }, @"second page of the first pair");
    if (snapshots) Snapshot(pdf, [dir URLByAppendingPathComponent:@"Two.png"], YES);
    Check(pdf.viewer.page == 1, @"Switching to a spread lost its right-hand page");
    Choose(pdf, @"Single Page");
    Check(pdf.pdfView.currentPage == [pdf.pdfView.document pageAtIndex:1], @"Single page lost its location");
    Choose(pdf, @"Two Pages");
    [pdf navigate:Command(hgb_Step_Next)];
    Check(pdf.viewer.page == 2, @"Next did not advance by a spread");
    [pdf navigate:Command(hgb_Step_Previous)];
    Check(pdf.viewer.page == 0, @"Previous did not return to the first spread");
    Choose(pdf, @"Actual Size");
    Choose(pdf, @"Continuous Scroll");
    Check(pdf.pdfView.displayMode == kPDFDisplaySinglePageContinuous && pdf.pdfView.scaleFactor == 1 &&
          !pdf.pdfView.autoScales, @"Manual zoom was lost when switching modes");
    Choose(pdf, @"Zoom to Fit");
    Choose(pdf, @"Contact Sheet");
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
    Choose(pdf, @"Actual Size");
    Check(pdf.board.zoom == 1 && !pdf.board.fitting, @"Contact sheet scale did not reset");
    Choose(pdf, @"Zoom to Fit");
    Check(pdf.board.fitting, @"Contact sheet did not restore auto-fit");
    [pdf.board selectIndex:7];
    pdf.board.finish(NO);
    Check(!pdf.board && pdf.viewer.page == 7 && pdf.pdfView.autoScales &&
          pdf.pdfView.displayMode == kPDFDisplaySinglePageContinuous, @"Returning from a contact sheet changed the view or page");
    Choose(pdf, @"Contact Sheet");
    [pdf.board selectIndex:42];
    pdf.board.finish(YES);
    Check(pdf.viewer.page == 7 && !pdf.board, @"Escape did not restore the original selection");
    Choose(pdf, @"Single Page");
    PDFPage *page = [pdf.pdfView.document pageAtIndex:7];
    pdf.pdfView.currentSelection = [page selectionForRange:[page.string rangeOfString:@"terrain"]];
    double fit = pdf.pdfView.scaleFactor;
    Choose(pdf, @"Zoom to Selection");
    Check(pdf.pdfView.scaleFactor > fit, @"Zoom to Selection did not enlarge the selected text");
    Choose(pdf, @"Continuous Scroll");
    Choose(pdf, @"Zoom to Fit");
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

// This signal is intentionally limited to window creation. Preview doesn't expose
// its first paint. Don't take screenshots of it or treat this as a decode time.
static BOOL WindowShown(pid_t pid) {
    NSArray *info = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    for (NSDictionary *item in info) {
        if ([item[(__bridge id)kCGWindowOwnerPID] intValue] != pid ||
            [item[(__bridge id)kCGWindowLayer] intValue] != 0) continue;
        CGRect frame;
        if (CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)item[(__bridge id)kCGWindowBounds], &frame)
            && frame.size.width >= 240 && frame.size.height >= 180) return YES;
    }
    return NO;
}

static double WindowTime(NSURL *bundle, NSURL *file) {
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
    double elapsed = 0;
    @try {
        WaitFor(^BOOL{ return WindowShown(instance.processIdentifier); }, @"new application window");
        elapsed = CACurrentMediaTime() - start;
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.35]];
    } @finally {
        if (!instance.terminated) [instance terminate];
        WaitFor(^BOOL{ return instance.terminated; }, @"closing the test instance");
    }
    return elapsed * 1000;
}

static void Benchmark(NSURL *dir) {
    NSURL *photo = [dir URLByAppendingPathComponent:@"Alpenglow.jpg"];
    NSURL *book = [dir URLByAppendingPathComponent:@"Field Notes.pdf"];
    Image(photo, UTTypeJPEG, 6000, 4000, 1);
    PDF(book, 1000);
    NSURL *hgb = [NSURL fileURLWithPath:@"target/Hemoglobin.app" isDirectory:YES].absoluteURL;
    NSURL *preview = [NSURL fileURLWithPath:@"/System/Applications/Preview.app" isDirectory:YES];
    for (NSURL *url in @[photo, book]) {
        printf("%s; all measurements in ms, OS caches not cleared\n", url.lastPathComponent.UTF8String);
        for (int i = 0; i < 3; ++i) {
            @autoreleasepool {
                for (NSURL *app in (i % 2 ? @[preview, hgb] : @[hgb, preview])) {
                    double ms = WindowTime(app, url);
                    printf("  first normal window: %s %.1f\n", app.lastPathComponent.UTF8String, ms);
                }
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
    NSURL *bad = [dir URLByAppendingPathComponent:@"broken.png"];
    Check([@"not an image" writeToURL:bad atomically:YES encoding:NSUTF8StringEncoding error:nil], @"Cannot write invalid file");
    HGBAsset *thumb = Read(photo, HGBThumbnail, YES);
    Check(CGImageGetWidth(thumb.image) <= 224 && CGImageGetHeight(thumb.image) <= 224, @"Full-size thumbnail");
    HGBAsset *cover = Read(book, HGBThumbnail, YES);
    Check(cover.image && !cover.pdf && CGImageGetHeight(cover.image) <= 224, @"PDF cover retained a live document");
    HGBAsset *fitted = Read(photo, HGBDisplay, YES);
    Check(fitted.plan.pixels.w == 6000 && CGImageGetWidth(fitted.image) >= 1800 &&
          CGImageGetWidth(fitted.image) < 2000, @"24 MP photo wasn't sampled to the Retina viewport");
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
    Check(gallery.viewer.files == 2 && [gallery.window.title isEqual:@"frame 2.jpeg"],
          [NSString stringWithFormat:@"Expected two distinct files starting with frame 2.jpeg; got %llu starting with %@",
              gallery.viewer.files, gallery.window.title]);
    CheckFileModes(gallery);
    [gallery navigate:Command(hgb_Step_Next)];
    [gallery navigate:Command(hgb_Step_Previous)];
    WaitFor(^BOOL{ return gallery.viewer.kind == hgb_Kind_Image; }, @"rapid file changes");
    Check(gallery.viewer.file == 0 && gallery.canvas.asset.plan.pixels.w == 80, @"Stale image won the race");
    [gallery navigate:Command(hgb_Step_Last)];
    WaitFor(^BOOL{ return gallery.viewer.kind == hgb_Kind_Image; }, @"last file");
    Check(gallery.canvas.asset.plan.pixels.w == 320, @"File navigation failed");
    [gallery close];

    HGBWindow *recover = Open(@[bad, second], hgb_Kind_Failed);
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
    Check(image.canvas.zoom > 0 && image.canvas.zoom < 1, @"Image did not fit");
    Snapshot(image, snapshots ? [dir URLByAppendingPathComponent:@"Image.png"] : nil, YES);
    uint64_t edge = image.canvas.asset.plan.edge;
    [image actualSize:nil];
    Check(image.canvas.zoom == 1 && image.canvas.documentVisibleRect.size.width < image.canvas.documentView.frame.size.width,
          @"Actual size was not pannable");
    WaitFor(^BOOL{ return image.canvas.asset.plan.edge > edge; }, @"higher-detail decode after zoom");
    [image zoomIn:nil];
    Check(image.canvas.zoom > 1, @"Zoom in failed");
    [image fit:nil];
    Check(image.canvas.target.zoom == 0 && image.canvas.zoom < 1, @"Fit did not reset manual zoom");
    [image close];

    HGBWindow *pdf = Open(@[book], hgb_Kind_Pdf);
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
    [pdf fit:nil];
    Check(pdf.pdfView.autoScales, @"PDF fit did not track width");
    [pdf close];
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
                puts("Passed: images, SVG, EXIF, sampling, gallery, stale loads, recovery, four modes, scaling and 1,000-page PDF");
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
