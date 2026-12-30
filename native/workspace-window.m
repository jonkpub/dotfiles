#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <stdio.h>
#include <unistd.h>
#include "../core/traversal_guard.h"

// Row fields: HOME-relative path, Blood file_version, kind.
typedef NSArray<NSString *> Row;
static NSString *home, *core;

static NSString *pathOf(Row *row) {
    return [home stringByAppendingFormat:@"/%@", row[0]];
}

static NSString *filePath(NSURL *url) {
    if (!url) return nil;
    NSURLComponents *c = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    if (!url.isFileURL || url.baseURL || c.host.length || c.user || c.password ||
        c.port || c.query || c.fragment || ![c.path hasPrefix:@"/"] ||
        [c.percentEncodedPath.lowercaseString containsString:@"%2f"]) return nil;
    if ([c.path hasSuffix:@"/"] && ![c.path hasSuffix:@"//"])
        return [c.path substringToIndex:c.path.length-1];
    return c.path;
}

// Metadata only, including ancestors. Never ask AppKit for icons or thumbnails.
static BOOL local(NSString *path, BOOL folder) {
    NSString *prefix = [home stringByAppendingString:@"/"];
    if (![path hasPrefix:prefix] || [path rangeOfCharacterFromSet:
        NSCharacterSet.controlCharacterSet].location != NSNotFound) return NO;
    NSArray *parts = [[path substringFromIndex:prefix.length] componentsSeparatedByString:@"/"];
    if (![@[@"Projects", @"Downloads"] containsObject:parts.firstObject]) return NO;
    NSString *cursor = home;
    struct stat st;
    struct statfs volume;
    if (lstat(home.fileSystemRepresentation, &st) || !S_ISDIR(st.st_mode) ||
        statfs(home.fileSystemRepresentation, &volume) || !(volume.f_flags & MNT_LOCAL)) return NO;
    dev_t device = st.st_dev;
    for (NSString *part in parts) {
        if (!part.length || [part hasPrefix:@"."]) return NO;
        cursor = [cursor stringByAppendingPathComponent:part];
        const char *p = cursor.fileSystemRepresentation;
        BOOL dir = folder || cursor.length < path.length;
        if (!p || lstat(p, &st) || st.st_dev != device || (st.st_flags & SF_DATALESS) ||
            (dir ? !S_ISDIR(st.st_mode) : (!S_ISREG(st.st_mode) || st.st_nlink != 1)) ||
            access(p, dir ? R_OK | X_OK : R_OK)) return NO;
    }
    return YES;
}

static NSArray<Row *> *policy(NSString *path, BOOL list) {
    // NSTask and directory enumeration can return different Unicode forms.
    path = path.precomposedStringWithCanonicalMapping;
    if (!local(path, YES) && (list || !local(path, NO))) return nil;
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:core isDirectory:NO];
    task.arguments = @[@"window-rows", list ? @"list" : @"item", path];
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (![task launchAndReturnError:nil]) return nil;
    NSData *bytes = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    if (task.terminationStatus) return nil;
    NSString *text = [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding];
    NSMutableArray<Row *> *rows = [NSMutableArray array];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        if (!line.length) continue;
        Row *row = [line.precomposedStringWithCanonicalMapping componentsSeparatedByString:@"\t"];
        if (row.count != 3 || row[1].length != 20 ||
            ![@[@"File", @"Folder"] containsObject:row[2]]) return nil;
        NSString *item = pathOf(row);
        if (!rows.count ? ![item isEqual:path] :
            (!list || ![item.stringByDeletingLastPathComponent isEqual:path])) return nil;
        if (local(item, [row[2] isEqual:@"Folder"])) [rows addObject:row];
        else if (!rows.count) return nil;
    }
    return rows.count ? rows : nil;
}

enum { BatchLimit = 8, HistoryLimit = 32 };
typedef NSArray<Row *> Batch;

// Open events and drops select one folder or a single batch in one folder.
// Match the exact metadata stamps again in the parent listing.
static Batch *selection(NSArray<NSURL *> *urls, Batch **selected) {
    if (!urls.count || urls.count > BatchLimit) return nil;
    NSMutableArray *targets = [NSMutableArray array];
    NSString *folder = nil;
    for (NSURL *url in urls) {
        Row *row = policy(filePath(url), NO).firstObject;
        if (!row || [targets containsObject:row]) return nil;
        NSString *path = pathOf(row);
        if ([row[2] isEqual:@"Folder"]) {
            if (urls.count != 1) return nil;
            Batch *page = policy(path, YES);
            *selected = @[];
            return [page.firstObject isEqual:row] ? page : nil;
        }
        NSString *parent = path.stringByDeletingLastPathComponent;
        if (folder && ![folder isEqual:parent]) return nil;
        folder = parent;
        [targets addObject:row];
    }
    Batch *page = policy(folder, YES);
    for (Row *row in targets) if (![page containsObject:row]) return nil;
    *selected = targets;
    return page;
}

