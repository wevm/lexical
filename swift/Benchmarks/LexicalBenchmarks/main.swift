// Gating (DESIGN.md, Benchmarks; Q32): the editor the native
// views build (rich text and history) with a TextKit controller rendering
// into a plain UTF-16 storage attached as the editor's root element, as the
// views attach theirs, so the core reconciler runs on every commit and the
// numbers are Lexical's share of a
// keystroke or a load; a real NSTextStorage adds its own layout cost.
//
//   swift run -c release LexicalBenchmarks [--markdown <path>]
//
// `--markdown` appends the results as a table (CI's job summary).
//
// Targets: keystroke to reconcile under 8 ms p95 and load under 300 ms, both
// on 5,000 paragraphs. A missed keystroke target exits with status 1, after
// the report; load is reported against its target but does not gate yet.
// The 1 MB Markdown note's rows are reported only.

import Foundation
import Lexical
import LexicalCodeCore
import LexicalCodeTreeSitter
import LexicalCodeTreeSitterJavaScript
import LexicalExtension
import LexicalHistory
import LexicalLink
import LexicalList
import LexicalMarkdown
import LexicalRichText
import LexicalTable
import LexicalTextKit

/// The storage a view applies the reconciler's edits to, without layout.
final class Storage: TextKitStorage {
  var units: [UInt16] = []
  func beginEditing() {}
  func endEditing() {}
  func replaceCharacters(location: Int, length: Int, with string: String, runs: [TextKitRun]) {
    units.replaceSubrange(location..<(location + length), with: string.utf16)
  }
}

let paragraphCount = 5_000
/// `BENCHMARK=<prefix>` runs only the benchmarks whose name starts with it
/// (for profiling one of them).
let only = ProcessInfo.processInfo.environment["BENCHMARK"]
func selected(_ name: String) -> Bool { only.map { name.hasPrefix($0) } ?? true }
let clock = ContinuousClock()

func milliseconds(_ duration: Duration) -> Double {
  Double(duration.components.seconds) * 1e3 + Double(duration.components.attoseconds) / 1e15
}

func percentile(_ values: [Duration], _ p: Int) -> Double {
  milliseconds(values.sorted()[min(values.count - 1, values.count * p / 100)])
}

func makeEditor() throws -> Editor {
  try buildEditorFromExtensions(
    defineExtension(
      name: "[benchmark]",
      dependencies: [RichTextExtension, configExtension(HistoryExtension) { $0.now = { 0 } }]))
}

/// A view's editor: the controller renders every commit into `storage`.
func mount(_ editor: Editor) -> (TextKitInputController, Storage) {
  let controller = TextKitInputController(editor: editor)
  let storage = Storage()
  try! editor.setRootElement(storage)
  storage.apply([
    TextKitEdit(
      location: 0, length: 0, string: controller.document.string,
      runs: controller.document.runs)
  ])
  controller.onRender = { storage.apply($0.edits.map(\.edit)) }
  return (controller, storage)
}

/// 5,000 blocks of prose: paragraphs with bold and italic runs, and every
/// tenth block a heading, every seventh a quote.
func fixture() throws -> String {
  let editor = try makeEditor()
  try editor.update(discrete: true) {
    let root = try getRoot().clear()
    for i in 0..<paragraphCount {
      let block: ElementNode =
        i % 10 == 0
        ? try createHeadingNode("h2")
        : i % 7 == 0 ? try createQuoteNode() : try createParagraphNode()
      try block.append(
        createTextNode("Paragraph \(i) has some plain text, "),
        createTextNode("a bold part").setFormat("bold"),
        createTextNode(" and "),
        createTextNode("an italic one").setFormat("italic"),
        createTextNode(" before it ends."))
      try root.append(block)
    }
  }
  return JSONValue.object(try editor.getEditorState().toJSON()).stringify()
}

struct Result {
  var name: String
  var p50: Double
  var p95: Double
  var target: Double?
  /// Whether missing `target` fails the run.
  var gating: Bool
}

var results: [Result] = []

