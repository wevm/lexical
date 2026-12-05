---
'lexical-swift': patch
---

Changed the node map to copy its keys without a per-entry `Optional` copy, which made each update in a large document cheaper: a 5,000-paragraph document's commit for Enter took about 6% fewer instructions.