// No partial handoff. Compare all displayed versions again after review.
static NSArray<NSURL *> *actionURLs(NSString *action, Batch *rows) {
    if (![@[@"look", @"share", @"drag"] containsObject:action] ||
        !rows.count || rows.count > BatchLimit) return nil;
    NSMutableArray *urls = [NSMutableArray array];
    NSString *folder = rows.firstObject[0].stringByDeletingLastPathComponent;
    for (Row *row in rows) {
        if (![row[2] isEqual:@"File"] || ![row[0].stringByDeletingLastPathComponent isEqual:folder] ||
            ![policy(pathOf(row), NO).firstObject isEqual:row]) return nil;
        NSURL *url = [NSURL fileURLWithPath:pathOf(row) isDirectory:NO];
        if ([urls containsObject:url]) return nil;
        [urls addObject:url];
    }
    return urls;
}

static NSArray<NSURL *> *dropURLs(id<NSDraggingInfo> info) {
    if (info.draggingSource) return nil;
    NSArray<NSPasteboardItem *> *items = info.draggingPasteboard.pasteboardItems;
    if (!items.count || items.count > BatchLimit || !(info.draggingSourceOperationMask & NSDragOperationCopy))
        return nil;
    NSMutableArray *urls = [NSMutableArray array];
    for (NSPasteboardItem *item in items) {
        NSString *s = [item stringForType:NSPasteboardTypeFileURL];
        NSURL *url = s ? [NSURL URLWithString:s] : nil;
        if (!filePath(url)) return nil;
        [urls addObject:url];
    }
    return urls;
}

@interface FileTable : NSTableView
@property (weak) NSButton *enter, *look, *drag;
@property Batch *armed;
@end
@implementation FileTable
- (void)keyDown:(NSEvent *)event {
    if (event.keyCode == 53 && self.armed) {
        [self.drag performClick:self];
        return;
    }
    if (!(event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask)) {
        if ([event.characters isEqual:@" "]) { [self.look performClick:self]; return; }
        if ([event.characters isEqual:@"\r"]) { [self.enter performClick:self]; return; }
    }
    [super keyDown:event];
}
@end

enum { TabLimit = 8 };
@interface FileTab : NSObject
@property NSMutableArray<NSString *> *history;
@property NSInteger cursor;
@property Batch *selection;
@end
@implementation FileTab
- (instancetype)init {
    if ((self = [super init])) {
        _history = [NSMutableArray array];
        _cursor = -1;
    }
    return self;
}
- (NSString *)folder { return self.cursor < 0 ? nil : self.history[self.cursor]; }
@end

@interface Files : NSObject <NSApplicationDelegate, NSMenuItemValidation, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate>
@property NSWindow *window, *preview;
@property QLPreviewView *previewView;
@property FileTable *table;
@property NSTextField *status, *location, *position;
@property NSButton *previous, *next;
@property NSSharingServicePicker *picker;
@property Batch *rows, *reviewed;
@property NSDate *dragDeadline;
@property NSMutableArray<FileTab *> *tabs;
@property NSPopUpButton *switcher;
@property NSUInteger tabIndex;
@property BOOL busy;
@property NSURL *initial;
@property NSInteger index;
@property NSMutableDictionary<NSString *, NSButton *> *buttons;
@end

