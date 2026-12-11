---
'lexical-swift': patch
---

Changed the TextKit views to leave their text storage alone on an update that only moves the selection, such as a caret move or a selection handle drag, and to skip the marked-text underline when nothing is composing.