@MainActor func report(
  _ name: String, _ samples: [Duration], target: Double? = nil, gating: Bool = true
) {
  let result = Result(
    name: name, p50: percentile(samples, 50), p95: percentile(samples, 95), target: target,
    gating: gating)
  results.append(result)
  let goal =
    target.map {
      " (target \($0) ms p95\(result.p95 <= $0 ? ", met" : ", NOT met")\(gating ? "" : ", not gating"))"
    } ?? ""
  print(
    String(format: "%-44@ p50 %8.3f ms  p95 %8.3f ms", name as NSString, result.p50, result.p95)
      + goal)
}

let json = try fixture()
// FNV-1a (32-bit) of the JSON, which the JS baselines print too
// (packages/lexical-conformance/bench), so the outputs show both ran on the
// same bytes.
let checksum = json.utf8.reduce(UInt32(0x811c_9dc5)) { ($0 ^ UInt32($1)) &* 0x0100_0193 }
print(
  "Fixture: \(paragraphCount) blocks, \(json.utf8.count / 1024) KB of JSON, FNV-1a "
    + String(format: "%08x", checksum))

// Load: a mounted view gets a serialized document, from the JSON string to
// the storage holding its text.
var parses: [Duration] = []
var loads: [Duration] = []
for _ in 0..<(selected("load") ? 10 : 0) {
  let editor = try makeEditor()
  let (controller, storage) = mount(editor)
  let start = clock.now
  let state = try editor.parseEditorState(json)
  parses.append(clock.now - start)
  try editor.setEditorState(state)
  loads.append(clock.now - start)
  precondition(storage.units.count == controller.document.length)
  editor.dispose()
}
if selected("load") {
  report("load: parseEditorState", parses)
  // Not gating yet: CI runners measured 253 and 306 ms p95 on one commit.
  report("load: JSON to rendered storage", loads, target: 300, gating: false)
}

// Keystrokes in the middle of the document, as the views send them.
let editor = try makeEditor()
let (controller, storage) = mount(editor)
try editor.setEditorState(editor.parseEditorState(json))
let middle = try editor.read { try getRoot().getChildAtIndex(paragraphCount / 2)!.getKey() }
@MainActor func caretAtEnd(of key: NodeKey) throws {
  let span = controller.document.span(key)!
  try controller.setSelectedRange(location: span.end, length: 0)
}

/// Times `body` `count` times and reports it, when `name` is selected.
@MainActor func bench(
  _ name: String, _ count: Int, target: Double? = nil, gating: Bool = true,
  _ body: () throws -> Void
) rethrows {
  guard selected(name) else { return }
  var samples: [Duration] = []
  for _ in 0..<count {
    let start = clock.now
    try body()
    samples.append(clock.now - start)
  }
  report(name, samples, target: target, gating: gating)
}

try caretAtEnd(of: middle)
try bench("keystroke: insert a character", 200, target: 8) { try controller.insertText("a") }
// The deletes remove what the inserts typed, so they stay in one paragraph.
if !selected("keystroke: insert a character") {
  for _ in 0..<200 { try controller.insertText("a") }
}
try caretAtEnd(of: middle)
try bench("keystroke: delete a character", 200, target: 8) {
  try controller.beforeInput("deleteContentBackward")
}
try caretAtEnd(of: middle)
try bench("keystroke: split a paragraph (Enter)", 100, target: 8) {
  try controller.beforeInput("insertParagraph")
}
try bench("keystroke: join paragraphs (Backspace at start)", 100, target: 8) {
  try controller.beforeInput("deleteContentBackward")
}
precondition(storage.units.count == controller.document.length)

// Whole-document commands.
try bench("select all and toggle bold", 10) {
  try editor.update(discrete: true) {
    _ = try selectAll()
    _ = try editor.dispatchCommand(FORMAT_TEXT_COMMAND, "bold")
  }
}
try bench("undo and redo the last change", 10) {
  _ = try editor.dispatchCommand(UNDO_COMMAND, ())
  _ = try editor.dispatchCommand(REDO_COMMAND, ())
}
precondition(storage.units.count == controller.document.length)

