# Changelog

Each release names the upstream Lexical version it conforms to. Entries come
from the changesets in `.changeset/` (see its README), and the release
workflow publishes the section headed `## <swift/VERSION>`.

## 0.3.5

Conforms to upstream Lexical **0.54.0** (`UPSTREAM_VERSION`).

### Patch Changes

- Reverted the 0.3.4 change that let `LexicalUITextView` apply the iOS keyboard's typing and Backspace itself. It broke typeahead menus (slash commands and mentions inserted a new paragraph instead of the picked item), typing in table cells, and line breaks in code blocks. Input is controlled by the editor again, as in 0.3.3.

## 0.3.4

Conforms to upstream Lexical **0.54.0** (`UPSTREAM_VERSION`).

### Patch Changes

- Fixed `LexicalUITextView` turning Shift on after a QuickType prediction or an autocorrection, and deleting one letter instead of the whole word on Backspace after a QuickPath swipe: the iOS keyboard's typing and Backspace within a paragraph are now applied by the text view and then replayed into the editor.

## 0.3.3

Conforms to upstream Lexical **0.54.0** (`UPSTREAM_VERSION`).

### Patch Changes

- Fixed `LexicalUITextView` putting the iOS keyboard's unaccepted inline prediction into the editor's state, and leaving the keyboard's Shift state and predictions stale after text changed outside the keyboard, such as an app clearing the composer after sending.

## 0.3.2

Conforms to upstream Lexical **0.54.0** (`UPSTREAM_VERSION`).

### Patch Changes

- Fixed the iOS software keyboard's delete key at the start of a `LexicalUITextView` deleting forward instead of dispatching Backspace (`deleteContentBackward`), which also made it reach an empty editor with `allowsDeleteWhenEmpty`.
- Fixed `LexicalUITextView` showing part of an accepted iOS keyboard prediction twice after the caret, which the editor's text didn't contain.

## 0.3.1

Conforms to upstream Lexical **0.54.0** (`UPSTREAM_VERSION`).

### Patch Changes

- Changed the TextKit views to replace only the characters that changed when typing or deleting in a text node, as `$setTextContent` writes them, instead of the node's whole text.
- Changed the TextKit views to leave their text storage alone on an update that only moves the selection, such as a caret move or a selection handle drag, and to skip the marked-text underline when nothing is composing.
- Added `allowsDeleteWhenEmpty` to `LexicalUITextView`, which lets the software keyboard's delete key dispatch `deleteContentBackward` in an empty editor. A `heightRange` view no longer clips or scrolls while its content fits the range, so selection handles on its first and last lines are not cut off.

## 0.3.0

Conforms to upstream Lexical **0.54.0** (`UPSTREAM_VERSION`).

### Minor Changes

- Changed `CommonAncestorAcrossSlotsResult` (experimental, named slots) to match upstream's: `.ancestor`, `.descendant` and `.branch` now hold only what `CommonAncestorResult`'s do, for nodes that reach the common ancestor through children, and new `.slotAncestor`, `.slotDescendant` and `.slotBranch` cases name the slot crossed at the common ancestor. A `switch` over the result needs the three new cases.
- Added the CJK-friendly punctuation mode of `@lexical/markdown` 0.54: `PunctuationMode` (`.cjkFriendly`, `.strictCommonMark`) and the `MarkdownImportOptions` and `MarkdownExportOptions` structs, which `convertFromMarkdownString`, `generateNodesFromMarkdownString`, `convertToMarkdownString` and `convertSelectionToMarkdownString` take in place of `shouldPreserveNewLines` (the `Bool` forms still work). Changed Markdown import to read emphasis CJK-friendly by default, so `**你好。**世界` now imports as bold; export still writes for strict CommonMark readers (`**你好。**&#19990;界`). To keep reading stored Markdown as before, pass `MarkdownImportOptions(punctuation: .strictCommonMark)`. Element transformers can now take a `traverseBlocks` export argument (`ElementExportWithBlocks`, `exportWithBlocks`), and `QUOTE` exports a `QuoteNode` with the `shadowRoot` state block by block.

### Patch Changes

- Fixed the code highlighter dropping the NodeState of text inside a code block (such as comment ids) when it tokenized the block again: a new token is split where the state changes, and each part keeps the state of the text it came from, tabs and line breaks included. A kept token that a tokenizer's new token adds to (an app's own `CodeHighlightNode` subclass, or NodeState the tokenizer sets) is replaced by it, keeping the selection where it was. Text leaving a code block now keeps the states its node knows by their `StateConfig`.
  
  Fixed Enter in a code block without highlighting not keeping the indentation of a line of plain text nodes. Only the indentation before the caret is copied now, and a paste copies none, so pasted lines keep the indentation they had.
