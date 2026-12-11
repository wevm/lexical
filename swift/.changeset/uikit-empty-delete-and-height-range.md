---
'lexical-swift': patch
---

Added `allowsDeleteWhenEmpty` to `LexicalUITextView`, which lets the software keyboard's delete key dispatch `deleteContentBackward` in an empty editor. A `heightRange` view no longer clips or scrolls while its content fits the range, so selection handles on its first and last lines are not cut off.
