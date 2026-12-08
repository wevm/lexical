import Lexical
import LexicalClipboard
import LexicalCodeCore
import LexicalExtension
import LexicalRichText
import LexicalTesting
import Testing

// Port of packages/lexical-code-core/src/__tests__/unit/CodeExtension.test.ts.

private func buildEditor(
  _ name: String, _ children: @escaping () throws -> [LexicalNode]
)
  throws -> Editor
{
  try buildEditorFromExtensions(
    defineExtension(
      name: name, dependencies: [CodeExtension, RichTextExtension],
      editorConfig: InitialEditorConfig(
        initialEditorState: .update { _ in
          try getRoot().append(createCodeNode("javascript").append(contentsOf: children()))
        })))
}

private func firstCodeNode() throws -> CodeNode {
  try #require(try getRoot().getFirstChild() as? CodeNode)
}

private func pressEnter(_ editor: Editor) throws {
  _ = try editor.dispatchCommand(KEY_ENTER_COMMAND, KeyboardEvent(key: "Enter"))
}

@Suite struct CodeExtensionTests {
  @Test(
    .upstream(
      "lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > should not escape code block when content has consecutive blank lines (paste scenario)"
    ))
  func consecutiveBlankLinesStay() throws {
    let editor = try buildEditor("[root]") {
      [
        try createCodeHighlightNode("line1"), try createLineBreakNode(),
        try createLineBreakNode(), try createLineBreakNode(),
        try createCodeHighlightNode("line2"),
      ]
    }
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let root = try getRoot()
      #expect(try root.getChildrenSize() == 1)
      #expect(try root.getFirstChildOrThrow() is CodeNode)
    }
  }

  @Test(
    .upstream(
      "lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > should escape code block on Enter when cursor is after two trailing blank lines"
    ))
  func escapesAfterTwoBlankLines() throws {
    let editor = try buildEditor("[root-escape]") {
      [try createCodeHighlightNode("hello"), try createLineBreakNode(), try createLineBreakNode()]
    }
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let codeNode = try firstCodeNode()
      _ = try codeNode.select(codeNode.getChildrenSize(), codeNode.getChildrenSize())
    }
    try pressEnter(editor)
    try editor.update(discrete: true) {
      let root = try getRoot()
      #expect(try root.getChildrenSize() == 2)
      #expect(try root.getFirstChildOrThrow() is CodeNode)
      let secondChild = try root.getLastChildOrThrow()
      #expect(secondChild is ElementNode)
      #expect(secondChild.getType() == "paragraph")
    }
  }

  @Test(
    .upstream(
      "lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > should not escape code block on Enter with only one trailing blank line"
    ))
  func oneBlankLineStays() throws {
    let editor = try buildEditor("[root-one-blank]") {
      [try createCodeHighlightNode("hello"), try createLineBreakNode()]
    }
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let codeNode = try firstCodeNode()
      _ = try codeNode.select(codeNode.getChildrenSize(), codeNode.getChildrenSize())
    }
    try pressEnter(editor)
    try editor.update(discrete: true) {
      let root = try getRoot()
      #expect(try root.getChildrenSize() == 1)
      #expect(try root.getFirstChildOrThrow() is CodeNode)
    }
  }

  @Test(
    .upstream(
      "lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > should strip format from TabNode inside CodeNode"
    ))
  func stripsTabFormat() throws {
    let editor = try buildEditor("[tab-format]") {
      [try createCodeHighlightNode("x"), try createTabNode()]
    }
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let tab = try #require(try firstCodeNode().getLastChild() as? TabNode)
      try tab.setFormat(1)
    }
    try editor.read { () throws -> Void in
      let tab = try #require(try firstCodeNode().getLastChild() as? TabNode)
      #expect(try tab.getFormat() == 0)
    }
  }

  @Test(
    .upstream(
      "lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > should not escape code block on Enter when cursor is not at the end"
    ))
  func middleCaretStays() throws {
    let editor = try buildEditor("[root-middle]") {
      [
        try createCodeHighlightNode("hello"), try createLineBreakNode(),
        try createLineBreakNode(), try createCodeHighlightNode("world"),
      ]
    }
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      _ = try firstCodeNode().select(1, 1)
    }
    try pressEnter(editor)
    try editor.update(discrete: true) {
      let root = try getRoot()
      #expect(try root.getChildrenSize() == 1)
      #expect(try root.getFirstChildOrThrow() is CodeNode)
    }
  }

  // Without a highlighter a code block holds plain TextNodes, and the
  // indentation they start with is kept on Enter as a CodeHighlightNode's is.
  private func expectEnterKeepsIndentation(
    _ line: @escaping () throws -> [LexicalNode], _ text: String, _ indent: String,
    _ indentType: String
  ) throws {
    let editor = try buildEditor("[root-indent]", line)
    defer { editor.dispose() }
    try editor.update(discrete: true) { _ = try getRoot().selectEnd() }
    try pressEnter(editor)
    try editor.read { () throws -> Void in
      let codeNode = try firstCodeNode()
      #expect(try codeNode.getTextContent() == "\(text)\n\(indent)")
      let last = try codeNode.getLastChildOrThrow()
      #expect(last.getType() == indentType)
      let selection = try #require(try getSelection() as? RangeSelection)
      #expect(selection.isCollapsed())
      #expect(selection.anchor.key == last.getKey())
      #expect(selection.anchor.offset == (try last.getTextContentSize()))
    }
  }

  @Test(
    .upstream(
      "lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > Enter keeps the indentation of a line of a CodeHighlightNode"
    ))
  func enterKeepsIndentationOfHighlightLine() throws {
    try expectEnterKeepsIndentation(
      { [try createCodeHighlightNode("    run();")] }, "    run();", "    ", "code-highlight")
  }

  @Test(
    .upstream(
      "lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > Enter keeps the indentation of a line of a TextNode"
    ))
  func enterKeepsIndentationOfTextLine() throws {
    try expectEnterKeepsIndentation(
      { [try createTextNode("    run();")] }, "    run();", "    ", "text")
  }

  @Test(
    .upstream(
      "lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > Enter keeps the indentation of a line of a tab and a TextNode"
    ))
  func enterKeepsIndentationOfTabAndTextLine() throws {
    try expectEnterKeepsIndentation(
      { [try createTabNode(), try createTextNode("  run();")] }, "\t  run();", "\t  ", "text")
  }

  // Only the indentation before the caret is copied: with the caret at the
  // start of a line or inside its indentation, the rest of the line moves to
  // the new line with the indentation it has.
  private func expectEnterCopiesNoIndentationAfterCaret(
    _ offset: Int, _ line: @escaping () throws -> LexicalNode, _ expected: String
  ) throws {
    let editor = try buildEditor("[root-indent-caret]") { [try line()] }
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let text = try #require(try getRoot().getFirstDescendant() as? TextNode)
      _ = try text.select(offset, offset)
    }
    try pressEnter(editor)
    try editor.read { () throws -> Void in
      #expect(try getRoot().getTextContent() == expected)
    }
  }

  @Test(
    .upstream(
      "lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > Enter in a line of a CodeHighlightNode at offset 0 copies no indentation after the caret"
    ))
  func enterAtStartOfHighlightLine() throws {
    try expectEnterCopiesNoIndentationAfterCaret(
      0, { try createCodeHighlightNode("    run();") }, "\n    run();")
  }

  @Test(
    .upstream(
      "lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > Enter in a line of a CodeHighlightNode at offset 2 copies no indentation after the caret"
    ))
  func enterInsideIndentationOfHighlightLine() throws {
    try expectEnterCopiesNoIndentationAfterCaret(
      2, { try createCodeHighlightNode("    run();") }, "  \n    run();")
  }

  @Test(
    .upstream(
      "lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > Enter in a line of a TextNode at offset 0 copies no indentation after the caret"
    ))
  func enterAtStartOfTextLine() throws {
    try expectEnterCopiesNoIndentationAfterCaret(
      0, { try createTextNode("    run();") }, "\n    run();")
  }

  // A paste inserts its text as written: each pasted line keeps its own
  // indentation and gets none from the line above.
  private func expectPasteKeepsLines(
    _ line: @escaping () throws -> [LexicalNode], _ text: String
  ) throws {
    let pasted = "\nif (x) {\n  run();\n    stop();\n}"
    let editor = try buildEditor("[root-paste]", line)
    defer { editor.dispose() }
    try editor.update(discrete: true) { _ = try getRoot().selectEnd() }
    let clipboardData = DataTransfer()
    clipboardData.setData("text/plain", pasted)
    _ = try editor.dispatchCommand(
      PASTE_COMMAND, .clipboard(ClipboardEvent("paste", clipboardData: clipboardData)))
    try editor.read { () throws -> Void in
      #expect(try getRoot().getTextContent() == text + pasted)
    }
  }

  @Test(
    .upstream(
      "lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > a paste into an empty code block keeps each pasted line as written"
    ))
  func pasteIntoEmptyBlock() throws {
    try expectPasteKeepsLines({ [] }, "")
  }

  @Test(
    .upstream(
      "lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > a paste into the end of an indented line of a TextNode keeps each pasted line as written"
    ))
  func pasteAfterIndentedTextLine() throws {
    try expectPasteKeepsLines({ [try createTextNode("    let x = 1;")] }, "    let x = 1;")
  }

  @Test(
    .upstream(
      "lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > a paste into the end of an indented line of a CodeHighlightNode keeps each pasted line as written"
    ))
  func pasteAfterIndentedHighlightLine() throws {
    try expectPasteKeepsLines(
      { [try createCodeHighlightNode("    let x = 1;")] }, "    let x = 1;")
  }

  // Text inserted line by line outside a paste, as a drop does, is in plain
  // TextNodes that bring their own indentation.
  @Test(
    .upstream(
      "lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > text inserted line by line outside a paste keeps each line as written"
    ))
  func insertedLinesKeepTheirIndentation() throws {
    let inserted = "if (x) {\n  run();\n    stop();\n}"
    let editor = try buildEditor("[root-insert]") { [] }
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let dataTransfer = DataTransfer()
      dataTransfer.setData("text/plain", inserted)
      try insertDataTransferForRichText(dataTransfer, try getRoot().selectEnd(), editor)
    }
    try editor.read { () throws -> Void in
      #expect(try getRoot().getTextContent() == inserted)
    }
  }
}
