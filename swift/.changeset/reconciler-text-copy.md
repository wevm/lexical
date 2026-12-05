---
'lexical-swift': patch
---

Fixed rendering a long document into `LexicalNSTextView` or `LexicalUITextView` taking time quadratic in its length: the reconciler rebuilt the document's text from a copy of everything before each element, and now replaces it in place. Rendering a 1 MB Markdown note went from about 420 to 175 ms on a Mac.
