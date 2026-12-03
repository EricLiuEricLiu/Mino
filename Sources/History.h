#import "Sampler.h"

typedef struct {
    double first, second;
} GraphPoint;
@interface History : NSObject
- (instancetype)initWithArchiveAtURL:(NSURL *)url;
- (void)checkpoint:(BOOL)wait;
@property(class, readonly) NSArray<NSString *> *rangeNames;
- (void)add:(NSString *)key first:(double)first second:(double)second time:(NSTimeInterval)time;
- (NSData *)points:(NSString *)key range:(NSUInteger)index time:(NSTimeInterval)time;
- (void)recordSystem:(SystemSample)s battery:(BatterySample)b at:(NSTimeInterval)time;
@end
