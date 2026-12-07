---
'lexical-ui': patch
---

Changed the markdown import of a fenced code block to hold a `LineBreakNode`
for each line feed and a `TabNode` for each tab, split into text nodes
between them, as the editor writes a code block, instead of one text node
holding the line feeds.
