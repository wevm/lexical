---
'lexical-ui': minor
---

Changed typing with a block decorator node-selected (a horizontal rule, for example) to insert the text right after it, into an empty paragraph or heading that follows or a new paragraph, as upstream Lexical 0.54 does, for text input, a printable key and Space. Added `KeyboardEvent::modifier_alt_graph` and `KeyboardEvent::get_modifier_state`; code that builds a `KeyboardEvent` field by field must add `modifier_alt_graph: false` or `..Default::default()`.

Fixed the caret moving when a shadow root's inline children are wrapped in a paragraph.
