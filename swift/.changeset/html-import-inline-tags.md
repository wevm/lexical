---
'lexical-swift': patch
---

Fixed HTML import dropping the spaces around `<bdi>`, `<bdo>`, `<big>`, `<data>`, `<dfn>`, `<font>`, `<nobr>`, `<small>` and `<strike>`, which `isInlineDomNode` now counts as inline: `<p>is <strike>old</strike> now</p>` imports as `is old now`, and an empty block between two of them becomes a line break. Fixed a `<span>` inside another `<span>` losing the outer one's bold, italic, underline or strikethrough, as in pastes from Word for the web.