- Added `deepCopy(_:)` (`$deepCopy`): a copy of a node with its children and named slots, all with new keys, built by serializing the subtree and parsing it back, so NodeState is kept and nothing is reset. A descendant element whose `excludeFromCopy("clone")` is true is left out and its children take its place.
  
  Fixed an update that shrinks a text node (`setTextContent`, or `spliceText` without moving the selection) committing a range selection point past the end of the node, which made a later `splitText` on it fail. The point now moves to the node's end.
  
  Fixed nodes removed from an element in the same update that rebuilds it (`updateDOM` returning true, such as a heading of another level or a list of another type) staying in the editor's element map without reporting `destroyed` to mutation listeners.
  
  Fixed `insertText` at the start or end of an inline element that accepts text there (`canInsertTextBefore`/`canInsertTextAfter` true) putting the text outside it.
  
  Added `Editor.read(_:_:)` with an `EditorState` (`editor.read(editorState, fn)`): reads that state with the editor active, without committing pending updates, for the states an update listener receives.
  
  Fixed text content listeners computing the text without the editor active, so a node whose `getTextContent` calls `getEditor()` failed.
  
  Fixed two slot values swapped between the slots of one host in one update: the value reconciled second was built anew, so mutation listeners heard `created` for it instead of `updated`. A slot value moved out of its slot now keeps the slot container it left for the cleanup of that slot (upstream's `activeMovedSlotContainers`).
- Fixed HTML import dropping the spaces around `<bdi>`, `<bdo>`, `<big>`, `<data>`, `<dfn>`, `<font>`, `<nobr>`, `<small>` and `<strike>`, which `isInlineDomNode` now counts as inline: `<p>is <strike>old</strike> now</p>` imports as `is old now`, and an empty block between two of them becomes a line break. Fixed a `<span>` inside another `<span>` losing the outer one's bold, italic, underline or strikethrough, as in pastes from Word for the web.
- Fixed `toggleLink` inside an autolink: setting a URL now replaces the `AutoLinkNode` with a `LinkNode` that keeps its children, so the URL no longer follows the text, and a node selection on it stays on the same content. `AutoLinkAnnounceExtension` no longer announces such an autolink as removed.
  
  Added `EditorState.toJSON(_:editor:)` and `serializedDocumentFromEditorState(_:source:lastSaved:editor:)`, which export with `editor` active, so a node's `exportJSON` can call `getEditor()`; without an editor they keep the editor of the read or update they run in active. History, the table of contents and the file export now read editor states with their editor active.
  
  Fixed `getStyleObjectFromCSS` on a style left open at the end: it now closes a string or parentheses there, as CSS does, so `patchStyleText` keeps the other properties.
- Added GFM task items to bullet and number lists: `setTaskListItemChecked` makes an item a task, checked or not, next to plain items, and `getTaskListItemChecked` reads it. A task item gets a checkbox's attributes and theme classes, Enter after one adds an unchecked task, a list command makes the whole list one kind again, and a task item keeps its tick in a check list.
  
  Changed a list item's `createDOM` to write `value` only where the item's number differs from the one the list's own count gives it, as upstream v0.54.0 does; `exportDOM` still writes it on every item.
  
  Fixed a list item outside a check list keeping a `checked` value an update without transforms left on it, which showed again once its list became a check list.
- Fixed Markdown export escaping every `<` and `&`: it now writes a character reference only where one would start markup or a numeric character reference (`<3`, `1<2` and `R&D` stay as typed). Changed Markdown import to fill a code block with text, `LineBreakNode` and `TabNode` children instead of one text node holding line feeds, as the editor itself writes them. Fixed the Markdown shortcuts failing when an update before theirs replaced the text node, and reading nodes without the active editor.
- Changed typing with a block decorator node-selected (a horizontal rule, for example) to insert the text right after it, into an empty paragraph or heading that follows or a new paragraph, as upstream Lexical 0.54 does, for text input, a printable key and Space. Added `KeyboardEvent.modifierAltGraph` (with an initializer that takes it) and `getModifierState(_:)`.
  
  Fixed the caret moving when a shadow root's inline children are wrapped in a paragraph, and a quote made a shadow root with inline children it already had not getting them wrapped.
- Fixed table selections on ragged tables and on rows a cell's row span covers, as upstream Lexical 0.54 does: `TableSelection`'s `getNodes`, `getTextContent` and `insertRawText` (which now starts a pasted grid where the selection started), the selection's rectangle around row spans, including spans past the last row, `insertTableIntoGrid` with a ragged paste, `deleteTableRowAtSelection` with a cell merged in the same update, and the observer's whole-table delete, `FORMAT_ELEMENT_COMMAND` and cell style import.

## 0.2.12

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- Changed the node map to copy its keys without a per-entry `Optional` copy, which made each update in a large document cheaper: a 5,000-paragraph document's commit for Enter took about 6% fewer instructions.
- Changed the root's normalization transform to look for an inline child only among the nodes an update created or changed, when there are fewer of them than the root has children, instead of walking every child of the root on each keystroke. An editor that has run an update with `skipTransforms` keeps walking every child.
- Fixed typing in a long document in `LexicalNSTextView` or `LexicalUITextView` slowing down with the document's length: each commit copied the reconciler's record of every node, and now records only the entries it replaces. A keystroke in a 5,000-paragraph document took less than half the time on a Mac.
- Reduced the reconciler's cost for each unchanged child of an element it walks: its accumulators no longer take dynamic exclusivity checks, and the sets it builds when children are added or removed hash node keys with the port's fast key hash.
- Changed the root's normalization transform to look for an inline child by walking the children's keys, rather than collecting every child of the root on each update that changes it.
- Fixed the TextKit reconciler copying the root's list of children on every commit that changed it: the list is now updated in place.

## 0.2.11

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- Changed `convertFromMarkdownString` to find emphasis markers without making a `String` of each character of a line, which makes importing a 1 MB note about 10% faster.
- Fixed `convertFromMarkdownString` compiling a new regular expression for every text node it imported: `JSRegExp` now shares what it compiles between regexes of the same source and flags, as JS engines do, which makes importing a 1 MB note about 3.5 times faster.
- Fixed rendering a long document into `LexicalNSTextView` or `LexicalUITextView` taking time quadratic in its length: the reconciler rebuilt the document's text from a copy of everything before each element, and now replaces it in place. Rendering a 1 MB Markdown note went from about 420 to 175 ms on a Mac.

## 0.2.10

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- Fixed `LexicalUITextView` offering Copy in the edit menu at a caret with nothing selected, where it did nothing: Copy is now enabled only for a selected range or a table selection, as Cut is.

## 0.2.9

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- Added table selection by touch to `LexicalUITextView`: a drag of a cell's selection handle past the cell's edge selected the cells between as a `TableSelection`, as a drag across cells does on macOS and the web. A table selection showed its own handles at its corners, which grew or shrank it, and an edit menu with Cut, Copy and Paste for the selected cells. A cell's text view also took touches in the cell's padding, so a tap there put the caret in the cell and UIKit's handle under a cell's last line could be dragged.
- Made VoiceOver read an iOS table cell by cell: the grid in `LexicalUITextView` became a `UIAccessibilityContainerDataTable` whose elements are the cells' text views at their rows and columns (each `LexicalUITextView` a `UIAccessibilityContainerDataTableCell`), with a header row's or column's cells as the headers of the cells in their column or row. The table's character read only the table's size, where it had read every cell's text in one label.

## 0.2.8

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- `LexicalNSTextView` and `LexicalUITextView` showed tables: each table renders as a grid of its cells' own text views over the same editor, laid out as the playground's CSS lays it out (column widths, padding, borders, header and striped backgrounds), scrolling sideways when it is wider than the line. Typing, IME and the pasteboard worked in every cell; Tab and the arrow keys, up and down included, moved between cells; on macOS a drag or Shift-click across cells made a `TableSelection`, drawn over the selected cells; the focus stayed in the editor as it moved between cells. `LexicalDevtoolsCore` printed a table selection, as upstream's tree view does, and the playground inserted tables from its Insert menu and "/" (including "/3x4").

## 0.2.7

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- Added the `LexicalTable` library product, a port of `@lexical/table`: `TableNode`, `TableRowNode` and `TableCellNode` (including spans, background colors, column widths, row striping and frozen rows and columns), `TableSelection`, the table utilities and commands (inserting, deleting, moving and merging rows, columns and cells), `TableExtension` with Tab and arrow-key navigation, deletion, formatting and paste over a table selection, and `TableImportExtension` for HTML import and export. Where upstream measures the DOM, `TableConfig.layout` takes a `TableLayout` that a view supplies.
- Added `TextKitRenderExtension` and `textKitOverride`, the TextKit counterpart of `domOverride`'s classes: an app adds theme keys to the elements of the node classes it names, from its own state (a link to a missing page), and the views apply them after the element's theme key. To restyle a node when that state changes, mark it dirty in an update tagged `HISTORY_MERGE_TAG`, which keeps it out of undo history. An inline element marked dirty now restyles the text of its block, as a block marked dirty does.

## 0.2.6

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- Fixed Paste and Match Style (⌥⇧⌘V) staying disabled in `LexicalNSTextView`: its readable pasteboard types now include `NSTextView`'s own, which AppKit checks to enable the menu item.
- Added `TextKitStyle.border` (`TextKitBorder`: a width, a color and a corner radius), which `LexicalNSTextView` and `LexicalUITextView` draw around a block's box with its fill and gutter clipped to the rounded corners, and `TextKitStyle.checkbox` (`TextKitCheckbox`: size, fill, border and check mark color), which they read from the theme's `listitemChecked` and `listitemUnchecked` styles to draw check list boxes. `TextKitStyle(css:)` reads `border`, `border-width`, `border-style`, `border-color` and `border-radius`. Themes without them draw as before, except that the default unchecked box's 1-point border now has the 2-point outer radius the playground's CSS gives it.

## 0.2.5

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- Added `TextKitStyle.tracking`, the points added after each character (SwiftUI's `tracking(_:)`), which text and the placeholder inherit like CSS `letter-spacing` and which the views draw as the `.tracking` attribute. `TextKitStyle(css:)` reads `letter-spacing` in `px` or `pt`, or `normal`.

## 0.2.4

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- Changed `ClickableLinkExtension` to open clicked links by default, as JS opens them in the global window: `ClickableLinkConfig.getWindow` now defaults to the editor's root element, and `LexicalNSTextView` and `LexicalUITextView` open the link with the system's handler for its URL. Added `LexicalRootElement.open(_:_:_:)`, which does nothing by default. An app that configured `getWindow` is unaffected.
- Fixed HTML import of formatting that comes through CSS, as in JS: an inline or style sheet `font` shorthand (`font: bold 12px serif`) now expands into its longhands, so it imports as bold or italic, and `<style>` rules whose selectors use pseudo-classes (`a:link`, `:first-child`, `:nth-child()`, `:not()`, `:is()`, `:has()`...) now apply. `CSSStyleDeclaration` keeps an earlier `!important` declaration over a later plain one, and `calc()` of a sum or difference in one unit is evaluated.
- Added `SelectionAlwaysOnDisplayExtension` and `selectionAlwaysOnDisplay(editor)`, which keep the selection shown while the editor does not have the focus, as in JS. `LexicalUITextView` highlights its selection while it is not the first responder; `LexicalNSTextView` already draws an unfocused selection. Added `LexicalRootElement.selectionAlwaysOnDisplay()`, which does nothing by default. `LexicalExtension` now depends on `LexicalUtils`, as `@lexical/extension` does on `@lexical/utils`.
- Fixed the text views' selection changes to run JS `onSelectionChange`: `SELECTION_CHANGE_COMMAND` was dispatched for every selection the view reported, even one that had not changed, and is now dispatched only for a change, and a caret placed at an element point now keeps the previous selection's format instead of clearing it.
- Fixed word, line and character deletion across a slot boundary: when an editor's `SelectionMovement` landed in another slot frame, `deleteWord`, `deleteLine` and `deleteCharacter` threw (`$comparePointCaretNext: … do not have a common ancestor`). They now stop at the boundary in the caret's frame, as JS's `'deletion'` mode of `$setPointAtSlotBoundary` does: beside a host, the deletion stops before the host, and the focus descends toward the caret.
- Added `WatchEditableExtension`, whose output is a signal of `editor.isEditable()` for effects and computed signals to react to editability changes, as in JS.

## 0.2.3

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- Added `LexicalNSTextView.contentHeight(atWidth:)` to the public API: the height the view's content would have at another width, measured without resizing the view, for an app that sizes the view itself (`NSView` has no `sizeThatFits` for a width). It wraps the text around the container's exclusion paths, which measuring the text storage on its own misses. On iOS, `LexicalUITextView.sizeThatFits(_:)`, inherited from `UITextView`, already answers this.

## 0.2.2

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- Fixed `LexicalUITextView` and `LexicalNSTextView` committing an update made outside the view (from a toolbar, a sheet's button or a main-queue block) only once the main run loop went idle. While events kept the main thread busy, such as during a sheet's dismissal, the commit waited for all of them; on a loaded iOS Simulator an image inserted from a closing sheet showed seconds late. The views now run queued microtasks after each pass of the run loop, as a browser runs them after each task.

## 0.2.1

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- Fixed `registerAutoEmbed`'s single-token test of a pasted text (JS's `/^\S+$/`) to use JS's white space: a paste with U+0085 in it now counts as one token, as in JS, so the link it makes can open the embed menu.
- Fixed `autoLinkUrlMatcher`, `autoLinkEmailMatcher` and `registerAutoLink` to match JS for white space, line terminators and characters outside the BMP. U+FEFF counts as white space and U+0085 does not, in the email pattern, the default `separatorRegex` (`/[.,;\s]/`) and the check for where a link's text nodes end, so a URL after U+FEFF is linked and an email around U+0085 is linked whole. A quoted local part may hold U+000B, U+000C and U+0085, as in JS. `autoLinkEmailMatcher` counts its length limits in UTF-16 code units, as JS does for a regular expression without the `u` flag, so a local part longer than 64 code units, such as 33 emoji, is no longer linked whole.
- Fixed `buildEditor`'s `dispose()` to remove the root element before it unregistered the extensions, as JS's does, so the extensions' root and update listeners heard the root element go.
- Fixed the code highlighter's node keys, which now follow JS's: JS's `$tokenize` makes a node of every token before comparing them with the block's children, so each token takes a key. `CodeHighlighterExtension` and `registerCodeHighlighting` still make nodes only of the tokens that changed, but now give them the keys JS gives them and skip the keys of the rest, so the nodes made after a highlight have JS's keys too.
- Fixed `RangeSelection.insertNodes` in a `CodeNode`, which now inserts the nodes in the code block, or the text of a pasted code block, as JS does. `CodeNode` is now a `CodeLanguageNode`, so it takes `insertNodes`' code block case; before, a pasted paragraph's text merged into the code's next line.
- Fixed the inline style declaration keeping the case of a CSS-wide keyword (`INHERIT`, `Unset`) for font names and shadows, and keeping a `box-shadow` or `text-shadow` of nothing but identifiers (`Foo`, `red, blue`) as written. It now lower-cases those keywords for every property and rejects such shadows, as jsdom does.
- Fixed `generateContent` in `LexicalDevtoolsCore` printing nothing for a `MarkNode`: it prints the mark's ids (`ids: [ a, b ]`), as `@lexical/devtools-core` does. `LexicalDevtoolsCore` now depends on `LexicalMark`.
- Fixed the core's `KEY_DOWN_COMMAND` handler returning early for a key event whose `key` is empty, so such an event with a modifier held now dispatches `KEY_MODIFIER_COMMAND`, as in JS. The handler also no longer records the last key itself: the views' `keyDown` did already, as JS's `onKeyDown` does, so a `KEY_DOWN_COMMAND` dispatched directly no longer changes which key ends a text replacement.
  
  Fixed the core's `BEFORE_INPUT_COMMAND` handler deleting a character on `deleteContentBackward` when the editor had no selection: as in JS, it now only restores the previous update's selection and leaves the event to the platform.
- Changed `RangeSelection.deleteCharacter`, `deleteWord`, `deleteLine` and `modify` on an editor with no root element and no `selectionMovement` (a headless editor) to throw `LexicalError("window object not found")` when the move needs text layout, as headless JS does, instead of doing nothing. Moves that the model resolves (across a decorator or a block boundary, or deleting an expanded selection) work as before. To delete within text headless, set `editor.selectionMovement`, or extend the selection in the model and call `removeText()`.
- Fixed NodeState reading node JSON differently from Lexical JS in two cases. A `$`
  that is a string or an array, not an object, now gives the node a state
  keyed by index, as JS's `Object.entries` does (for a string, one entry per
  UTF-16 code unit), where Swift used to drop it. And a state value no config
  has read yet (an object or array) now compares by identity, as JS's `===`
  does: two text nodes made from separate JSON that carry equal unread
  objects no longer merge, and a node and its copies or split pieces still
  do. `registerLexicalTextEntity` applies the same rule when it decides
  whether a text node merges with a neighboring entity.
- Fixed the reconciler of a mounted editor not calling `updateDOM`, so a node whose `updateDOM` returns true (a heading whose tag changed, a list whose type changed) was not created again as in JS. Now its children are reported `created` to mutation listeners, its decorators decorate again, and it keeps its `textFormat` and `textStyle` instead of taking them from its first text. A node class that leaves `createDOM` or `updateDOM` to the base method keeps its rendering, as before.
- Fixed `RichTextExtension` and `PlainTextExtension` to depend on `NormalizeTripleClickSelectionExtension`, as JS's do, so an editor built from either one trimmed a triple click's block selection back into the clicked block without listing that extension itself.
- Fixed the order of a `StyleObject`'s properties, and so of `getStyleObjectFromCSS`'s, which now follows a JS object's key order: properties named by an array index (such as `2`) come first, in ascending order, then the others in the order they were first set. `getCSSFromStyleObject` and `patchStyleText` write CSS in that order, as Lexical JS does; before, Swift kept every property in the order it was first set.
- Fixed `$inlineStylesFromStyleSheets` (`inlineStylesFromStyleSheets`, and the legacy `generateNodesFromDOM` that runs it) to match JS's on more style sheets: rules with descendant, child and sibling combinators and every attribute selector operator now apply, property names in a rule match in any case, and a `}` inside a quoted value no longer ends the rule. Added `parseStyleSheet` and `DOMNode.querySelectorAll`/`DOMElement.matches`, which it uses.
- Fixed `basicTypeaheadTriggerMatch` to match as JS's `useBasicTypeaheadTriggerMatch` does: it counts `maxLength` in UTF-16 code units, as a JS regular expression without the `u` flag does, so a query of one emoji no longer fits a `maxLength` of 1, and its white space is JS's `\s` (U+FEFF ends a query, U+0085 and U+180E do not). The trigger and `punctuation` are still read as the bodies of character classes.

## 0.2.0

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Minor Changes

- **Breaking:** pasted and dropped files are no longer read into memory on the main thread. As a web `File` is a lazy `Blob`, a `DataTransferFile` now has a `size` and reads its contents only when a handler awaits `bytes()`, off the main thread, so a paste or drop of large files no longer blocks the view, even when no handler wants the files. `DataTransferFile.data` is gone, and the type is no longer `Equatable`.
  
  To migrate, read a file's contents with `try await file.bytes()` where you read `file.data`, as upstream's `mediaFileReader` awaits each `File`. A `DRAG_DROP_PASTE` handler that needs the bytes returns `true` and reads them in a `Task`. `DataTransferFile(name:type:data:)` still makes a file in memory, and `DataTransferFile(name:type:size:load:)` makes a lazy one. Compare files by `name` and `type` where you compared them with `==`.
  
  On macOS, a dropped or pasted file is read from its URL; an image on the pasteboard with no file behind it is read from the pasteboard and throws once the pasteboard has changed. On iOS, UIKit lets items load only during the paste or drop, so each file starts loading into a temporary file then, `bytes()` waits for it, and `size` is `nil`. iOS drops and pastes now also carry files that aren't images, such as a PDF from Files, which were lost before.
- [breaking] The `@LexicalNode` and `@Field` macros move out of `Lexical` into a new, optional `LexicalMacros` product, so an app that doesn't use them no longer builds swift-syntax, and Xcode no longer asks to trust a macro (or needs `-skipMacroValidation`) for `Lexical`. A node can declare its `config()` without them, with a `NodeConfig` and a `SchemaField` per property, as JS's `$config` does; the README's Custom nodes section shows both forms. To keep using the macros, add `.product(name: "LexicalMacros", package: "lexical-swift")` to the target (in Xcode, the LexicalMacros package product) and `import LexicalMacros` next to `import Lexical` in each file that uses them.
- `lexical-swift` requires Swift 6.4 (Xcode 27) again, as it did before 0.1.9. Xcode 27 runs on macOS Tahoe 26.6 or later, so an app that builds with Xcode 26.5 or 26.6 moves to Xcode 27, or stays on `lexical-swift` 0.1.10 with `.upToNextMinor(from: "0.1.10")`. It still accepts swift-syntax 603 as well as 604.
- `LexicalEditor.configure { textView in ... }` sets up the text view (`LexicalUITextView` on iOS, `LexicalNSTextView` on macOS, named `LexicalEditor.TextView`) each time SwiftUI updates the editor, after the editor's own settings: the text container's inset and padding, exclusion paths, the accessibility label, the macOS insertion point color. It runs on every update, so it can read SwiftUI state and must set the same values each time; register commands and listeners on the editor instead. With `sizedToContent`, `LexicalEditor` now measures its content at the width SwiftUI proposes without resizing the text view it is measuring.
- Themes take an app's own colors and change on a live view. `TextKitColor(uiColor:)` and `TextKitColor(nsColor:)` make a theme color from a `UIColor` or `NSColor`, keeping a dynamic color's light and dark variants (a high-contrast variant draws as its regular one), so `TextKitColor(uiColor: .label)` or a SwiftUI `Color` through `UIColor(_:)` follows the appearance. `LexicalUITextView` and `LexicalNSTextView` have a `theme` property that draws the text again when set to a different theme, as `LexicalEditor.theme(_:)` already did, which now sets it. To keep a theme's sizes fixed on iOS instead of scaling with Dynamic Type, pin the size category with `.dynamicTypeSize(.large)` on `LexicalEditor` or `traitOverrides.preferredContentSizeCategory = .large` on the view.

### Patch Changes

- `LexicalUITextView` and `LexicalNSTextView` follow `editor.setEditable(_:)`: they are editable only while the editor is, as `ContentEditable` sets `contentEditable`, and a read-only editor takes no typing, deleting, cutting, pasting, dropping or check box toggles, only clicks, copies and drags of its selection, as on the web. Before, `setEditable(false)` left the views editable and input still changed the document.

## 0.1.10

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- On macOS, `LexicalNSTextView` no longer reads every dragged file into memory each time the pointer moves during a drag. As a browser's `dragover` does, `DRAGOVER_COMMAND`'s `DataTransfer` lists the `Files` type with empty `files`; the files are read once, on the drop.
- `LexicalUITextView` and `LexicalNSTextView` take a focus asked for before they are in a window (by `AutoFocusExtension`, `editor.focus()` or `focus()`) once they land in one, as a contenteditable is focused when it mounts. On macOS that focus was lost; a `blur()` in between now cancels it on both platforms.
- On macOS, `LexicalNSTextView` takes files dragged in from Finder or another app while the editor is editable, as a contenteditable takes a dropped file, so the drop reaches `DROP_COMMAND` and `DRAG_DROP_PASTE`. Before, `NSTextView` refused the drag, so a dropped file never reached the editor.
- A named font family draws at the weight a theme or inline `font-weight` asks for, picking the family's face as CSS font matching does: the faces nearest the normal width, then of the slant, then of the weight. On macOS every weight drew as Regular or Bold before: `font-weight: 500` in Avenir Next now draws Medium and 600 Demi Bold. On iOS, 500 drew Bold in a family without a Medium (Georgia, Menlo, Optima, Baskerville), 900 switched Helvetica Neue and Futura to their condensed faces, and an italic lost its weight; each now draws as on the web.

## 0.1.9

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- `lexical-swift` builds with Swift 6.3 (Xcode 26.5) and later, not only Swift 6.4 (Xcode 27), so apps that still build with Xcode 26.5 can depend on it. It accepts swift-syntax 603 as well as 604, so it no longer forces an app onto swift-syntax 604.

## 0.1.8

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- On iOS, a long press on a decorator in `LexicalUITextView` no longer opens UIKit's text attachment menu, which offered Copy Image and Save to Camera Roll over a blank preview. That menu could also take the long press that starts dragging a selected decorator, so the drag didn't start.

## 0.1.7

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- [fix] The default theme's `characterLimit` background (the overflowing text past `CharacterLimitExtension`'s limit) has a dark variant, a translucent red, instead of the web's opaque `#ffbbbb` under a dark appearance's light text.
- [fix] `LexicalUITextView` scales the theme's lengths with Dynamic Type as it scales its fonts: indents, paragraph spacing, list markers and check boxes, quote bars, code blocks' padding and gutter, horizontal rules and baseline shifts grow by body text's factor for the content size category, so a large-text document keeps its proportions. At the accessibility sizes a numbered list's markers are no longer cut off at the view's edge and a check box is as tall as its text.
  
  A block decorator's view is measured at the line's width on iOS, so text in it wraps to the line instead of being cut off where it is taller than it would be on one line.