@implementation Files
- (NSInteger)numberOfRowsInTableView:(NSTableView *)view { return self.rows.count; }
- (id)tableView:(NSTableView *)view objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)i {
    Row *row = self.rows[i];
    return [column.identifier isEqual:@"Name"] ? row[0].lastPathComponent : row[2];
}
- (NSView *)tableView:(NSTableView *)view viewForTableColumn:(NSTableColumn *)column row:(NSInteger)i {
    NSTextField *field = [view makeViewWithIdentifier:column.identifier owner:self];
    if (!field) {
        field = [NSTextField labelWithString:@""];
        field.identifier = column.identifier;
        field.lineBreakMode = NSLineBreakByTruncatingMiddle;
        field.accessibilityLabel = column.title;
    }
    field.stringValue = [self tableView:view objectValueForTableColumn:column row:i];
    return field;
}
- (void)announce:(NSString *)text {
    NSAccessibilityPostNotificationWithUserInfo(self.preview ?: self.window, NSAccessibilityAnnouncementRequestedNotification,
        @{NSAccessibilityAnnouncementKey:text, NSAccessibilityPriorityKey:@(NSAccessibilityPriorityMedium)});
}
- (void)presentWindow { [self.window makeKeyAndOrderFront:nil]; }
- (void)denied {
    [self.table deselectAll:nil];
    self.status.stringValue = @"Unavailable or changed. Refresh, then select one folder or 1–8 local files.";
    [self announce:self.status.stringValue];
}
- (void)tableViewSelectionDidChange:(NSNotification *)note { [self updateSelection]; }
- (void)updateSelection {
    self.table.armed = nil;
    NSIndexSet *indexes = self.table.selectedRowIndexes;
    NSUInteger n = indexes.count;
    BOOL valid = n && n <= BatchLimit && indexes.lastIndex < self.rows.count;
    BOOL folder = valid && n == 1 && [self.rows[indexes.firstIndex][2] isEqual:@"Folder"];
    if (valid) for (Row *row in [self.rows objectsAtIndexes:indexes])
        if (![row[2] isEqual:@"File"]) valid = NO;
    self.buttons[@"Enter"].enabled = folder;
    self.buttons[@"Quick Look…"].enabled = self.buttons[@"Share…"].enabled = self.buttons[@"Drag…"].enabled = valid;
    NSString *hint = valid ? @"Space: review Quick Look   ·   ⌘S: review sharing   ·   ⌘D: review drag" :
        folder ? @"Return: enter folder" : @"Select one folder or 1–8 files. Shift–Arrow extends selection.";
    self.status.stringValue = [NSString stringWithFormat:@"%lu selected   ·   %@", (unsigned long)n, hint];
    if (n > 1) [self announce:self.status.stringValue];
}

- (void)windowDidResignKey:(NSNotification *)note {
    if (self.table.armed) [self updateSelection];
}
- (void)armDrag:(Batch *)batch {
    if (!batch.count || batch.count > BatchLimit || self.table.numberOfSelectedRows != (NSInteger)batch.count ||
        ![[self.rows objectsAtIndexes:self.table.selectedRowIndexes] isEqual:batch] ||
        !actionURLs(@"drag", batch)) { [self denied]; return; }
    self.table.armed = batch;
    self.dragDeadline = [NSDate dateWithTimeIntervalSinceNow:30];
    self.status.stringValue = @"Drag the selected rows out once within 30 seconds. Esc or ⌘D cancels.";
    [self announce:self.status.stringValue];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (self.table.armed == batch) [self updateSelection];
    });
}

// Use the single-image callback: per-row writers could export a partial batch.
- (BOOL)tableView:(NSTableView *)table writeRowsWithIndexes:(NSIndexSet *)indexes
    toPasteboard:(NSPasteboard *)board {
    Batch *batch = self.table.armed;
    if (!batch) return NO;
    [self updateSelection]; // Consume approval even on refusal or a cancelled drag.
    if (self.blocked || table != self.table || ![board.name isEqual:NSPasteboardNameDrag] ||
        ![indexes isEqual:table.selectedRowIndexes] || indexes.lastIndex >= self.rows.count ||
        ![[self.rows objectsAtIndexes:indexes] isEqual:batch]) return NO;
    NSArray *urls = actionURLs(@"drag", batch);
    if (!urls) { [self denied]; return NO; }
    NSMutableArray *items = [NSMutableArray array];
    for (NSURL *url in urls) {
        NSPasteboardItem *item = [NSPasteboardItem new];
        if (![item setString:url.absoluteString forType:NSPasteboardTypeFileURL]) return NO;
        [items addObject:item];
    }
    return self.dragDeadline.timeIntervalSinceNow > 0 && [board writeObjects:items];
}

