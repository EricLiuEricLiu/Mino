#import <AppKit/AppKit.h>

typedef NS_ENUM(NSInteger, MenuTheme) {
    ThemeTide, ThemeOrbit, ThemeFolio, ThemeTerminal
};

// The overview and all of its nested panels share one theme on the main thread.
MenuTheme menuTheme(void);
void setMenuTheme(MenuTheme theme);
NSArray<NSString *> *menuThemeNames(void);
MenuTheme menuThemeNamed(NSString *name);
NSImage *themePreview(MenuTheme theme);
NSImage *minoMark(NSColor *ink);
void setMenuPreview(NSMenuItem *item, NSImage *image);

NSColor *menuRGB(unsigned int hex);
NSColor *menuInk(void);
NSColor *menuRule(void);
NSFont *menuDisplayFont(CGFloat size);
CGFloat menuCornerRadius(void);
void drawMenuBackground(NSRect rect);
