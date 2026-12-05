---
'lexical-swift': patch
---

Changed `convertFromMarkdownString` to find emphasis markers without making a `String` of each character of a line, which makes importing a 1 MB note about 10% faster.
