---
'lexical-swift': patch
---

Fixed `convertFromMarkdownString` compiling a new regular expression for every text node it imported: `JSRegExp` now shares what it compiles between regexes of the same source and flags, as JS engines do, which makes importing a 1 MB note about 3.5 times faster.
