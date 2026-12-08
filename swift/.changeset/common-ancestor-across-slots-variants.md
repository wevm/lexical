---
'lexical-swift': minor
---

Changed `CommonAncestorAcrossSlotsResult` (experimental, named slots) to match upstream's: `.ancestor`, `.descendant` and `.branch` now hold only what `CommonAncestorResult`'s do, for nodes that reach the common ancestor through children, and new `.slotAncestor`, `.slotDescendant` and `.slotBranch` cases name the slot crossed at the common ancestor. A `switch` over the result needs the three new cases.
