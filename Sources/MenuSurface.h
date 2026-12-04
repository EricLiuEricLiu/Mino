#import <AppKit/AppKit.h>

@interface MenuScrollView : NSScrollView
@end

@interface MenuCanvas : NSView
- (NSView *)contentForSection:(NSUInteger)index frame:(NSRect)frame;
- (void)finishSections:(NSUInteger)count;
- (void)drawSectionAtIndex:(NSUInteger)index inFrame:(NSRect)frame;
@end

NSImage *monochromeMenuIcon(NSImage *image);
