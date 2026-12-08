---
'lexical-swift': patch
---

Fixed Markdown export escaping every `<` and `&`: it now writes a character reference only where one would start markup or a numeric character reference (`<3`, `1<2` and `R&D` stay as typed). Changed Markdown import to fill a code block with text, `LineBreakNode` and `TabNode` children instead of one text node holding line feeds, as the editor itself writes them. Fixed the Markdown shortcuts failing when an update before theirs replaced the text node, and reading nodes without the active editor.