// Typing in the middle of a 200-line JavaScript code block highlighted by
// tree-sitter: each keystroke re-tokenizes the block (an incremental parse
// that re-types only the edited lines and keeps the other tokens) and
// splices in the tokens that changed. Gating, like the other keystrokes:
// about 4.6 ms p50 and 4.9 ms p95 on Linux, most of it the update and
// reconcile of the block's ~5,200 children.
if selected("code") {
  let codeEditor = try buildEditorFromExtensions(
    defineExtension(
      name: "[benchmark-code]",
      dependencies: [
        RichTextExtension, configExtension(HistoryExtension) { $0.now = { 0 } },
        configExtension(CodeHighlighterExtension) {
          $0.tokenizer = TreeSitterTokenizer([.javaScript])
        },
      ]))
  let (codeController, codeStorage) = mount(codeEditor)
  let code = (0..<200).map {
    "  const value\($0) = compute(items[$0], { key: 'v', count: 42 }); // note"
  }
  .joined(separator: "\n")
  try codeEditor.update(discrete: true) {
    try getRoot().clear().append(createCodeNode("javascript").append(createTextNode(code)))
  }
  // The caret after `const ` on the middle line.
  let offset = code.split(separator: "\n").prefix(100).reduce(0) { $0 + $1.utf16.count + 1 } + 8
  let codeKey = try codeEditor.read { try getRoot().getFirstChildOrThrow().getKey() }
  let start = codeController.document.span(codeKey)!.location
  try codeController.setSelectedRange(location: start + offset, length: 0)
  try bench("code: insert a character in a 200-line code block", 200, target: 8) {
    try codeController.insertText("a")
  }
  try bench("code: delete a character in a 200-line code block", 200, target: 8) {
    try codeController.beforeInput("deleteContentBackward")
  }
  precondition(codeStorage.units.count == codeController.document.length)
}

// Typing in a cell of a 20 × 10 table after the 5,000 blocks. Reported, not
// gating: the views will render a table as one attachment of nested cell
// views (DESIGN.md, The table view), which the TextKit controller does not
// do yet, so this measures the model's share and today's rendering of the
// cells as nested blocks.
if selected("table") {
  let tableEditor = try buildEditorFromExtensions(
    defineExtension(
      name: "[benchmark-table]",
      dependencies: [
        RichTextExtension, configExtension(HistoryExtension) { $0.now = { 0 } },
        configExtension(TableExtension) { $0.hasHorizontalScroll = false },
      ]))
  let (tableController, tableStorage) = mount(tableEditor)
  try tableEditor.setEditorState(tableEditor.parseEditorState(json))
  try tableEditor.update(discrete: true) {
    try getRoot().append(createTableNodeWithDimensions(20, 10, true))
  }
  // The paragraph of the cell in row 10, column 5.
  let cellParagraph = try tableEditor.read { () throws -> NodeKey in
    let table = try getRoot().getLastChild() as! TableNode
    let row = try table.getChildAtIndex(10) as! TableRowNode
    let cell = try row.getChildAtIndex(5) as! TableCellNode
    return try cell.getFirstChildOrThrow().getKey()
  }
  // Each cell's text view has a controller of its own, as the views make
  // one per cell (DESIGN.md, The table view); typing goes to the cell's.
  let cellKeys = try tableEditor.read { () throws -> [NodeKey] in
    let table = try getRoot().getLastChild() as! TableNode
    return try table.getChildren().flatMap { try ($0 as! TableRowNode).getChildren() }.map {
      $0.getKey()
    }
  }
  let cellControllers = cellKeys.map {
    TextKitInputController(editor: tableEditor, cell: $0, root: tableController)
  }
  let cellKey = try tableEditor.read { try getNodeByKey(cellParagraph)!.getParent()!.getKey() }
  let cellController = cellControllers[cellKeys.firstIndex(of: cellKey)!]
  let cellStorage = Storage()
  let previousRender = cellController.onRender
  cellController.onRender = { update in
    cellStorage.apply(update.edits.map(\.edit))
    previousRender?(update)
  }
  try cellController.renderAll(replacing: 0)
  try cellController.setSelectedRange(location: cellController.document.length, length: 0)
  try bench("table: insert a character in a cell of a 20 × 10 table", 200, target: 8, gating: false)
  {
    try cellController.insertText("a")
  }
  precondition(tableStorage.units.count == tableController.document.length)
  precondition(cellStorage.units.count == cellController.document.length)
  let cellSize = try tableEditor.read { try getNodeByKey(cellParagraph)!.getTextContentSize() }
  precondition(cellSize == 200)
}

