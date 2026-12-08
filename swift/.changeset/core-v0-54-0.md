---
'lexical-swift': patch
---

Added `deepCopy(_:)` (`$deepCopy`): a copy of a node with its children and named slots, all with new keys, built by serializing the subtree and parsing it back, so NodeState is kept and nothing is reset. A descendant element whose `excludeFromCopy("clone")` is true is left out and its children take its place.

Fixed an update that shrinks a text node (`setTextContent`, or `spliceText` without moving the selection) committing a range selection point past the end of the node, which made a later `splitText` on it fail. The point now moves to the node's end.

Fixed nodes removed from an element in the same update that rebuilds it (`updateDOM` returning true, such as a heading of another level or a list of another type) staying in the editor's element map without reporting `destroyed` to mutation listeners.

Fixed `insertText` at the start or end of an inline element that accepts text there (`canInsertTextBefore`/`canInsertTextAfter` true) putting the text outside it.

Added `Editor.read(_:_:)` with an `EditorState` (`editor.read(editorState, fn)`): reads that state with the editor active, without committing pending updates, for the states an update listener receives.

Fixed text content listeners computing the text without the editor active, so a node whose `getTextContent` calls `getEditor()` failed.

Fixed two slot values swapped between the slots of one host in one update: the value reconciled second was built anew, so mutation listeners heard `created` for it instead of `updated`. A slot value moved out of its slot now keeps the slot container it left for the cleanup of that slot (upstream's `activeMovedSlotContainers`).
