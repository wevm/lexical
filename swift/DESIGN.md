# Design

The source of truth for how lexical-swift is built. Decisions were settled in
an interview with the maintainer (Q1–Q48 below refer to it); changing one
means updating this file in the same commit.

## Goals

- A pure-Swift port of Lexical for iOS 26 and macOS 26, with UIKit,
  AppKit, and SwiftUI editor views, so native apps behave like a Lexical web
  app. (Q4 first set iOS 27 and macOS 27; tmm lowered it once the package,
  its tests and the demo built and passed on iOS 26.5 and macOS 26.7 with
  no 27-only API. CI runs the iOS 26 simulator as well; macOS 26 is verified on
  tmm's Mac only, since no hosted macOS 26 image has Xcode 27. Swift 6.4
  (Xcode 27, which runs on macOS 26.6 or later) is the oldest toolchain
  supported: Swift 6.3 was supported in 0.1.9 and 0.1.10 only.)
- Open source, community quality; not meant to be upstreamed (Q1).
- Conforms to the upstream code on this fork's main, whose version is
  recorded in `UPSTREAM_VERSION`. The fork started from upstream main just
  after 0.53.0 (at 2b388b92d), so the first release targets the next upstream
  release. From then on only upstream release tags are merged, as
  `Merge upstream vX.Y.Z` commits; nightlies are ignored (Q6, Q22, Q44).

## Parity

- **Tier 1, exact:** the model and headless packages. Same inputs, same
  EditorState, same JSON bytes in both the legacy and compact forms (Q2, Q8).
- **Tier 2, behavioral:** the native editing surface. Checked by scenarios
  recorded from the upstream playground, compared as EditorState JSON plus
  selection in model terms (Q2, Q16).
- **JS is the reference** (Q5). A difference is a Swift bug unless it's a
  Tier 2 case listed in `parity/deviations.json` with a category:
  `platform-input`, `platform-selection`, `platform-clipboard`,
  `native-only`, or `webkit-bug` (Q45), or the Tier 1 exception below.
- **Platform standards first, then an API close to the web's.** Where the
  port meets the platform (fonts, text attributes, colors, input,
  accessibility), it does what Apple's frameworks do and recommend, and
  only then shapes the public API as close to the web's as that allows.
  Names and units follow the platform, and the CSS a document carries
  maps onto them: CSS `letter-spacing` is a theme's `tracking`, in points,
  as SwiftUI's `tracking(_:)`. A mechanism the platform doesn't use is not
  invented to mirror the web: a theme names fonts by family, and an app
  brings its own fonts by registering them, not through a per-view font
  resolver (see Theme). JS stays the reference for the model's behavior.

### The Tier 1 exception: unpaired surrogates

Settled by tmm after M1. A JS string can hold half of a surrogate pair,
which an offset inside an emoji leaves behind (`splitText`, `removeText`, a
selection there). A Swift `String` cannot: it stores Unicode scalars, so each
lone half becomes U+FFFD. U+FFFD is also one UTF-16 unit, so lengths and
offsets still agree with JS; only the text differs, and two halves merged
back stay two U+FFFD instead of re-forming the character. This is the one
allowed Tier 1 difference. Closing it would mean storing text as UTF-16
arrays under the String API, a cost on every text API for a state no real
editing produces (native input never splits a pair). Upstream tests or
vectors that depend on a lone surrogate are skipped as `deviation`, with a
note pointing here; fuzz vectors keep offsets off pair interiors.

### Integer properties

A schema's `numberValue()` accepts any finite number, and JS stores and
writes back what it read: a `format` of 1.5 or 1e300 exports as 1.5 or
1e300, while JS's bitwise operators read it as `ToInt32`. Swift keeps
`format`, `detail`, `textFormat`, `indent`, a list's `start` and an item's
`value` in an `Int`. A fraction or an out-of-range number parses to an
integer instead of trapping (the flags to the `ToInt32` JS's operators
read, indents clamped to `Int`'s range), and exports as that integer. No
editing produces such a document, so it is treated like the surrogates
(accepted by tmm, and listed in `parity/deviations.json` as
`model/integer-properties`): the property generators keep these numbers
integral and within 32 bits.

## Conformance tooling

- **Vectors** (Q25): `packages/lexical-conformance` runs the real upstream
  sources in Node and writes `vectors/*.json` (`{formatVersion, kind,
  description, cases}`, one case per line). CI fails when they're stale.
  Fuzz vectors use fixed seeds in CI; a local macOS-only JavaScriptCore mode
  runs long random-seed fuzzing. The Swift suites skip on the mirror, which
  doesn't carry the vectors.
- **Script vectors** (decided during M1): `vectors/scripts/*.json` are editor
  sessions written in a small JSON action language (`src/ops.ts`; node and
  selection methods by name, serialized nodes, named transforms and command
  handlers). JS records the state in both forms, selection, text and a log
  of transforms, handlers and listeners after every step; the Swift runner
  (`Tests/ConformanceTests/Ops.swift`) interprets the same scripts and must
  record the same. Fuzz vectors are scripts generated from fixed seeds. A
  headless JS editor has no window for `Selection.modify`, so scripts only
  delete within text where the model resolves it.
- **Property vectors** (decided after v0.1.4): `src/property.ts` draws
  random inputs with upstream's `@lexical/fast-check`, whose
  `nodeArbitrary` reads the serialization schema each node declares on
  `$config`, so every node property is drawn from the domain its parser
  accepts, present or absent. Two kinds, JS's answers recorded by
  `src/property.test.ts` from a fixed seed into `vectors/property/`:
  - `documents.json`: random editor states over every enforced node
    (rich text, list, link, code, overflow, hashtag), shaped as the editor
    builds them. Each records both JSON forms of the parsed state, a second
    parse when that is not a fixed point, text content, markdown export
    and HTML export (in jsdom). An input JS refuses records only that.
  - `sequences.json`: a random document, then random steps, each a
    selection set in one update and a command dispatched outside it as a
    key handler would (text insertion, the deletions, Enter, line breaks,
    text and element formats, indent and outdent, the list commands,
    `TOGGLE_LINK_COMMAND`, undo and redo), or `$setBlocksType`, on a rich
    text editor with lists, check lists, links, hashtags, code and history.
    The state, selection and text are recorded after every step. The
    editor gets the jsdom window with no root element, as upstream's unit
    tests have one; a headless editor has none, and its deletions throw
    reading `Selection.modify`. History is enabled with no merge delay.

  `PropertyTests` replays both byte for byte. The generators keep to what
  Swift can hold: text has no lone surrogates and points fall off pair
  interiors (above), integer properties are integers in range (below),
  and inline styles are either no declaration or valid ones, because the
  Swift DOM keeps a declaration jsdom drops as invalid (see the DOM, in
  the M2 conventions).
  The nightly `Swift property run` workflow (`swift-property.yml`, Linux,
  not gating) draws fresh seeds in `src/propertyNightly.test.ts`: Swift
  answers each candidate over two named pipes from the `PropertyServer`
  suite, a trap counting as a failure, so fast-check shrinks against
  Swift's real answers. It prints the seed and the minimized input, which
  goes into `src/propertyRegressions.ts` so the checked-in vectors replay
  it from then on.
  `@lexical/fast-check` has no ledger entry: it generates test inputs in
  JS and ships nothing a Swift app would call, so there is no port to hold
  to its tests. Its arbitraries are used, not ported; a Swift version would
  only be needed for property tests written in Swift, and the oracle here
  is JS.
- **Parity ledger** (Q15, Q34): `parity/upstream-tests.json` lists every
  upstream unit test of the packages in `parity/packages.json`. Each is
  ported (`@Test(.upstream("<id>"))`) or skipped in `parity/skips.json` with a
  reason: `dom-only`, `react-only`, `out-of-scope-package`,
  `covered-by-vector`, `deviation`. Packages marked `enforced` fail CI on
  anything neither ported nor skipped.
- **Tier 2** (Q16, Q29, Q35): upstream Playwright specs translated into a
  neutral scenario format, keeping their names. Expected results are recorded
  in WebKit with Apple platform flags; a Swift runner replays them on the real
  text view through `UITextInput` / `NSTextInputClient`. A small XCUITest set
  covers real keyboard, IME, dictation, and Writing Tools. v0.1.0 covers every
  in-scope rich-text and plain-text spec.
- **Benchmarks** (Q32). Targets, on 5,000 paragraphs: under 8 ms p95 from
  keystroke to reconcile, and under 300 ms p95 from JSON to rendered
  storage. The rows time Lexical's share (a plain UTF-16 storage without
  layout); a real `NSTextStorage` adds its own layout cost, measured on
  devices rather than gated. On the Linux CI runner in release:
  - **Keystrokes gate** (the `Benchmarks` job of `swift.yml` fails on a
    miss): typing and deleting 1.5–2.2 ms p95, Enter and joining
    paragraphs 3.3–4.2 ms. Typing in a 200-line code block highlighted by
    tree-sitter gates too, at about 4.9 ms p95: the tokenizer re-types
    only the edited lines and returns its last tokens for the rest.
  - **Load is reported, not gating yet**: 253 and 306 ms p95 on two runs
    of one commit (parse 150–180 ms of it), so a gate would fail at
    random. Trimming instructions doesn't move it (10% fewer instructions
    gave about 2.5% less time): it is bound by allocation, about 330,000
    nodes plus the intermediate JSON tree. It gates once it holds with
    margin, which needs building nodes from the JSON bytes without that
    tree.

## Architecture

- **Core API mirrors JS** (Q7): `$getRoot()`, `getWritable()`, and the rest,
  so ported code diffs cleanly against upstream. An idiomatic facade sits on
  top for app developers. Internals are `package`, not `public`.
- **Offsets are UTF-16 code units** everywhere (Q26).
- **Threading** (Q27): the core `Editor` is non-`Sendable` and bound to the
  thread or actor that created it; `$functions` find the active editor through
  a task-local or thread-local. Only the UI modules are `@MainActor`.
- **Linux** (Q24): every non-UI module builds and tests on Linux.
- **Nodes** (Q30): a node's `config()` is the runtime form of `$config`, from
  which `clone` and JSON import and export in both forms, with schema key
  order, are derived. Built-in nodes write it by hand. An optional
  `@LexicalNode` macro writes it from `@Field` properties, with accessors. It
  ships in its own `LexicalMacros` product (the declarations, over the
  `LexicalMacrosPlugin` compiler plugin) since 0.2.0, so an app that doesn't
  use it builds no swift-syntax and has no macro to trust in Xcode; SwiftPM
  has no binary macros, and swift-syntax prebuilts cover only some
  toolchains.
- **Composition** (Q18): the upstream extension API (`defineExtension`).
- **HTML and clipboard** (Q17): a Swift DOM abstraction over a pure-Swift HTML
  parser, byte-exact HTML export, and a clipboard carrying
  `application/x-lexical-editor`, HTML, and plain text.
- **Rendering** (Q11, Q12): one TextKit 2 text view per editor. The
  reconciler targets a protocol, not the view. Thin `UITextView` and
  `NSTextView` subclasses, a SwiftUI `LexicalEditor` wrapping them, and
  DecoratorNodes rendered as SwiftUI views.