- (FileTab *)active { return self.tabs[self.tabIndex]; }
- (NSString *)folder { return self.active.folder; }
- (BOOL)blocked { return self.busy || self.preview || self.window.attachedSheet; }
- (void)updateTabs {
    [self.switcher removeAllItems];
    NSUInteger i = 0;
    for (FileTab *tab in self.tabs) {
        NSString *name = tab.folder.lastPathComponent ?: @"Choose location";
        [self.switcher addItemWithTitle:[NSString stringWithFormat:@"%lu · %@", (unsigned long)++i, name]];
    }
    [self.switcher selectItemAtIndex:self.tabIndex];
    self.buttons[@"New Tab"].enabled = self.tabs.count < TabLimit;
    self.buttons[@"Close Tab"].enabled = self.tabs.count > 1;
}
- (void)switchTo:(NSUInteger)index closing:(BOOL)closing {
    if (self.blocked || index >= self.tabs.count || index == self.tabIndex) {
        [self.switcher selectItemAtIndex:self.tabIndex];
        return;
    }
    self.busy = YES;
    FileTab *target = self.tabs[index];
    if (closing) [self.tabs removeObjectAtIndex:self.tabIndex];
    else {
        NSIndexSet *indexes = self.table.selectedRowIndexes;
        self.active.selection = indexes.count <= BatchLimit ? [self.rows objectsAtIndexes:indexes] : nil;
    }
    self.tabIndex = [self.tabs indexOfObjectIdenticalTo:target];
    // Reload through Blood. Never reuse a saved listing or partially restore a batch.
    Batch *page = target.folder ? policy(target.folder, YES) : nil;
    if (![page.firstObject[2] isEqual:@"Folder"]) page = nil;
    BOOL revoked = target.folder && !page;
    if (revoked) self.tabs[self.tabIndex] = [FileTab new];
    BOOL changed = NO;
    for (Row *row in target.selection) if (![page containsObject:row]) { changed = YES; break; }
    [self display:page targets:changed ? nil : target.selection previous:nil restoring:YES];
    target.selection = nil;
    if (revoked || changed) {
        self.status.stringValue = revoked ? @"Folder unavailable. Choose a location." :
            @"Selection changed. Select the items again.";
        [self announce:self.status.stringValue];
    }
    self.busy = NO;
}
- (void)chooseTab:(NSPopUpButton *)sender {
    [self switchTo:sender.indexOfSelectedItem closing:NO];
}
- (void)tabCommand:(id)sender {
    if (self.blocked) return;
    NSUInteger count = self.tabs.count;
    NSString *name = [sender title];
    if ([name isEqual:@"New Tab"]) {
        if (count >= TabLimit) return;
        [self.tabs addObject:[FileTab new]];
        [self switchTo:count closing:NO];
    } else if ([name isEqual:@"Close Tab"]) {
        if (count > 1) [self switchTo:(self.tabIndex+1 < count ? self.tabIndex+1 : self.tabIndex-1) closing:YES];
        else [self.window performClose:nil];
    } else {
        NSUInteger offset = [name isEqual:@"Next Tab"] ? 1 : count-1;
        [self switchTo:(self.tabIndex+offset)%count closing:NO];
    }
}
- (BOOL)navigate:(NSArray<NSURL *> *)urls historyIndex:(NSInteger)destination {
    if (self.blocked) return NO;
    self.busy = YES;
    NSString *old = self.folder;
    FileTab *tab = self.active;
    Batch *targets = nil;
    Batch *page = selection(urls, &targets);
    if (!page) { self.busy = NO; [self denied]; return NO; }
    NSString *folder = pathOf(page.firstObject);
    if (destination >= 0) tab.cursor = destination;
    else if (![folder isEqual:self.folder]) {
        while ((NSInteger)tab.history.count > tab.cursor+1) [tab.history removeLastObject];
        [tab.history addObject:folder];
        if (tab.history.count > HistoryLimit) [tab.history removeObjectAtIndex:0];
        tab.cursor = tab.history.count-1;
    }
    [self display:page targets:targets previous:old restoring:NO];
    self.busy = NO;
    return YES;
}
- (void)display:(Batch *)page targets:(Batch *)targets previous:(NSString *)old restoring:(BOOL)restoring {
    FileTab *tab = self.active;
    [self updateTabs];
    self.buttons[@"Back"].enabled = tab.cursor > 0;
    self.buttons[@"Forward"].enabled = tab.cursor+1 < (NSInteger)tab.history.count;
    self.buttons[@"Up"].enabled = page && ![self.folder.stringByDeletingLastPathComponent isEqual:home];
    self.buttons[@"Refresh"].enabled = page != nil;
    self.rows = !page ? @[] : [[page subarrayWithRange:NSMakeRange(1, page.count-1)]
        sortedArrayUsingComparator:^NSComparisonResult(Row *a, Row *b) {
            return [a[0] localizedStandardCompare:b[0]];
        }];
    self.location.stringValue = page.firstObject[0] ?: @"⌘1 Projects   ·   ⌘2 Downloads";
    self.table.accessibilityLabel = [@"Files in " stringByAppendingString:self.location.stringValue];
    [self.table deselectAll:nil];
    [self.table reloadData];
    NSMutableIndexSet *indexes = [NSMutableIndexSet indexSet];
    for (Row *row in targets) [indexes addIndex:[self.rows indexOfObject:row]];
    if (!restoring && !indexes.count && self.rows.count) {
        NSUInteger child = [self.rows indexOfObjectPassingTest:^BOOL(Row *row, NSUInteger i, BOOL *stop) {
            (void)i; (void)stop;
            return [pathOf(row) isEqual:old];
        }];
        [indexes addIndex:child == NSNotFound ? 0 : child];
    }
    if (indexes.count) {
        [self.table selectRowIndexes:indexes byExtendingSelection:NO];
        [self.table scrollRowToVisible:indexes.firstIndex];
    }
    [self updateSelection];
    [self.window makeFirstResponder:self.table];
    [self presentWindow];
    [self announce:[NSString stringWithFormat:@"Tab %lu of %lu, %@, %lu items, %lu selected",
        (unsigned long)self.tabIndex+1, (unsigned long)self.tabs.count, self.location.stringValue,
        (unsigned long)self.rows.count, (unsigned long)indexes.count]];
}
- (void)application:(NSApplication *)app openURLs:(NSArray<NSURL *> *)urls {
    [self navigate:urls historyIndex:-1];
}
- (NSDragOperation)tableView:(NSTableView *)view validateDrop:(id<NSDraggingInfo>)info
    proposedRow:(NSInteger)i proposedDropOperation:(NSTableViewDropOperation)op {
    [view setDropRow:-1 dropOperation:NSTableViewDropOn];
    return dropURLs(info) ? NSDragOperationCopy : NSDragOperationNone;
}
- (BOOL)tableView:(NSTableView *)view acceptDrop:(id<NSDraggingInfo>)info
    row:(NSInteger)i dropOperation:(NSTableViewDropOperation)op {
    return [self navigate:dropURLs(info) historyIndex:-1];
}

