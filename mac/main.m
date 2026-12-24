#import "App.h"

int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) HGBApp *delegate = [HGBApp new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
