# Byte-Exact Text

Preserve the encoding and line endings of a text file across edits.

## Overview

``TextSnapshot`` keeps the original bytes and exposes text with LF line endings.
When you create a snapshot from bytes, AltoFile verifies that encoding the
decoded text again produces exactly the input bytes.

| Property | Supported values |
| --- | --- |
| ``TextSnapshot/encoding`` | UTF-8 with or without a BOM, UTF-16 little or big endian with a BOM |
| ``TextSnapshot/lineEnding`` | LF, CRLF or CR |

### Reading and editing

A file with mixed line endings throws ``FileError/mixedLineEndings``.
A file without a line break defaults to LF. When you edit a snapshot,
``TextSnapshot/encoded(_:)`` converts LF, CRLF and CR to its stored line
ending. If an edit removes every line break, the snapshot returned by
``FileStore/writeText(_:to:replacing:)`` retains the previous line ending.
Opening the file afresh defaults to LF again.

AltoFile rejects NUL and inputs that cannot round-trip in the detected
encoding with ``FileError/unsupportedEncoding``. Other control characters,
including escape and form feed, round-trip unchanged.

### A byte order mark and a leading U+FEFF

The first byte order mark (BOM) identifies the encoding. Any subsequent
U+FEFF belongs to the text. In BOM-less UTF-8, an initial U+FEFF would
be consumed as the BOM when the file is opened again. AltoFile throws
``FileError/unsupportedEncoding`` before writing that ambiguous input.

To create a file containing an initial U+FEFF, specify
``TextEncoding/utf8BOM`` or a BOM-marked UTF-16 encoding when calling
``FileStore/createText(_:at:encoding:)``. This preserves both the BOM
and the character. ``FileStore/createText(_:in:preferredName:)`` creates
BOM-less UTF-8 and returns a ``CreatedText`` with the selected URL and snapshot.
