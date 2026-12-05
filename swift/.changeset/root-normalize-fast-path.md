---
'lexical-swift': patch
---

Changed the root's normalization transform to look for an inline child by walking the children's keys, rather than collecting every child of the root on each update that changes it.
