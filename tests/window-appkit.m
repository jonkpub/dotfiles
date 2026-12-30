// Exercise the real view hierarchy without ordering a window onto the screen,
// writing to the general pasteboard, sharing, or posting an announcement.
#define main workstation_app_main
#import "../native/workspace-window.m"
#undef main

@interface Fixture : Files
@property NSString *announcement;
@end
@implementation Fixture
- (void)presentWindow {}
- (void)announce:(NSString *)text { self.announcement = text; }
@end

// Capture exactly what would be written without contacting the pasteboard server.
@interface Board : NSObject
@property NSPasteboardName name;
@property NSArray<NSPasteboardItem *> *pasteboardItems;
@end
@implementation Board
- (BOOL)writeObjects:(NSArray *)items { self.pasteboardItems = items; return YES; }
@end

@interface Drop : NSObject
@property id draggingSource;
@property NSPasteboard *draggingPasteboard;
@property NSDragOperation draggingSourceOperationMask;
@end
@implementation Drop
@end

#define CHECK(ok) do { if (!(ok)) { fprintf(stderr,"AppKit check failed: %d\n",__LINE__); return 1; } } while (0)

int main(int argc, const char **argv) {
    @autoreleasepool {
        CHECK(argc==2);
        home = NSProcessInfo.processInfo.environment[@"HOME"];
        core = [NSString stringWithUTF8String:argv[1]];
        CHECK([home hasSuffix:@"/appkit-home"] && [core hasPrefix:@"/"]);
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        Fixture *f = [Fixture new];
        [f applicationWillFinishLaunching:[NSNotification notificationWithName:NSApplicationWillFinishLaunchingNotification object:NSApp]];
        [f perform:f.buttons[@"Projects"]];
        CHECK(f.rows.count == 1 && f.buttons[@"Enter"].enabled);
        [f enterFolder:nil];
        CHECK(f.rows.count == 4 && f.buttons[@"Back"].enabled && f.buttons[@"Up"].enabled);
        CHECK(f.window.firstResponder == f.table && f.table.allowsMultipleSelection);
        CHECK([f.table.accessibilityLabel containsString:@"Studio"] && f.table.accessibilityHelp.length);
        [f perform:f.buttons[@"Back"]];
        CHECK(f.rows.count == 1 && f.buttons[@"Forward"].enabled);
        [f perform:f.buttons[@"Forward"]];
        CHECK(f.rows.count == 4 && !f.buttons[@"Forward"].enabled);
        NSURL *folder = [NSURL fileURLWithPath:f.folder isDirectory:YES];
        NSArray<NSURL *> *items = @[[folder URLByAppendingPathComponent:@"Budget.pdf"],
                           [folder URLByAppendingPathComponent:@"Café notes.md"]];
        Drop *drop = [Drop new];
        Board *board = [Board new];
        board.name = NSPasteboardNameDrag;
        drop.draggingPasteboard = (NSPasteboard *)board;
        NSMutableArray *incoming = [NSMutableArray array];
        for (NSURL *url in items) {
            NSPasteboardItem *item = [NSPasteboardItem new];
            CHECK([item setString:url.absoluteString forType:NSPasteboardTypeFileURL]);
            [incoming addObject:item];
        }
        board.pasteboardItems = incoming;
        drop.draggingSourceOperationMask = NSDragOperationCopy;
        BOOL selected = [f tableView:f.table acceptDrop:(id<NSDraggingInfo>)drop row:0
                       dropOperation:NSTableViewDropOn];
        board.pasteboardItems = nil;
        CHECK(selected && f.table.numberOfSelectedRows==2);
        CHECK(f.buttons[@"Quick Look…"].enabled && f.buttons[@"Share…"].enabled);
        CHECK(!f.buttons[@"Enter"].enabled && [f.announcement containsString:@"2 selected"]);
        CHECK(!f.window.visible && !f.window.attachedSheet && !f.preview);
        NSView *view = f.window.contentView;
        for (NSValue *size in @[[NSValue valueWithSize:f.window.contentMinSize],
                                [NSValue valueWithSize:NSMakeSize(760,480)]]) {
            [f.window setContentSize:size.sizeValue];
            [view layoutSubtreeIfNeeded];
            CHECK(f.table.visibleRect.size.height > 30);
            NSRect clip = f.table.enclosingScrollView.contentView.bounds;
            CHECK(clip.size.width >= size.sizeValue.width-54);
            CHECK(clip.size.height >= size.sizeValue.height-192);
            CHECK(fabs(clip.size.width - f.table.bounds.size.width) < 1);
            CHECK(f.table.visibleRect.size.width >= clip.size.width-1);
            CHECK(!f.table.enclosingScrollView.hasAmbiguousLayout);
            CHECK([view.subviews.firstObject isKindOfClass:NSStackView.class]);
            CHECK(NSEqualSizes(view.subviews.firstObject.frame.size,view.bounds.size));
            CHECK(NSContainsRect(view.bounds, [f.switcher convertRect:f.switcher.bounds toView:view]));
            for (NSButton *button in f.buttons.allValues) {
                NSRect frame = [button convertRect:button.bounds toView:view];
                CHECK(!button.hidden && NSContainsRect(view.bounds, frame) && frame.size.width > 18);
                CHECK(button.accessibilityLabel.length || button.title.length);
            }
            NSTextField *cell = [f.table viewAtColumn:0 row:0 makeIfNecessary:YES];
            CHECK(cell.stringValue.length && [cell.accessibilityLabel isEqual:@"Name"]);
        }
        NSMenuItem *drag = [[NSApp.mainMenu itemWithTitle:@"Go"].submenu itemWithTitle:@"Drag…"];
        CHECK([drag.keyEquivalent isEqual:@"d"] && [f validateMenuItem:drag]);
        NSIndexSet *indexes = f.table.selectedRowIndexes;
        Batch *batch = [f.rows objectsAtIndexes:indexes];
        BOOL (^writeDrag)(NSIndexSet *) = ^BOOL(NSIndexSet *rows) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            return [f tableView:f.table writeRowsWithIndexes:rows toPasteboard:(NSPasteboard *)board];
#pragma clang diagnostic pop
        };
        CHECK(!writeDrag(indexes));
        [f armDrag:batch];
        CHECK(f.table.armed && [f.announcement containsString:@"Esc"]);
        [f menuCommand:drag];
        CHECK(!f.table.armed && !writeDrag(indexes));
        [f armDrag:batch];
        [f windowDidResignKey:[NSNotification notificationWithName:NSWindowDidResignKeyNotification object:f.window]];
        CHECK(!f.table.armed);
        [f armDrag:batch];
        CHECK(!writeDrag([NSIndexSet indexSetWithIndex:indexes.firstIndex]) && !f.table.armed);
        [f armDrag:batch];
        board.name = NSPasteboardNameGeneral;
        CHECK(!writeDrag(indexes) && !board.pasteboardItems);
        board.name = NSPasteboardNameDrag;
        [f armDrag:batch];
        f.dragDeadline = NSDate.distantPast;
        CHECK(!writeDrag(indexes) && !board.pasteboardItems);
        [f armDrag:batch];
        CHECK(writeDrag(indexes) && !writeDrag(indexes));
        CHECK(board.pasteboardItems.count == 2);
        for (NSPasteboardItem *item in board.pasteboardItems)
            CHECK([item.types isEqual:@[NSPasteboardTypeFileURL]]);
        CHECK([dropURLs((id<NSDraggingInfo>)drop) isEqual:items]);
        drop.draggingSource = f.table;
        CHECK(!dropURLs((id<NSDraggingInfo>)drop));
        board.pasteboardItems = nil;
        [f armDrag:batch];
        [f.table selectAll:nil];
        CHECK(!f.table.armed && ![f validateMenuItem:drag]);
        CHECK(f.table.numberOfSelectedRows==4 && !f.buttons[@"Share…"].enabled);
        [f perform:f.buttons[@"Downloads"]];
        CHECK(!f.rows.count && !f.buttons[@"Up"].enabled);
        [f perform:f.buttons[@"Back"]];
        CHECK(f.rows.count == 4 && f.window.firstResponder == f.table);
        CHECK(!f.window.visible);
        NSMenu *tabs = [NSApp.mainMenu itemWithTitle:@"Tabs"].submenu;
        NSMenuItem *create = [tabs itemWithTitle:@"New Tab"], *close = [tabs itemWithTitle:@"Close Tab"];
        NSMenuItem *next = [tabs itemWithTitle:@"Next Tab"], *prev = [tabs itemWithTitle:@"Previous Tab"];
        CHECK([create.keyEquivalent isEqual:@"t"] && [close.keyEquivalent isEqual:@"w"]);
        CHECK(create.keyEquivalentModifierMask == NSEventModifierFlagCommand);
        CHECK([next.keyEquivalent isEqual:@"]"] && [prev.keyEquivalent isEqual:@"["]);
        CHECK(next.keyEquivalentModifierMask == (NSEventModifierFlagCommand | NSEventModifierFlagShift));
        CHECK(prev.keyEquivalentModifierMask == next.keyEquivalentModifierMask);
        CHECK(f.switcher.accessibilityLabel.length && f.switcher.accessibilityHelp.length);
        CHECK(![f validateMenuItem:next] && !f.buttons[@"Close Tab"].enabled);
        CHECK([f navigate:items historyIndex:-1] && f.table.numberOfSelectedRows == 2);
        Batch *saved = [f.rows objectsAtIndexes:f.table.selectedRowIndexes];
        CHECK([NSApp sendAction:create.action to:create.target from:create]);
        CHECK(f.tabs.count == 2 && !f.folder && !f.rows.count && !f.buttons[@"Share…"].enabled);
        [f perform:f.buttons[@"Downloads"]];
        CHECK(!f.buttons[@"Back"].enabled && f.active.history.count == 1);
        [f tabCommand:next];
        CHECK(f.tabIndex == 0 && f.buttons[@"Back"].enabled && f.window.firstResponder == f.table);
        CHECK([[f.rows objectsAtIndexes:f.table.selectedRowIndexes] isEqual:saved]);
        CHECK([f.announcement containsString:@"Tab 1 of 2"]);
        [f tabCommand:prev];
        CHECK(f.tabIndex == 1 && [f.location.stringValue isEqual:@"Downloads"]);
        f.busy = YES;
        [f tabCommand:close];
        CHECK(![f validateMenuItem:create] && f.tabs.count == 2);
        f.busy = NO;
        f.preview = f.window; // Sentinel only; never open a preview.
        [f tabCommand:prev];
        CHECK(f.tabIndex == 1);
        f.preview = nil;
        CHECK([@"changed" writeToURL:items.firstObject atomically:NO encoding:NSUTF8StringEncoding error:nil]);
        [f.switcher selectItemAtIndex:0];
        CHECK([f.switcher sendAction:f.switcher.action to:f.switcher.target]);
        CHECK(!f.table.numberOfSelectedRows && !f.buttons[@"Share…"].enabled && f.rows.count == 4);
        CHECK([f.announcement containsString:@"Selection changed"]);
        [f tabCommand:close];
        CHECK(f.tabs.count == 1 && [f.location.stringValue isEqual:@"Downloads"]);
        for (NSUInteger i = 0; i < TabLimit; i++) [f tabCommand:create];
        CHECK(f.tabs.count == TabLimit && ![f validateMenuItem:create] && !f.buttons[@"New Tab"].enabled);
        for (NSUInteger i = 1; i < TabLimit; i++) [f tabCommand:close];
        CHECK(f.tabs.count == 1 && f.tabIndex == 0 && [f.location.stringValue isEqual:@"Downloads"]);
        [f tabCommand:create];
        [f perform:f.buttons[@"Projects"]];
        [f enterFolder:nil];
        [f tabCommand:prev];
        CHECK(chmod(folder.path.fileSystemRepresentation, 0) == 0);
        [f tabCommand:next];
        CHECK(!f.folder && !f.rows.count && !f.active.history.count && !f.table.numberOfSelectedRows);
        CHECK(!f.buttons[@"Back"].enabled && [f.announcement containsString:@"unavailable"]);
        CHECK(chmod(folder.path.fileSystemRepresentation, 0700) == 0);
        [f perform:f.buttons[@"Projects"]];
        [f enterFolder:nil];
        CHECK(f.rows.count == 4);
        CHECK([f navigate:items historyIndex:-1]);
        indexes = f.table.selectedRowIndexes;
        [f armDrag:[f.rows objectsAtIndexes:indexes]];
        CHECK(f.table.armed && chmod(items.firstObject.path.fileSystemRepresentation, 0) == 0);
        CHECK(!writeDrag(indexes) && !f.table.armed && !board.pasteboardItems);
        CHECK(chmod(items.firstObject.path.fileSystemRepresentation, 0600) == 0);
        CHECK([f navigate:items historyIndex:-1]);
        indexes = f.table.selectedRowIndexes;
        [f armDrag:[f.rows objectsAtIndexes:indexes]];
        CHECK(f.table.armed);
        NSString *flag = [home stringByAppendingString:@"/.local/share/workstation/features/files.off"];
        CHECK([NSFileManager.defaultManager createFileAtPath:flag contents:nil attributes:nil]);
        CHECK(!writeDrag(indexes) && !board.pasteboardItems);
        [f tabCommand:prev];
        [f tabCommand:next];
        CHECK(!f.folder && !f.rows.count && !f.active.history.count && !f.buttons[@"Refresh"].enabled);
        CHECK(!f.buttons[@"Enter"].enabled && !f.buttons[@"Quick Look…"].enabled);
        CHECK([f.announcement containsString:@"unavailable"] && ![f.switcher.title containsString:@"Studio"]);
        CHECK(!f.window.visible && !f.window.attachedSheet);
        [f.window close];
        puts("Offscreen AppKit navigation, independent tabs, revocation, inbound drop, reviewed drag, accessibility labels and layout passed");
    }
    return 0;
}
