---
'lexical-swift': patch
---

Fixed `LexicalUITextView` offering Copy in the edit menu at a caret with nothing selected, where it did nothing: Copy is now enabled only for a selected range or a table selection, as Cut is.
