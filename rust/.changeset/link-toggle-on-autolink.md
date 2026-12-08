---
'lexical-ui': minor
---

Fixed `toggle_link` inside an autolink: setting a URL now replaces the `AutoLinkNode` with a `LinkNode` that keeps its children, so the URL no longer follows the text, and a node selection on it stays on the same content. `AutoLinkAnnounceExtension` no longer announces such an autolink as removed.

Added `EditorState::to_json_with_editor` and `EditorState::read_with_editor`, and an `editor` field on `SerializedDocumentConfig`, so a node's `export_json` can call `get_editor()`. History, the table of contents and the file export now read editor states with their editor active. Code that builds `SerializedDocumentConfig` field by field must add `editor: None` or `..Default::default()`.

Fixed `get_style_object_from_css` on a style left open at the end: it now closes a string or parentheses there, as CSS does, so `patch_style_text` keeps the other properties.
