---
'lexical-ui': patch
---

Fixed the markdown export of a `QuoteNode` that is a shadow root: each of
its children is now written as a block of its own, one `> ` line each,
with a blank `> ` line between two. Added `markdown::traverse_blocks`, which
an element transformer's export calls to export a node's children as
blocks. Fixed the markdown shortcuts reading the editor states without the
editor active, so that a text node whose text content reads the editor
(`get_editor()`) panicked.
