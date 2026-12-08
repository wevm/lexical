import Lexical
import LexicalClipboard
import LexicalExtension
import LexicalTable
import LexicalTesting
import Testing

// Port of packages/lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts.

// Cells are [text, colSpan, rowSpan].
private typealias Spec = [[(String, Int, Int)]]

private func cells(_ texts: [[String]]) -> Spec {
  texts.map { $0.map { ($0, 1, 1) } }
}

private func build(_ rows: Spec) throws -> Editor {
  let editor = try buildEditorFromExtensions(
    defineExtension(
      name: "[rectangular-table-selection]",
      dependencies: [configExtension(TableExtension) { $0.hasNestedTables = true }],
      editorConfig: InitialEditorConfig(
        // Lexical clipboard data pastes into an editor of the same namespace.
        namespace: "rectangular-table-selection",
        theme: ["tableScrollableWrapper": "table-scrollable-wrapper"],
        onError: { error, _ in throw error })))
  // `afterRegistration`: the table selection observer, which handles the
  // commands below, needs the editor to have a root element.
  try editor.setRootElement(TestRootElement())
  try editor.update(discrete: true, skipTransforms: true) {
    let table = try createTableNode()
    for specs in rows {
      let row = try createTableRowNode()
      for (text, colSpan, rowSpan) in specs {
        try row.append(
          createTableCellNode().setColSpan(colSpan).setRowSpan(rowSpan)
            .append(createParagraphNode().append(createTextNode(text))))
      }
      try table.append(row)
    }
    try getRoot().clear().append(table, createParagraphNode())
  }
  return editor
}

private func table() throws -> TableNode {
  try #require(
    try getRoot().getChildren().first { $0 is TableNode } as? TableNode, "expected a table")
}

private func cell(_ name: String) throws -> TableCellNode {
  let cell = try table().getChildren().flatMap { try ($0 as! TableRowNode).getChildren() }
    .first { try $0.getTextContent() == name }
  return try #require(cell as? TableCellNode, "expected a cell \(name)")
}

private func select(_ editor: Editor, _ anchor: String, _ focus: String) throws {
  try editor.update(discrete: true) {
    try setSelection(createTableSelectionFrom(table(), cell(anchor), cell(focus)))
  }
}

private func texts() throws -> [[String]] {
  try table().getChildren().map { row in
    try (row as! TableRowNode).getChildren().map { try $0.getTextContent() }
  }
}

private func copy(_ editor: Editor) throws -> LexicalClipboardData {
  try editor.read { try getClipboardDataFromSelection(getSelection()) }
}