- **TextKit reconciler** (Q11, Q32): `TextKitReconciler` turns each commit
  into replacements of UTF-16 ranges (text plus its runs) that the views apply
  to their storage through `TextKitStorage`, walking the trees as
  `$reconcileRoot` does: clean, uncloned subtrees are skipped, an uncloned
  element reconciles only its dirty children, and a cloned one splices what
  changed between its unchanged first and last children. A full reconcile
  (`setEditorState`, error recovery), which the update listener payload now
  reports in a package-only `dirtyType`, renders the whole document as one
  edit. The document stores each child's location relative to its parent, so
  an edit shifts only the later siblings of its ancestors and points are
  found by binary search; a typing keystroke on 5,000 paragraphs reconciles
  in about 0.2 ms in a debug build, and what remains of the keystroke is the
  core update (mostly the node map copy).
- **Input is model-first** (Q28, Q40): every native input becomes the command
  JS would dispatch (text input, NSResponder selectors, paste, drop,
  dictation, spellcheck, autocorrect, Writing Tools, text replacement). The
  text view edits its own content only for the iOS keyboard's plain typing
  and Backspace, as a browser does for the text JS lets it insert, and the
  edit replays as that input; IME marked text commits through the
  `compositionend` path.
- **Theme** (Q13): keys match JS `EditorThemeClasses`. The native look is a
  separate `TextKitTheme` keyed by the JS key paths joined with dots
  (`text.bold`, `heading.h1`, `quote`), defaulting to the playground's CSS,
  while the editor's `theme` config stays the JS class map. Attributes resolve
  in the DOM's cascade order (root, ancestors outside in, `text.*` keys as one
  element's classes, then the inline `style`) into platform-neutral
  descriptors that the views map to fonts.
  A theme's `fontFamily` names families, as CSS `font-family` does, and
  the views find them through the platform's font manager. An app's own
  fonts are found once it registers them the platform's way, the native
  counterpart of `@font-face`: `UIAppFonts` (iOS) or
  `ATSApplicationFontsPath` (macOS) in its Info.plist, or
  `CTFontManagerRegisterFontURLs` with the `.process` scope at launch
  (WOFF2 files register too). There is no per-view font resolver (#237).
  A theme color can carry a dark variant (`TextKitColor.withDark`), which
  the views turn into a dynamic system color. The playground is light only,
  so the default theme's dark values are the port's own: light text,
  dimmed secondary text and bars, a dark code background, a translucent
  red past the character limit and a lighter link. Colors from inline CSS
  have no variant and look the same in both appearances, as on the web.
- **Accessibility** (Q41): VoiceOver, Dynamic Type, RTL and `direction`, full
  keyboard access on macOS.
- **Collaboration** (Q14, Q20): deferred. NodeKeys, update tags, and dirty
  sets match JS, and History is replaceable, so a binding can come later.

## Port conventions (decided during M1, for tmm to review)

These are reversible choices made while porting, under Q7 and Q27.

- **No `$` prefix.** Swift identifiers cannot start with `$`, so
  `$getRoot()` is `getRoot()`, `$createTextNode` is `createTextNode`,
  `$isTextNode` is `isTextNode`, `$create` is `create`. Doc comments name the
  JS function in backticks so a search for the JS name finds the port.
- **Errors throw.** JS `invariant` and `devInvariant` become a thrown
  `LexicalError` carrying the same message, so almost every API `throws`. Dev
  checks always run, because the vectors and tests come from the JS dev build.
- **Module state is per thread.** The JS module-scope variables (active
  editor and state, read-only mode, key and UID counters, compact export,
  export memo) live in a `ThreadContext` in thread-local storage, saved and
  restored around updates as JS does.
- **Microtasks** are a per-thread queue, drained by `drainMicrotasks()`;
  `editor.read()` force-commits as in JS.
- **Ordered collections.** `JSMap` and `JSSet` are insertion-ordered
  reference types whose iteration sees changes made during it, like JS `Map`
  and `Set`. `JSONObject` keeps key order the way a JS object does, array-index
  keys first, and holds `undefined` (`nil`), which `stringify` skips.
- **Schemas** (`SchemaField`, `NodeConfig`) are the runtime form of
  `$config`, and the documented way to write a node. `@LexicalNode` (in
  `LexicalMacros`) generates them from `@Field` properties (`withField`), in
  declaration order, with `getX`/`setX` accessors. Fields with custom
  accessors (`withAccessors`) and the built-in nodes, whose properties all
  have them, write `SchemaField`s by hand. A schema's
  values are `JSONValue?`.
  A field's accessors are closures on its `SchemaField`, not names resolved
  by reflection, so the JS tests of accessor naming are skipped as
  deviations. `transformValue` maps JSON to JSON. Values are immutable, so
  where JS compares two containers by reference the port compares them by
  content, and freezing has nothing to do.
- **Declarations throw where they are made.** A combinator JS refuses with
  an invariant (`numberValue` with an empty domain, `enumValue([])`, a
  nested `arraySetValue`) throws `LexicalError`, so `config()` is
  `throws`. A class whose `config()` throws gets type `""`, and registering
  it throws that error.
- **NodeState** values are typed (`StateConfig<V>`). `unparse` is required
  unless the value is `JSONValueConvertible`.
- **Carets** are one `PointCaret` value whose `kind` (`sibling`, `child`,
  `text(offset:)`) is the JS caret class; `SiblingCaret`, `ChildCaret` and
  `TextPointCaret` are aliases of it.
- **Slots** keep their map in a value type (`SlotMap`), so a writable host
  never shares the frozen version's map.
- **Other packages' nodes in core tests.** Where a core test uses a node from
  another package only for its structure, the core test nodes stand in:
  `TestInlineElementNode` (inline, `canBeEmpty` false) for `LinkNode` and
  `MarkNode`, `TestElementNode` for list containers. A test that depends on
  that package's own behavior (list normalization, table shadow roots,
  `HeadingNode.insertNewAfter`) is skipped as `out-of-scope-package` until the
  package is ported.