- On iOS 26, `LexicalUITextView` shows the selection handles again when a text selection follows the selection of an inline decorator, such as a mention or emoji chip. UIKit sometimes left them hidden.

## 0.1.6

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- [fix] `LexicalNSTextView` and `LexicalUITextView` paint `TextKitInputController.highlights` (comment marks, find matches) over each line's text box, the font's content area, as the selection is drawn and as an inline background is on the web, instead of over the whole line box; and the selection beside an inline decorator taller than the line is on the text, which is on the decorator's baseline, instead of in the middle of the line.

## 0.1.5

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- The HTML serializer (`generateHtmlFromNodes`, `outerHTML` and `innerHTML` of the port's DOM) writes `<` and `>` in an attribute value as `&lt;` and `&gt;`, as Chromium, WebKit and the current HTML standard do, so exported HTML matches the browser's byte for byte where an attribute holds them. Text and the other escapes are unchanged.
- `LexicalDecoratorBlockNode` ports `@lexical/react`'s `DecoratorBlockNode`, the base of block embeds (an alignment `format`, not indentable, a `<div>`), and `BlockWithAlignableContentsExtension`, the commands of `BlockWithAlignableContents`: `FORMAT_ELEMENT_COMMAND` aligns a selected block, and a click selects or deselects it. `LexicalAutoEmbed` ports the logic of `LexicalAutoEmbedPlugin`: `registerAutoEmbed` offers a node menu at a link that a paste of one token created when an `EmbedConfig` parses its URL, with `URL_MATCHER`, `INSERT_EMBED_COMMAND` and `AutoEmbedOption`.
- `LexicalNSTextView` and `LexicalUITextView` gain `blockRect(for:)`: the rect of a rendered block (a code block's box, padding included), as JS reads the block element's `getBoundingClientRect()`, for floating UI anchored at a block.
- `LexicalEditor` (SwiftUI) gains `theme(_:)`, which draws the text with a `TextKitTheme` such as the default with styles for an app's own nodes, and `editorBackground(_:)`, which makes the text view transparent so a message bubble or a composer's own background shows through. Its macOS scroll view now shows the scroller only while the content overflows. `LexicalNSTextView` and `LexicalUITextView` now keep a collapsed caret in view after each commit while focused, as upstream's `updateDOMSelection` does with `scrollIntoViewIfNeeded`, unless the update has the `skip-scroll-into-view` tag. Before, typing past the bottom of a scrolled or height-capped editor left the caret out of sight.
- A line break in the TextKit views takes its block's text look (font, size and color), as the web's `<br>` takes its block's font. Before, it took the editor's base look, so in a code block an empty line after Enter got a body-size caret drawn off its line, and the line above it drew its text lower once it ended in a break. Every code line, empty or not, now has the code style's line box and caret on macOS and iOS.
- `LexicalCodeCore` gains pluggable syntax highlighting: the `CodeTokenizer` protocol (Prism-style `CodeToken`s, `tokenize(codeNode:)` for `$tokenize`, and `languageState`/`loadLanguage` for grammars that load later), `CodeHighlighterExtension` with the tokenizer in its config, and `registerCodeHighlighting`. It ports the highlighting loop of `@lexical/code-prism`: the code-node transform, the token diff that replaces only changed `CodeHighlightNode`s, and caret retention. `ComposedCodeTokenizer` falls back from one tokenizer to another per language, and `PlainCodeTokenizer` highlights nothing.
- `LexicalCodeTreeSitter` is a new `CodeTokenizer` built on the tree-sitter C core (v0.27.1, vendored, called through a thin wrapper), with one opt-in product per grammar: `LexicalCodeTreeSitterJavaScript`, `TypeScript`, `Swift`, `Python`, `JSON`, `HTML`, `CSS`, `Rust`, `Go` and `Bash`. It parses incrementally over UTF-16, so tokens map straight to Lexical offsets, and maps each grammar's highlight captures to Prism's token names. `LexicalTextKit` now styles a `CodeHighlightNode` with the theme's `codeHighlight.<type>` key. `CodeTokenizer.tokenize(codeNode:)` returns `[LexicalNode]?`, where `nil`, the default, means the highlighter tokenizes the block's text, and the highlighter now builds nodes only for the tokens that changed.
- [feature] `LexicalNSTextView.contextMenuItems` adds an app's own items, built for the click event, before `NSTextView`'s items in the context menu that a right or Control click opens.
- A selected decorator can be dragged to move it, as a selected image's `draggable` element is on the web. On macOS a drag of its view and on iOS a long press and drag dispatch `DRAGSTART_COMMAND` from the decorator, and the drop dispatches `DROP_COMMAND` where it lands, so the handlers an app registers (an image extension's) place it. `LexicalNSTextView` takes a drop of a Lexical drag payload from itself as a move, which `NSTextView` refused. `View.lexicalDecoratorDragDisabled(_:)` keeps a decorator's view from being dragged, for example while it resizes.
- A text field in a decorator's SwiftUI view keeps editing when TextKit lays the decorator's line out again, in the AppKit and UIKit views. The view moved through a container outside the window, which ended the editing; on iOS the keyboard change that followed resized the text view during its own layout, and TextKit 2 raised (`textViewportElementsInRect: cannot be called during layout`).
- [feature] `LexicalUITextView` has `willPresentEditMenu` and `willDismissEditMenu`, called as UIKit presents and dismisses the edit menu (the view is its own `UITextViewDelegate`), so an app can move its floating views out of the menu's way.
- On iOS, a selected decorator (a node selection, such as a tapped image or horizontal rule) shows only its own outline, as on the web: `LexicalUITextView` turns UIKit's selection display (caret, highlight and handles) off while the selection is a node selection, and on again for text.
- `LexicalNSTextView` registers for the Lexical pasteboard types as drag types, so a drag that carries only a Lexical payload reaches its `DRAGOVER_COMMAND` and `DROP_COMMAND` handlers: `TextKitPasteboard.types` gains `application/x-lexical-drag-block` (`dev.lexical.drag-block`), the payload of a block dragged by its handle, and the view takes it from itself as a move.
- Add `LexicalFile`, a port of `@lexical/file` in its own library product: `SerializedDocument`, `serializedDocumentFromEditorState` and `editorStateFromSerializedDocument` write and read `.lexical` documents byte for byte as JS does, with the same `lastSaved`, `source` and `version` handling. `importFile` and `exportFile` take the app's file picker as a hook (`ReadTextFileFromSystem`, `ExportBlob`) in place of upstream's DOM file input and download link.
- Add `LexicalMark`, a port of `@lexical/mark` in its own library product: `MarkNode`, `wrapSelectionInMarkNode`, `unwrapMarkNode`, `getMarkIDs`, `MarkExtension` and the mark state extension. The TextKit views draw marks with the theme's `mark` and `markOverlap` backgrounds. `TextKitInputController.highlights` paints named model ranges behind the text without changing it, as a page's CSS custom highlights do, for things such as a selected comment's marks or search matches.
- `LexicalMenu`'s `MenuState` gains `onCloseAsync`, upstream's `onClose` that returns a promise: a closed menu keeps its resolution and its keys until it returns or throws, then clears, unless a newer query reopened the menu meanwhile, which it keeps.
- Parsing a document no longer traps on a `format`, `detail`, `textFormat` or `indent` number outside `Int`'s range: the flags read as JS's bitwise operators read them (`ToInt32`) and indents are clamped. Enter in an empty code-highlight node now throws and leaves the editor unchanged, as in JS, instead of trapping.
- Add `registerTableOfContents` to `LexicalRichText`, a port of `@lexical/react`'s `TableOfContentsPlugin` logic: it reports the document's headings (`TableOfContentsEntry`: key, text and tag), in order, at once and after each change to them, for a view to list.
- [fix] A line with an inline decorator taller than the line height, such as an inline image, draws its text on the decorator's baseline, as CSS puts an inline image's line's text, in `LexicalNSTextView` and `LexicalUITextView`. Its text was drawn centered in the tall line instead, overlapping the next line's text, which looked like that line twice; a list item's marker follows the text.
  
  Verify: an inline image in a paragraph or list item, with text before and after it and text that wraps below it.
- `TextKitInputController.setSuffix(_:)` shows a `TextKitSuffix` after a text node in the TextKit views, outside the editor state, as JS appends an unmanaged `<span>` to a text node's DOM: it is part of the text layout, so the text after it moves aside and it wraps, but the model, its selection, the history and copying never see it, a click in it lands at its node's end and the arrow keys cross it in one step. Typing into its node drops it. The theme has an `autocomplete` type (`#ccc`) for it. When the model ends an IME composition itself (`setCompositionKey(nil)`), the views now end the input method's marked text with it (`TextKitUpdate.endsComposition`), and on macOS a key the input method commits its marked text with and passes on (Tab, an arrow) reaches `KEY_DOWN_COMMAND` after the commit.
- `LexicalCodeTreeSitter` has eight more opt-in grammar products: `LexicalCodeTreeSitterC`, `CPP`, `Java`, `Markdown`, `ObjC`, `PowerShell`, `SQL` and `XML`, for the code languages `c`, `cpp`/`c++`, `java`, `markdown`/`md`, `objc`/`objectivec`, `powershell`/`ps1`, `sql` and `xml`. C++ and Objective-C highlight with C's query as well as their own, as their grammars extend it. Markdown uses the block grammar, so headings, lists, quotes and fences highlight, not emphasis or links. Each grammar's MIT license is vendored with it.
- `TreeSitterGrammar.tokenize` keeps the tokens of its last call outside the lines an edit re-types and builds new ones only for those lines, so a keystroke in a 200-line code block takes about 4.6 ms p50 rather than 7.1 ms on Linux. The tokens are the same as a fresh parse's.

## 0.1.4

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- Decorator views in the TextKit views (images, horizontal rules, inline decorators such as the playground's date pill) no longer stop drawing after an edit lays their line out again. TextKit makes a new view provider for the line and releases the old one, which took the decorator's view out of the text after the new provider had shown it; each provider now shows the view in its own container. Fixed on macOS and iOS.
- `LexicalMenu`: `MenuState.drawsEmptyMenu` tells the menu that the app's view draws it even with no options, as a JS `menuRenderFn` can. Such a menu keeps the arrow, Enter, Tab and Escape keys instead of letting them through to the editor, and an arrow key leaves nothing highlighted, as upstream does.

## 0.1.3

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- A quote's bar and a code block's box and gutter cover the block's last line when it is empty, as after a trailing line break or in an empty block, the way a trailing `<br>` gives the web's block an empty line box. On macOS, a block that changes at the end of the text, such as an empty paragraph that becomes a code block, lays its empty line out again with the block's spacing straight away instead of once something is typed.
- Add `registerCharacterLimit(_:maxCharacters:strlen:remainingCharacters:)` to `LexicalOverflow`, a port of `@lexical/react`'s `useCharacterLimit`: it wraps the text past the limit in `OverflowNode`s and reports the characters left. The TextKit views lay out an element inline when its `createDOM` makes an inline-level HTML element, as a browser does, so the text past the limit stays on its line, with the theme's `characterLimit` background.
  
  Verify: an element node that is a block in the model but makes a `<span>`, `<a>` or another inline-level element in `createDOM` now shows inline in the views.
- A key pressed with Command reports the `key` Safari does: Option applies and Shift doesn't (⇧⌘7 is `7`, ⌥⌘1 is `¡`, ⇧⌘. is `.`), on macOS and with a hardware keyboard on iOS. Shortcuts bound to Shift+Command and a digit or symbol, such as ⇧⌘7 for a numbered list, now match. With Control alone, Shift still applies, as before.
- The TextKit views attach a decorator again when its node changes, so its view shows the node's new properties, as React renders a decorator again. An inline decorator wider than its line is scaled down to the line's width, keeping its aspect, as an image's `max-width: 100%` scales it.
- `LexicalUITextView.editMenuElements` adds an app's menu elements to the edit menu UIKit shows for a selection, before the system's actions.
- The SwiftUI `LexicalEditor` can size itself to its content with `.sizedToContent(minHeight:maxHeight:)`: it grows with its text up to `maxHeight` and scrolls past it, as a chat composer does. Without the modifier it still fills the height it's offered. `LexicalNSTextView` and `LexicalUITextView` take the same range as `heightRange`, which sets their intrinsic height to their `contentHeight` clamped to that range. On iOS, an empty last line now has the last block's height and look, as on macOS, so an empty editor and its caret are as tall as a line of text.
- `LexicalNSTextView`, `LexicalUITextView` and the SwiftUI `LexicalEditor` (`LexicalEditor(editor, placeholder:)`) take a `placeholder`. It shows while the editor is empty, decided by `canShowPlaceholder` the way upstream's `ContentEditable` decides it. It sits on the first line, where typed text goes, in the theme's new `placeholder` style (the playground's `#999` root text). VoiceOver reads it as the view's placeholder value on macOS and as its value on iOS. `TextKitUpdate.canShowPlaceholder` reports the decision for each commit.
- Add `LexicalHashtag`, a port of `@lexical/hashtag`: `HashtagNode`, `createHashtagNode(_:)`, `isHashtagNode(_:)`, `HashtagExtension`, `HashtagConfig` and `registerLexicalHashtag(_:_:)`, with JS's matcher. The TextKit views style a text node whose type is not `text` with the theme style of its type, and the default theme gives hashtags the web playground's background.
- Add `LexicalText`, a port of `@lexical/text`: `registerLexicalTextEntity(_:_:_:_:)`, which turns the text a matcher finds into entity nodes (such as hashtags) and back, `EntityMatch`, `rootTextContent()`, `isRootTextContentEmpty(_:trim:)`, `canShowPlaceholder(_:)`, their curried forms, and `findTextIntersectionFromCharacters(_:_:)`.
- On macOS, a link is underlined while the pointer is over it, as the web playground's `__link:hover { text-decoration: underline }` does, and only that link. It is view state: no editor update or history entry. `TextKitStyle` gains `hoverUnderline`, which the default theme's `link` style sets.
- Add `LexicalOverflow`, a port of `@lexical/overflow`: `OverflowNode`, which holds the text past a character limit, `createOverflowNode()`, `isOverflowNode(_:)` and `OverflowExtension`.
- On macOS, the selection reaches the editor at each step of a click or a drag, as a browser's `selectionchange` does, rather than once the mouse button is released: update listeners (and a toolbar that shows the block type) and the caret's size follow the selection from the press on. Selection-only updates still add no history.
- `LexicalMenu` ports the platform-neutral half of `@lexical/react`'s typeahead and node menus: `basicTypeaheadTriggerMatch` (`useBasicTypeaheadTriggerMatch`), `MenuOption`, `registerTypeaheadMenu` and `NodeMenu`, which find the query before the caret, keep the options and the highlighted one, and handle the arrow keys, Enter, Tab and Escape at the menu's priority while it is open. The app draws the menu. `LexicalNSTextView` and `LexicalUITextView` gain `rect(from:to:)` and `screenRect(from:to:)`, the rect of a model range, to position floating UI at. On iOS the software keyboard's Return is a `keydown` of Enter, as in Safari, so an open menu takes it.

## 0.1.2

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- The TextKit reconciler applies an update's edits to its rendered text in one pass instead of splicing the text once per edit, so restyling a whole document (select all and bold, on 5,000 blocks) is about 40% faster. The edits sent to the text storage are unchanged.
- Code blocks look like the web playground's: the default theme's `code` style draws a background, padding and a line-number gutter with a right border, in light and dark mode, and sets a tab size of 2. `TextKitStyle` gains `paddingTop`, `paddingBottom`, `gutter` (`TextKitGutter`) and `tabSize` for themes that want the same for their own blocks.
- Horizontal rules show on macOS and iOS: they rendered nothing, because `HorizontalRuleNode` has no view of its own. The views now draw one from the theme's new `horizontalRule` (`TextKitRule`), which the default theme sets to the web playground's 2-point #ccc line with 1em margins, outlined in blue while the rule is selected, without the selection highlight or iOS's handles.
- On macOS the pointer is a pointing hand over links, as the playground theme's `cursor: pointer` shows it on the web. `TextKitStyle` and `TextKitTextAttributes` gain `cursor` (`TextKitCursor`) for themes that want it for other text.

## 0.1.1

Conforms to upstream Lexical **0.53.0** (`UPSTREAM_VERSION`).

### Patch Changes

- The caret at the end of the text is as tall as the font on macOS and iOS, as it is everywhere else, instead of as tall as the whole line.
- On macOS the caret on an empty last block moves as soon as the block's indent or list marker changes (a paragraph that becomes a list item, a list item that becomes a paragraph), instead of once something is typed.
- A theme's `lineHeightMultiple` lays lines out as CSS `line-height` does on macOS and iOS: each line is that many times the font size, with its text centered in it rather than at the line's bottom, and the caret is as tall as the font instead of the line. The playground's text, quotes and list markers so sit as they do on the web.
- Node, editor and editor-state fields, the `JSMap` storage and the per-thread context skip Swift's dynamic exclusivity checks, which every node read and write paid for. Updates and loads are faster; behavior is unchanged.
- `JSMap`, `JSSet` and `JSONObject` hash string keys with a fast hash of their UTF-8 bytes instead of SipHash, which made node-map lookups a large share of every update and load. String keys now compare by code units, as a JS `Map` or object does: two keys that are canonically equivalent but encoded differently (`"\u{E9}"` and `"e\u{301}"`) are distinct, where they used to collapse into one.
- `getWritable()` on a node already marked dirty in the current pass returns it without marking it and its ancestors again. Setting several properties of one node, as importing JSON does, is faster; the dirty nodes an update reports are unchanged.
- `JSONValue.parse` (and so `parseEditorState`) is about five times faster: it reads the text's UTF-8 instead of copying it to UTF-16, decodes strings without escapes in one step, and keeps a `JSONObject`'s entries in one ordered array, which it searches linearly up to 16 keys. Parsed values, key order and error messages are unchanged; error positions are still UTF-16 offsets.
- On iOS, quote bars and list markers stay beside their text while the editor is pulled down past its top.
- The TextKit reconciler skips the unchanged children around an inserted, removed or moved block instead of walking and reconciling every child of its parent. Enter and joining paragraphs in a 5,000-block document now take about 4 ms (release), under the 8 ms target.
- Restyling a block's text after a commit walks only that block, not every text run in the document. Enter and joining paragraphs in a 5,000-block document went from about 23 ms to 12 ms (release).
- The selection highlight covers only the selected text on macOS and iOS, as in a browser: no longer the list markers, indents and quote bars before it, the rest of each line after it, or the line-height's spacing above and below.
- A TextKit render resolves each element's style chain and each distinct text and paragraph look once per update instead of once per run and block, and a full render no longer restyles the runs its one edit already styles. Loading a large document renders about a third faster; rendered attributes are unchanged.
- `LexicalNSTextView` no longer flashes a triple click's selection across the line's whole width: the paragraph selection it shows while the mouse is down stops before the newline, as `UITextView`'s does.

## 0.1.0

The first release. It conforms to upstream Lexical **0.53.0**: upstream
main just after the v0.53.0 tag, at 2b388b92d, the merge base of this
fork's main with facebook/lexical main (`UPSTREAM_VERSION` is `0.53.0`).

- **Core (`Lexical`)**: nodes, updates and reads, transforms, commands,
  listeners, selection, NodeState, carets, and legacy and compact JSON
  that match JS byte for byte, with the `@LexicalNode` macro for custom
  nodes. Offsets are UTF-16 code units, as in JS.
- **Packages**: `LexicalExtension`, `LexicalSelection`, `LexicalUtils`,
  `LexicalHTML`, `LexicalRichText`, `LexicalPlainText`, `LexicalClipboard`,
  `LexicalHistory`, `LexicalHeadless`, `LexicalA11y`, `LexicalList`,
  `LexicalLink`, `LexicalCodeCore`, `LexicalMarkdown` and
  `LexicalDevtoolsCore`, each a port of the upstream package of the same
  name. Every upstream unit test of these packages is ported or skipped
  with a reason in the parity ledger (`parity/skips.json`), except
  devtools-core's, which is checked by its tree-view vectors instead.
  Lists, links and code blocks serialize byte for byte as in JS, and
  Markdown import and export match JS on all 149 cases of upstream's
  import/export table. Code blocks have no highlighter or gutter yet.
- **Views**: `LexicalUITextView` (UIKit), `LexicalNSTextView` (AppKit) and
  `LexicalEditor` (SwiftUI) on TextKit 2, with an incremental reconciler,
  native input and IME, the pasteboard and drag and drop, SwiftUI
  decorators, list markers and check boxes, VoiceOver announcements,
  Dynamic Type and Dark Mode.
- **Conformance**: the vectors and scenarios in `packages/lexical-conformance`
  are generated by running the upstream JS, and the Swift tests replay
  them. See the `JSParity` article in the documentation.
- **Platforms**: iOS 26 and macOS 26 or later (CI tests the iOS 26.5 and
  iOS 27 simulators), with Swift 6.4. The non-UI modules also build on
  Linux.
- **Known deviations**: where the native views behave differently from a
  browser (13 cases, in input, selection and the clipboard), the
  difference is listed in `parity/deviations.json` and in the `JSParity`
  article. Collaboration (`@lexical/yjs`) and the packages not listed above
  (table, mark, hashtag, overflow, mdast and others) are not ported yet.
- **Deferred benchmarks**: typing, deleting and caret moves meet the 8 ms
  p95 target at 5,000 paragraphs (7.64 ms on an iPhone 15 Pro in release).
  Enter (11.6 ms p95), joining paragraphs (15.3 ms) and loading a 3 MB
  document (1.0 s against a 300 ms target) don't yet; the structural fixes
  are planned in `DESIGN.md` and deferred past this release.

The changes that led up to it, newest first:

- New `LexicalList`, a port of `@lexical/list`: `ListNode`,
  `ListItemNode`, `ListExtension`, `insertList`, `removeList`,
  `handleIndent`, `handleOutdent`, `handleListInsertParagraph`,
  `registerList`, `registerListStrictIndentTransform`, the list commands,
  `CheckListExtension` with `INSERT_CHECK_LIST_COMMAND`, `ListImportRules`
  (which `ListExtension` contributes to `DOMImportExtension`), `ListSchema`
  and the opt-in `WordListImportExtension` for lists pasted from MS Word.
  Lists serialize byte for byte as in JS.
- New `LexicalLink`, a port of `@lexical/link`: `LinkNode`,
  `AutoLinkNode`, `toggleLink`, `formatUrl`, `TOGGLE_LINK_COMMAND`,
  `LinkExtension` (with `validateUrl`, default `attributes` and URL paste),
  `LinkImportRules`, `AutoLinkExtension` with `autoLinkUrlMatcher`,
  `autoLinkEmailMatcher` and `createLinkMatcherWithRegExp`,
  `AutoLinkAnnounceExtension`, and `ClickableLinkExtension`, which opens a
  clicked link through a `LinkWindow` the app supplies. Links serialize byte
  for byte as in JS.
- New `LexicalCodeCore`, a port of `@lexical/code-core`: `CodeNode`,
  `CodeHighlightNode`, `CodeExtension` (Enter out of a code block, plain
  tabs), `CodeImportRules` with the VS Code paste overlay,
  `CodeIndentExtension` and `registerCodeIndentation`, and the line helpers
  (`getFirstCodeNodeOfLine`, `getStartOfCodeInLine`, `plainifyCodeContent`,
  `outdentLeadingSpaces`, …). Code blocks serialize byte for byte as in JS.
  There is no highlighter yet, and no gutter.
- New `LexicalMarkdown`, a port of `@lexical/markdown`:
  `convertFromMarkdownString`, `convertToMarkdownString`,
  `convertSelectionToMarkdownString`, `generateNodesFromMarkdownString`,
  `registerMarkdownShortcuts`, the built-in transformers (`HEADING`,
  `QUOTE`, `CODE`, the three lists, `LINK`, the text formats, `TRANSFORMERS`
  and its groups), the transformer types for custom ones, and
  `isTableRowDivider`. Transformers keep their JS regular expressions as
  `JSRegExp`, which runs JS regex source on ICU with UTF-16 indices. Import
  and export match JS byte for byte on all 149 cases of upstream's
  import/export table.
- The views draw list markers as the playground theme does: bullets by
  depth (•, ◦, ▪), numbers by depth (1., A., a., I., i.), and check boxes,
  with a checked item struck through. A click (AppKit) or a tap (UIKit) on
  a check box toggles the item without moving the selection. New
  `TextKitInputController.listMarkers`, `toggleChecked(_:)` and
  `checkboxItem(at:location:lineWidth:)`, `TextKitListMarker`,
  `TextKitListMarkerLayout` and `TextKitParagraphAttributes.listMarker`.
- `TextKitUpdate.restyled` lists text a commit leaves in place whose block
  changed what it passes down (a check list item checked, a list's type),
  so the views restyle it; until now such text kept its old look.
- An autolink takes the theme's `link` style, as `AutoLinkNode.createDOM`
  takes `theme.link`; it was drawn as plain text.
- `DataTransfer` reads and writes the `text` format as `text/plain` and
  `url` as `text/uri-list`, as browsers do.
- `LexicalTesting.withLargeStack` runs a test body on an 8 MB stack.
- `ElementNode.append(contentsOf:)` is `open`, so a subclass can override
  how it takes children, as `ListItemNode` does. Added
  `DOMNode.previousElementSibling` and `DOMNode.nextElementSibling`.
- `LexicalTesting.TestDecoratorNode` is `open`, so a test can subclass it
  as upstream's tests do.

- Dynamic Type on iOS: `LexicalUITextView` scales the theme's fonts with
  the content size category, as body text, and renders again when it
  changes.
- VoiceOver reads a decorator as its SwiftUI view's accessibility labels,
  or else its `getTextContent()`, on iOS and macOS.
- Dark Mode: `TextKitColor` can carry a dark variant (`withDark`), which
  the views resolve as a dynamic system color, and `TextKitTheme.default`
  has dark values. Before, every editor showed black text on a dark
  background in Dark Mode.
- `apps/lexical-playground-swift`: the Swift playground for iOS and macOS,
  with a toolbar (undo and redo, block type, text formats, clear
  formatting, alignment, indent), the tree view, JSON and HTML import and
  export, and settings (rich or plain text, debug view, editable).
- New `LexicalDevtoolsCore`: `generateContent`, the text of the playground's
  tree view (the tree with its selection, the commands and the editor's
  settings), or the state's HTML, indented. It matches
  `@lexical/devtools-core` on 38 documents and selections
  (`vectors/devtools/tree.json`). Link, mark and table nodes print as
  other nodes until those packages are ported.
- `CaretRange.iterNodeCarets` is lazy, as in JS: it returns a
  `StepwiseIterator` (now in `Lexical`, as `makeStepwiseIterator` is in
  `lexical`) instead of an array, so a loop that stops early no longer
  walks to the end of the range first, and a loop that changes the tree
  sees the changes. Use `next()`, `forEach` or `toArray()`. Backspace at
  the start of a paragraph walked to the start of the document; at 5,000
  blocks it went from 23 ms to 10 ms p50 (release).
- `getChildren()` and the other sibling walks read the node map once
  instead of resolving each node's latest version twice. Typing at 5,000
  blocks went from 2.8 ms to 1.7 ms p50, and Enter from 13.4 ms to 11.9 ms
  (release).
- Serializing an editor state to JSON is linear in its size: each string
  was appended through `String.UnicodeScalarView.append(contentsOf:)`,
  which copied the whole output so far. Stringifying a 3 MB document went
  from about 34 s to well under a second (release).
- Deleting a character no longer renders the whole document again to find
  where the caret moves: a caret move made before the update changes any
  node reuses the view's rendering. At 5,000 blocks a delete went from 81
  ms to 14 ms p95 (release). A character move now also walks only the
  line it crosses rather than every grapheme of the document, which takes
  the delete to 3.3 ms p95.
- The package supports iOS 26 and macOS 26 (it required iOS 27 and macOS
  27). CI also tests on the iOS 26 simulator.
- `LexicalUITextView` reports a triple (or later) tap as `CLICK_COMMAND`
  with the tap count as `detail`, after its paragraph selection, so
  `NormalizeTripleClickSelectionExtension` works on iOS.
- `IMEExtension`: `compositionKey` and `composingTextNode` signals for the
  IME composition in progress, set from the views' marked text.
- `NormalizeTripleClickSelectionExtension`: a triple (or later) click's
  block selection ends inside the clicked block instead of at the start of
  the next one, so formatting it no longer reaches the next block. It acts
  on `CLICK_COMMAND` with the click count as `detail`, which the views
  report after syncing their selection.
- `LexicalNSTextView` and `LexicalUITextView` host the editor's live
  region (`LiveRegionHost`): the `LexicalA11y` announcers' messages are
  spoken by VoiceOver as accessibility announcements, at high priority when
  the region is assertive. The view's `liveRegion` is the mounted region.
- `LexicalUITextView` works with the iOS software keyboard: IME
  composition (Japanese, Chinese, Korean) goes through the model instead
  of committing after each key, Return inserts a paragraph, typed keys
  merge into one undo step, and the system's undo (Command-Z, shake,
  three-finger swipe) undoes through the editor's history.
- `TextKitInputController.setSelectedRange` keeps the selection's anchor
  when the new range still ends at it, so a selection extended backward
  (Shift-Left) is backward in the model, as in a browser.
- DecoratorNodes' SwiftUI views now show in the views (they rendered as
  file icons), and a view can be created for an editor that already has
  content, such as `LexicalEditor` for a loaded document (it crashed).
  `TextKitInputController.renderAll(replacing:)` takes the length of the
  text the view shows.
- New `LexicalA11y` module: `AriaLiveRegionExtension` (a `LiveRegion` on a
  `LiveRegionHost` root or `owner`), `HistoryAnnounceExtension` and
  `EditorModeAnnounceExtension`. `RichTextExtension` now includes
  `HeadingAnnounceExtension`, which announces a block becoming a heading or
  ceasing to be one. `RootElementExtension` is added to `LexicalExtension`.
- The editor views are driven by the editor's extensions (`RichTextExtension`,
  `PlainTextExtension`, `HistoryExtension`, ...) instead of their own
  editing commands: key presses dispatch `KEY_DOWN_COMMAND`, text input and
  NSResponder selectors `BEFORE_INPUT_COMMAND`, IME marked text
  `COMPOSITION_START_COMMAND` / `COMPOSITION_END_COMMAND`, and the
  clipboard and drag and drop `COPY_COMMAND`, `CUT_COMMAND`,
  `PASTE_COMMAND`, `DRAGSTART_COMMAND` and `DROP_COMMAND` through
  `NSPasteboard` / `UIPasteboard`. `registerTextKitSliceEditing` is
  removed. The views are the editor's root element and implement
  `focus()`, `blur()`, `hasFocus`, `isConnected` and `caretFromPoint(_:_:)`.
- Editors handle `BEFORE_INPUT_COMMAND`, `COMPOSITION_START_COMMAND` and
  `COMPOSITION_END_COMMAND` by default, as in JS (in controlled mode).
- The views render with `TextKitTheme` (fonts, colors, paragraph styles,
  quote bars) and show DecoratorNodes' SwiftUI views as attachments.
  `TextKitInputController.onRender` delivers a `TextKitUpdate`: the styled
  edits, the paragraphs and decorators to style again, the selection and
  the tags.
- Each update copies the node map without rehashing it, so a keystroke in a
  5,000-paragraph document takes about a third of the time (release build on
  Linux: 11.5 ms to 3.9 ms p95).
- `LexicalTextKit` reconciles incrementally: `TextKitReconciler` turns each
  commit into `TextKitEdit` replacements for a `TextKitStorage`, and
  `TextKitInputController.onRender` now delivers those edits (one full edit
  for the first render and `setEditorState`) instead of the whole document.
- The editor views moved out of `LexicalTextKit`: `LexicalNSTextView` is in
  `LexicalAppKit` and `LexicalUITextView` in `LexicalUIKit`. Added
  `LexicalSwiftUI` with `LexicalEditor`, a SwiftUI view for an editor.
- Added `TextKitTheme` to `LexicalTextKit`: the native look of each
  `EditorThemeClasses` key (the playground's by default), resolving a text
  node's format, inline style and blocks into `TextKitTextAttributes` and
  `TextKitParagraphAttributes`.
- Added `LexicalClipboard`: copy and paste in the Lexical, HTML and plain
  text formats (`copyToClipboard`, `insertDataTransferForRichText`,
  `insertDataTransferForPlainText`, `getClipboardDataFromSelection`,
  `GetClipboardDataExtension`, `ClipboardImportExtension`), and drag and
  drop (`handleRichTextDrop`, `handlePlainTextDrop`,
  `writeDragSourceToDataTransfer`).
- `RichTextExtension` now handles copy, cut, paste, drop, dragstart and
  dragover.
- Added `LexicalPlainText`: `registerPlainText` and `PlainTextExtension`.
- `LexicalRootElement` gained `caretFromPoint(_:_:)`, which a view
  implements to resolve drop points; it returns `nil` by default.
- Editors built with `buildEditorFromExtensions` now rethrow errors from
  updates when no `onError` is configured, as in JS; they were swallowed.
- Added to `LexicalExtension`: `NodeStructureExtension`,
  `NodeSelectionExtension`, `EditorStateExtension`, `HorizontalRuleExtension`
  (`INSERT_HORIZONTAL_RULE_COMMAND`), `SelectBlockExtension`,
  `PreventSelectAllExtension`, `ClickAfterLastBlockExtension`,
  `DecoratorTextExtension` (`DecoratorTextNode`), `TabIndentationExtension`
  (`registerTabIndentation`) and `AutoFocusExtension`.
- Added node structure to core (`LexicalStructure.swift`): `NodeConfig`'s
  `children:` and `mergeAdjacent:`, `getDeclaredNodeStructure`, and a real
  `INTERNAL_isNodeStructureEnforced`. Paragraphs, headings and quotes
  declare `children: .inline`. Added `Editor.focus`.
- Added `LexicalHistory`: `registerHistory`, `createEmptyHistoryState`,
  `HistoryState`, `HistoryExtension` and `SharedHistoryExtension`.
- `Editor.setEditorState` called during an update now applies the state in
  a nested update, as in JS, instead of inline in the current one.
- Added `LexicalHeadless`: `createHeadlessEditor` and `HeadlessExtension`,
  which mark the editor headless and refuse a root element.
- `generateHtmlFromNodes` now works inside a legacy
  `editor.getEditorState().read { }` with no active editor, as in JS.
- The legacy `generateNodesFromDOM` now inlines `<style>` sheet rules into
  matching elements' styles before converting, as in JS.
- `RichTextExtension` now registers `CoreImportExtension` and
  `RichTextImportRules` (headings, quotes, the Google Docs title), and
  `ShadowRootQuoteRule` is available to import shadow root quotes.
- Added `DOMImportExtension` and `CoreImportExtension` to `LexicalHTML`:
  `defineImportRule`, the `sel` selector builders and `parseSelector`,
  `defineOverlayRules`, `BlockSchema`, `InlineSchema`, `NestedBlockSchema`,
  `RootSchema`, `distributeInlineWrapper`,
  `propagateTextAlignToBlockChildren`, `CoreImportRules`, the import
  context states (`ImportSource`, `ImportTextFormat`, `ImportTextStyle`,
  `ImportWhitespaceConfig`, `ImportOverlays`, `createImportState`,
  `getImportContextValue`, `withImportContext`), preprocessors with
  `inlineStylesFromStyleSheets`, and `generateNodesFromDOMViaExtension`.
  `LexicalExtension` gains `HorizontalRuleNode`.
- Added `DOMRenderExtension` to `LexicalHTML`: `domOverride`,
  `DOMRenderMatchConfig`, `DOMOverrideOptions`, the render context
  (`createRenderState`, `RenderContextRoot`, `RenderContextExport`,
  `getRenderContextValue`, `setRenderContextValue`,
  `updateRenderContextValue`, `withRenderContext`) and
  `getSessionDOMRenderConfig`. HTML export runs with the session's render
  config. `LexicalBuilder` now merges each extension's `html` config, as
  upstream does. `LexicalTesting` gains `prettifyHTML`.
- Added the `LexicalRichText` module: `HeadingNode`, `QuoteNode` (with
  `quoteShadowRootState`), their HTML importers and exporters,
  `registerRichText`, `RichTextExtension`, the escape-format triggers and
  `DRAG_DROP_PASTE`. Clipboard and drag handlers come with
  `LexicalClipboard`. `Editor.blur()` and `LexicalRootElement.blur()` are
  new; `SelectionGranularity` gains `.line`, and `SET_TEXT_FORMAT_COMMAND`
  now carries ordered `(format, value)` pairs.
- The upstream test utilities (the test editor, the test nodes and the
  model-shape helpers) are public in `LexicalTesting`.
- Added HTML import: `LexicalHTML.generateNodesFromDOM`, `importDOM` on
  nodes (`DOMConversionMap`, `DOMConversion`, `DOMConversionOutput`), the
  core nodes' importers, `HTMLConfig.import`, and the helpers
  `setNodeIndentFromDOM`, `setDirectionFromDOM`, `setFormatFromDOM`,
  `isInlineDomNode`, `isOnlyChildInBlockNode`, `isLastChildInBlockNode` and
  `findParentPreDOMNode`. It matches `@lexical/html` on the `html/import`
  vectors. Inlining `<style>` sheets is not ported yet.
- Added `DOMParser`, a pure-Swift HTML parser (WHATWG tokenizer, named
  and numeric character references, and the tree builder's head, body,
  table, list and formatting rules). It builds the same documents as
  jsdom's `DOMParser` for the `html/parse` vectors.
- Added the `LexicalHTML` module's export half: `generateHtmlFromNodes`,
  `generateDOMFromNodes`, `generateDOMFromRoot` and `appendNodeToHTML`,
  which match `@lexical/html` byte for byte (`html/export` vectors).
  `DOMExportOutput` gains `append` and `getChildNodes`; core gains
  `isBlockDomNode`.
- Added `createDOM`, `updateDOM`, `getDOMSlot` and `exportDOM` to nodes,
  with the core nodes' implementations (theme classes, inline styles, the
  `<b>`/`<i>`/`<s>`/`<u>` export wrappers), `EditorDOMRenderConfig`,
  `HTMLConfig` export overrides, `getDocument`, `DOMSlot`,
  `addClassNamesToElement`, `removeClassNamesFromElement`,
  `setDOMStyleFromCSS` and `setDOMStyleObject`.
- Added a small DOM to core (`DOMDocument`, `DOMElement`, `DOMText`,
  `DOMComment`, `DOMDocumentFragment`, `DOMTokenList`,
  `CSSStyleDeclaration`) with `innerHTML`/`outerHTML` serialization. Inline
  styles normalize values as jsdom does (`css/values` vectors), so HTML
  export can match upstream byte for byte.
- Added the `LexicalUtils` module: `dfs`, `reverseDfs`, the slot-aware
  traversals, `firstToLastIterator`/`lastToFirstIterator` (lazy, throwing
  `StepwiseIterator`s), `insertNodeToNearestRoot`, `insertNodeIntoLeaf`,
  `wrapNodeInElement`, `unwrapAndFilterDescendants`, `descendantsMatching`,
  `registerNestedElementResolver`, `restoreEditorState`, `eventFiles`,
  `handleIndentAndOutdent`, `onEscapeUp`/`onEscapeDown`, `makeStateWrapper`
  and `dedupeSelectionRects`. `LexicalSelection` gains `SelectionRect` and
  `filterSelectionRects`, the rect filter of `createRectsFromDOMRange`.
- Added the `LexicalSelection` module: `patchStyleText`, `setBlocksType`,
  `wrapNodes`, `getSelectionStyleValueForProperty`,
  `sliceSelectedTextNodeContent`, `trimTextContentFromAnchor`,
  `shouldOverrideDefaultCharacterSelection`, `moveCharacter` and the other
  `@lexical/selection` helpers. A root element reports computed styles
  (direction, writing mode) by conforming to `ComputedStyleProvider`.
- Added `getStyleObjectFromCSS`, which returns an ordered `StyleObject`, and
  `INTERNAL_isInlineContent` to core.
- Added keyboard and DOM event types (`KeyboardEvent`, `ClipboardEvent`,
  `InputEvent`, `DataTransfer`, …), the `KEY_*`, clipboard, drag and focus
  commands, `isExactShortcutMatch`, `compileKeyboardShortcuts` and a default
  `KEY_DOWN_COMMAND` handler that dispatches the same commands as JS on
  Apple and non-Apple platforms.
- Added `ClearEditorExtension`, `NestedEditorExtension`,
  `NormalizeInlineElementsExtension` and `KeyboardShortcutsExtension`. Extension `init` now takes the editor config
  `inout`, as JS mutates it.
- Added the `LexicalExtension` module: `buildEditorFromExtensions`,
  `LexicalBuilder`, `InitialStateExtension`, signals (a port of
  `@preact/signals-core`: `signal`, `computed`, `effect`, `batch`,
  `untracked`, `namedSignals`, `watchedSignal`) and the dependency helpers
  (`getExtensionDependencyFromEditor`, `getPeerDependencyFromEditor`, …).
  Core gains `defineExtension`, `configExtension`, `declarePeerDependency`,
  `Partial<Config>`, `shallowMergeConfig`, `safeCast` and `Editor.dispose()`.
- With a root element attached, commits now run the reconciler's model
  half: mutation listeners receive created, updated and destroyed nodes,
  `RootNode` caches its text, and elements take `textFormat`/`textStyle`
  from their first text node, as in JS.
- `editor.read()` warns when it is called from a commit listener while
  another update is pending, as JS does in development.
- Fixed: a mutation listener whose teardown was discarded could be replaced
  by the next one registered.
- Update, editable, decorator and text content listeners may return a
  `ListenerCleanup`, called before their next call and when they are
  unregistered, as in JS (`{ _ -> ListenerCleanup? in … }`).
- Added `createRefCountedRegistry(_:)`: registrations reference counted by
  key, activated on the first and torn down after the last release.
- Added `LexicalWarning`, an `Error` with a namespaced `code` and optional
  `data`, for `onWarn`.
- Added `mergeRegister(_:)`, which `lexical` exports: one clean-up that runs
  the given clean-ups in reverse order, once.
- Added `Editor.setRootElement(_:)` and `registerRootListener(_:)`. The root
  is the native view; attaching or detaching it resets the editor and
  commits the pending state again, keeping queued updates and their tags.
  A root conforming to `LexicalRootElement` reports `isConnected`; range
  selection changes notify `SELECTION_CHANGE_COMMAND` only while it is.
- `LexicalNSTextView` now builds its TextKit 2 stack itself; it had no text
  system, so it showed nothing.
- A committed state's node map is frozen as in JS's dev build: writing to it
  (for example after an `editor.read()` committed mid-update) throws.
  `drainMicrotasks()` also runs `setTimeout(0)` work, so the update-cascade
  guard fires as in JS. Errors from a queued commit go to
  `withUncaughtErrorHandler(_:_:)` (standard error by default) instead of
  `onError`, and an update started from a read-only context warns.
- An update that `onError` starts while handling a failed update is now
  queued until the failed update is cleaned up, as in JS, instead of running
  at once.
- `getRegisteredSubtypeMap(_:)`, and `withWarningHandler(_:_:)` to capture
  the warnings Lexical writes to standard error, such as the one
  `createEditor` now gives for a replacement without `withKlass`.
- `LexicalTextKit`: a first typeable editor, `LexicalNSTextView` and
  `LexicalUITextView` on TextKit 2, which turn typing, deletion, Enter and
  selection changes into commands and show what the model renders.
  `Editor.selectionMovement` lets a view supply the layout step that
  `Selection.modify` gives JS, so deletion within text works.
- `@LexicalNode(type:extends:…)` and `@Field(schema)`: a node class's
  `config()`, with one schema field per `@Field` property and a
  `getX`/`setX` pair for each. Adds a dependency on swift-syntax.
- Core model: nodes, editor, updates and transforms, commands and listeners,
  selection, NodeState, slots, carets, and byte-exact legacy and compact JSON.
- Serialization schemas: `arrayValue`, `arraySetValue`, `objectValue`,
  `unionValue` and `transformValue`, with `accepts` and union member
  selection as in JS. Schema declarations JS refuses now throw, so
  `config()` is `throws`.
- Node accessors a schema property reads or writes (`getStyle`, `setIndent`,
  `setTextContent` and the rest) are `open`, and importing JSON goes through
  them, so a subclass that overrides one owns its property as in JS.
- RangeSelection editing: `insertText`, `insertRawText`, `removeText`,
  `insertNodes`, `insertParagraph`, `insertLineBreak`, `extract` and
  `formatText`, with `insertNodes`, `formatText`, `setTextFormat`,
  `getCharacterOffsets`, `tokenizeRawText` and `generateNodesFromRawText`.
  `deleteCharacter`, `deleteWord`, `deleteLine` and `modify` handle the
  moves across decorators and blocks; moving by a character, word or line
  within text waits for the TextKit views, as JS waits for the DOM.
- Caret editing: `removeTextFromCaretRange`, `splitAtPointCaretNext`,
  `insertNodeToNearestRootAtCaret`, `splitTextPointCaret`,
  `splitTextPointCaretSlice`, `getAdjacentSiblingOrParentSiblingCaret` and
  `getAdjacentNodes`.
- `SchemaField(_:_:field:)` is `withField`: a property stored in a key-path
  field, carried across a clone with no `afterCloneFrom`.
  `getComposedSchemaFields(_:)` returns a class's composed schema.
- `setState` stores an `arraySetValue` state in its canonical form, and
  `createState(_:schema:)` takes an `unparse`. A text node without NodeState
  no longer merges with a neighbor that has state.
- Added block ids to `LexicalExtension` (`@experimental`):
  `BlockIdExtension` (`BlockIdConfig`, `BlockIdOutput`), `blockIdState`,
  `getBlockId`, `getBlockById`, `getBlockHandle`, `getBlockHandles`,
  `resolveBlockHandle` (`BlockHandleOptions`, `BlockHandleResult`),
  `MIN_BLOCK_HANDLE_LENGTH`, `isRootChildBlock`, `defaultIsIdentifiedBlock`
  and `generateBlockId`. Added `BlockIdHTMLExtension` (`BlockIdHTMLConfig`)
  and `BLOCK_ID_ATTRIBUTE`, `BLOCK_HANDLE_ATTRIBUTE` and
  `BLOCK_WRAPPER_ID_ATTRIBUTE` to `LexicalHTML`.
