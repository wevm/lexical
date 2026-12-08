---
'lexical-swift': patch
---

Fixed table selections on ragged tables and on rows a cell's row span covers, as upstream Lexical 0.54 does: `TableSelection`'s `getNodes`, `getTextContent` and `insertRawText` (which now starts a pasted grid where the selection started), the selection's rectangle around row spans, including spans past the last row, `insertTableIntoGrid` with a ragged paste, `deleteTableRowAtSelection` with a cell merged in the same update, and the observer's whole-table delete, `FORMAT_ELEMENT_COMMAND` and cell style import.