- **Selection movement without layout.** JS moves a selection by a
  character, word or line through `Selection.modify`, after
  `$modifySelectionAroundDecoratorsAndBlocks`; the TextKit views supply
  that layout step as `Editor.selectionMovement`. Without one the port
  follows JS without the DOM's: an editor with no root element has no
  window, so the step throws ("window object not found"), as headless JS
  does; one with a root element (the tests' `TestRootElement`) stops after
  the first step, as JS under jsdom does, whose selection has no `modify`.
  `TestLinkNode` in the tests copies LinkNode's core-facing overrides
  (`canInsertTextBefore/After`, `insertNewAfter`, `extractWithChild`).
- **Duck-typed JS checks become protocols.** `'__language' in node` (a code
  block, in `insertNodes`) is `CodeLanguageNode`, and
  `__isInlineFormattable` is `InlineFormattableNode`, which `TextNode`
  adopts.
- **Parameterized upstream tests** become one Swift test with `arguments:`,
  carrying one `.upstream(...)` trait per upstream case.
- **Unpaired surrogates** become U+FFFD; settled as the Tier 1 exception
  (see Parity).
- **GenMap is not ported** (settled by tmm after M1). JS keeps the node map
  in a generational `GenMap`, so cloning a large state is O(1) with copy on
  first write; the Swift node map is a `JSMap` that copies on clone. Behavior
  is the same, so the GenMap tests are deviations. Revisit only if the M4
  benchmarks (5,000 paragraphs) show the node-map copy is too slow.
- **Expectations that come from the DOM.** Upstream unit tests mount a
  `contenteditable` root, so some expected values only hold after the
  reconciler or a DOM selection round trip has run (`RootNode.__cachedText`
  is filled by the reconciler; `applyDOMRange` normalizes element points to
  text points). Where the rest of the test is about the model, the port
  asserts what the headless JS editor produces, checked by running upstream
  headless, and says so in a comment. Tests about values the reconciler
  computes (`__cachedText`, mutations) mount their editor on a test root, so
  the model reconciler runs (see below).
- **The root element is the native view.** `setRootElement(_:)` takes
  `AnyObject?` and does the model half of the JS method: reset the editor,
  commit the pending state again with `history-merge` (keeping queued
  updates and tags), and run root listeners. Styling, events and the
  mutation observer are the views' job. With a root set, a changed range
  selection dispatches `SELECTION_CHANGE_COMMAND`, as in JS, while the root
  is connected: a root that conforms to `LexicalRootElement` reports
  `isConnected` (a view: whether it is in a window), and any other root
  counts as connected. The TextKit views will call it when the incremental
  reconciler lands.
- **The reconciler's model half is in core** (`LexicalReconciler.swift`).
  While a root is attached (and the editor is not headless), each commit
  walks the previous and next trees as `$reconcileRoot` does, with a
  `ReconciledNode` in place of each keyed DOM element. It reports created,
  updated and destroyed nodes to mutation listeners, fills
  `RootNode.__cachedText`, derives `__textFormat`/`__textStyle` from each
  element's first text, collects decorators, re-creates a node whose
  `updateDOM` returns true (its subtree is created again), and recovers
  from a failure with a full reconcile, as JS does. Rendering is the views'
  job. Three differences: the children fast paths (suffix splicing, the
  same-size walk) are not ported, since they only save DOM work; every
  element other than the root takes its cached text from
  `getTextContent()`, because Swift cannot ask whether a subclass overrides
  it (JS does so only for elements that override it); and no DOM is kept,
  so `updateDOM` gets what `createDOM` makes of the previous node, and a
  class that leaves `createDOM` or `updateDOM` to the base method (a Swift
  node need not render to the DOM) keeps its DOM, where JS throws. Unit tests whose upstream editor is
  mounted use `createMountedTestEditor()`. `@lexical/selection`'s
  `LexicalSelection.test.tsx` drives a React editor through the DOM; its
  port keeps those steps in model terms in the test (the mounted DOM shape,
  `$internalResolveSelectionPoints` for a native selection change, and the
  utils' `Selection.modify` polyfill as an `Editor.selectionMovement`).
- **Overriding `getTextContent` alone.** JS gives a class that overrides
  `getTextContent` but not `getTextContentSize` a size delegated to
  `getTextContent()`. Swift cannot detect the override, so a Swift node that
  overrides `getTextContent` must override `getTextContentSize` too.
- **Listener clean-ups.** In JS any update, editable, decorator or text
  content listener that returns a function has it called before its next
  call and on teardown. Swift keeps the `Void` listener types and adds an
  `@_disfavoredOverload` of each `register…Listener` taking a closure that
  returns `ListenerCleanup?`. Plain closures resolve to the `Void` form; a
  closure that returns a clean-up spells its type
  (`{ _ -> ListenerCleanup? in … }`). Two unlabeled overloads that differ
  only by return type are otherwise ambiguous for multi-statement closures.
- **Deep inputs and the stack.** Algorithms recurse where upstream's do;
  HTML import, for one, recurses once per DOM level. A debug build uses
  about 4 KB of stack per level, so the 128-level cost cases of
  `BlockIdHTMLWrapperImport.test.ts` overflow the 512 KB stack Swift
  Testing's threads get on Darwin (Linux gives them 8 MB). Such a test runs
  its body in `LexicalTesting.withLargeStack`, an 8 MB thread, rather than
  with a smaller input. Before a push, `ulimit -s 512` and a full
  `swift test` reproduce the Darwin limit on Linux.

## Extension conventions (decided during M2, for tmm to review)

Reversible choices made porting `@lexical/extension` under Q18.

- **Extensions are classes.** `LexicalExtension<Config, Output, Init>` is a
  `final class`, because the builder tells extensions apart by identity, as
  JS does. It is `@unchecked Sendable` so an extension can be a global
  `let`, as JS defines them at module scope. `defineExtension` has an
  overload for each combination of `config`, `init` and `build` left out,
  because Swift generic parameters have no defaults. An extension with
  no config has `EmptyConfig`; no output or init is `Void`. The
  `InitialEditorConfig` fields (namespace, theme, editable, onError,
  `$initialEditorState`, …) are grouped in `editorConfig:`, and
  `nodes: { [...] }` is the deferred form.
- **Partial configs record which keys are set.** `Partial<Config>` holds
  key-path overrides, written `configExtension(Ext) { $0.disabled = true }`.
  A custom `mergeConfig` reads `partial.rules` as `nil` when the key is
  absent, as JS tests `partial.rules`. For an optional key,
  `$0.set(\.b, nil)` overrides with `nil` (JS `{b: null}`); assigning `nil`
  through the member unsets it. Peer configs name the peer's config type:
  `declarePeerDependency("Pair", config: PairConfig.self) { ... }`.
- **Signals are a port of `@preact/signals-core` 1.14.4** (`Signals.swift`,
  MIT), with the same graph and effect order; its expected order is checked
  against the real package. Values compare with `==` when `Equatable` and
  by identity for objects, where JS compares by identity, so setting an equal
  struct does not notify. Accessors can't throw, so an effect that throws
  while a `value` setter flushes is reported as uncaught; `try set(_:)`
  rethrows it. An effect body that returns a clean-up spells its type
  (`{ () -> (() -> Void)? in ... }`), like the listener clean-ups.
  `namedSignals(config)` reads as `output.disabled.value` through dynamic
  member lookup.
- **`dispose()` is on `Editor`.** JS returns `LexicalEditorWithDispose`;
  every Swift `Editor` has `dispose()`, which does nothing unless the
  builder made it. Tests write `defer { editor.dispose() }` for `using`.
- **`HMRExtension` is not ported.** It carries the editor state and history
  across a bundler's hot module replacement (`import.meta.hot`), which
  Swift has no equivalent of; its tests are `deviation` skips.
- **`SelectionAlwaysOnDisplayExtension` asks the root to show the
  selection.** JS marks the selection with positioned elements whenever
  the document's selection leaves the root. A native view keeps its own
  selection, so `selectionAlwaysOnDisplay` (LexicalUtils) calls each
  root's `LexicalRootElement.selectionAlwaysOnDisplay()`:
  `LexicalUITextView` adds the selection to its highlights while it is not
  the first responder, and `LexicalNSTextView` does nothing, since AppKit
  already draws an unfocused selection. `onReposition`, which receives the
  marking elements, is not ported.
- **`NodeSelectionDataSelectedExtension` is not ported.** It toggles an
  attribute on a selected node's DOM element so CSS can outline an
  `ElementNode`. The views have no element to mark: they draw node
  selections from `TextKitUpdate.selectedNodes` (a decorator's view, an
  outlined horizontal rule), and an app that styles another selected node
  follows it with `NodeSelectionExtension`'s `watchNodeKey`. Its tests are
  `dom-only`. `NormalizeTripleClickSelectionExtension` and `IMEExtension`
  are ported (see Native surface conventions).
- **`OutputComponentExtension` is not ported.** It is a TypeScript type
  for an extension whose output carries a React component, which
  `@lexical/react`'s `ExtensionComponent` renders; SwiftUI apps hold their
  views directly.
- **`PreventSelectAllExtension` registers nothing.** In JS it stops a
  `keydown` inside a decorator's DOM from reaching Lexical; key events reach
  the views, never a control inside a decorator, so only its config and
  `disabled` signal are ported, for `SelectBlockExtension` to depend on.
- **`ClickAfterLastBlockExtension` handles `CLICK_COMMAND`.** JS listens
  for `mousedown` and `click` on the root element and checks the click is
  below the last block's bounding rect; Swift handles `CLICK_COMMAND` at
  `COMMAND_PRIORITY_CRITICAL` when its `targetKey` is `"root"`, which the
  views send only for a click past the last block. The `shouldInsertAfter`
  predicate runs once, inside the update, where JS runs it on `mousedown`
  and again on `click`.
- **`HorizontalRuleExtension` selects on `targetKey`.** A click whose
  `CLICK_COMMAND` `targetKey` is a horizontal rule toggles a NodeSelection
  of it, where JS compares `event.target` with the rule's DOM. The
  `selected` theme class (a mutation listener that edits the DOM) is not
  ported: the views draw the selection. `NodeSelectionExtension` is ported
  for its `watchNodeKey` output, which no view reads yet.
- **`AutoFocusExtension` focuses through `LexicalRootElement`.** It calls
  `Editor.focus`, then asks the root element `hasFocus` and calls its
  `focus()`, where JS reads `document.activeElement`. `Editor.focus` does
  not touch `autocapitalize`, which native views don't have.
- **`TabIndentationExtension` indents are `Int`.** `maxIndent` is `Int?`,
  and 0 means no maximum, as JS tests `!maxIndent`; fractional indents are
  `deviation` skips. It keeps private copies of `@lexical/utils`'
  `$getNearestBlockElementAncestorOrThrow` and `$handleIndentAndOutdent`,
  as `HorizontalRuleExtension` does of `$insertNodeToNearestRoot`, because
  `LexicalExtension` does not depend on `LexicalUtils`.
- **`DecoratorTextNode` has no `$applyFormatToDom` alias.** The method is
  `applyFormatToDom` only; the deprecated alias's test is a `deviation`
  skip.
- **Node structure (`LexicalStructure.swift`) instantiates to probe.**
  `NodeStructureExtension` makes `INTERNAL_isNodeStructureEnforced` real,
  as in JS. Reading `isInline` from a class creates an instance with a
  probe key (which skips the registration check), where JS calls the
  prototype method. Every class but root counts as having instance rule
  inputs, because Swift can't tell an overridden method; the inputs are
  kept on the node version and not cloned. The merge, split and lift hooks
  are protocols (`NodeStructureMergeHook`, …) instead of methods looked up
  by name, and the structure code calls `elementSplice`, `ElementNode`'s
  own splice, where JS calls `ElementNode.prototype.splice`.
- **`NormalizeInlineElementsExtension` adds its transform to every element
  class.** JS adds it only to classes that override `isInline`, which Swift
  can't detect; the transform does nothing for a node that isn't inline.
- **Computed styles come from the root element.** `@lexical/selection`
  reads `getComputedStyle` of a node's DOM for `direction` and
  `writing-mode`. In Swift the root element answers through
  `ComputedStyleProvider.computedStyle(forKey:)`; the views will conform.
  Without a provider there is no computed style, as in JS for a node that
  isn't rendered. `createDOMRange` and `createRectsFromDOMRange` are not
  ported: the views measure through TextKit.
- **Style objects keep property order.** `getStyleObjectFromCSS` returns a
  `StyleObject`, ordered like a JS object's keys, so `patchStyleText`
  writes CSS in the same order as JS. A patch is `KeyValuePairs` for the
  same reason. As in JS, it closes a string or parentheses left open at the
  end, and leaves a space where dropping a comment would join a `/` and a
  `*`, so what `getCSSFromStyleObject` writes parses back the same.
- **An editor state is exported and read with its editor active.**
  `EditorState.toJSON(_:editor:)` (JS's `toJSON({compact, editor})`) keeps
  the editor of the enclosing read or update active by default,
  `Editor.toJSON` and `serializedDocumentFromEditorState(editor:)` pass
  theirs, and history compares nodes with the editor active, so a node
  whose `exportJSON` or `getTextContent` calls `getEditor()` works there.
- **Iterators are lazy and throw.** `$firstToLastIterator`, `$dfsIterator`,
  `CaretRange.iterNodeCarets` and the others re-read the tree at each step
  in JS, so a loop that moves nodes sees the moves. Swift returns a
  `StepwiseIterator` (in `Lexical`, like `makeStepwiseIterator`) with a
  throwing `next()` (and `forEach`, `map`, `toArray`), not a `Sequence`,
  because `IteratorProtocol.next()` can't throw.
- **`@lexical/utils`' DOM helpers belong to the views.** `markSelection`,
  `positionNodeOnRange`, `selectionAlwaysOnDisplay`, `calculateZoomLevel`,
  `getScrollParent` and `mediaFileReader` are not in `LexicalUtils`; the
  rect filtering they share is (`filterSelectionRects`,
  `dedupeSelectionRects`), on `SelectionRect`.

- **The DOM is a small model of jsdom's.** `createDOM`, `exportDOM` and
  HTML import and export run on `DOMDocument`/`DOMElement` in core
  (Q17). Upstream's tests see jsdom, so serialization escapes as jsdom does
  and `CSSStyleDeclaration` normalizes values the way jsdom's declaration
  does for what Lexical writes: colors to `rgb()`, trimmed numbers, `0px`,
  lowercase keywords, `calc()` of a product. The `css/properties` vectors
  generate the accepted property table (`CSSProperties.swift`) and the
  `css/values` vectors pin the normalization. Unlike jsdom it does not
  reject values it can't parse; it keeps them with whitespace collapsed.
  `DOMParser` is a pure-Swift WHATWG parser checked against jsdom by the
  `html/parse` and `html/entities` vectors. It leaves out templates,
  framesets, the `<select>` and `<ruby>` insertion modes, and SVG/MathML
  name case adjustment, which pasted rich text does not need; their
  content parses as body content.
  `importDOM` is a class method returning a `DOMConversionMap`. JS skips a
  class whose static `importDOM` is inherited unchanged; Swift can't tell
  and registers it again, which changes nothing.
  `getDocument()` is one document per thread, as JS has one global
  `document`. `DOMSlot` is the base slot only: `ElementDOMSlot`'s managed
  line breaks and decorator anchors belong to the DOM reconciler, which the
  views replace.
  `DOMRenderExtension` (`@experimental` upstream) compiles its overrides
  into the editor's `EditorDOMRenderConfig` as JS does, with the same
  ordering (class overrides by class depth, then predicates, then
  wildcards) and the render context (`createRenderState`,
  `withRenderContext`, editor and session gates). Overrides have no
  `getSlotTargetElement`, and toggling an editor gate runs a full
  reconcile rather than recreating DOM. Upstream tests that read the
  reconciled DOM of a root element are `dom-only`; the ones on export and
  render context are ported.
  `DOMImportExtension` (rules, `sel` selectors, overlays, schemas, the
  import context and session, preprocessors) follows JS rule for rule.
  Selector regexes are Swift `Regex`, and captures are `RegExpMatch`
  values (`[0]` the match, then the groups). `$inlineStylesFromStyleSheets`
  has no CSSOM to read: it parses each `<style>` sheet's style rules
  (`parseStyleSheet`, skipping at-rules, as jsdom's CSSOM parses them) and
  matches their selectors with `querySelectorAll` (compound selectors,
  combinators, attribute operators, and the pseudo-classes of a static
  document as jsdom's selector engine matches them), skipping any selector
  outside that, as JS skips one `querySelectorAll` rejects;
  `html/import-extension` and `html/import-style` pin it against jsdom.
  The declaration expands the `font` shorthand into its longhands as
  jsdom's does, quirks included (`css/declarations`). `HorizontalRuleNode` is in
  `LexicalExtension`, with `HorizontalRuleExtension` (insert command and
  click selection).

- **Rich text (`LexicalRichText`).** `registerRichText` handles the
  commands as JS does on a browser without `beforeinput`: native views
  have no `beforeinput` to fall through to, so the `IS_IOS`/`IS_SAFARI`
  early returns of Backspace and Enter are left out, as upstream's unit
  tests (jsdom) leave them out. Key events reach the editor, never a
  control inside a decorator, so the decorator pass-through of Backspace
  and Delete has no equivalent; a click keeps a NodeSelection when its
  `targetKey` is the selected node or inside it, where JS tests
  `dom.contains(event.target)`. Up/down next to a block decorator asks
  `Editor.selectionMovement` for a `.line` move where JS probes
  `Selection.modify`; inline-grid line navigation (a CSS layout probe) is
  left out. The copy, cut, paste, drop and drag handlers use
  `LexicalClipboard`. Their embedded-input checks are left out, because a
  native control inside a decorator handles its own clipboard, and so is
  the iOS text-file drop fall-through, a WebKit quirk. `RichTextExtension` depends on
  `NormalizeInlineElementsExtension`, `NormalizeTripleClickSelectionExtension`
  (as `PlainTextExtension` does), `HeadingAnnounceExtension`,
  `CoreImportExtension` and its own import rules; the M3 event extension
  Dragon is not ported yet. `HeadingNode.insertNewAfter()` (no selection) is a separate
  method, because Swift's override takes a non-optional selection.
  `QuoteNode.isShadowRoot()` can't throw, so outside a read or update it
  reads the node it is called on. `SET_TEXT_FORMAT_COMMAND` carries
  ordered pairs, as a JS object keeps its keys in order.
- **History (`LexicalHistory`).** `HistoryState` is a class, so editors
  share one by reference as JS shares the object. The default clock
  (`historyDateNow`) reads milliseconds on a monotonic `ContinuousClock`
  where JS reads `Date.now()`; only differences matter. `HistoryConfig.disabled`
  defaults to `false`, where JS disables history when there is no `window`.
  `registerHistory` takes `delay` and `maxDepth` as plain values or as
  signals through two overloads. `SharedHistoryExtension` does not re-link
  after an HMR restore, since `HMRExtension` is not ported.

- **Clipboard (`LexicalClipboard`).** The export and import stacks
  (`GetClipboardDataExtension`, `ClipboardImportExtension`,
  `ClipboardDOMImportExtension`) and the JSON and HTML payloads follow JS;
  objects keyed by MIME type are a `MimeTypeMap` that keeps insertion
  order. Native platforms have no DOM clipboard, so `copyToClipboard` is
  synchronous and only fills a `DataTransfer`: the event's, or, without an
  event, a `pasteboard` the view then writes, where JS fires a `copy` event
  at the document. It also skips JS's check that the DOM selection is inside
  the editor. `caretFromPoint` is left out, as it hit-tests browser layout:
  the root view resolves drop points instead
  (`LexicalRootElement.caretFromPoint(_:_:)`), and the drop handlers take
  that caret, and `nil`
  declines the drop as an unresolved point does in JS. A cross-editor drop
  doesn't dispatch `deleteByDrag` at the source editor's root, since there
  is no shared DOM to find it in; the source view removes the dragged range
  when its drag session ends as a move. Trusted Types (`trustHTML`) don't
  exist outside a browser, so pasted HTML is parsed as is, and the
  `console.error` of a failed default importer goes to `consoleWarn`.

- **Block ids (`BlockIdExtension`, `BlockIdHTMLExtension`).** Ids,
  handles and derived ids match JS byte for byte. A Swift `String` holds no
  lone surrogates or non-string values, `generateBlockId` uses
  `SystemRandomNumberGenerator` (so there is no missing-`crypto` error), and
  the frozen-state lookup cache keeps only the last state where JS keeps a
  `WeakMap`.

- **Headless (`LexicalHeadless`).** JS replaces the DOM-only methods of a
  headless editor with throwing stubs. Swift can't replace a method on an
  instance, and `getRootElement`, `registerRootListener` and the others
  don't throw, so a headless editor refuses only `setRootElement` (through
  a guard the editor runs first); the rest behave as on an editor with no
  root. The Swift DOM needs no host window, so `withDOM` from
  `@lexical/headless/dom` is not ported.

## Native surface conventions (decided during M3, for tmm to review)

- **A triple click is trimmed when the view reports it.**
  `NormalizeTripleClickSelectionExtension` handles `CLICK_COMMAND` with a
  `detail` (click count) of 3 or more and moves the focus of the block
  selection back into the clicked block. JS arms on the triple click's
  `mousedown` and trims the next `selectionchange` that matches the DOM,
  because the browser reports its selection asynchronously; a native view
  has synced its selection when it reports the click (`NSTextView` tracks
  the mouse inside `mouseDown(with:)`), so there is nothing to arm, cancel
  or match. The views report the click count as `detail`. On iOS a
  gesture recognizer that never recognizes (so it cannot block the text
  view's own taps) reads each tap's `tapCount`, and a third or later tap
  is reported on the next main-queue turn, after `UITextView` has applied
  its paragraph selection. Neither view's paragraph selection takes the
  trailing newline (`LexicalNSTextView` drops it from the ranges
  `NSTextView` selects while it tracks a triple click, since it draws them
  as it goes and one with the newline would flash across the line's
  width), so on a native view the extension changes nothing. The
  deprecated `thresholdMsec` and `dateNow` options are not ported.
- **`IMEExtension` ends a composition on `COMPOSITION_END_COMMAND`.** JS
  clears its `compositionKey` on the root element's `compositionend` event;
  the views report the end of a composition as that command, which the
  extension sees at `COMMAND_PRIORITY_BEFORE_EDITOR` before Lexical's own
  handler takes it. A composition that starts on an element point gets its
  `composingTextNode` from the update that inserts the first marked text,
  which carries `COMPOSITION_START_TAG` as JS's empty-space heuristic does.
- **Dynamic Type scales every theme size as body text.** On iOS each
  font the theme describes is scaled with
  `UIFontMetrics(forTextStyle: .body)` for the view's content size
  category, headings included, so a heading keeps its ratio to the body
  text (24 and 16 points stay 1.5 to 1 at every size) instead of following
  the title styles' own curves. The theme's lengths scale by the same
  factor, body text's size at the category over its size at the default:
  indents, paragraph spacing, list markers and check boxes, quote bars,
  code blocks' padding and gutter, horizontal rules and baseline shifts. A
  large-text document keeps its proportions, as a page zoomed in a browser
  does, so a list number is not cut off at the edge and a check box stays
  as tall as its text; the cost is that a deep indent takes more of a
  narrow screen. A change of category renders the document again. A
  decorator's SwiftUI view scales only if it uses text styles or
  `@ScaledMetric`. AppKit has no Dynamic Type. An app with fixed sizes
  opts out with the platform's own trait, not a theme flag:
  `.dynamicTypeSize(.large)` on `LexicalEditor`, or
  `traitOverrides.preferredContentSizeCategory = .large` on the view,
  where the theme's sizes are its points.
- **A decorator's VoiceOver label is its view's, or else its text.** The
  attachment's `accessibilityLabel` (iOS), or its hosting view's
  `accessibilityLabel()` (macOS), is the labels of the SwiftUI view's
  accessibility elements, joined with ", " as VoiceOver reads combined
  children, and when it has none, the node's `getTextContent()` (empty is
  no label). SwiftUI builds those elements only while an assistive
  technology is running, so the label is read when VoiceOver asks; a test
  sees only the text content.
- **Tab leaves the editor when no extension takes it.** As Tab does out of
  a `contenteditable`, a Tab or Shift-Tab that no `KEY_TAB_COMMAND`
  handler takes (no `TabIndentationExtension`) moves the focus to the next
  or previous key view, so the editor is one stop of full keyboard access.

- **The views follow `editor.setEditable(_:)`.** A view is editable while
  its editor is, as `ContentEditable` renders `contentEditable={isEditable}`,
  and `TextKitInputController` dispatches nothing for a read-only editor's
  input but clicks and copies, as `LexicalEvents`' root element listeners
  skip the other events then. A check list box doesn't toggle, as
  `checkList.ts` checks `isEditable()`. The selection still moves, and it
  still drags out (`DRAGSTART_COMMAND` writes the drag's data), as a
  browser drags the selected text of a page; a drop or a cut doesn't
  reach it.
- **`LexicalEditor.configure(_:)` sets up the text view on every update**
  (#109), after `LexicalEditor`'s own settings, as `ContentEditable` passes
  its props to the root element on each render: a closure run once would go
  stale when the SwiftUI state it reads changes. It gets the text view
  (`LexicalEditor.TextView`), not the macOS scroll view, and is no place for
  registrations, which belong to the editor (an extension's `register`), as
  upstream plugins register on the editor and not on the DOM node. There is
  no `makeView` hook, which would let an app skip the root element setup.
  SwiftUI's `.accessibilityLabel` doesn't reach the text view and `.tint`
  doesn't reach the macOS caret, so those go in `configure` too.
- **`sizeThatFits` measures without resizing the view** (#109). With
  `sizedToContent`, `LexicalEditor` measures the content at the proposed
  width from the view's own layout when its text is laid out at that width,
  and otherwise lays a copy of the text out at it, so SwiftUI measuring the
  view never changes it.
- **Modules.** `LexicalAppKit` (`LexicalNSTextView`) and `LexicalUIKit`
  (`LexicalUITextView`) hold the views; `LexicalSwiftUI`'s `LexicalEditor`
  wraps whichever the platform has. Their sources are wrapped in
  `#if os(macOS)` / `#if canImport(UIKit)`, so on other platforms they
  build as empty modules. `LexicalTextKit` is the platform-neutral half
  (the rendered document, the input controller) and builds and tests on
  Linux.
- **Input is `beforeinput`, in controlled mode** (Q28, Q40). The views turn
  native input into the DOM events a browser on the same platform sends,
  and `TextKitInputController` dispatches them: key presses
  (`keyDown(with:)`, Command and Control shortcuts in
  `performKeyEquivalent(with:)` before the menus, `pressesBegan` on iOS) are
  `KEY_DOWN_COMMAND`, unless an IME is composing, as JS's `onKeyDown`
  skips them. What no handler prevents goes on to the text view, which
  moves the selection itself (TextKit's movement, as a browser moves the
  DOM selection) and sends editing as `NSTextInputClient` / `UITextInput`
  calls and NSResponder selectors. Those become `BEFORE_INPUT_COMMAND` with
  the input type Safari reports (`deleteBackward:` is
  `deleteContentBackward`, `deleteWordBackward:` `deleteWordBackward`,
  `deleteToBeginningOfLine:` `deleteSoftLineBackward`, `insertNewline:` and
  iOS Return `insertParagraph`, `insertLineBreak:` `insertLineBreak`,
  `undo:` `historyUndo`, iOS Bold `formatBold`, a replacement range
  `insertReplacementText`, ...). Core's default `BEFORE_INPUT_COMMAND`
  handler is `$handleBeforeInput` with every branch that lets the browser
  edit the DOM taken in controlled mode, since there is no DOM: text is
  always `CONTROLLED_TEXT_INSERTION_COMMAND`, the view sets the model
  selection to the input's target range before dispatching (JS applies
  `getTargetRanges()`), and the Android, Chrome and Firefox workarounds are
  left out. `deleteContentForward`, which JS measures from its target range
  through `DELETE_LINE_COMMAND`, is `DELETE_CHARACTER_COMMAND`, the same
  edit for the one-character range a forward delete targets. Edits that
  still reach the storage another way (Writing Tools, services, spelling
  menu) are refused in `shouldChangeText(in:replacementString:)` /
  `textView(_:shouldChangeTextIn:replacementText:)` and dispatched as a
  replacement. On iOS the keyboard asks there first for what it types (over
  the selection, or anything while it composes) and then calls
  `insertText(_:)` / `setMarkedText(_:selectedRange:)`, so those changes
  are allowed through to them; refusing them cuts an IME's composition
  short after one key. The iOS keyboard types each key as a replacement of
  the selection, which is `insertText` (as Safari reports typing, so
  history merges it), and a lone newline is `insertParagraph` however it
  arrives. On iOS, typing and Backspace within a paragraph (a key, a
  QuickType word, a QuickPath word) are left to the text view, as JS
  leaves plain typing to the browser and reads it back: UIKit's keyboard
  keeps its Shift state, predictions, autocorrection revert and swipe-word
  Backspace only for edits the text view makes itself. The edit replays
  before the next input, from the model's text it replaced, as the input
  JS would dispatch (`insertText`, or `deleteContentBackward` with its
  `DELETE_CHARACTER_COMMAND`), and when a handler prevents it the model's
  text is shown again. A commit whose text the storage already has only
  updates attributes that differ. Other edits the text view makes to its
  own storage (the Korean keyboard merges jamo into a syllable that way)
  replay the same way, as JS's mutation observer folds DOM edits it did
  not make back into the model. Text it adds while the model's edit is
  applied (UIKit can add an accepted prediction's suffix a second time
  then) is no input: after the input the storage is longer than the
  rendering, and the model's text is shown again, as the mutation observer
  removes DOM it didn't make.
  The keyboard's inline prediction (attributed marked text in a color,
  with the caret before it) is shown by the text view and kept out of the
  model, so an app reading the editor (a draft, a send) never gets words
  the user didn't accept: the keyboard types what it accepts, and any
  other input, selection change, commit or loss of focus takes it away.
  A commit with edits the keyboard didn't type (an app's update, undo,
  paste) or that ends a composition is wrapped in the input delegate's
  `textWillChange` / `selectionWillChange` and their `did` calls, as
  `UITextInput` requires, so Shift, autocorrection and the predictions
  follow the new text; the keyboard's own input isn't.
  `undoManager` on iOS is the editor's history, so Command-Z, shake
  and the three-finger swipe undo through `historyUndo`. Each dispatch is a discrete update followed by
  `drainMicrotasks()`, and the views install a main run loop observer that
  drains microtasks before the loop sleeps, so updates an app makes outside
  the views commit as they would at the end of a browser task.
- **Selection** (Q28). A native selection change selects the model points
  and runs the model half of JS `onSelectionChange` (a caret takes the
  format and style of where it is, a range the formats all its text has),
  then dispatches `SELECTION_CHANGE_COMMAND`. The views are the editor's
  root element (`setRootElement(self)` at creation), so the core reconciler
  runs, collects decorators and notifies selection changes while the view
  is in a window. A model selection is shown after each commit; a
  `NodeSelection` of one node shows as its range selected. A commit tagged
  `focus` makes the view first responder, as `editor.focus()` focuses the
  DOM root. The highlight covers only each line's text, as a browser draws
  it over the inline boxes: TextKit's selection segments (macOS, through a
  `NSTextLayoutManager` subclass) and `UITextView`'s selection rects (iOS)
  are trimmed from whole line boxes, which run from the container's edge
  over list markers, indents and quote bars, to the line's first and last
  characters and the font's content area. Firefox draws it so; Safari
  fills the gaps between lines of a selection over several lines.
- **Composition** (Q40). Marked text is written through the model, as a
  browser writes it into the DOM: the first `setMarkedText` dispatches
  `COMPOSITION_START_COMMAND`, each one replaces the marked range with
  `insertText` on the composing node, and committing (`insertText` or
  `unmarkText`) writes the final text and dispatches
  `COMPOSITION_END_COMMAND` with it, so history makes the composition one
  step. The core handlers are `$handleCompositionStart` without the empty
  space heuristic (the model creates the text node, as typing does) and
  `$onCompositionEndImpl` without reading the text back from the DOM. The
  marked text is underlined with TextKit 2 rendering attributes, which
  leave the storage the model's.
- **Clipboard and drag and drop** (Q17). `NSPasteboard`, `UIPasteboard` and
  drag items are `DataTransfer`s by the types in `TextKitPasteboard`:
  `application/x-lexical-editor` as `dev.lexical.editor`, the drag marker as
  `dev.lexical.drag`, `text/html` as `public.html`, `text/plain` and
  `text/uri-list` as their public types, and file URLs and images as
  `files`. Files load lazily, as a web `File` is a `Blob` read through a
  promise: a `DataTransferFile` has its name, type and `size` up front and
  reads its contents in `async bytes()`, off the main thread, so a paste or
  drop of large files reads nothing until a handler asks. On iOS, UIKit
  lets items load only during the paste or drop, so each file starts
  loading into a temporary file then and `bytes()` waits for it; iOS drops
  and pastes carry files of any type, not only images. `copy:` and `cut:` dispatch `COPY_COMMAND` / `CUT_COMMAND` with a
  `ClipboardEvent` and write its data when a handler prevented the default;
  `paste:` dispatches `PASTE_COMMAND`, and paste as plain text passes only
  `text/plain`. RTF without HTML (from native apps) is converted to HTML,
  as Safari does when it reads such a pasteboard. A drop dispatches
  `DROP_COMMAND` at the drop point, which `caretFromPoint(_:_:)` resolves by
  TextKit hit-testing (`characterIndexForInsertion(at:)`,
  `closestPosition(to:)`); a drag of the selection dispatches
  `DRAGSTART_COMMAND` for its data, and a drag the view sees end as a move
  into another editor dispatches `deleteByDrag` here. On iOS the text
  view's own drop interaction is replaced by one that loads the items and
  dispatches the drop.
- **Rendering** (Q13). Each commit's `TextKitEdit`s are applied to the
  storage with the theme's attributes for their runs (`textAttributes(for:)`,
  mapped to `NSFont`/`UIFont`, colors, underline, strikethrough, baseline);
  then the paragraphs the commit touched (every leaf block of an element
  marked dirty itself, and each dirty leaf block) get their
  `NSParagraphStyle` again, and their separator the block's own text look,
  so an empty block's line has its height. An empty last block has no
  separator: its line is TextKit's extra line fragment, which takes its
  look from the typing attributes, so on macOS they are the last block's
  while the caret is at the end. A theme `lineHeightMultiple` is
  CSS `line-height`: the line is at least that many times the block's font
  size (its `minimumLineHeight`), and each paragraph's layout fragment
  (`CenteredLineLayoutFragment`) draws its lines' text centered in them,
  with the half-leading above and below, where TextKit would put all the
  extra space above the text. The caret is fitted to the font's ascent and
  descent at that centered baseline, as a browser draws it (at the end
  of the text too, which has no layout fragment of its own), while the
  selection keeps the whole line box. Quote bars are drawn behind the
  text from the block's line fragments, and so is a block style's
  `backgroundColor` box (`TextKitBlockBox`; the default theme's code
  block, after `.PlaygroundEditorTheme__code`): its background, padding
  (added to the paragraph spacing and head indent) and an optional
  `gutter` with its own background, right border
  and one line number per line, as the web theme's `::before` draws
  `data-gutter`. A block style's `border` (`TextKitBorder`: CSS `border`
  and `border-radius`, one width, color and radius for all sides) rounds
  the box, clipping its fill and gutter, and strokes the border inside
  its edge, over the padding, so the text stays where it was; TextKit 2
  has no paragraph border attribute, so it is drawn in the same pass as
  the fill. A border without a background gives the block a clear box.
  A check list item's box is its `listitemChecked` or `listitemUnchecked`
  style's `checkbox` (`TextKitCheckbox`: the web theme's `::before` box
  and `::after` check mark), the playground's when neither sets one; its
  size moves the click target with it. A theme `tabSize` sets the paragraph's
  `defaultTabInterval` to that many spaces of its font, as CSS
  `tab-size`. A theme `tracking` is CSS `letter-spacing`, in points, drawn
  as the `.tracking` attribute rather than `.kern`: tracking adds the space
  after every character cluster and turns off the font's optional
  ligatures, as `letter-spacing` does, where kerning keeps them. A CSS
  `em` value has no TextKit unit and is not read yet. A theme `cursor` of
  `.pointer` (the default theme's `link`, after
  `__link:hover { cursor: pointer }`) shows the pointing hand over the
  text on macOS, as the AppKit `.cursor` attribute; iOS has no text
  cursor to change. `textTransform` is not drawn yet,
  so the default theme's `h2` and `h3` show their case as typed.
- **Theme classes from the app** (#247). On the web an app styles one node
  apart from others of its type by changing its DOM: a `domOverride`
  (`DOMRenderExtension`) whose `createDOM` adds a class, or a mutation
  listener that sets an attribute the CSS selects. The views draw no DOM,
  so `LexicalTextKit` has the counterpart for the part TextKit can draw:
  `TextKitRenderExtension`, whose config holds `textKitOverride`s, each
  a list of node classes (and their subclasses) or `all` nodes, and a
  `classes` closure. The closure gets the element, `$next` (the classes
  the elements' own rendering adds, and those of the overrides before it)
  and the editor, and returns the theme keys it adds, which the
  `TextKitTheme` cascade applies after the element's `themeKey`, as CSS
  applies a class:

  ```swift
  configExtension(TextKitRenderExtension) {
    $0.overrides = [
      textKitOverride([LinkNode.self]) { node, next, _ in
        guard let link = node as? LinkNode, try !pages.exists(link.getURL()) else {
          return try next()
        }
        return try next() + ["linkMissing"]
      }
    ]
  }
  ```

  `TextKitElement(_:)` calls the overrides inside the render's read, so
  they read the node as it is in the state drawn. The base of the chain is
  the classes a node's own `createDOM` adds besides its theme key, which
  for now is a mark's `markOverlap` while it has more than one id, so an
  override can also take a class away. Overrides apply to elements, the
  `TextKitElement`s of the cascade (a link, a paragraph, a list item); a
  text node's look comes from its format, style and type. A closure, not a
  `TextKitTheme` key, because the theme is a `Hashable`, `Sendable` value
  and the classes are the app's state. TextKit's own route for app styling,
  rendering attributes (`renderingAttributesValidator`, the layout
  manager's temporary attributes), was not taken: it works by range rather
  than node, draws only colors and underlines over the laid-out text, and
  is not kept in step with commits, where the theme cascade sets fonts,
  strikethrough and paragraph styles and is restyled with each commit.
  To restyle a node when what its classes depend on changes (the page
  list), the app marks it dirty, as the views already restyle dirty
  elements: `editor.update(tag: HISTORY_MERGE_TAG) { try
  node.markDirty() }`. The tag keeps the
  update out of undo history: without it `HistoryExtension` pushes the
  dirty element as a step of its own (`OTHER`), which undoes to the same
  document. An inline element marked dirty itself restyles the text of
  its block, as a block marked dirty does.
- **Decorators** (Q12). A decorator's U+FFFC carries an `NSTextAttachment`
  whose view provider hosts the SwiftUI view its `decorate(_:)` returned
  (`any View`; anything else renders nothing), in an `NSHostingView` or a
  `UIHostingController`'s view, kept per node key across commits. Inline
  decorators size to their view; block decorators take the line's width,
  and on iOS their view's height at that width, so text in one wraps to
  the line as at the larger Dynamic Type sizes. The size comes from the view provider's `attachmentBounds`, not the
  attachment's: TextKit 2 never loads the view of an attachment that
  overrides `attachmentBounds`, and draws a file icon in its place. The
  attachment's `image` is a blank one for the same reason.
  A click or tap on the view dispatches `CLICK_COMMAND` with the node's key
  as `targetKey`. A `HorizontalRuleNode`, whose `decorate` is `nil` as in
  JS (its `<hr>` and the theme's `hr` class are all there is), is drawn
  from the theme's `horizontalRule` (`TextKitRule`, after
  `.PlaygroundEditorTheme__hr`): a native view with the line in its padded
  box, as tall as the box and its margins, outlined while it is in a node
  selection (`hrSelected`), which the selection highlight and iOS's
  handles leave alone (`user-select: none`).
- **Attaching.** A view attaches itself as the root element before it
  listens for renders, then renders the document in full, replacing its
  own (empty) text. A view can so be created for an editor that already
  has content, as `LexicalEditor` is in SwiftUI.
- **Accessibility.** `LexicalA11y` ports `@lexical/a11y`'s announcers.
  `AriaLiveRegionExtension` keeps JS's signals and its `announce` sink; the
  region is a `LiveRegion` (role `status`, atomic, a politeness and the
  last `textContent`) mounted on a `LiveRegionHost`: the configured `owner`,
  else the root element when it conforms. JS mounts a hidden
  `div[aria-live]` in the root's document; a root with no host has no
  region, and announcements are dropped, as before JS mounts one. A view
  that hosts it speaks each new text as an accessibility announcement, at
  high priority when `assertive`, without the U+200B that marks a repeat.
  `HistoryAnnounceExtension`, `EditorModeAnnounceExtension` and rich text's
  `HeadingAnnounceExtension` are ported as they are. The focus trap, roving
  tabindex and focus manager move DOM focus between HTML elements; native
  views get that from `UIFocusSystem`, the key view loop and
  `accessibilityViewIsModal`, so they are not ported (their tests are
  `dom-only`).
- **Tier 2 scenarios** (Q16, Q35). `packages/lexical-conformance/src/scenarios.ts`
  translates upstream Playwright specs into key presses written as on a Mac,
  keeping the specs' names. `src/__tests__/webkit/scenarios.test.ts` replays
  them in Playwright's WebKit (`pnpm run generate-scenarios`) and records the
  state and selection, with nodes as child-index paths, after every step into
  `vectors/scenarios/*.json`; CI fails when they are stale. Decisions:
  - The editor is built like the native views' (`RichTextExtension` or
    `PlainTextExtension` with `HistoryExtension`), not the playground, whose
    other plugins (markdown shortcuts, autolink, emoji, …) would change what
    a key does. It starts with one empty, selected paragraph, and history's
    clock is fixed, so merging doesn't depend on timing.
  - A step is typed text, a key chord, the e2e helper that advances
    history's clock, or the playground toolbar's block type menu (`block`:
    `$setBlocksType`, as `formatHeading`, `formatQuote` and
    `formatParagraph` do). A spec that makes a block with a markdown
    shortcut (`# `, `> `) uses the menu instead, since markdown is not in
    v0.1.0.
  - Recording runs on Linux, where WebKit reports a Mac user agent but the
    host's `navigator.platform`; a setup file makes it `MacIntel`, so
    `IS_APPLE` holds. Its key bindings are GTK's, so Option and Command
    caret moves are pressed as Control-arrow and Home/End there; every other
    chord goes through as written.
  - `Tests/LexicalTextKitTests/ScenarioTests.swift` replays each step through
    `TextKitInputController` as an `NSTextView` sends it: `keyDown` first,
    then, for a key no handler prevented, the Cocoa standard key binding
    (text, the delete and newline selectors, caret moves over the rendered
    text). A scenario listed under `scenarios` in `parity/deviations.json`
    is a known issue, and the runner fails when it stops differing.
  - A view's selected range has no direction, so `setSelectedRange` keeps the
    model's anchor when the new range still ends there (a shift-arrow
    extending backward), and otherwise selects forward. The views ask for
    that only while a shifted key they pass to the text view is pressed
    (`keepsAnchor`); a click, a drag, a tap or a program selects forward, as
    a program's range would otherwise turn backward whenever it ends at the
    caret. A drag from right to left is so forward, where WebKit's is
    backward.
- **Live region.** The views are `LiveRegionHost`s: each new
  `textContent` (without the U+200B that marks a repeat) is posted as an
  announcement, `UIAccessibility.post(notification: .announcement, ...)`
  with `accessibilitySpeechAnnouncementPriority`, or
  `NSAccessibility.post(element:notification: .announcementRequested, ...)`
  with `.priority`; assertive is high priority, polite default (iOS) or
  medium (macOS).
- **Tier 2 differences** are listed in `parity/deviations.json`.

## Follow-up packages (after v0.1.0)

Each is its own module with its own ledger entry in `parity/packages.json`,
`pending` while it is ported and `enforced` once it is.

- **`LexicalList`** ports `@lexical/list`. `ListNode` and `ListItemNode`
  copy every class field in `afterCloneFrom`, not only their `withField`
  ones: the list type, tag, start, value and checked state were otherwise
  lost on the first `getWritable`. Upstream tests that compare a root's
  reconciled HTML rebuild it from each node's `createDOM` and compare it
  exactly, so attributes are in the order JS sets them (`value` before
  `class`), which upstream's order-insensitive helpers do not pin.
  `checkList.ts` is ported only as `INSERT_CHECK_LIST_COMMAND`,
  `registerCheckList` and `CheckListExtension`. The rest of it moves DOM
  focus onto a check list `<li>` so that Space, the arrows and Escape
  operate the checkbox, and hit-tests pointer events against the `::before`
  marker. On the native views, the markers are drawn by the text views,
  from `TextKitInputController.listMarkers` (the playground theme's look,
  which TextKit reads from each item's JSON so that it need not depend on
  `LexicalList`), and toggling belongs to them too: AppKit hit-tests a
  click against the box column, as `handleClick` does for a mouse (no
  padding), and UIKit puts a 44-point `UIControl` over each box: a tap on a
  control does not reach the text view's own taps, so it does not move the
  caret. Either way the selection stays put, as JS prevents the pointer's
  default.
  `toggleChecked` writes the flipped `checked` through the item's JSON.
  An accessibility toggle action is still to do; `disableTakeFocusOnClick`
  is kept in `CheckListConfig` for it. The pointer tests are `dom-only`.
  `lexical-list` is `enforced`: every upstream test that needs only
  enforced packages is ported or carries a recorded skip.
- **`LexicalLink`** ports `@lexical/link`. `LinkAttributes` keeps JS's
  three states for each attribute, as `String??`: `nil` is `undefined`
  (leave it), `.some(nil)` is `null` (clear it). `TOGGLE_LINK_COMMAND`'s
  payload is `ToggleLinkPayload?`, with `nil` for JS `null`.
  `LinkNode.sanitizeUrl` needs JS `new URL()`'s verdict; Foundation's URL
  parser differs, so `whatwgURLProtocol` follows the WHATWG parser as far as
  deciding whether a URL without a base parses (scheme, port, forbidden host
  code points). It does not percent-decode or IDNA-map hosts. The JS regexes
  are Swift `Regex`es matched by Unicode scalar (JS `u`), with UTF-16
  offsets. `EMAIL_REGEX` has no `u` flag, so JS matches it by UTF-16 code
  unit; it runs on a string with one scalar per code unit (a surrogate
  standing as U+E000), so that its bounds count as JS's do. Where the
  autolink patterns use JS's `\s` (ECMAScript's white space and line
  terminators, with U+FEFF and without U+0085) and `.` (anything but `\n`,
  `\r`, U+2028 and U+2029), they spell out JS's set, since Swift's differ. `ClickableLinkExtension` handles `CLICK_COMMAND`, which the
  native views send with the node under the pointer, in place of JS's root
  `click`/`auxclick` listeners. It opens links through
  `ClickableLinkConfig.getWindow`, which returns a `LinkWindow` (JS
  `window.open`). JS defaults to the global window; Swift defaults to the
  root element's (`LexicalRootElement.open`), which `LexicalNSTextView`
  opens with `NSWorkspace` and `LexicalUITextView` with its window scene,
  the system's handler for the URL. An app has no tab of its own, so
  `_self` and `_blank` open the same way. JS's fallback for a plain `<a>` that is not a
  LinkNode has nothing to act on natively, so it is not ported. The
  generated JSON functions (`LexicalLinkGeneratedJSON.ts`) are a JS speed-up
  of the schema walk, which serializes the same bytes, so they are not
  ported either.
  `toggleLink` makes an autolink it sets a URL on a `LinkNode`
  (`$replaceAutoLink`), and records it for `AutoLinkAnnounceExtension`
  (`takeMadeLink`); JS keeps that record in a `WeakMap` keyed by the
  pending editor state, Swift keys it by the state's identity with a weak
  reference to the state, as `rowsLost` in `LexicalTable`.
  `lexical-link` is `enforced`: 299 upstream tests, all ported, and the 157
  link cases in other packages' tests are ported too.
- **`LexicalCodeCore`** ports `@lexical/code-core`, which `@lexical/markdown`
  needs. `CodeHighlightNode(text, highlightType)` takes no default for the
  type, so that `CodeHighlightNode(text)` is the inherited `TextNode` init
  rather than an ambiguous call. `CodeGutter.ts` writes `data-gutter` on
  each code block's live DOM element; the native views have no such
  element, so it is not ported and its tests are `dom-only` (line numbers
  belong to the views, with the highlighter). The JS warning for a CodeNode
  without CodeExtension is not ported. `lexical-code-core` is `enforced`:
  81 upstream tests, 75 ported, 6 skips (`lexical-table` and the gutter),
  and the 21 code cases in other packages' tests are ported too.
- **`LexicalMarkdown`** ports `@lexical/markdown`. Its transformers are
  JS regular expressions, many with lookbehind, which Swift `Regex` lacks,
  so `JSRegExp` runs the JS source on ICU (`NSRegularExpression`): it
  translates the spellings ICU reads differently (`\d`, `\w`, `\s` and
  `\b` with JS's sets, `\0`, `\u{…}`), indexes by UTF-16 code unit and keeps
  `lastIndex`, `exec`, `test` and the `String` helpers (`match`,
  `matchAll`, `replace`, `split`) to JS semantics. Transformers are classes,
  so a custom transformer can copy and adjust a built-in as JS spreads one.
  The module-scope state JS keeps between calls (the export's bracket
  context and the import's list indent columns) is per thread, in
  `ThreadContext`, as `htmlContext` is for `LexicalHTML`. JS's `WeakMap`
  cache of each emphasis tag's look-ahead verdict is dropped: the answer is
  recomputed, which changes no output. `createMarkdownExport` and the other
  helpers `index.ts` does not export are `package`. The 149 cases of
  upstream's `IMPORT_AND_EXPORT` table are conformance vectors
  (`vectors/markdown/import-export.json`), replayed byte for byte by
  `MarkdownTests`, so their 413 generated test ids are `covered-by-vector`;
  the table has 149 entries, not the 151 first counted. Tests that also
  read the export back with `@lexical/mdast` and the hashtag repro are
  `out-of-scope-package`. `lexical-markdown` is `enforced`: 1064 upstream
  tests, 610 ported, 454 skips, and the 36 markdown cases in other
  packages' tests are ported too.
- **`QuoteContainerNode` is not ported yet.** It is experimental upstream
  (`@experimental` since v0.54.0, meta/lexical 85d811d46): a quote that
  holds blocks, registered by `QuoteContainerExtension` in
  `@lexical/rich-text`, with the block cursor around it, a
  `QUOTE_CONTAINER` Markdown transformer and the export of its blocks, and
  HTML and mdast import. `QuoteNode` is ported. Its 79 upstream tests
  (`QuoteContainerNode.test.ts`, `QuoteContainerBlockCursor.test.ts`,
  `MarkdownQuoteContainer.test.ts`) are `deviation` skips until it is.
- **`LexicalOverflow`** ports `@lexical/overflow`: `OverflowNode`, the
  character limit's inline holder of the text past the limit, and
  `OverflowExtension`. The node structure code in core recognizes it by
  its own config (type `overflow`, extending `ElementNode`), so core does
  not depend on the module. The package has no unit tests of its own;
  `lexical-overflow` is `enforced` with 0 upstream tests, and the 336
  overflow cases in other packages' tests (330 `$wrapNodes` shapes, 3
  `$insertList` cases and 3 node structure cases) are ported. The ones
  that also need `lexical-mark` stay skipped.
- **The character limit is `registerCharacterLimit` in `LexicalOverflow`.**
  It ports `useCharacterLimit` from `@lexical/react` (with
  `$wrapOverflowedNodes` and `$mergePrevious`), the logic of
  `CharacterLimitPlugin`: React keeps it in a hook, which has no native
  counterpart, so it is a registration that returns its clean-up and
  reports the characters left to a closure. The limit falls between
  grapheme clusters, as JS's `Intl.Segmenter` makes it. The counter is
  the playground's, as `MaxLengthExtension` (a playground plugin) is.
  `lexical-react` is not in the ledger, so the 8 ported tests (5 of
  `$wrapOverflowedNodes` and `$mergePrevious`, 3 of the plugin's count)
  name their upstream titles in comments.
- **The table of contents is `registerTableOfContents` in
  `LexicalRichText`.** It ports the logic of `@lexical/react`'s
  `TableOfContentsPlugin`, which keeps the headings in order from heading
  and text mutations and from the update listener's dirty elements, as a
  registration that reports `[TableOfContentsEntry]` to a closure, the way
  `registerCharacterLimit` does. Mutation listeners fire from the
  reconciler, so it needs a mounted root, as in JS. The update listener
  reads the update's state with the editor active (JS's
  `editor.read(editorState, fn)`), so a node method can call `getEditor()`;
  upstream's one test of that is ported, and its own tests cover the order
  of added, moved, edited and removed headings. The panel is the
  playground's.
- **The views lay out an element inline when its DOM is inline-level.**
  `OverflowNode` is a block in the model, in JS too, and the browser shows
  it inline because its `createDOM` makes a `<span>`. `TextKitDocument`
  works out once per class whether `createDOM` makes an inline-level HTML
  element (`span`, `a`, `mark`, ...; not `code`, which the playground's
  theme shows as a block) and lays such an element out inline, with its
  theme style as a run's background, as a model-inline element is.
- **`LexicalText`** ports `@lexical/text`: `registerLexicalTextEntity`
  (the transforms that make text entities such as hashtags), the root text
  helpers, `canShowPlaceholder` and `findTextIntersectionFromCharacters`.
  JS keeps the transforms' bookkeeping in `WeakMap`s keyed by the pending
  editor state; only one state is pending per editor, so Swift keeps the
  entry of the last one. `INTERNAL_$recordTextMove`/`Retype` only feed the
  Yjs 14 binding's text-edit log, which Swift does not have, so they are
  not ported and the tests of the log are `out-of-scope-package`
  (`lexical-y`). JS compares NodeState JSON that was not parsed yet by
  identity, Swift by value, which differs only for two equal objects that
  JS would hold apart. `lexical-text` is `enforced`: 109 upstream tests, 98
  ported, 11 skips (of collaboration), and the root helper cases in
  `lexical-utils` are ported.
- **`LexicalHashtag`** ports `@lexical/hashtag`: `HashtagNode` and
  `HashtagExtension`, whose transforms are `LexicalText`'s. JS matches with
  a regular expression with the `i` flag and without `u`, over UTF-16 code
  units with JS's case folding; Swift's regular expressions read Unicode
  scalars and fold case differently, so the same expression runs by hand
  over code units with the spec's `Canonicalize`, from JS's character
  tables (including the CJK ranges `String.fromCharCode` truncates).
  `vectors/entities` checks the matcher on text in many scripts and the
  documents the transforms make. The views style a text node of another
  type than `text` with the theme style of its type (`hashtag`), as its
  `createDOM` adds the class. `lexical-hashtag` is `enforced`: 1 upstream
  test, ported, and the 40 hashtag cases that waited for it (34 in
  `lexical-text`, 6 in `lexical-markdown`) are ported, as are those that
  also need `lexical-mark`.
- **`LexicalMark`** ports `@lexical/mark` in its own library product, so an
  app without comments does not link it: `MarkNode`,
  `wrapSelectionInMarkNode`, `unwrapMarkNode`, `getMarkIDs`,
  `MarkExtension`, and `MarkStateExtension` with its flavors (mark ids as
  NodeState). JS keeps a flavor's per-editor state in `WeakMap`s; Swift
  keeps it on the flavor's init result. JS recognizes a split piece by the
  identity of its frozen ids array; Swift compares the array's storage, so
  `arraySetValue` returns a canonical input unchanged, as `$isCanonicalSet`
  does. The views draw marks with the theme's `mark` and `markOverlap`
  backgrounds (`markOverlap` for a mark with more than one id; the
  `border-bottom` is not drawn), and `TextKitInputController.highlights`
  paints named model ranges behind the text without changing the storage,
  as CSS custom highlights do, for the playground's selected comments and
  search matches. `lexical-mark` is `enforced`: 366 upstream tests, 328
  ported, 38 skips (37 that need `lexical-code-prism`'s highlighting, and
  one type-level check Swift has no string literal types for).

- **`LexicalTable`** ports `@lexical/table` (#244), in its own library
  product: `TableNode`, `TableRowNode`, `TableCellNode`, `TableSelection`,
  the commands and utilities (`$createTableNodeWithDimensions`,
  `$insertTableRowAtSelection`, `$deleteTableColumnAtSelection`, ...),
  `TableExtension` and `TableImportExtension` (HTML import and export), and
  the model half of `LexicalTableSelectionHelpers` (Tab, the arrow keys,
  deletion, formatting and text insertion over a `TableSelection`), and
  cell merging (`$mergeCells`, `$unmergeCell`), which the shared
  `scripts/table` vectors replay. The GitHub-style markdown `TABLE`
  transformer stays out of `LexicalMarkdown`, as upstream keeps it in the
  playground. `TableObserver`'s pointer listeners and
  `getBoundingClientRect` reads belong to the views (below); the module
  itself builds and tests on Linux. Where JS measures the DOM,
  `TableConfig.layout` takes a `TableLayout` (caret and block rects, and
  whether a typeahead menu is open). Without a view it is `nil` and those
  paths are inert: Up and Down move by cell grid, as JS does without rects,
  and moving by line inside a cell is left to the view.
  `getTableEdgeCursorPosition` always returns `nil`, since it reads the
  DOM selection. `TableObserver` keeps its model state (the anchor and
  focus cells, `$setAnchorCellForSelection`, `$clearHighlight`), and
  `TableDOMCell` holds a cell's key where JS holds its element. JS keys
  the rows that lost cells in an update by its pending state in a
  `WeakMap`; Swift keys `rowsLost` by the state's identity, with a weak
  reference to the state, and drops an entry once its state is gone.
  `lexical-table` is `enforced`: 239 upstream tests, 205 ported, 34
  skips (33 `dom-only`: pointer, touch, MutationObserver and
  document-listener tests, and the observer lookup from a rendered
  `<table>`; one `react-only`). Porting it also unblocked 51 cases in
  other packages' tests, including the `BlockIdExtension` (20 seeds) and
  `NodeStructureExtension` (200 seeds) property tests.

- **`LexicalMenu`** ports the parts of `@lexical/react`'s
  `LexicalTypeaheadMenuPlugin`, `LexicalNodeMenuPlugin` and
  `shared/LexicalMenu` that are not React: `MenuOption`,
  `basicTypeaheadTriggerMatch` (`useBasicTypeaheadTriggerMatch`, the same
  regex, matched by Unicode scalar with UTF-16 offsets),
  `$splitNodeContainingQuery`, and the menu's state and keyboard commands
  (`MenuState`, at `COMMAND_PRIORITY_LOW` by default, registered only while
  the menu is open, as `LexicalMenu` mounts them). `registerTypeaheadMenu`
  is the plugin's update listener and `NodeMenu` the node menu's
  `positionOrCloseMenu`. A `MenuResolution` carries the model range from
  the trigger to the caret where JS carries a `getRect` over a DOM `Range`;
  the views measure it with `rect(from:to:)` / `screenRect(from:to:)`.
  Drawing the menu is the app's, as rendering is React's: the playground
  shows `LexicalMenu`'s default `.typeahead-popover` in a child panel of the
  window on macOS and over the window on iOS, repositioned on scroll and
  closed when the query scrolls out of view (`useDynamicPositioning`).
  `aria-activedescendant` has no native counterpart; each item is an
  accessibility element marked selected. `@lexical/react` has no ledger
  entry: its tests render React, so the contract is tested in
  `LexicalMenuTests` (trigger matching against upstream's regex, run in
  Node, and the commands).

### The table view (decided for #244, for tmm to review)

Platform standards first: Apple has no table layout for TextKit 2.
`NSTextTable` is macOS-only and TextKit 1-only, doesn't scroll sideways, and
UIKit has nothing like it. Apple's own TextKit 2 editor with tables, Notes,
shows a table as an attachment that holds a grid of cell text views and
scrolls sideways on its own. The views do the same.

- **A table is one block attachment.** In the outer view's
  `TextKitDocument` a `TableNode` renders as one U+FFFC between "\n"
  separators, laid out at the line's width as a block decorator is (see
  Decorators). Its subtree is not in the outer storage. TextKit recognizes the
  nodes by their config types (`table`, `tablerow`, `tablecell`) and reads
  `colWidths`, `headerState`, `rowStriping`, `frozenColumnCount`,
  `frozenRowCount` and `format` from the nodes' JSON, as it reads list
  markers. That way `LexicalTextKit`, `LexicalAppKit` and `LexicalUIKit` don't
  depend on `LexicalTable`.
- **Each cell is a nested Lexical text view over the same editor.** The
  attachment's view is a `TableGridView` holding one cell text view per
  `TableCellNode`. A cell text view is the platform's `LexicalNSTextView`
  or `LexicalUITextView` in subtree mode. It renders a `TextKitDocument`
  rooted at the cell and reconciles from the same commit's dirty sets, so a
  keystroke in one cell touches only that cell's storage. It sends its
  input through the shared input path (key presses, `beforeinput`, IME,
  pasteboard, Writing Tools), which maps its locations to model points
  through its own document. There is one `Editor`, one `EditorState`, one
  history and one root element (the outer view), as on the web, where cells
  are shadow roots in one `contenteditable`. A grid of nested editors was
  rejected because it would break a `TableSelection`, undo and the model
  parity.
- **Layout follows the playground's CSS** (`table-layout: fixed`,
  `width: fit-content`). A column is its `colWidths` entry in points (CSS
  px), or `COLUMN_WIDTH` (75) plus the cell's padding (6 × 8) and 1-point
  borders when there is none. A row is as tall as its tallest cell at its
  column's width. When the grid is wider than the text container, it
  scrolls sideways inside the attachment, like `tableScrollableWrapper`'s
  `overflow-x: auto` (an `NSScrollView` with only a horizontal scroller, or
  a `UIScrollView`). The outer view keeps all vertical scrolling. A change
  in a cell's height invalidates only the attachment's layout. The theme
  gets the keys `table`, `tableCell`, `tableCellHeader`,
  `tableCellSelected`, `tableSelected`, `tableRowStriping` and
  `tableAlignment.center`/`.right`, defaulting to the playground's CSS.
- **Selection shows where it is.** A `RangeSelection` inside one cell is
  that cell view's caret or highlight. That view is first responder while
  the editor is focused, and the view that holds the anchor takes over after
  each commit, as the DOM focus follows the selection. A `TableSelection`
  hides every cell's own highlight (`tableSelection *::selection`) and fills
  the selected cells with the highlight color (`tableCellSelected`). A
  range that crosses the table's edge selects the attachment's character in
  the outer view and fills every cell. A `NodeSelection` of the table
  outlines the grid (`tableSelected`).
- **Keys are the model's.** Tab, Shift-Tab and the arrows reach
  `TableExtension`'s `KEY_TAB_COMMAND` and `KEY_ARROW_*` handlers through
  `KEY_DOWN_COMMAND`, as other keys do. Where JS lets the browser move the
  caret and only steps in at a cell's edge, the cell view moves the caret
  inside the cell, and at the first or last line (up and down) or the start
  or end (left and right) the handler moves it to the neighbor cell. The
  rectangles `$handleArrowKey` reads from `getBoundingClientRect` come
  from the cell view's line fragments, through the root element's rect
  query the menus use (`rect(from:to:)`).
- **Pointer selection.** On macOS, a drag that leaves its cell for another
  sets a `TableSelection` from the anchor cell to the cell under the
  pointer, as `TableObserver` does on `pointermove`. Shift-click extends it.
  On iOS, a text view's selection handles can't leave the view, so the grid
  draws its own handles at the corners of a `TableSelection`, as Notes
  does. A drag of the selection handle past a cell's edge starts one.
- **Accessibility.** The grid is the platform's table: an
  `NSAccessibility` table with rows, columns and cells on macOS, and
  `UIAccessibilityContainerDataTable` on iOS. Each cell is its text view, so
  VoiceOver reads and edits cells as it does the rest of the text, and
  announces row and column headers from `headerState`.
- **Performance.** Cell views are created when the attachment's view
  provider loads, which TextKit 2 does for attachments near the viewport,
  and kept per cell key across commits, as decorator views are. The
  benchmark adds typing in a cell of a 20 × 10 table under a 5,000-paragraph
  document, with the same keystroke budget.
- **Left for later:** cell resizing by drag (the playground's
  `tableCellResizer`), frozen rows and columns kept on screen while
  scrolling (they render as normal rows and columns), the
  sticky horizontal scrollbar, and the iOS row and column grab handles.
- **As built.** The view PR added what the design above left open:
  - `TableGridModel` and `TableGridLayout` (`LexicalTextKit`) read the table
    and place its cells, so both views share them and only measure text.
  - A cell view is `init(cell:root:)`, a `TextKitInputController` built with
    the cell key and the root's controller. It renders the cell's subtree,
    skips commits that leave the cell clean and the selection outside it,
    and never becomes the root element.
  - The editor's focus is one flag on the root controller
    (`editorHasFocus`). Moving the first responder between its views sends
    no `BLUR_COMMAND`/`FOCUS_COMMAND`, as moving between table cells
    doesn't on the web. On iOS a tap in another cell resigns this view
    before the other one becomes first responder, so a blur waits one turn.
    A cell that takes the focus while the selection is elsewhere takes its
    own caret into the model.
  - The arrow keys measure through `SelectionLayout` (`LexicalSelection`):
    `selectionRect(_:)` and `nodeRect(_:)` from whichever view shows the
    node, in the root's coordinates. `TableExtension` falls back to it when
    `TableConfig.layout` is not set.
  - A grid's new height reaches its line through an attribute edit of the
    table's character. TextKit 2 keeps an attachment's bounds with its layout
    fragment, and `invalidateLayout(for:)` reuses the fragment. AppKit drops
    the first responder when TextKit moves the attachment's view to a new
    provider, so the container gives it back.
  - On macOS a drag across cells follows the pointer from a timer in the
    event-tracking run loop, because `NSTextView` reports the drag only while
    its own range changes. The cell that started it hides its caret.
  - The caret is kept in view by scrolling the grid sideways and the root
    down, not the cell view, which does not scroll.
  - VoiceOver: on macOS the root view adds the grids to its accessibility
    children, so each cell's text view is reachable. On iOS UIKit lists the
    elements of a text view's attachment views among its children (the
    accessibility tree has each cell's text view under the root's), and the
    grid is a `UIAccessibilityContainerDataTable`: its elements are the
    cells' text views in row order, each a
    `UIAccessibilityContainerDataTableCell` at its rows and columns, and a
    header row's cells head their columns, a header column's their rows
    (`headerState`). The table's character reads only the table's size, so
    the cells' text is not read twice.
  - iOS table selection: UIKit's selection handles stay inside one text
    view, so a drag of one past the cell's edge is followed through
    UIKit's own recognizer that moves it (`addTarget`, found among the
    recognizers that track the touch as the grid's pan is asked to
    begin), as AppKit's drag is followed from a timer. Over another cell
    the selection runs from the far end of the cell's range to the cell
    under the touch, in one commit (`select(from:of:to:)`), which the
    table extension makes a `TableSelection`; back in the cell it is the
    cell's range again. A `TableSelection` then shows the grid's own
    handles at its top left and bottom right corners, as Notes does: a
    UIKit-style knob in a 44-point target; a drag of one keeps the far
    corner's cell as the anchor. Once a drag ends, the grid's edit menu
    offers Cut, Copy and Paste over the selected cells, which the
    first responder's cell takes from the model; the cell's own text menu
    stays closed. A cell's view takes the touches in its padding, so
    UIKit's knob under its last line, which hangs below the view, is
    reachable.

