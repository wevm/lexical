---
'lexical-swift': patch
---

Reduced the reconciler's cost for each unchanged child of an element it walks: its accumulators no longer take dynamic exclusivity checks, and the sets it builds when children are added or removed hash node keys with the port's fast key hash.
