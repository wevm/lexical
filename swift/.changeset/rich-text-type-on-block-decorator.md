---
'lexical-swift': patch
---

Changed typing with a block decorator node-selected (a horizontal rule, for example) to insert the text right after it, into an empty paragraph or heading that follows or a new paragraph, as upstream Lexical 0.54 does, for text input, a printable key and Space. Added `KeyboardEvent.modifierAltGraph` (with an initializer that takes it) and `getModifierState(_:)`.

Fixed the caret moving when a shadow root's inline children are wrapped in a paragraph, and a quote made a shadow root with inline children it already had not getting them wrapped.
