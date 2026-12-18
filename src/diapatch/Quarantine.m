#import "Quarantine.h"
#include <fts.h>
#include <sys/xattr.h>

static const char kQuarantine[] = "com.apple.quarantine";

static BOOL hasQuarantine(const char *path) { return getxattr(path, kQuarantine, NULL, 0, 0, XATTR_NOFOLLOW) >= 0; }

BOOL DPHasQuarantine(NSString *path) { return hasQuarantine(path.fileSystemRepresentation); }

// Visits root and everything under it without following symlinks or crossing into other volumes.
static NSUInteger walk(NSString *root, BOOL strip, BOOL stopAtFirst) {
    char *paths[] = { (char *)root.fileSystemRepresentation, NULL };
    FTS *tree = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, NULL);
    if (!tree) return 0;
    NSUInteger count = 0;
    FTSENT *entry;
    while ((entry = fts_read(tree))) {
        if (entry->fts_info == FTS_DP || entry->fts_info == FTS_ERR || entry->fts_info == FTS_NS || !hasQuarantine(entry->fts_path)) continue;
        count++;
        if (strip) removexattr(entry->fts_path, kQuarantine, XATTR_NOFOLLOW);
        if (stopAtFirst) break;
    }
    fts_close(tree);
    return count;
}

BOOL DPTreeHasQuarantine(NSString *root) { return walk(root, NO, YES) > 0; }

NSUInteger DPStripQuarantineTree(NSString *root) { return walk(root, YES, NO); }

BOOL DPRestoreFromTrash(NSString *trash, NSString *path) {
    NSFileManager *files = NSFileManager.defaultManager;
    if ([files fileExistsAtPath:path]) return YES;
    NSString *stem = path.lastPathComponent.stringByDeletingPathExtension, *extension = path.pathExtension;
    NSString *newest = nil;
    NSDate *newestDate = nil;
    for (NSString *name in [files contentsOfDirectoryAtPath:trash error:NULL]) {
        BOOL copy = [name isEqualToString:path.lastPathComponent]
            || ([name hasPrefix:[stem stringByAppendingString:@" "]] && [name.pathExtension isEqualToString:extension]
                && [[name.stringByDeletingPathExtension substringFromIndex:stem.length + 1] integerValue] > 1);
        NSDate *date = copy ? [files attributesOfItemAtPath:[trash stringByAppendingPathComponent:name] error:NULL].fileModificationDate : nil;
        if (date && (!newestDate || [date compare:newestDate] == NSOrderedDescending)) newest = name, newestDate = date;
    }
    return newest && [files moveItemAtPath:[trash stringByAppendingPathComponent:newest] toPath:path error:NULL];
}
