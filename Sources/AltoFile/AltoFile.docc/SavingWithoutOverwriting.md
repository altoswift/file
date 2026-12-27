# Saving Without Overwriting

Detect conflicts before saving and create files without overwriting existing names.

## Overview

Keep the snapshot returned by ``FileStore/readText(at:limit:)`` while the
user edits. Pass it to ``FileStore/writeText(_:to:replacing:)``. Within one
coordinated write, the store compares the current bytes to the snapshot.

- If they match, the store stages the new bytes on the same volume and
  calls `FileManager.replaceItemAt`. Keep the returned snapshot for the next save.
- If they differ, the store throws ``FileError/conflict`` and leaves the
  contents alone. Preserve the user's edit and offer to compare both versions
  or save a copy. Reading again and immediately retrying with the new snapshot
  would overwrite the other edit.
- If the target was deleted, the store can throw ``FileError/notFound``.
  Ask the user before recreating a missing document.

Binary files follow the same rule with ``FileStore/readData(at:limit:)`` and
``FileStore/writeData(_:to:replacing:)``. Pass the original bytes, or use
`nil` to require an absent destination.

### Scope of coordination

`NSFileCoordinator` serializes conflicting coordinated operations. A process
that writes directly can change the file between the comparison and the swap.
Atomic replacement concerns visibility of the new bytes. Metadata preservation,
power-loss durability and remote synchronization depend on the volume and provider.

The app must obtain any required access to the URL. If it starts a
security-scoped access session, keep it open through the awaited operation
and balance it afterwards. A provider can delay access, reject coordination
or report an unavailable item. Keep the edit available while handling errors.

### Create without replacing

``FileStore/createText(_:at:encoding:)`` and ``FileStore/createData(_:at:)``
throw ``FileError/alreadyExists`` when a name is taken. AltoFile stages the
file and publishes it using `renamex_np(RENAME_EXCL)`. If coordination
redirects creation to a different path, the operation throws ``FileError/conflict``.

``FileStore/createText(_:in:preferredName:)`` and
``FileStore/createData(_:in:preferredName:)`` try up to 10,000 candidates,
starting with the preferred name. Numbered names keep compound extensions
such as `archive 2.tar.gz`. The generated name must still fit the byte limit.

### Rename, move and duplicate

- ``FileStore/rename(_:to:)`` accepts a basename. A case-only rename is allowed.
- ``FileStore/move(_:into:)`` moves within one volume. A taken name throws
  ``FileError/alreadyExists``.
- ``FileStore/duplicate(_:)`` tries `Name copy.ext`, `Name copy 2.ext` and so on.

### Remove an entry

Pass the original bytes and a byte limit to
``FileStore/removeItem(at:ifContentsMatch:limit:)``. AltoFile compares the
contents before asking file presenters to prepare for deletion. It checks
again during deletion coordination because another writer may have changed
the file in between. A mismatch at either step prevents removal. Presenters
may already have received the request if the second comparison fails.

``FileStore/removeItemUnconditionally(at:)`` skips both checks and can
remove an entry that changed since you saw it. Both calls refuse directories.
See <doc:SymbolicLinks> for the distinction between an entry and its target.