## Follow-ups: chat composer gaps

A chat composer built on the public products only (the example added in #76
and later removed) turned up these gaps, still open:

- `LexicalMenu` keeps a menu's state and keys but has no default renderer or
  positioning, where upstream's `LexicalTypeaheadMenuPlugin` has a default
  `menuRenderFn`. Every app draws its own menu; the playground's floating menu
  (`TypeaheadMenuHost`) is app code.
- `registerTypeaheadMenu`'s `onQueryChange` doesn't receive the menu it
  belongs to, so setting options from it needs a variable captured before the
  menu exists. `MenuState.onChange` is a single closure, so only one view can
  follow a menu.
- A read-only message is a whole editor and text view per message. There is
  no lightweight renderer from an editor state to an `AttributedString` or a
  SwiftUI `Text` for static content such as a long message list.
- An array of `any AnyLexicalExtensionArgument` isn't `Sendable`, so a shared
  list of extensions can't be a global constant under Swift 6; it has to be a
  function.

The gaps it found and fixed stay in the library: `LexicalEditor.theme(_:)`
and `editorBackground(_:)`, the macOS scroller shown only while the content
overflows, and a collapsed caret kept in view after each commit while
focused (unless the update has `SKIP_SCROLL_INTO_VIEW_TAG`).

## Scope of v0.1.0 (Q21)

