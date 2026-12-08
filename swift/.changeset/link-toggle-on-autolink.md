---
'lexical-swift': patch
---

Fixed `toggleLink` inside an autolink: setting a URL now replaces the `AutoLinkNode` with a `LinkNode` that keeps its children, so the URL no longer follows the text, and a node selection on it stays on the same content. `AutoLinkAnnounceExtension` no longer announces such an autolink as removed.

Added `EditorState.toJSON(_:editor:)` and `serializedDocumentFromEditorState(_:source:lastSaved:editor:)`, which export with `editor` active, so a node's `exportJSON` can call `getEditor()`; without an editor they keep the editor of the read or update they run in active. History, the table of contents and the file export now read editor states with their editor active.

Fixed `getStyleObjectFromCSS` on a style left open at the end: it now closes a string or parentheses there, as CSS does, so `patchStyleText` keeps the other properties.
