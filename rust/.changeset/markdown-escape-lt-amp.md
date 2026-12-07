---
'lexical-ui': patch
---

Fixed markdown export escaping every literal `<` and `&` that a
non-space or `#` followed: they are now written as character references
only where they would start markup or a numeric character reference, so
`1<2`, `<3`, `R&D` and `a <= b` export as typed.
