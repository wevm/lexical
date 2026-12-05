---
'lexical-swift': patch
---

Fixed typing in a long document in `LexicalNSTextView` or `LexicalUITextView` slowing down with the document's length: each commit copied the reconciler's record of every node, and now records only the entries it replaces. A keystroke in a 5,000-paragraph document took less than half the time on a Mac.