private func paste(
  _ source: Editor, _ target: Editor, _ a: String, _ f: String, _ targetA: String,
  _ mime: String
) throws {
  try select(source, a, f)
  let copied = try copy(source)
  let data = DataTransfer()
  data.setData(mime, try #require(copied[mime]))
  try target.update(discrete: true) {
    let selection = try cell(targetA).selectStart()
    try setSelection(selection)
    try insertDataTransferForRichText(data, selection)
  }
}

/// `fingerprint(text)`: FNV-1a, 32 bit, over `text`'s UTF-16 code units.
private func fingerprint(_ text: String) -> String {
  var hash: UInt32 = 0x811c_9dc5
  for unit in text.utf16 {
    hash ^= UInt32(unit)
    hash = hash &* 0x0100_0193
  }
  return String(hash, radix: 16)
}

/// `JSON.stringify(copied)`.
private func stringify(_ copied: LexicalClipboardData) -> String {
  JSONObject(copied.map { ($0.key, JSONValue.string($0.value)) }).stringify()
}

/// `JSON.stringify(editor.getEditorState().toJSON())`.
private func stringifyState(_ editor: Editor) throws -> String {
  try editor.getEditorState().toJSON().stringify()
}

private let TARGET: Spec = cells([["T0", "T1", "T2"], ["T3", "T4", "T5"], ["T6", "T7", "T8"]])

// The row-span table: the row under A is covered within a selection from A
// to G only by A's row span. Main left it out of the copy, so the paste
// dropped G; the copy now keeps it. A copied alone still pastes into one
// cell.
private let ROW_SPAN: Spec = [
  [("A", 1, 2), ("B", 1, 1), ("C", 1, 1)], [("E", 1, 1), ("F", 1, 1)],
  [("G", 1, 1), ("H", 1, 1), ("I", 1, 1)],
]

private let RECTANGULAR: [String: Spec] = [
  "plain": cells([["A", "B", "C"], ["D", "E", "F"], ["G", "H", "I"]]),
  "column span": [[("A", 2, 1), ("C", 1, 1)]] + cells([["D", "E", "F"], ["G", "H", "I"]]),
  "row span": ROW_SPAN,
]

/// A table and anchor of the copy, delete and paste test, and the
/// fingerprint of its outputs.
struct RectangularSelectionCase: CustomTestStringConvertible, Sendable {
  let label: String
  let anchor: String
  let expected: String
  var testDescription: String { "\(anchor): \(label)" }
}

// Each anchor's selections run as their own test, so that each stays fast.
// Joined in order, their outputs give the fingerprints of the single test
// they replace: plain b62cb6f7, column span 447f760f, row span 33c3a3eb.
private let EXPECTED: [RectangularSelectionCase] =
  [
    ("plain", "A", "5ab19be"), ("plain", "B", "e7022808"), ("plain", "C", "c701f8e8"),
    ("plain", "D", "d94fee24"), ("plain", "E", "d49b1ceb"), ("plain", "F", "33577522"),
    ("plain", "G", "8d6f2d7a"), ("plain", "H", "570c9f7a"), ("plain", "I", "57167d28"),
    ("column span", "A", "39f16cf6"), ("column span", "C", "d98c4395"),
    ("column span", "D", "ee97e59f"), ("column span", "E", "c6f94ac"),
    ("column span", "F", "b2354392"), ("column span", "G", "6c1b16b3"),
    ("column span", "H", "5aa57a18"), ("column span", "I", "f32fd53b"),
    // Main differs only in the copy and paste of A with G (both
    // directions), checked below.
    ("row span", "A", "468eba6e"), ("row span", "B", "1010e1a5"),
    ("row span", "C", "4c07bceb"), ("row span", "E", "17e03be8"),
    ("row span", "F", "634eba2a"), ("row span", "G", "420fb5b9"),
    ("row span", "H", "967da8f0"), ("row span", "I", "9fdba547"),
  ].map { RectangularSelectionCase(label: $0.0, anchor: $0.1, expected: $0.2) }

@Suite struct RectangularTableSelectionTests {
  // Tables without holes: copying, deleting and pasting every selection
  // gives exactly what it gave before the ragged-table changes, except where
  // main dropped a copied cell (checked separately below). EXPECTED is the
  // fingerprint of those outputs on main before the changes, apart from that
  // row-span table.
  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from A are unchanged: plain"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from B are unchanged: plain"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from C are unchanged: plain"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from D are unchanged: plain"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from E are unchanged: plain"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from F are unchanged: plain"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from G are unchanged: plain"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from H are unchanged: plain"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from I are unchanged: plain"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from A are unchanged: column span"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from C are unchanged: column span"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from D are unchanged: column span"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from E are unchanged: column span"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from F are unchanged: column span"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from G are unchanged: column span"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from H are unchanged: column span"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from I are unchanged: column span"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from A are unchanged: row span"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from B are unchanged: row span"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from C are unchanged: row span"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from E are unchanged: row span"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from F are unchanged: row span"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from G are unchanged: row span"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from H are unchanged: row span"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from I are unchanged: row span"
    ),
    arguments: EXPECTED)
  func copyDeleteAndPasteOfEverySelectionAreUnchanged(_ c: RectangularSelectionCase) throws {
    let rows = try #require(RECTANGULAR[c.label])
    let names = rows.flatMap { $0.map(\.0) }
    var outputs: [String] = []
    // One source and one target, reset to their first state for each
    // selection, which is much faster than building editors for each.
    let source = try build(rows)
    defer { source.dispose() }
    let target = try build(TARGET)
    defer { target.dispose() }
    let sourceState = source.getEditorState()
    let targetState = target.getEditorState()
    for focus in names {
      try source.setEditorState(sourceState)
      try select(source, c.anchor, focus)
      outputs.append(stringify(try copy(source)))
      for mime in ["application/x-lexical-editor", "text/html"] {
        try target.setEditorState(targetState)
        try paste(source, target, c.anchor, focus, "T0", mime)
        outputs.append(try stringifyState(target))
      }
      try source.update(discrete: true) {
        _ = try source.dispatchCommand(KEY_DELETE_COMMAND, KeyboardEvent("keydown"))
      }
      outputs.append(try stringifyState(source))
    }
    #expect(fingerprint(outputs.joined(separator: "\n")) == c.expected)
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::pasting a copy of A and G puts G in its row (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::pasting a copy of A and G puts G in its row (text/html)"
    ),
    arguments: ["application/x-lexical-editor", "text/html"])
  func pastingACopyOfAAndGPutsGInItsRow(_ mime: String) throws {
    let source = try build(ROW_SPAN)
    defer { source.dispose() }
    let target = try build(TARGET)
    defer { target.dispose() }
    try paste(source, target, "A", "G", "T0", mime)
    // Main dropped G: [['A', 'T1', 'T2'], ['T4', 'T5'], ['T6', 'T7', 'T8']].
    #expect(try target.read(texts) == [["A", "T1", "T2"], ["T4", "T5"], ["G", "T7", "T8"]])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::pasting a copy of A alone pastes it into one cell, as before (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::pasting a copy of A alone pastes it into one cell, as before (text/html)"
    ),
    arguments: ["application/x-lexical-editor", "text/html"])
  func pastingACopyOfAAlonePastesItIntoOneCell(_ mime: String) throws {
    let source = try build(ROW_SPAN)
    defer { source.dispose() }
    let target = try build(TARGET)
    defer { target.dispose() }
    try paste(source, target, "A", "A", "T0", mime)
    #expect(
      try target.read(texts) == [["A", "T1", "T2"], ["T3", "T4", "T5"], ["T6", "T7", "T8"]])
  }
}
