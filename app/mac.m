// The few things that only macOS can answer.
#import <AppKit/AppKit.h>
#include <fcntl.h>
#include <stdint.h>
#include <unistd.h>

// 1 when Reduce Motion is on in System Settings, under Accessibility.
uint32_t nav_reduce_motion(void) {
    return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? 1 : 0;
}

// Puts text on the clipboard.
void nav_copy(const uint8_t *text, uint64_t length) {
    NSString *s = [[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding];
    if (!s) return;
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:s forType:NSPasteboardTypeString];
}

// Shows a page in the browser. Only addresses that the app itself knows come here.
void nav_open_web(const uint8_t *text, uint64_t length) {
    NSString *s = [[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding];
    NSURL *u = s ? [NSURL URLWithString:s] : nil;
    if ([u.scheme isEqualToString:@"https"]) [NSWorkspace.sharedWorkspace openURL:u];
}

// The folder with the app's own files. Says how long the path is.
uint64_t nav_resources(uint8_t *into, uint64_t room) {
    NSData *d = [NSBundle.mainBundle.resourcePath dataUsingEncoding:NSUTF8StringEncoding];
    if (!d || d.length > room) return 0;
    memcpy(into, d.bytes, d.length);
    return d.length;
}

// What a double click on the title bar does in other apps: the window fills the screen, and goes back the next time.
// Someone may have chosen something else in System Settings, under Desktop & Dock. From full screen, it leads back.
void nav_title_bar(void) {
    // Later, because the window can't change its size while it still handles the click.
    dispatch_async(dispatch_get_main_queue(), ^{
        NSWindow *w = NSApp.keyWindow ?: NSApp.mainWindow;
        NSString *wish = [NSUserDefaults.standardUserDefaults stringForKey:@"AppleActionOnDoubleClick"];
        if (w.styleMask & NSWindowStyleMaskFullScreen) [w toggleFullScreen:nil];
        else if ([wish isEqualToString:@"Minimize"]) [w performMiniaturize:nil];
        else if (![wish isEqualToString:@"None"]) [w performZoom:nil];
    });
}

// The menus of the app. What is chosen there wakes the window through a pipe, and nav_chosen tells what it was.
@interface NavMenus : NSObject
@property NSMutableArray<NSNumber *> *chosen;
@property NSMenu *themes;
@property int wake, woken;
@end

@implementation NavMenus
- (void)choose:(NSMenuItem *)item {
    [self.chosen addObject:@(item.tag)];
    (void)write(self.wake, "!", 1);
}
@end

static NavMenus *g_menus;

// Adds the menus once. Returns the end of the pipe that has something to read after a choice, or -1.
int32_t nav_menu(void) {
    if (g_menus) return g_menus.woken;
    int ends[2];
    if (pipe(ends) != 0) return -1;
    for (int i = 0; i < 2; i++) {
        fcntl(ends[i], F_SETFL, O_NONBLOCK);
        fcntl(ends[i], F_SETFD, FD_CLOEXEC);
    }
    g_menus = [NavMenus new];
    g_menus.chosen = [NSMutableArray array];
    g_menus.woken = ends[0];
    g_menus.wake = ends[1];
    NSMenuItem *(^add)(NSMenu *, NSInteger, NSString *, NSInteger, NSString *) = ^(NSMenu *to, NSInteger at, NSString *title, NSInteger tag, NSString *key) {
        NSMenuItem *i = [to insertItemWithTitle:title action:@selector(choose:) keyEquivalent:key atIndex:at];
        i.target = g_menus;
        i.tag = tag;
        return i;
    };
    NSMenu *app = [NSApp.mainMenu itemAtIndex:0].submenu;
    add(app, 0, @"Settings…", 10, @",");
    add(app, 1, @"About the Data", 16, @"");
    [app insertItem:NSMenuItem.separatorItem atIndex:2];
    NSMenu *view = nil;
    for (NSMenuItem *i in NSApp.mainMenu.itemArray) if ([i.submenu.title isEqualToString:@"View"]) view = i.submenu;
    g_menus.themes = [[NSMenu alloc] initWithTitle:@"Theme"];
    NSInteger n = 0;
    for (NSString *name in @[ @"Bridge", @"Dial", @"Chart", @"Dark", @"Green", @"Blood" ]) {
        n++;
        add(g_menus.themes, n - 1, name, n, [NSString stringWithFormat:@"%ld", (long)n]);
    }
    [view insertItemWithTitle:@"Theme" action:nil keyEquivalent:@"" atIndex:0].submenu = g_menus.themes;
    // Its key is L alone, which a menu would take away from text fields.
    add(view, 1, @"Star List", 11, @"");
    add(view, 2, @"Find a Star…", 12, @"f");
    // Their keys are N and V alone. Command-S must be here, or it would not work while a note is being written.
    add(view, 3, @"Write a Note", 13, @"");
    add(view, 4, @"Saved Views", 14, @"");
    add(view, 5, @"Save This View", 15, @"s");
    [view insertItem:NSMenuItem.separatorItem atIndex:6];
    return g_menus.woken;
}

// The next choice from the menus, or 0.
uint32_t nav_chosen(void) {
    char c;
    while (g_menus && read(g_menus.woken, &c, 1) == 1) {}
    NSNumber *first = g_menus.chosen.firstObject;
    if (!first) return 0;
    [g_menus.chosen removeObjectAtIndex:0];
    return first.unsignedIntValue;
}

// Puts the check mark beside the theme that is on.
void nav_show_theme(uint32_t number) {
    for (NSMenuItem *i in g_menus.themes.itemArray) i.state = i.tag == number ? NSControlStateValueOn : NSControlStateValueOff;
}
