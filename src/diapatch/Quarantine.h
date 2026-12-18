#import <Foundation/Foundation.h>

// Whether this one path carries com.apple.quarantine. A symlink is looked at, never followed.
BOOL DPHasQuarantine(NSString *path);

// Whether anything in the tree at root, root included, carries it.
BOOL DPTreeHasQuarantine(NSString *root);

// Removes it from everything in the tree at root and returns how many items had it.
// Files that already lack it aren't touched, because macOS warns when a process changes an app it didn't make.
NSUInteger DPStripQuarantineTree(NSString *root);

// Puts back a file that macOS's "Move to Bin" button took out of place: the newest "<name>", "<name> 2" and so on in the
// Bin, moved to path when nothing is there. Returns whether path exists afterwards.
BOOL DPRestoreFromTrash(NSString *trash, NSString *path);