// Quick Look gets one URL at a time, only after review and explicit navigation.
- (void)closePreview:(id)sender {
    [self.window endSheet:self.preview];
    self.previewView = nil;
    self.preview = nil;
    self.reviewed = nil;
}
- (void)step:(NSButton *)sender {
    NSInteger i = self.index + (sender == self.next ? 1 : -1);
    if (i < 0 || i >= (NSInteger)self.reviewed.count) return;
    NSArray *urls = actionURLs(@"look", self.reviewed);
    if (!urls) { [self closePreview:nil]; [self denied]; return; }
    self.index = i;
    self.previous.enabled = i > 0;
    self.next.enabled = i+1 < (NSInteger)urls.count;
    self.position.stringValue = [NSString stringWithFormat:@"%ld of %lu — %@", (long)i+1,
        (unsigned long)urls.count, self.reviewed[i][0].lastPathComponent];
    self.previewView.previewItem = urls[i];
    [self announce:self.position.stringValue];
}
- (void)previewFiles:(Batch *)batch {
    self.reviewed = batch;
    self.preview = [[NSPanel alloc] initWithContentRect:NSMakeRect(0,0,660,430)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    self.preview.title = @"Quick Look";
    self.preview.releasedWhenClosed = NO;
    QLPreviewView *view = [[QLPreviewView alloc] initWithFrame:NSMakeRect(0,50,660,380)
        style:QLPreviewViewStyleNormal];
    self.previewView = view;
    view.autostarts = NO;
    [self.preview.contentView addSubview:view];
    self.previous = [NSButton buttonWithTitle:@"Previous" target:self action:@selector(step:)];
    self.next = [NSButton buttonWithTitle:@"Next" target:self action:@selector(step:)];
    self.previous.keyEquivalentModifierMask = self.next.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    self.previous.accessibilityHelp = @"Command left bracket";
    self.next.accessibilityHelp = @"Command right bracket";
    self.previous.keyEquivalent = @"[";
    self.next.keyEquivalent = @"]";
    NSButton *done = [NSButton buttonWithTitle:@"Done" target:self action:@selector(closePreview:)];
    done.keyEquivalent = @"\e";
    done.keyEquivalentModifierMask = 0;
    self.preview.initialFirstResponder = done;
    self.position = [NSTextField labelWithString:@""];
    self.position.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [self.position.widthAnchor constraintEqualToConstant:344].active = YES;
    NSStackView *bar = [NSStackView stackViewWithViews:@[self.previous,self.next,self.position,done]];
    bar.frame = NSMakeRect(12,8,636,34);
    [self.preview.contentView addSubview:bar];
    [self.window beginSheet:self.preview completionHandler:^(NSModalResponse response) {
        (void)response;
        [view close];
        [self.window makeFirstResponder:self.table];
    }];
    self.index = -1;
    [self step:self.next];
}
- (void)review:(NSButton *)button {
    BOOL drag = button == self.buttons[@"Drag…"];
    BOOL share = button == self.buttons[@"Share…"];
    NSString *action = drag ? @"drag" : share ? @"share" : @"look";
    NSIndexSet *indexes = self.table.selectedRowIndexes;
    if (!indexes.count || indexes.count > BatchLimit) { [self denied]; return; }
    Batch *batch = [self.rows objectsAtIndexes:indexes];
    self.busy = YES;
    if (!actionURLs(action, batch)) { self.busy = NO; [self denied]; return; }
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"Review %@ (%lu)", drag ? @"drag" : share ? @"sharing" : @"Quick Look",
        (unsigned long)batch.count];
    alert.informativeText = drag ?
        @"Other apps can access the files as soon as a copy-only drag starts, even if you cancel." :
        share ? @"Choose a sharing service for all listed files." :
        @"Preview the first file, then use Next or Previous to move through the list.";
    NSMutableArray *names = [NSMutableArray array];
    for (Row *row in batch) [names addObject:row[0]];
    NSScrollView *list = [[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,420,140)];
    list.hasVerticalScroller = YES;
    NSTextView *text = [[NSTextView alloc] initWithFrame:list.contentView.bounds];
    text.verticallyResizable = YES;
    text.textContainer.widthTracksTextView = YES;
    text.autoresizingMask = NSViewWidthSizable;
    text.string = [names componentsJoinedByString:@"\n"];
    text.editable = NO;
    if (drag) text.selectable = NO;
    text.accessibilityLabel = @"Selected file paths";
    list.documentView = text;
    alert.accessoryView = list;
    [alert addButtonWithTitle:@"Cancel"];
    NSButton *confirm = [alert addButtonWithTitle:drag ? @"Allow One Drag" : share ? @"Choose Service…" : @"Preview"];
    confirm.keyEquivalent = @"\r";
    confirm.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    alert.informativeText = [alert.informativeText stringByAppendingString:@" Command–Return confirms."];
    alert.window.initialFirstResponder = text;
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        [self.window makeFirstResponder:self.table];
        if (response != NSAlertSecondButtonReturn) { self.busy = NO; return; }
        if (drag) { self.busy = NO; [self armDrag:batch]; return; }
        if (!share) { [self previewFiles:batch]; self.busy = NO; return; }
        NSArray *urls = actionURLs(action, batch);
        self.busy = NO;
        if (!urls) { [self denied]; return; }
        self.picker = [[NSSharingServicePicker alloc] initWithItems:urls];
        [self.picker showRelativeToRect:button.bounds ofView:button preferredEdge:NSMaxYEdge];
    }];
}
- (void)perform:(NSButton *)button {
    if (!button.enabled || self.blocked) return;
    if (self.table.armed) {
        [self updateSelection];
        if (button == self.buttons[@"Drag…"]) { [self announce:@"Drag cancelled."]; return; }
    }
    FileTab *tab = self.active;
    NSString *name = button.title;
    NSString *path = nil;
    NSInteger destination = -1;
    if ([name isEqual:@"Projects"] || [name isEqual:@"Downloads"])
        path = [home stringByAppendingPathComponent:name];
    else if ([name isEqual:@"Up"]) path = self.folder.stringByDeletingLastPathComponent;
    else if ([name isEqual:@"Refresh"]) path = self.folder;
    else if ([name isEqual:@"Back"] || [name isEqual:@"Forward"]) {
        destination = tab.cursor + ([name isEqual:@"Back"] ? -1 : 1);
        if (destination < 0 || destination >= (NSInteger)tab.history.count) return;
        path = tab.history[destination];
    } else if ([name isEqual:@"Enter"]) {
        if (self.table.numberOfSelectedRows != 1) return;
        Row *row = self.rows[self.table.selectedRow];
        if (![row[2] isEqual:@"Folder"]) return;
        path = pathOf(row);
    } else if (button == self.buttons[@"Drag…"] || button == self.buttons[@"Share…"] || button == self.buttons[@"Quick Look…"]) {
        [self review:button];
        return;
    }
    if (path) [self navigate:@[[NSURL fileURLWithPath:path isDirectory:YES]] historyIndex:destination];
}
- (void)enterFolder:(id)sender { [self perform:self.buttons[@"Enter"]]; }
- (void)focusTable:(id)sender { [self.window makeFirstResponder:self.table]; }
- (void)menuCommand:(NSMenuItem *)item { [self perform:self.buttons[item.title]]; }
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (self.blocked) return NO;
    if (item.action == @selector(tabCommand:)) {
        if ([item.title isEqual:@"New Tab"]) return self.tabs.count < TabLimit;
        return self.tabs.count > 1 || [item.title isEqual:@"Close Tab"];
    }
    return (item.action != @selector(menuCommand:) || self.buttons[item.title].enabled);
}
- (void)applicationWillFinishLaunching:(NSNotification *)note {
    self.buttons = [NSMutableDictionary dictionary];
    NSMenu *main = [NSMenu new];
    NSMenuItem *app = [main addItemWithTitle:@"Workspace Files" action:nil keyEquivalent:@""];
    app.submenu = [NSMenu new];

    self.tabs = [NSMutableArray arrayWithObject:[FileTab new]];
    self.switcher = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.switcher.target = self;
    self.switcher.action = @selector(chooseTab:);
    self.switcher.accessibilityLabel = @"Active tab";
    self.switcher.accessibilityHelp = @"Command Shift right or left bracket switches tabs.";
    [self.switcher.widthAnchor constraintEqualToConstant:160].active = YES;
    NSStackView *locations = [NSStackView stackViewWithViews:@[self.switcher]];
    NSMenuItem *tabs = [main addItemWithTitle:@"Tabs" action:nil keyEquivalent:@""];
    tabs.submenu = [[NSMenu alloc] initWithTitle:@"Tabs"];
    NSDictionary *shortcuts = @{@"New Tab":@"t", @"Close Tab":@"w", @"Next Tab":@"]", @"Previous Tab":@"["};
    NSView *prior = self.switcher;
    for (NSString *name in @[@"New Tab", @"Close Tab", @"Previous Tab", @"Next Tab"]) {
        NSMenuItem *item = [tabs.submenu addItemWithTitle:name action:@selector(tabCommand:) keyEquivalent:shortcuts[name]];
        item.target = self;
        if ([name isEqual:@"New Tab"] || [name isEqual:@"Close Tab"]) {
            NSButton *button = [NSButton buttonWithTitle:name target:self action:@selector(tabCommand:)];
            self.buttons[name] = button;
            [locations addArrangedSubview:button];
            prior.nextKeyView = button;
            prior = button;
        } else item.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    }
    [self updateTabs];
    [app.submenu addItemWithTitle:@"Quit Workspace Files" action:@selector(terminate:) keyEquivalent:@"q"];
    NSMenuItem *go = [main addItemWithTitle:@"Go" action:nil keyEquivalent:@""];
    go.submenu = [[NSMenu alloc] initWithTitle:@"Go"];
    NSMenuItem *focus = [go.submenu addItemWithTitle:@"Focus Files" action:@selector(focusTable:) keyEquivalent:@"l"];
    focus.target = self;
    [go.submenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    NSApp.mainMenu = main;
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,760,480)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    self.window.releasedWhenClosed = NO;
    self.window.delegate = self;
    self.window.restorable = NO;
    self.window.title = @"Workspace Files";
    self.window.contentMinSize = NSMakeSize(700,320);
    [self.window center];
    NSStackView *bar = [NSStackView stackViewWithViews:@[]];
    NSStackView *actions = [NSStackView stackViewWithViews:@[]];
    NSDictionary *keys = @{@"Projects":@"1", @"Downloads":@"2", @"Back":@"[", @"Forward":@"]",
        @"Up":@"\uF700", @"Refresh":@"r", @"Enter":@"\uF701", @"Quick Look…":@"y", @"Share…":@"s", @"Drag…":@"d"};
    NSView *last = nil;
    for (NSString *name in @[@"Projects",@"Downloads",@"Back",@"Forward",@"Up",@"Refresh",
                              @"Enter",@"Quick Look…",@"Share…",@"Drag…"]) {
        NSButton *b = [NSButton buttonWithTitle:name target:self action:@selector(perform:)];
        b.enabled = [name isEqual:@"Projects"] || [name isEqual:@"Downloads"];
        self.buttons[name] = b;
        NSMenuItem *item = [go.submenu addItemWithTitle:name action:@selector(menuCommand:) keyEquivalent:keys[name]];
        item.target = self;
        BOOL bottom = [@[@"Enter",@"Quick Look…",@"Share…",@"Drag…"] containsObject:name];
        [(bottom ? actions : bar) addArrangedSubview:b];
        if ([name isEqual:@"Enter"]) last = nil;
        last.nextKeyView = b;
        last = b;
    }
    FileTable *table = [FileTable new];
    self.table = table;
    table.autoresizingMask = NSViewWidthSizable;
    table.enter = self.buttons[@"Enter"];
    table.drag = self.buttons[@"Drag…"];
    table.drag.accessibilityHelp = @"Review one copy-only drag. Press again to cancel.";
    table.look = self.buttons[@"Quick Look…"];
    table.accessibilityLabel = @"Files and folders";
    table.accessibilityHelp = @"Shift and arrow keys select a range. Command A selects all. Return enters a folder. Space reviews Quick Look. Command S reviews sharing. Command D reviews or cancels a drag.";
    table.delegate = self;
    table.dataSource = self;
    table.allowsMultipleSelection = YES;
    table.usesAlternatingRowBackgroundColors = YES;
    table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    table.target = self;
    table.doubleAction = @selector(enterFolder:);
    [table setDraggingSourceOperationMask:NSDragOperationNone forLocal:YES];
    [table setDraggingSourceOperationMask:NSDragOperationCopy forLocal:NO];
    [table registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    for (NSString *name in @[@"Name",@"Kind"]) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:name];
        column.title = name;
        column.width = [name isEqual:@"Name"] ? 530 : 110;
        column.editable = NO;
        [table addTableColumn:column];
    }
    NSScrollView *scroll = [NSScrollView new];
    scroll.documentView = table;
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    scroll.autohidesScrollers = YES;
    self.location = [NSTextField labelWithString:@"⌘1 Projects   ·   ⌘2 Downloads   ·   ⌘L Focus files"];
    self.location.accessibilityLabel = @"Location";
    self.location.lineBreakMode = NSLineBreakByTruncatingMiddle;
    self.status = [NSTextField labelWithString:@"Choose a folder or drop up to eight files from one folder."];
    self.status.accessibilityLabel = @"Selection";
    self.status.textColor = NSColor.secondaryLabelColor;
    self.status.lineBreakMode = NSLineBreakByTruncatingTail;
    [locations addArrangedSubview:self.location];
    [self.location setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *stack = [NSStackView stackViewWithViews:@[bar,locations,scroll,self.status,actions]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.edgeInsets = NSEdgeInsetsMake(12,12,12,12);
    stack.detachesHiddenViews = NO;
    NSView *content = self.window.contentView;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:stack];
    [scroll setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationVertical];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [scroll.widthAnchor constraintEqualToAnchor:stack.widthAnchor constant:-24],
        [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:100],
        [locations.widthAnchor constraintEqualToAnchor:scroll.widthAnchor],
        [self.status.widthAnchor constraintEqualToAnchor:scroll.widthAnchor]
    ]];
    self.buttons[@"Refresh"].nextKeyView = self.switcher;
    prior.nextKeyView = table;
    table.nextKeyView = self.buttons[@"Enter"];
    last.nextKeyView = self.buttons[@"Projects"];
    self.window.initialFirstResponder = table;
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    if (self.initial && !self.folder) [self navigate:@[self.initial] historyIndex:-1];
    [self presentWindow];
    [NSApp activate];
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return YES; }
@end

