---
'lexical-swift': patch
---

Changed the root's normalization transform to look for an inline child only among the nodes an update created or changed, when there are fewer of them than the root has children, instead of walking every child of the root on each keystroke. An editor that has run an update with `skipTransforms` keeps walking every child.
