---
'lexical-swift': patch
---

Fixed `LexicalUITextView` dispatching a forward delete instead of Backspace when the iOS software keyboard deleted at the start with `allowsDeleteWhenEmpty` enabled.
