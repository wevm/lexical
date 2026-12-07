---
'lexical-swift': patch
---

Fixed the code highlighter dropping the NodeState of text inside a code block (such as comment ids) when it tokenized the block again: a new token is split where the state changes, and each part keeps the state of the text it came from, tabs and line breaks included. A kept token that a tokenizer's new token adds to (an app's own `CodeHighlightNode` subclass, or NodeState the tokenizer sets) is replaced by it, keeping the selection where it was. Text leaving a code block now keeps the states its node knows by their `StateConfig`.

Fixed Enter in a code block without highlighting not keeping the indentation of a line of plain text nodes. Only the indentation before the caret is copied now, and a paste copies none, so pasted lines keep the indentation they had.
