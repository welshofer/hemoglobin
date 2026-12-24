#import "Canvas.h"
#import "Board.h"

FOUNDATION_EXPORT void HGBAddModes(NSMenu *menu, id target);

@interface HGBWindow : NSWindowController
@property (nonatomic, readonly) hgb_Viewer viewer;
@property (nonatomic, readonly) HGBCanvas *canvas;
@property (nonatomic, readonly) PDFView *pdfView;
@property (nonatomic, readonly) HGBBoard *board;
@property (nonatomic, readonly) hgb_Mode mode;
@property (nonatomic, readonly) BOOL available;
@property (nonatomic, copy) void (^onClose)(HGBWindow *);
- (void)openURLs:(NSArray<NSURL *> *)urls;
- (IBAction)navigate:(id)sender;
- (IBAction)goToNumber:(id)sender;
- (IBAction)toggleThumbnails:(id)sender;
- (IBAction)setSidebar:(id)sender;
- (IBAction)changeMode:(id)sender;
- (IBAction)zoomIn:(id)sender;
- (IBAction)zoomOut:(id)sender;
- (IBAction)fit:(id)sender;
- (IBAction)actualSize:(id)sender;
- (IBAction)zoomToSelection:(id)sender;
@end
