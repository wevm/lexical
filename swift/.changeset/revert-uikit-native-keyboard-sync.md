---
'lexical-swift': patch
---

Reverted the 0.3.4 change that let `LexicalUITextView` apply the iOS keyboard's typing and Backspace itself. It broke typeahead menus (slash commands and mentions inserted a new paragraph instead of the picked item), typing in table cells, and line breaks in code blocks. Input is controlled by the editor again, as in 0.3.3.
