# Changelog

Each release names the upstream Lexical version it conforms to. Entries come
from the changesets in `.changeset/` (see its README), and the release
workflow publishes the section headed `## <version>`, the version in
`lexical-ui/Cargo.toml`.

## 0.2.0

Conforms to upstream Lexical **0.54.0** (`lexical_ui::UPSTREAM_VERSION`).

### Minor Changes

- Changed `CommonAncestorAcrossSlotsResult` (experimental, named slots) to match upstream's: `Ancestor`, `Descendant` and `Branch` now hold only what `CommonAncestorResult`'s do, for nodes that reach the common ancestor through children, and new `SlotAncestor`, `SlotDescendant` and `SlotBranch` variants name the slot crossed at the common ancestor. A `match` over the result needs the three new variants.
- Fixed `toggle_link` inside an autolink: setting a URL now replaces the `AutoLinkNode` with a `LinkNode` that keeps its children, so the URL no longer follows the text, and a node selection on it stays on the same content. `AutoLinkAnnounceExtension` no longer announces such an autolink as removed.
  
  Added `EditorState::to_json_with_editor` and `EditorState::read_with_editor`, and an `editor` field on `SerializedDocumentConfig`, so a node's `export_json` can call `get_editor()`. History, the table of contents and the file export now read editor states with their editor active. Code that builds `SerializedDocumentConfig` field by field must add `editor: None` or `..Default::default()`.
  
  Fixed `get_style_object_from_css` on a style left open at the end: it now closes a string or parentheses there, as CSS does, so `patch_style_text` keeps the other properties.
- Changed markdown import to read emphasis markers beside punctuation the
  CJK-friendly way by default, as upstream `@lexical/markdown` 0.54 does:
  `**你好。**世界` now imports `你好。` as bold, where it stayed literal text.
  Text that is not Chinese, Japanese or Korean reads as before. To keep the
  strict CommonMark reading of stored markdown, import with
  `convert_from_markdown_string_with_options` (or
  `generate_nodes_from_markdown_string_with_options`) and
  `MarkdownImportOptions { punctuation: Some(PunctuationMode::StrictCommonMark), .. }`.
  
  Added `PunctuationMode`, `MarkdownImportOptions`, `MarkdownExportOptions`
  and the `_with_options` forms of `convert_from_markdown_string`,
  `generate_nodes_from_markdown_string`, `convert_to_markdown_string` and
  `convert_selection_to_markdown_string`. Export writes for strict CommonMark
  readers by default (`**你好。**&#19990;界`); `PunctuationMode::CjkFriendly`
  writes such text as typed. A conversion run inside another one, as a
  transformer's does, reads and writes in the outer conversion's mode. A
  vertical tab beside an emphasis marker now reads as whitespace, and a
  variation selector before a marker as the character it varies.
- Changed typing with a block decorator node-selected (a horizontal rule, for example) to insert the text right after it, into an empty paragraph or heading that follows or a new paragraph, as upstream Lexical 0.54 does, for text input, a printable key and Space. Added `KeyboardEvent::modifier_alt_graph` and `KeyboardEvent::get_modifier_state`; code that builds a `KeyboardEvent` field by field must add `modifier_alt_graph: false` or `..Default::default()`.
  
  Fixed the caret moving when a shadow root's inline children are wrapped in a paragraph.

### Patch Changes

- Fixed the code highlighter dropping the NodeState of text inside a code block (such as comment ids) when it tokenized the block again: a new token is split where the state changes, and each part keeps the state of the text it came from, tabs and line breaks included. A kept token that a tokenizer's new token adds to (an app's own class that extends `CodeHighlightNode`, whose `get_highlight_type` now reads its `highlightType`, or NodeState the tokenizer sets) is replaced by it, keeping the selection where it was. Text leaving a code block now keeps the states its node knows by their `StateConfig`.
  
  Fixed Enter in a code block without highlighting not keeping the indentation of a line of plain text nodes. Only the indentation before the caret is copied now, and a paste copies none, so pasted lines keep the indentation they had.
