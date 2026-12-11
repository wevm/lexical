---
'lexical-swift': patch
---

Changed `TextKitReconciler` to emit minimal UTF-16 character diffs when editing within an unchanged-format `TextNode` instead of replacing the entire node's text on every keystroke.
