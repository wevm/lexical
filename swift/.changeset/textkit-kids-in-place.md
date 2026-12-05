---
'lexical-swift': patch
---

Fixed the TextKit reconciler copying the root's list of children on every commit that changed it: the list is now updated in place.
