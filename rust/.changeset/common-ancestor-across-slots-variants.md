---
'lexical-ui': minor
---

Changed `CommonAncestorAcrossSlotsResult` (experimental, named slots) to match upstream's: `Ancestor`, `Descendant` and `Branch` now hold only what `CommonAncestorResult`'s do, for nodes that reach the common ancestor through children, and new `SlotAncestor`, `SlotDescendant` and `SlotBranch` variants name the slot crossed at the common ancestor. A `match` over the result needs the three new variants.