static int check(NSArray<NSString *> *args) {
    if (args.count < 4) return 2;
    NSString *action = args[2];
    BOOL list = [action isEqual:@"list"], select = [action isEqual:@"select"];
    if (list && args.count != 4) return 2;
    if (!list && !select && ((args.count-3)%2 || (args.count-3)/2 > BatchLimit)) return 2;
    NSMutableArray *urls = [NSMutableArray array], *rows = [NSMutableArray array];
    for (NSUInteger i = 3; i < args.count; i++) {
        NSURL *url = [NSURL URLWithString:args[i]];
        NSString *path = filePath(url).precomposedStringWithCanonicalMapping;
        if (!path) return 1;
        if (list || select) [urls addObject:url];
        else {
            if (!local(path, NO)) return 1;
            [rows addObject:@[[path substringFromIndex:home.length+1], args[++i], @"File"]];
        }
    }
    if (!list && !select) return actionURLs(action, rows) ? 0 : 1;
    Batch *selected = nil;
    Batch *page = list ? policy(filePath(urls.firstObject), YES) : selection(urls, &selected);
    if (!page) return 1;
    Batch *output = list ? page : selected.count ? selected : @[page.firstObject];
    for (Row *row in output) puts([row componentsJoinedByString:@"\t"].UTF8String);
    return 0;
}

int main(int argc, const char **argv) {
    (void)argv;
    if (!workspace_traversal_enable_impl()) {
        fputs("No verified no-hydration process policy for Files window\n", stderr);
        return 1;
    }
    @autoreleasepool {
        home = NSProcessInfo.processInfo.environment[@"HOME"];
        if (![home hasPrefix:@"/"] || home.length < 2) return 1;
        core = [NSBundle.mainBundle.bundlePath.stringByDeletingLastPathComponent
                stringByAppendingPathComponent:@"workstation"];
        NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
        if (argc == 2 && [args[1] isEqual:@"--traversal-policy"]) {
            if (!workspace_traversal_readback_impl()) return 1;
            puts("darwin:off");
            return 0;
        }
        if (argc >= 2 && [args[1] isEqual:@"--check"]) return check(args);
        if (argc > 2 || (argc == 2 && ![args[1] hasPrefix:@"file:///"])) return 2;
        [NSApplication sharedApplication];
        __attribute__((objc_precise_lifetime)) Files *files = [Files new];
        if (argc == 2) {
            files.initial = [NSURL URLWithString:args[1]];
            if (!filePath(files.initial)) return 2;
        }
        NSApp.delegate = files;
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp run];
    }
    return 0;
}