`Lexical`, `LexicalExtension`, `LexicalRichText`, `LexicalPlainText`,
`LexicalHistory`, `LexicalSelection`, `LexicalUtils`, `LexicalHeadless`,
`LexicalHTML`, `LexicalClipboard`, `LexicalUIKit`, `LexicalAppKit`,
`LexicalSwiftUI`, and `apps/lexical-playground-swift`, laid out like the
upstream playground (Q31, Q39). Then `LexicalList`, `LexicalLink`,
`LexicalMarkdown`.

## Milestones (Q33)

- **M0** scaffold: package, conformance package, ledger, CI, mirror release.
- **M1** Tier 1 core, plus a thin typeable slice on both platforms.
- **M2** Tier 1 packages.
- **M3** native surface.
- **M4** Tier 2, playground, benchmarks, accessibility.
- **M5** v0.1.0, then list, link, markdown.

## Repos and releases

- Work happens in `swift/` of [wevm/lexical](https://github.com/wevm/lexical),
  a fork of meta/lexical. [wevm/lexical-swift](https://github.com/wevm/lexical-swift)
  is a read-only mirror filled by `git subtree split --prefix=swift` (Q9, Q19).
- Changesets version the package, as in wevm/zero: each user-facing pull
  request adds a changeset in `swift/.changeset/` (the root `.changeset/` is
  upstream Lexical's npm changesets, so the Swift ones live apart, and
  `swift/scripts/version-packages.sh` runs `changeset version` in a
  temporary root holding only `lexical-swift`). On main,
  `.github/workflows/swift-release.yml` keeps a
  `chore(swift): version packages` pull request open that bumps `VERSION`
  and adds the version's `CHANGELOG.md` section, naming `UPSTREAM_VERSION`.
  Merging it is the release: with no changesets pending and `VERSION`
  unreleased, the workflow publishes. The `swift-release` environment has no
  required reviewer (tmm's decision after v0.1.0); it only limits
  deployments to `main`. It gets a mirror token from GitHub STS, authorized by
  `.github/sts/mirror.sts.yaml` on the mirror's main (Q36). The first mirror
  push is made by hand, because the policy must already be there.
- Independent semver from 0.1.0. Release notes come from `CHANGELOG.md` and
  name the upstream version (Q23).
- The API-break check (Q23), `scripts/api-breaks.sh`, compares the working
  tree with the mirror's newest release tag, in `Swift API breaks (Linux)`
  and in the `Swift (macOS)` job (which also covers the view modules, and on
  a pull request runs only when one of them changes). It
  runs `swift package diagnose-api-breaking-changes`, and also compares the
  public symbols of both sides' symbol graphs, because the digester counts
  `package` declarations as API and misses a public declaration made
  `package`. A break fails CI unless a pending changeset bumps by a minor
  (major from 1.0), or, on the version pull request, `VERSION` already does.
  Before the first tag the check passes.
- Until v0.1.0, commits went straight to main after the checks in
  AGENTS.md. From v0.1.0, every change is a pull request (Q38, Q42, Q43):
  squash-merged by its author once CI is green, with no human review
  required (tmm's decision). Upstream syncs are merge commits named
  `Merge upstream vX.Y.Z`, merged as merge commits. A weekly schedule in
  the maintaining Amp thread checks meta/lexical for new release tags and
  opens the sync pull request.
- MIT, keeping Meta's notice (Q47).
