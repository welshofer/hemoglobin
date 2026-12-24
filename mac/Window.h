#import "Canvas.h"
#import "Board.h"
#import "FolderBrowser.h"

@interface HGBWindow : NSWindowController
+ (NSMenu *)zoomLevels;
@property (nonatomic, readonly) hgb_Viewer viewer;
@property (nonatomic, readonly) HGBCanvas *canvas;
@property (nonatomic, readonly) PDFView *pdfView;
@property (nonatomic, readonly) NSSearchField *findField;
@property (nonatomic, readonly) NSTextField *findStatus;
@property (nonatomic, readonly) HGBBoard *board;
@property (nonatomic, readonly) HGBFolderBrowser *browser;
@property (nonatomic, readonly) hgb_Mode mode;
@property (nonatomic, readonly) BOOL available;
@property (nonatomic, copy) void (^onClose)(HGBWindow *);
- (void)openURLs:(NSArray<NSURL *> *)urls;
- (IBAction)openSeparately:(id)sender;
- (void)updateFileNames:(NSDictionary<NSString *, NSURL *> *)moves;
- (IBAction)navigate:(id)sender;
- (IBAction)visitHistory:(id)sender;
- (IBAction)showContents:(id)sender;
- (IBAction)showInformation:(id)sender;
- (IBAction)goToNumber:(id)sender;
- (IBAction)findInPDF:(id)sender;
- (IBAction)findPDFSelection:(id)sender;
- (IBAction)revealPDFSelection:(id)sender;
- (IBAction)filterDocuments:(id)sender;
- (IBAction)sortDocuments:(id)sender;
- (IBAction)findMatch:(id)sender;
- (IBAction)toggleThumbnails:(id)sender;
- (IBAction)setSidebar:(id)sender;
- (IBAction)changeMode:(id)sender;
- (IBAction)togglePageBreaks:(id)sender;
- (IBAction)toggleCover:(id)sender;
- (IBAction)toggleRightToLeft:(id)sender;
- (IBAction)zoomIn:(id)sender;
- (IBAction)zoomOut:(id)sender;
- (IBAction)fit:(id)sender;
- (IBAction)zoomToWidth:(id)sender;
- (IBAction)actualSize:(id)sender;
- (IBAction)zoomToSelection:(id)sender;
- (IBAction)rotateImage:(id)sender;
- (IBAction)flipImage:(id)sender;
- (IBAction)resetImageOrientation:(id)sender;
@end