// Opening a 1 MB Markdown note, as a notes app does: the import alone, and
// the import into a mounted view's storage with the storage as the editor's
// root element, as a view is. Reported, not gating.
if selected("markdown") {
  // Headings, paragraphs with bold, italic, code and a link, and list items,
  // repeated to 1 MB.
  let blocks = [
    "## Section heading",
    "A paragraph with **bold text**, *italic text*, `inline code` and a"
      + " [link](https://example.com/page) before it ends with plain words.",
    "- A list item with some plain text in it",
    "- Another item with **bold** in the middle of it",
    "The quick brown fox jumps over the lazy dog, then naps in the warm sun by the river bank.",
  ]
  var note = ""
  var block = 0
  while note.utf8.count < 1_000_000 {
    note += blocks[block % blocks.count] + "\n\n"
    block += 1
  }
  func markdownEditor() throws -> Editor {
    try buildEditorFromExtensions(
      defineExtension(
        name: "[benchmark-markdown]",
        dependencies: [RichTextExtension, ListExtension, LinkExtension, CodeExtension]))
  }
  func importNote(_ editor: Editor) throws {
    try editor.update(discrete: true) {
      try convertFromMarkdownString(note, TRANSFORMERS, nil, true)
    }
  }
  var imports: [Duration] = []
  var renders: [Duration] = []
  for _ in 0..<5 {
    let editor = try markdownEditor()
    let start = clock.now
    try importNote(editor)
    imports.append(clock.now - start)
    editor.dispose()

    // Attached as a view's root element, as the views attach themselves,
    // so the commit also runs the core reconciler.
    let viewEditor = try markdownEditor()
    let (controller, storage) = mount(viewEditor)
    try viewEditor.setRootElement(storage)
    let viewStart = clock.now
    try importNote(viewEditor)
    renders.append(clock.now - viewStart)
    precondition(storage.units.count == controller.document.length)
    viewEditor.dispose()
  }
  report("markdown: import a 1 MB note", imports, gating: false)
  report("markdown: import a 1 MB note to rendered storage", renders, gating: false)
}

if let index = CommandLine.arguments.firstIndex(of: "--markdown"),
  index + 1 < CommandLine.arguments.count
{
  var table = """
    ### Benchmarks (\(paragraphCount) blocks)

    | Benchmark | p50 (ms) | p95 (ms) | Target p95 (ms) |
    | --- | ---: | ---: | ---: |

    """
  for result in results {
    let target =
      result.target.map {
        "\($0 == $0.rounded() ? String(Int($0)) : String($0))\(result.p95 <= $0 ? " ✅" : " ❌")"
          + (result.gating ? "" : " (not gating)")
      } ?? ""
    table += String(
      format: "| %@ | %.3f | %.3f | %@ |\n", result.name, result.p50, result.p95, target)
  }
  let url = URL(fileURLWithPath: CommandLine.arguments[index + 1])
  if let handle = try? FileHandle(forWritingTo: url) {
    handle.seekToEndOfFile()
    handle.write(Data(table.utf8))
    try handle.close()
  } else {
    try table.write(to: url, atomically: true, encoding: .utf8)
  }
}

let missed = results.filter { result in
  result.gating && result.target.map { result.p95 > $0 } ?? false
}
if !missed.isEmpty {
  print("Missed the p95 target: \(missed.map(\.name).joined(separator: ", "))")
  exit(1)
}
