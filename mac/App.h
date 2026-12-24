#import "Window.h"

@interface HGBApp : NSObject <NSApplicationDelegate>
- (HGBWindow *)makeWindow;
- (IBAction)openDocument:(id)sender;
- (IBAction)newDocument:(id)sender;
@end
