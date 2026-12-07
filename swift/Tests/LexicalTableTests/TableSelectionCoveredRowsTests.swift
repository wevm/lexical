import Lexical
import LexicalClipboard
import LexicalExtension
import LexicalTable
import LexicalTesting
import Testing

// Port of packages/lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts.
//
// A table whose rows have different numbers of cells, as collaborators'
// concurrent row and column inserts can leave it (remote updates skip the
// table transform). Cells are `(text, colSpan, rowSpan)`.
//
// Upstream's highlight check reads the `tableCellSelected` class off the
// rendered cells, which `$updateDOMForSelection` sets on the cells among the
// selection's nodes, and `getTableObserverFromTableElement` reaches
// `$clearText` from the rendered `<table>`. Neither DOM getter exists here,
// so this checks the selection's cells, and reaches `clearText` with
// Backspace, which routes to it.

private typealias Spec = [[(String, Int, Int)]]

private let LEXICAL = "application/x-lexical-editor"
private let HTML = "text/html"

private func spec(_ rows: [[String]]) -> Spec {
  rows.map { $0.map { ($0, 1, 1) } }
}

/// `build(rows)`.
private func build(_ rows: Spec) throws -> Editor {
  let editor = try buildEditorFromExtensions(
    defineExtension(
      name: "[table-selection-covered-rows]",
      dependencies: [configExtension(TableExtension) { $0.hasNestedTables = true }],
      editorConfig: InitialEditorConfig(
        // Lexical clipboard data pastes into an editor of the same namespace.
        namespace: "table-selection-covered-rows",
        theme: [
          "tableCellSelected": "selected",
          "tableScrollableWrapper": "table-scrollable-wrapper",
        ],
        onError: { error, _ in throw error })))
  // The table selection observer, which handles the commands below, needs
  // the editor to have a root element.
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

private func findTable() throws -> TableNode? {
  try getRoot().getChildren().first { $0 is TableNode } as? TableNode
}

/// `$table()`.
private func table() throws -> TableNode {
  try #require(try findTable(), "expected a table")
}

/// `$cell(name)`.
private func cell(_ name: String) throws -> TableCellNode {
  for row in try table().getChildren() {
    for node in try #require(row as? TableRowNode).getChildren()
    where try node.getTextContent() == name {
      return try #require(node as? TableCellNode, "expected a cell \(name)")
    }
  }
  throw LexicalError("expected a cell \(name)")
}

/// `select(editor, anchor, focus)`.
private func select(_ editor: Editor, _ anchor: String, _ focus: String) throws {
  try editor.update(discrete: true) {
    try setSelection(createTableSelectionFrom(table(), cell(anchor), cell(focus)))
  }
}

/// `$getClipboardDataFromSelection($getSelection())[mime]`.
private func copied(_ editor: Editor, _ mime: String) throws -> String {
  try editor.read { try #require(try getClipboardDataFromSelection(getSelection())[mime]) }
}

/// `paste(source, target, a, f, targetA, targetF, mime)`.
private func paste(
  _ source: Editor, _ target: Editor, _ a: String, _ f: String, _ targetA: String,
  _ targetF: String? = nil, _ mime: String = LEXICAL
) throws {
  try select(source, a, f)
  let data = DataTransfer()
  data.setData(mime, try copied(source, mime))
  try target.update(discrete: true) {
    let selection: any BaseSelection =
      if let targetF {
        try createTableSelectionFrom(table(), cell(targetA), cell(targetF))
      } else {
        try cell(targetA).selectStart()
      }
    try setSelection(selection)
    try insertDataTransferForRichText(data, selection)
  }
}

/// `$texts()`.
private func texts() throws -> [[String]] {
  try table().getChildren().map { row in
    try #require(row as? TableRowNode).getChildren().map { try $0.getTextContent() }
  }
}

/// `COVERED`: A and B span rows 0 and 1, which has no cells of its own.
private let COVERED: Spec = [[("A", 1, 2), ("B", 1, 2)], [], [("E", 1, 1), ("F", 1, 1)]]

private let PARTIAL_COLUMN: Spec = [
  [("KEEP0", 1, 1), ("B", 1, 3)], [("KEEP1", 1, 1)], [("KEEP2", 1, 1)],
  [("KEEP3", 1, 1), ("F", 1, 1)],
]

/// The number of cells in each row of the copied table.
private func copiedRowCounts(_ copied: String, _ mime: String) throws -> [Int] {
  if mime == LEXICAL {
    let nodes = try #require(try JSONValue.parse(copied).objectValue?["nodes"]?.arrayValue)
    let rows = try #require(nodes[0].objectValue?["children"]?.arrayValue)
    return try rows.map { try #require($0.objectValue?["children"]?.arrayValue).count }
  }
  return try DOMParser().parseFromString(copied).querySelectorAll("tr").map {
    try $0.querySelectorAll("td,th").count
  }
}

/// A copy of a selection and the cells each row of it holds.
struct CoveredCopy: CustomTestStringConvertible, Sendable {
  let label: String
  let partialColumn: Bool
  let anchor: String
  let focus: String
  let rowCounts: [Int]
  let mime: String
  var testDescription: String { "\(label) (\(mime))" }
}

/// A MIME type and whether the paste target is a table selection.
struct CoveredTarget: CustomTestStringConvertible, Sendable {
  let mime: String
  let tableSelection: Bool
  var testDescription: String { "\(mime), tableSelection=\(tableSelection)" }
}

/// `rectangle(seed)`: a rectangular grid filled with valid, nonoverlapping
/// merges. Some physical rows have no cells, although every grid position
/// is covered.
private func rectangle(_ seed: Int) -> Spec {
  var state = UInt32(seed + 1)
  func random(_ n: UInt32) -> Int {
    state = state &* 1_664_525 &+ 1_013_904_223
    return Int(state % n)
  }
  let height = 5
  let width = 5
  var used = Array(repeating: Array(repeating: false, count: width), count: height)
  var rows: Spec = []
  for r in 0..<height {
    var cells: [(String, Int, Int)] = []
    for c in 0..<width {
      if used[r][c] { continue }
      var cs = min(1 + random(4), width - c)
      var rs = min(1 + random(4), height - r)
      func free() -> Bool {
        for y in r..<(r + rs) {
          for x in c..<(c + cs) where used[y][x] { return false }
        }
        return true
      }
      while !free() {
        if cs > 1 { cs -= 1 } else { rs -= 1 }
      }
      cells.append(("S\(seed)R\(r)C\(c)", cs, rs))
      for y in r..<(r + rs) {
        for x in c..<(c + cs) { used[y][x] = true }
      }
    }
    rows.append(cells)
  }
  return rows
}

@Suite struct TableSelectionCoveredRowsTests {
  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::middle row survives standalone copy and paste (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::partial column with unselected physical cells survives standalone copy and paste (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::middle row survives standalone copy and paste (text/html)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::partial column with unselected physical cells survives standalone copy and paste (text/html)"
    ),
    arguments: [LEXICAL, HTML].flatMap { mime in
      [
        CoveredCopy(
          label: "middle row", partialColumn: false, anchor: "A", focus: "F",
          rowCounts: [2, 0, 2], mime: mime),
        CoveredCopy(
          label: "partial column with unselected physical cells", partialColumn: true,
          anchor: "B", focus: "F", rowCounts: [1, 0, 0, 1], mime: mime),
      ]
    })
  func survivesStandaloneCopyAndPaste(_ c: CoveredCopy) throws {
    let source = try build(c.partialColumn ? PARTIAL_COLUMN : COVERED)
    defer { source.dispose() }
    let target = try build(spec([["DISCARD"]]))
    defer { target.dispose() }
    try select(source, c.anchor, c.focus)
    let data = try copied(source, c.mime)
    #expect(try copiedRowCounts(data, c.mime) == c.rowCounts)
    try target.update(discrete: true) {
      try getRoot().clear().append(createParagraphNode())
      let selection = try #require(try getRoot().getFirstChild() as? ElementNode).selectStart()
      let dataTransfer = DataTransfer()
      dataTransfer.setData(c.mime, data)
      try insertDataTransferForRichText(dataTransfer, selection)
    }
    let sourceTexts = try source.read {
      try #require(try getSelection()).getNodes().compactMap { $0 as? TableCellNode }.flatMap {
        try $0.getAllTextNodes().map { try $0.getTextContent() }
      }
    }
    try target.read { () throws in
      #expect(
        try table().getChildren().map { try #require($0 as? TableRowNode).getChildrenSize() }
          == c.rowCounts)
      #expect(try table().getAllTextNodes().map { try $0.getTextContent() } == sourceTexts)
    }
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::cut whole covered-row rectangle and paste into a growing target (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::cut whole covered-row rectangle and paste into a growing target (text/html)"
    ),
    arguments: [LEXICAL, HTML])
  func cutAndPasteIntoAGrowingTarget(_ mime: String) throws {
    let source = try build(COVERED)
    defer { source.dispose() }
    let target = try build(spec([["KEEP", "START"]]))
    defer { target.dispose() }
    try select(source, "A", "F")
    let data = DataTransfer()
    try source.update(discrete: true) {
      _ = try source.dispatchCommand(
        CUT_COMMAND, .clipboard(ClipboardEvent("cut", clipboardData: data)))
    }
    #expect(try source.read { try findTable() } == nil)
    try target.update(discrete: true) {
      let only = DataTransfer()
      only.setData(mime, data.getData(mime))
      try insertDataTransferForRichText(only, cell("START").selectStart())
    }
    #expect(try target.read { try texts() } == [["KEEP", "A", "B"], [""], ["", "E", "F"]])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::covered rows do not add cells to highlight, text, alignment or clearText"
    ))
  func coveredRowsDoNotAddCells() throws {
    let editor = try build(PARTIAL_COLUMN)
    defer { editor.dispose() }
    try select(editor, "F", "B")
    try editor.read {
      let selection = try #require(try getSelection())
      #expect(try selection.getTextContent() == "B\n\n\nF\n")
      let nodes = try selection.getNodes()
      #expect(
        nodes.filter { $0 is TableRowNode }.map { $0.getKey() }
          == (try table().getChildren().map { $0.getKey() }))
      #expect(Set(nodes.map { $0.getKey() }).count == nodes.count)
      // The cells `$updateDOMForSelection` highlights.
      #expect(
        try nodes.compactMap { $0 as? TableCellNode }.map { try $0.getTextContent() } == [
          "B", "F",
        ])
    }
    try editor.update(discrete: true) {
      _ = try editor.dispatchCommand(FORMAT_ELEMENT_COMMAND, "right")
    }
    try editor.read { () throws in
      #expect(try cell("B").getFormatType() == "right")
      #expect(try cell("F").getFormatType() == "right")
      for name in ["KEEP0", "KEEP1", "KEEP2", "KEEP3"] {
        #expect(try cell(name).getFormatType() == "")
      }
    }
    // `observer.$clearText()`, which Backspace over a table selection runs.
    try editor.update(discrete: true) {
      _ = try editor.dispatchCommand(KEY_BACKSPACE_COMMAND, KeyboardEvent(key: "Backspace"))
    }
    #expect(
      try editor.read { try texts() } == [["KEEP0", ""], ["KEEP1"], ["KEEP2"], ["KEEP3", ""]])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::insertNodes uses focus despite a trailing covered row (reversed=false)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::insertNodes uses focus despite a trailing covered row (reversed=true)"
    ),
    arguments: [false, true])
  func insertNodesUsesFocus(_ reversed: Bool) throws {
    let editor = try build(COVERED)
    defer { editor.dispose() }
    try select(editor, reversed ? "F" : "A", reversed ? "A" : "F")
    try editor.update(discrete: true) {
      try #require(try getSelection()).insertNodes([
        createParagraphNode().append(createTextNode("NEW"))
      ])
    }
    #expect(
      try editor.read { try texts() }
        == (reversed ? [["NEW", "B"], [], ["E", "F"]] : [["A", "B"], [], ["E", "NEW"]]))
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::insertTableIntoGrid with a physically empty template row preserves its target"
    ))
  func insertTableIntoGridPreservesItsTarget() throws {
    let template = try build(spec([["X", "Y"], [], ["Z", "W"]]))
    defer { template.dispose() }
    let target = try build([
      [("A", 1, 1), ("B", 1, 1)], [("KEEP0", 1, 1), ("KEEP1", 1, 2)], [("C", 1, 1)],
    ])
    defer { target.dispose() }
    let root = try #require(try template.getEditorState().toJSON()["root"]?.objectValue)
    let json = try #require(root["children"]?.arrayValue?[0].objectValue)
    try target.update(discrete: true) {
      let node = try #require(try generateNodesFromSerializedNodes([json])[0] as? TableNode)
      #expect(try insertTableIntoGrid(node, cell("A").selectStart()))
    }
    #expect(
      try target.read { try texts() } == [["X", "Y"], ["KEEP0", "KEEP1"], ["Z", "W"]])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::generated rectangular merged selections keep coordinates when pasted or grown (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::generated rectangular merged selections keep coordinates when pasted or grown (text/html)"
    ),
    arguments: [LEXICAL, HTML])
  func generatedRectangularMergedSelections(_ mime: String) throws {
    var covered = 0
    for seed in 0..<80 {
      let rows = rectangle(seed)
      let names = rows.flatMap { $0.map(\.0) }
      let source = try build(rows)
      defer { source.dispose() }
      for pair in 0..<3 {
        let a = names[(seed + pair) % names.count]
        let f = names[(names.count - 1 + pair * 3) % names.count]
        try select(source, a, f)
        let expected: [[String]] = try source.read {
          let (map, am, fm) = try computeTableMapSkipCellCheck(table(), cell(a), cell(f))
          let b = try computeTableCellRectBoundary(map, try #require(am), try #require(fm))
          // Trailing rows covered only by row spans stay out of a copy, as
          // before: the copy ends at the last row with a cell of its own.
          var lastRow = b.minRow
          for r in b.minRow...b.maxRow {
            for c in b.minColumn...b.maxColumn where map[r][c]!.startRow == r {
              lastRow = r
            }
          }
          var grid: [[String]] = []
          for r in b.minRow...lastRow {
            grid.append(
              try (b.minColumn...b.maxColumn).map { try map[r][$0]!.cell.getTextContent() })
            if rows[r].isEmpty { covered += 1 }
          }
          return grid
        }
        let target = try build(
          pair == 0
            ? spec([["KEEP0", "START"]])
            : (0..<7).map { r in (0..<7).map { c in ("KEEP\(r):\(c)", 1, 1) } })
        defer { target.dispose() }
        try paste(source, target, a, f, pair == 0 ? "START" : "KEEP1:1", nil, mime)
        try target.read {
          let map = try computeTableMapSkipCellCheck(table(), nil, nil).tableMap
          let startRow = pair == 0 ? 0 : 1
          for r in 0..<map.count {
            for c in 0..<map[r].count {
              let pr = r - startRow
              let pc = c - 1
              let pasted =
                pr >= 0 && pr < expected.count && pc >= 0 && pc < expected[pr].count
                ? expected[pr][pc] : nil
              let wanted =
                pasted ?? (pair == 0 ? (r == 0 && c == 0 ? "KEEP0" : "") : "KEEP\(r):\(c)")
              #expect(
                try map[r][c]?.cell.getTextContent() == wanted,
                "\(a) \(f) pair=\(pair) r=\(r) c=\(c) seed=\(seed) \(rows)")
            }
          }
          #expect(map.count == (pair == 0 ? expected.count : 7))
          #expect(map[0].count == (pair == 0 ? expected[0].count + 1 : 7))
        }
      }
    }
    #expect(covered > 0)
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::covered row height and direction survive selected DOM/JSON export (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::covered row height and direction survive selected DOM/JSON export (text/html)"
    ),
    arguments: [LEXICAL, HTML])
  func coveredRowHeightAndDirectionSurviveExport(_ mime: String) throws {
    let editor = try build(COVERED)
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let row = try #require(try table().getChildAtIndex(1) as? TableRowNode)
      try row.setHeight(47)
      try row.setDirection("rtl")
    }
    try select(editor, "A", "F")
    let data = try copied(editor, mime)
    if mime == LEXICAL {
      let nodes = try #require(try JSONValue.parse(data).objectValue?["nodes"]?.arrayValue)
      let rows = try #require(nodes[0].objectValue?["children"]?.arrayValue)
      #expect(rows.count == 3)
      let row = try #require(rows[1].objectValue)
      #expect(row["children"]?.arrayValue?.count == 0)
      #expect(row["direction"]?.stringValue == "rtl")
      #expect(row["height"]?.numberValue == 47)
    } else {
      let rows = try DOMParser().parseFromString(data).querySelectorAll("tr")
      #expect(rows.count == 3)
      #expect(rows[1].style.getPropertyValue("height") == "47px")
      #expect(rows[1].getAttribute("dir") == "rtl")
      #expect(rows[1].children.count == 0)
    }
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::covered-row rectangle replaces a merged target without touching its neighbors (application/x-lexical-editor, tableSelection=false)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::covered-row rectangle replaces a merged target without touching its neighbors (application/x-lexical-editor, tableSelection=true)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::covered-row rectangle replaces a merged target without touching its neighbors (text/html, tableSelection=false)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::covered-row rectangle replaces a merged target without touching its neighbors (text/html, tableSelection=true)"
    ),
    arguments: [LEXICAL, HTML].flatMap { mime in
      [false, true].map { CoveredTarget(mime: mime, tableSelection: $0) }
    })
  func replacesAMergedTarget(_ c: CoveredTarget) throws {
    let source = try build(COVERED)
    defer { source.dispose() }
    let target = try build([
      [("K00", 1, 1), ("K01", 1, 1), ("K02", 1, 1), ("K03", 1, 1)],
      [("K10", 1, 1), ("OLD", 2, 3), ("K13", 1, 1)],
      [("K20", 1, 1), ("K23", 1, 1)],
      [("K30", 1, 1), ("K33", 1, 1)],
      [("K40", 1, 1), ("K41", 1, 1), ("K42", 1, 1), ("K43", 1, 1)],
    ])
    defer { target.dispose() }
    try paste(source, target, "A", "F", "OLD", c.tableSelection ? "OLD" : nil, c.mime)
    #expect(
      try target.read { try texts() } == [
        ["K00", "K01", "K02", "K03"],
        ["K10", "A", "B", "K13"],
        ["K20", "K23"],
        ["K30", "E", "F", "K33"],
        ["K40", "K41", "K42", "K43"],
      ])
    try target.read { () throws in
      #expect(try #require(try getSelection()).getNodes().allSatisfy { try $0.isAttached() })
    }
  }
}
