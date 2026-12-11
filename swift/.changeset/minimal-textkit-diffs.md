---
'lexical-swift': patch
---

Changed the TextKit views to replace only the characters that changed when typing or deleting in a text node, as `$setTextContent` writes them, instead of the node's whole text.
