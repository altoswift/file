# Symbolic Links

What each operation does when the URL is a symbolic link.

## Overview

`Data.write(options: .atomic)` on a link's path replaces the link with a
regular file and leaves the target untouched. AltoFile resolves links where
the user means the file, and keeps them where the user means the entry.

| Operation | Behaviour |
| --- | --- |
| Read | Follows the link |
| Save | Replaces the target's contents and keeps the link |
| Rename, move | Renames or moves the link itself |
| Conditional removal | Compares the target's contents and removes the link if they match |
| Unconditional removal | Unlinks the entry even when the target is missing or is a directory |
| Create | Never replaces a link, even a dangling one |
| Duplicate | Copies the target's contents into a regular file |

``FileAccess/itemExists(at:)`` counts a dangling link as an existing entry.
This metadata check throws if access fails or the URL is not a file URL.
The result can become stale immediately. Use exclusive creation to claim
a free name. The app must have access to the target when following a link.
