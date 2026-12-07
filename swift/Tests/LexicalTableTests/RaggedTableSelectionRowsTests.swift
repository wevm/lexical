import Lexical
import LexicalClipboard
import LexicalExtension
import LexicalTable
import LexicalTesting
import Testing

// Port of packages/lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts.
// The views draw the table selection highlight from the model (DESIGN.md),
// so where upstream counts the cells with the `tableCellSelected` class,
// this counts the cells the selection holds.

// A table whose rows have different numbers of cells, as collaborators'
// concurrent row and column inserts can leave it (remote updates skip the
// table transform). Cells are [text, colSpan, rowSpan].
private typealias Spec = [[(String, Int, Int)]]

private func cells(_ texts: [[String]]) -> Spec {
  texts.map { $0.map { ($0, 1, 1) } }
}

private func build(_ rows: Spec) throws -> Editor {
  let editor = try buildEditorFromExtensions(
    defineExtension(
      name: "[ragged-table-selection-rows]",
      dependencies: [configExtension(TableExtension) { $0.hasNestedTables = true }],
      editorConfig: InitialEditorConfig(
        // Lexical clipboard data pastes into an editor of the same namespace.
        namespace: "ragged-table-selection-rows",
        theme: [
          "tableCellSelected": "selected",
          "tableScrollableWrapper": "table-scrollable-wrapper",
        ],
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

private func paste(
  _ source: Editor, _ target: Editor, _ a: String, _ f: String, _ targetA: String,
  _ mime: String
) throws {
  try select(source, a, f)
  let copied = try source.read { try getClipboardDataFromSelection(getSelection()) }
  let data = DataTransfer()
  data.setData(mime, try #require(copied[mime]))
  try target.update(discrete: true) {
    let selection = try cell(targetA).selectStart()
    try setSelection(selection)
    try insertDataTransferForRichText(data, selection)
  }
}

private func keys(_ nodes: [LexicalNode]) -> [NodeKey] {
  nodes.map { $0.getKey() }
}

private func cellTexts(_ nodes: [LexicalNode]) throws -> [String] {
  try nodes.compactMap { $0 as? TableCellNode }.map { try $0.getTextContent() }
}

/// `json.nodes[0].children.map(r => r.children.length)` of the selection.
private func jsonRowWidths(_ editor: Editor) throws -> [Int?] {
  let json = try generateJSONFromSelectedNodes(editor, getSelection())
  let rows = try #require(json.nodes[0]["children"]?.arrayValue)
  return rows.map { $0.objectValue?["children"]?.arrayValue?.count }
}

/// The number of `td,th` in each `tr` of `html`.
private func htmlRowWidths(_ html: String) throws -> [Int] {
  try DOMParser().parseFromString(html, "text/html").querySelectorAll("tr").map {
    try $0.querySelectorAll("td,th").count
  }
}

/// A case of the mixed overlap tests.
struct RaggedRowsMixedOverlap: CustomTestStringConvertible, Sendable {
  let label: String
  fileprivate let sourceRows: [[(String, Int, Int)]]
  fileprivate let targetRows: [[(String, Int, Int)]]
  let a: String
  let f: String
  let targetA: String
  let expected: [[String]]
  let mime: String
  var testDescription: String { "\(label) (\(mime))" }
}

private let MIXED_OVERLAPS: [RaggedRowsMixedOverlap] = [
  "application/x-lexical-editor", "text/html",
].flatMap {
  mime in
  [
    RaggedRowsMixedOverlap(
      label: "colspan covered only by holes",
      sourceRows: cells([["X", "Y", "Z"], ["Q"], ["R", "S", "T"]]),
      targetRows: [
        [("A", 1, 1), ("B", 1, 1), ("C", 1, 1)], [("D", 1, 1), ("KEEP", 2, 1)],
        [("E", 1, 1), ("F", 1, 1), ("G", 1, 1)],
      ],
      a: "X", f: "T", targetA: "A",
      expected: [["X", "Y", "Z"], ["Q", "KEEP"], ["R", "S", "T"]], mime: mime),
    RaggedRowsMixedOverlap(
      label: "colspan starts on a cell, ends on a hole",
      sourceRows: cells([["X", "Y", "Z"], ["Q", "R"], ["S", "T", "U"]]),
      targetRows: [
        [("A", 1, 1), ("B", 1, 1), ("C", 1, 1)], [("D", 1, 1), ("OLD", 2, 1)],
        [("E", 1, 1), ("F", 1, 1), ("G", 1, 1)],
      ],
      a: "X", f: "U", targetA: "A",
      expected: [["X", "Y", "Z"], ["Q", "R", ""], ["S", "T", "U"]], mime: mime),
    RaggedRowsMixedOverlap(
      label: "rowspan starts on a hole, ends on a cell",
      sourceRows: cells([["X", "Y"], ["Q"], ["R", "S"]]),
      targetRows: [[("A", 1, 1), ("B", 1, 1)], [("C", 1, 1), ("KEEP", 1, 2)], [("D", 1, 1)]],
      a: "X", f: "S", targetA: "A",
      expected: [["X", "Y"], ["Q", "KEEP"], ["R", "S"]], mime: mime),
    RaggedRowsMixedOverlap(
      label: "rowspan starts on a cell, ends on a hole",
      sourceRows: cells([["X", "Y"], ["Q", "R"], ["S"]]),
      targetRows: [[("A", 1, 1), ("B", 1, 1)], [("C", 1, 1), ("OLD", 1, 2)], [("D", 1, 1)]],
      a: "Y", f: "S", targetA: "A",
      expected: [["X", "Y"], ["Q", "R"], ["S", ""]], mime: mime),
    RaggedRowsMixedOverlap(
      label: "two-dimensional merge touches one pasted corner",
      sourceRows: cells([["X", "Y", "Z"], ["Q"], ["R", "S"]]),
      targetRows: [
        [("A", 1, 1), ("B", 1, 1), ("C", 1, 1)], [("D", 1, 1), ("KEEP", 2, 2)], [("E", 1, 1)],
      ],
      a: "Z", f: "R", targetA: "A",
      expected: [["X", "Y", "Z"], ["Q", "KEEP", ""], ["R", "S", ""]], mime: mime),
  ]
}

/// A table shape of the anchor/focus pairs test.
struct RaggedRowsPairsShape: CustomTestStringConvertible, Sendable {
  let label: String
  fileprivate let rows: [[(String, Int, Int)]]
  var testDescription: String { label }
}

@Suite struct RaggedTableSelectionRowsTests {
  // Unlike an uncovered row, this empty physical row has map entries from above.
  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::a row fully covered by row spans belongs to the selection"
    ))
  func aRowFullyCoveredByRowSpansBelongsToTheSelection() throws {
    let editor = try build([[("A", 1, 2), ("B", 1, 2)], [], cells([["C", "D"]])[0]])
    defer { editor.dispose() }
    try select(editor, "A", "D")
    try editor.read { () throws -> Void in
      let rows = try table().getChildren()
      let nodes = try #require(try getSelection()).getNodes()
      #expect(keys(nodes.filter { $0 is TableRowNode }) == keys(rows))
      #expect(Set(keys(nodes)).count == nodes.count)
      #expect(try cellTexts(nodes) == ["A", "B", "C", "D"])
    }
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::multiple uncovered rows export in order without leaking their unselected cells"
    ))
  func multipleUncoveredRowsExportInOrder() throws {
    let editor = try build(
      cells([["A", "B"], ["KEEP1"], ["KEEP2"], ["C", "D"], ["KEEP3"], ["E", "F"]]))
    defer { editor.dispose() }
    try select(editor, "B", "F")
    try editor.read { () throws -> Void in
      let nodes = try #require(try getSelection()).getNodes()
      #expect(keys(nodes.filter { $0 is TableRowNode }) == keys(try table().getChildren()))
      #expect(Set(keys(nodes)).count == nodes.count)
      #expect(try cellTexts(nodes) == ["B", "D", "F"])
      #expect(try jsonRowWidths(editor) == [1, 0, 0, 1, 0, 1])
      let copied = try getClipboardDataFromSelection(getSelection())
      let html = try #require(copied["text/html"])
      #expect(try htmlRowWidths(html) == [1, 0, 0, 1, 0, 1])
      #expect(!(try #require(copied["application/x-lexical-editor"]).contains("KEEP")))
      #expect(!html.contains("KEEP"))
      #expect(try #require(try getSelection()).getTextContent() == "B\n\n\nD\n\nF\n")
      // The cells the highlight marks.
      #expect(try cellTexts(nodes).count == 3)
    }
    try editor.update(discrete: true) {
      _ = try editor.dispatchCommand(KEY_DELETE_COMMAND, KeyboardEvent("keydown"))
    }
    #expect(
      try editor.read(texts) == [
        ["A", ""], ["KEEP1"], ["KEEP2"], ["C", ""], ["KEEP3"], ["E", ""],
      ])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::insertNodes still uses the focus cell when uncovered rows are selected"
    ))
  func insertNodesStillUsesTheFocusCell() throws {
    let editor = try build(cells([["A", "B"], ["KEEP"], ["C", "D"]]))
    defer { editor.dispose() }
    try select(editor, "B", "D")
    try editor.update(discrete: true) {
      try #require(try getSelection()).insertNodes([
        createParagraphNode().append(createTextNode("NEW"))
      ])
    }
    #expect(try editor.read(texts) == [["A", "B"], ["KEEP"], ["C", "NEW"]])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: colspan covered only by holes (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: colspan starts on a cell, ends on a hole (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: rowspan starts on a hole, ends on a cell (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: rowspan starts on a cell, ends on a hole (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: two-dimensional merge touches one pasted corner (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: colspan covered only by holes (text/html)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: colspan starts on a cell, ends on a hole (text/html)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: rowspan starts on a hole, ends on a cell (text/html)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: rowspan starts on a cell, ends on a hole (text/html)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: two-dimensional merge touches one pasted corner (text/html)"
    ),
    arguments: MIXED_OVERLAPS)
  func mixedOverlap(_ c: RaggedRowsMixedOverlap) throws {
    let source = try build(c.sourceRows)
    defer { source.dispose() }
    let target = try build(c.targetRows)
    defer { target.dispose() }
    try paste(source, target, c.a, c.f, c.targetA, c.mime)
    #expect(try target.read(texts) == c.expected)
    try target.read { () throws -> Void in
      let map = try computeTableMapSkipCellCheck(table(), nil, nil).tableMap
      let keys = try table().getChildren().flatMap {
        try ($0 as! TableRowNode).getChildren().map { $0.getKey() }
      }
      #expect(Set(keys).count == keys.count)
      for row in map {
        // JS's `for...of` visits a sparse array's holes as `undefined`,
        // whose `.cell` throws: there must be none.
        for value in row {
          let value = try #require(value, "no hole in the map")
          #expect(try value.cell.isAttached())
          #expect(
            try value.cell.getColSpan()
              == (c.label == "colspan covered only by holes"
                && value.cell.getTextContent() == "KEEP" ? 2 : 1))
          #expect(try value.cell.getRowSpan() == 1)
        }
      }
    }
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::copying a selection with an interior hole beside a rowspan does not throw"
    ))
  func copyingASelectionWithAnInteriorHoleBesideARowspanDoesNotThrow() throws {
    let editor = try build([[("X", 1, 1), ("Y", 1, 1), ("SPAN", 1, 2)], [("Q", 1, 1)]])
    defer { editor.dispose() }
    try select(editor, "X", "SPAN")
    try editor.read { () throws -> Void in
      #expect(
        try cellTexts(try #require(try getSelection()).getNodes()) == ["X", "Y", "SPAN", "Q"])
      #expect(try jsonRowWidths(editor) == [3, 1])
      #expect(throws: Never.self) { try getClipboardDataFromSelection(getSelection()) }
    }
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::a truly empty physical row is retained by copy and paste (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::a truly empty physical row is retained by copy and paste (text/html)"
    ),
    arguments: ["application/x-lexical-editor", "text/html"])
  func aTrulyEmptyPhysicalRowIsRetainedByCopyAndPaste(_ mime: String) throws {
    let source = try build([cells([["A", "B"]])[0], [], cells([["C", "D"]])[0]])
    defer { source.dispose() }
    let target = try build(cells([["T0", "T1"], ["KEEP0", "KEEP1"], ["T2", "T3"]]))
    defer { target.dispose() }
    try paste(source, target, "A", "D", "T0", mime)
    #expect(try target.read(texts) == [["A", "B"], ["KEEP0", "KEEP1"], ["C", "D"]])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::all anchor/focus pairs give the spanned rows and the cells in grid order: ordinary rectangle"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::all anchor/focus pairs give the spanned rows and the cells in grid order: mixed row and column spans"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::all anchor/focus pairs give the spanned rows and the cells in grid order: entire row spanned from above"
    ),
    arguments: [
      RaggedRowsPairsShape(label: "ordinary rectangle", rows: cells([["A", "B"], ["C", "D"]])),
      RaggedRowsPairsShape(
        label: "mixed row and column spans",
        rows: [
          [("A", 1, 1), ("B", 2, 2), ("C", 1, 1)], [("D", 1, 1), ("E", 1, 1)],
          cells([["F", "G", "H", "I"]])[0],
        ]),
      RaggedRowsPairsShape(
        label: "entire row spanned from above",
        rows: [[("A", 2, 2), ("B", 2, 2)], [], cells([["C", "D", "E", "F"]])[0]]),
    ])
  func allAnchorFocusPairs(_ shape: RaggedRowsPairsShape) throws {
    let editor = try build(shape.rows)
    defer { editor.dispose() }
    try editor.read { () throws -> Void in
      let table = try table()
      let cells = try table.getChildren().flatMap { try ($0 as! TableRowNode).getChildren() }
        .compactMap { $0 as? TableCellNode }
      let map = try computeTableMapSkipCellCheck(table, nil, nil).tableMap
      // `expected`, a Map by key: each node once, where it was first set.
      var expected: [LexicalNode] = []
      func set(_ node: LexicalNode) {
        if !expected.contains(where: { $0.getKey() == node.getKey() }) {
          expected.append(node)
        }
      }
      func visit(_ node: LexicalNode) throws {
        set(node)
        if let element = node as? ElementNode {
          for child in try element.getChildren() { try visit(child) }
        }
      }
      func find(_ cell: TableCellNode) throws -> TableMapValueType {
        try #require(map.joined().compactMap { $0 }.first { $0.cell.is(cell) })
      }
      for anchor in cells {
        for focus in cells {
          let selection = try createTableSelectionFrom(table, anchor, focus)
          let boundary = try computeTableCellRectBoundary(map, find(anchor), find(focus))
          // Parents and cell subtrees in grid scan order.
          expected = []
          set(table)
          // Every row up to the last one with a cell of its own in the
          // selection, also one covered only by cells spanning from above.
          var lastRow = boundary.minRow
          for r in boundary.minRow...boundary.maxRow {
            for c in boundary.minColumn...boundary.maxColumn where map[r][c]!.startRow == r {
              lastRow = r
            }
          }
          for r in boundary.minRow...boundary.maxRow {
            if r <= lastRow {
              set(try #require(try table.getChildAtIndex(r)))
            }
            for c in boundary.minColumn...boundary.maxColumn {
              let cell = map[r][c]!.cell
              set(try cell.getParentOrThrow())
              try visit(cell)
            }
          }
          #expect(keys(try selection.getNodes()) == keys(expected))
        }
      }
    }
  }
}