- Added `deep_copy` (`$deepCopy`): a copy of a node with its children and named slots, all with new keys, built by serializing the subtree and parsing it back, so NodeState is kept and nothing is reset. A descendant element whose `excludeFromCopy("clone")` is true is left out and its children take its place.
  
  Fixed an update that shrinks a text node (`setTextContent`, or `spliceText` without moving the selection) committing a range selection point past the end of the node, which made a later `splitText` on it fail. The point now moves to the node's end.
  
  Fixed nodes removed from an element in the same update that rebuilds it (`updateDOM` returning true, such as a heading of another level or a list of another type) staying in the editor's element map without reporting `destroyed` to mutation listeners.
  
  Fixed `insertText` at the start or end of an inline element that accepts text there (`canInsertTextBefore`/`canInsertTextAfter` true) putting the text outside it.
  
  Added `Editor::read_state` (`editor.read(editorState, fn)`): reads that state with the editor active, without committing pending updates, for the states an update listener receives.
  
  Fixed text content listeners computing the text without the editor active, so a node whose `get_text_content` calls `get_editor()` failed.
  
  Fixed two slot values swapped between the slots of one host in one update: the value reconciled second was built anew, so mutation listeners heard `created` for it instead of `updated`. A slot value moved out of its slot now keeps the slot container it left for the cleanup of that slot (upstream's `activeMovedSlotContainers`).
- Fixed HTML import dropping the spaces around `<bdi>`, `<bdo>`, `<big>`, `<data>`, `<dfn>`, `<font>`, `<nobr>`, `<small>` and `<strike>`, which `is_inline_dom_node` now counts as inline: `<p>is <strike>old</strike> now</p>` imports as `is old now`, and an empty block between two of them becomes a line break. Fixed a `<span>` inside another `<span>` losing the outer one's bold, italic, underline or strikethrough, as in pastes from Word for the web.
- Added GFM task items to bullet and number lists: `set_task_list_item_checked` makes an item a task, checked or not, next to plain items, and `get_task_list_item_checked` reads it. A task item gets a checkbox's attributes and theme classes, Enter after one adds an unchecked task, a list command makes the whole list one kind again, and a task item keeps its tick in a check list.
  
  Changed a list item's `create_dom` to write `value` only where the item's number differs from the one the list's own count gives it, as upstream v0.54.0 does; `export_dom` still writes it on every item.
  
  Fixed a list item outside a check list keeping a `checked` value an update without transforms left on it, which showed again once its list became a check list.
- Changed the markdown import of a fenced code block to hold a `LineBreakNode`
  for each line feed and a `TabNode` for each tab, split into text nodes
  between them, as the editor writes a code block, instead of one text node
  holding the line feeds.
- Fixed markdown export escaping every literal `<` and `&` that a
  non-space or `#` followed: they are now written as character references
  only where they would start markup or a numeric character reference, so
  `1<2`, `<3`, `R&D` and `a <= b` export as typed.
- Fixed the markdown export of a `QuoteNode` that is a shadow root: each of
  its children is now written as a block of its own, one `> ` line each,
  with a blank `> ` line between two. Added `markdown::traverse_blocks`, which
  an element transformer's export calls to export a node's children as
  blocks. Fixed the markdown shortcuts reading the editor states without the
  editor active, so that a text node whose text content reads the editor
  (`get_editor()`) panicked.
- Fixed table selections on ragged tables and on rows a cell's row span covers, as upstream Lexical 0.54 does: `TableSelection`'s `get_nodes`, `get_text_content` and `insert_raw_text` (which now starts a pasted grid where the selection started), the selection's rectangle around row spans, including spans past the last row, `insert_table_into_grid` with a ragged paste, `delete_table_row_at_selection` with a cell merged in the same update, and the observer's whole-table delete, `FORMAT_ELEMENT_COMMAND` and cell style import. `merge_cells` now returns an error where upstream throws, for a row span past the last row, instead of skipping the cell.

## 0.1.4

Conforms to upstream Lexical **0.53.0** (`lexical_ui::UPSTREAM_VERSION`).

### Patch Changes

- Ported the children fast paths of `$reconcileChildren`. With a root element, an edit confined to the last children of a block of four or more (typing at the end, appending, Enter or merging at the end) now reconciles only those children and updates the root's cached text from them, instead of visiting every child. Other same-size edits skip the clean children. Typing at the end of 2,000 paragraphs went from 630 ms to 252 ms for 500 updates.
- Fixed typing slowing down as documents grow. An update no longer allocates a copy of every node key in the editor state: 500 typing updates in a 100×20 table went from 123 ms to 27 ms. With a root element, a commit now reuses the cached text of every element the update didn't dirty, instead of walking the whole document for the root's text (655 ms to 63 ms for the same table). `get_children` and the reconciler's walk also allocate less per child.

## 0.1.3

Conforms to upstream Lexical **0.53.0** (`lexical_ui::UPSTREAM_VERSION`).

### Patch Changes

- Added `@lexical/table` behind the new `table` feature: `TableNode`, `TableRowNode` and `TableCellNode` (with merged cells and background colors), `TableSelection` as `Selection::Table`, the table utilities (insert, delete, merge and unmerge rows, columns and cells, `$computeTableMap`), `INSERT_TABLE_COMMAND`, `register_table_plugin`, `TableExtension`, `TableImportRules` and the HTML export, and Tab, Shift+Tab, arrow and Shift+arrow navigation between cells. With `devtools`, `generate_content` also prints a table selection. Apps that don't enable `table` see no change.

## 0.1.2

Conforms to upstream Lexical **0.53.0** (`lexical_ui::UPSTREAM_VERSION`).

### Patch Changes

- Added `EmbedConfig::parse_url_async` and `ParseUrlDone`, so an embed config can answer `parseUrl` later, as a JS `parseUrl` that returns a promise does: the auto-embed menu opens when the config resolves, unless a newer paste was checked meanwhile or the link was removed or given another URL, pending edits included. `EmbedConfig::parse_url` now has a default (`None`), so a config implements one of the two; existing configs are unchanged.
- Fixed HTML import ignoring the `font` shorthand: the inline style declaration now expands `font` into its longhands as jsdom's does, so `<span style="font: bold 12px serif">` and a `<style>` rule's `font: italic 10px a` import as bold and italic. Added pseudo-class selectors to `DomNode::query_selector_all` and `DomNode::matches` (`:first-child` and the other `:nth-` positions, `:not()`, `:is()`, `:where()`, `:has()`, `:link`, `:lang()`, `:empty`, `:root`, `:checked`, `:disabled`, `:enabled`), so `<style>` rules that use them, such as Word's `a:link` lists, now apply on paste; user-action pseudo-classes such as `:hover` and pseudo-elements match nothing.
- Fixed word and line deletion crossing a slot boundary: when an editor's `SelectionMovement` lands in another slot frame, `delete_word`, `delete_line` and `delete_character` now stop at the boundary in the caret's frame, as JS's `'deletion'` mode of `$setPointAtSlotBoundary` does, instead of deleting into the other frame.
- Added `watch_editable_extension()`, the port of `WatchEditableExtension`: its output is a signal of `Editor::is_editable` that follows `Editor::set_editable` while something watches it.

## 0.1.1

Conforms to upstream Lexical **0.53.0** (`lexical_ui::UPSTREAM_VERSION`).

### Patch Changes

- Added `code::register_code_gutter`, the port of `registerCodeGutter`: it gives the app each code block's line numbers (what JS writes to `data-gutter`) when the block is rendered and whenever its line count changes.
- Added `on_selection_change`, the model half of JS's `onSelectionChange`: an app passes the points its view selected, and the editor selects them, gives a caret the format and style of the text it is in (and a range the format all its text shares), and dispatches `SELECTION_CHANGE_COMMAND`.

## 0.1.0

Conforms to upstream Lexical **0.53.0** (`lexical_ui::UPSTREAM_VERSION`).

### Minor Changes

- Added `lexical-ui`, a Rust port of Lexical's model and headless packages at parity with Lexical JS: the core (editor, editor state, nodes, updates, transforms, commands, listeners, selection, NodeState and byte-exact JSON in the legacy and compact forms), with one opt-in feature per ported package (`extension`, `selection`, `utils`, `rich-text`, `plain-text`, `history`, `clipboard`, `list`, `link`, `autolink`, `code`, `code-highlight`, `mark`, `overflow`, `text`, `hashtag`, `file`, `devtools`, `html`, `a11y`, `decorator-block`, `menu`, `auto-embed` and `markdown`). The default build has no third-party dependencies. `rust/PARITY.md` lists what is ported and the documented exceptions.
