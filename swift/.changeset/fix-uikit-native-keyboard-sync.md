---
'lexical-swift': patch
---

Fixed `LexicalUITextView` turning Shift on after a QuickType prediction or an autocorrection, and deleting one letter instead of the whole word on Backspace after a QuickPath swipe: the iOS keyboard's typing and Backspace within a paragraph are now applied by the text view and then replayed into the editor.
