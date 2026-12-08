import Lexical
import LexicalTesting
import Testing

// Port of the `insertText respects canInsertTextBefore/After of inline
// elements` suite of __tests__/unit/LexicalSelection.test.ts. TestLinkNode
// stands in for LinkNode: it refuses text at its boundaries, as LinkNode
// does.

/// An inline element with ElementNode's defaults, including
/// canInsertTextBefore/After() and canBeEmpty() returning true, so text at
/// its boundaries stays inside it.
private final class AllowTextInlineNode: ElementNode {
  override class func config() -> NodeConfig? {
    NodeConfig(AllowTextInlineNode.self, type: "test_allow_text_inline", extends: ElementNode.self)
  }
  override func isInline() throws -> Bool { true }
}

private func inlineTestEditor() throws -> Editor {
  try createTestEditor(nodes: [.klass(AllowTextInlineNode.self)])
}

/// `new AllowTextInlineNode().append(text)` in a paragraph that is the root's
/// only child.
private func allowTextInline(_ text: TextNode) throws -> (AllowTextInlineNode, ParagraphNode) {
  let inline = try AllowTextInlineNode().append(text)
  let paragraph = try createParagraphNode().append(inline)
  try getRoot().clear().append(paragraph)
  return (inline, paragraph)
}

struct InlineInsertTextCase: Sendable, CustomTestStringConvertible {
  let name: String
  let anchorOffset: Int
  let focusOffset: Int
  let expected: String
  var testDescription: String { name }

  static let all = [
    InlineInsertTextCase(
      name: "collapsed at the end", anchorOffset: 2, focusOffset: 2, expected: "abY"),
    InlineInsertTextCase(
      name: "collapsed at the start", anchorOffset: 0, focusOffset: 0, expected: "Yab"),
    InlineInsertTextCase(
      name: "replacing the last character", anchorOffset: 1, focusOffset: 2, expected: "aY"),
    InlineInsertTextCase(
      name: "replacing the first character", anchorOffset: 0, focusOffset: 1, expected: "Yb"),
    InlineInsertTextCase(
      name: "replacing all of the text", anchorOffset: 0, focusOffset: 2, expected: "Y"),
  ]
}

@Suite struct LexicalSelectionInlineInsertTextTests {
  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalSelection.test.ts::insertText respects canInsertTextBefore/After of inline elements > keeps text inside an inline element that allows it when collapsed at the end"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSelection.test.ts::insertText respects canInsertTextBefore/After of inline elements > keeps text inside an inline element that allows it when collapsed at the start"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSelection.test.ts::insertText respects canInsertTextBefore/After of inline elements > keeps text inside an inline element that allows it when replacing the last character"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSelection.test.ts::insertText respects canInsertTextBefore/After of inline elements > keeps text inside an inline element that allows it when replacing the first character"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSelection.test.ts::insertText respects canInsertTextBefore/After of inline elements > keeps text inside an inline element that allows it when replacing all of the text"
    ),
    arguments: InlineInsertTextCase.all)
  func keepsTextInside(_ testCase: InlineInsertTextCase) throws {
    let editor = try inlineTestEditor()
    try editor.update(discrete: true) {
      let text = try createTextNode("ab")
      let (inline, paragraph) = try allowTextInline(text)
      try text.select(testCase.anchorOffset, testCase.focusOffset).insertText("Y")
      #expect(try paragraph.getLatest().getChildren().map { $0.getKey() } == [inline.getKey()])
      #expect(try inline.getLatest().getTextContent() == testCase.expected)
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalSelection.test.ts::insertText respects canInsertTextBefore/After of inline elements > keeps differently formatted text inside an inline element that allows it"
    ))
  func keepsDifferentlyFormattedTextInside() throws {
    let editor = try inlineTestEditor()
    try editor.update(discrete: true) {
      let text = try createTextNode("ab")
      let (inline, paragraph) = try allowTextInline(text)
      let selection = try text.select(2, 2)
      selection.format = IS_BOLD
      try selection.insertText("Y")
      #expect(try paragraph.getLatest().getChildren().map { $0.getKey() } == [inline.getKey()])
      #expect(try inline.getLatest().getTextContent() == "abY")
      let last = try #require(try inline.getLatest().getLastChild() as? TextNode)
      #expect(try last.getTextContent() == "Y")
      #expect(try last.hasFormat("bold"))
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalSelection.test.ts::insertText respects canInsertTextBefore/After of inline elements > moves replacement text out of an inline element that refuses it"
    ))
  func movesReplacementTextOut() throws {
    let editor = try createTestEditor()
    try editor.update(discrete: true) {
      let text = try createTextNode("ab")
      let link = try createTestLinkNode().append(text)
      let paragraph = try createParagraphNode().append(link)
      try getRoot().clear().append(paragraph)
      try text.select(1, 2).insertText("Y")
      #expect(try link.getLatest().getTextContent() == "a")
      #expect(try paragraph.getLatest().getTextContent() == "aY")
    }
  }
}
