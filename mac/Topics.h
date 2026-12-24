#import <Foundation/Foundation.h>

@interface HGBCategory : NSObject
@property (nonatomic, readonly) NSString *name;
@property (nonatomic, readonly) NSString *symbol;
@property (nonatomic, readonly) NSIndexSet *members;
+ (instancetype)named:(NSString *)name symbol:(NSString *)symbol members:(NSIndexSet *)members;
@end

@interface HGBPaperInfo : NSObject
@property (nonatomic, readonly) NSString *title;
@property (nonatomic, readonly) NSString *author;
@property (nonatomic, readonly) NSString *detail;
@property (nonatomic, readonly) NSUInteger pageCount;
@property (nonatomic, readonly) BOOL unavailable;
@end

// Called on a utility queue. Indices refer to the original, unfiltered folder order.
FOUNDATION_EXPORT NSArray<HGBCategory *> *HGBIndexTopics(NSArray<NSURL *> *files, NSIndexSet *pdfs,
    NSProgress *progress, void (^publish)(NSDictionary<NSURL *, HGBPaperInfo *> *));
