---
'lexical-swift': patch
---

Added `allowsDeleteWhenEmpty` to `LexicalUITextView` so software keyboard backspace can dispatch `DELETE_CHARACTER_COMMAND` on an empty document, and kept `heightRange` views unclipped with their scroll pan gesture disabled while content fits within the maximum height.
