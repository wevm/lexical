import Lexical
import LexicalExtension
import LexicalRichText
import LexicalTesting
import Testing

// Port of packages/lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts.

private func buildEditor() throws -> Editor {
  try buildEditorFromExtensions(
    defineExtension(name: "quote-shadow-root-host", dependencies: [RichTextExtension]))
}

@Suite struct QuoteNodeShadowRootTests {
  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > isShadowRoot() defaults to false and serializes nothing"
    ))
  func defaultsToFalse() throws {
    let editor = try buildEditor()
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let quoteNode = try createQuoteNode()
      #expect(quoteNode.isShadowRoot() == false)
      #expect(try quoteNode.exportJSON()["shadowRoot"] == nil)
    }
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > opt-in with $createQuoteNode and setIsShadowRoot"
    ))
  func optIn() throws {
    let editor = try buildEditor()
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let quoteNode = try createQuoteNode(shadowRoot: true)
      #expect(quoteNode.isShadowRoot() == true)
      #expect(try quoteNode.exportJSON()["shadowRoot"] == .bool(true))
      try quoteNode.setIsShadowRoot(false)
      #expect(quoteNode.isShadowRoot() == false)
      #expect(try quoteNode.exportJSON()["shadowRoot"] == nil)
      try quoteNode.setIsShadowRoot(true)
      #expect(quoteNode.isShadowRoot() == true)
    }
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > shadow root round-trips through JSON"
    ))
  func roundTripsThroughJSON() throws {
    let editor = try buildEditor()
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let quoteNode = try createQuoteNode(shadowRoot: true)
      let imported = try QuoteNode.importJSON(quoteNode.exportJSON()) as! QuoteNode
      #expect(imported.isShadowRoot() == true)
      let importedDefault = try QuoteNode.importJSON(createQuoteNode().exportJSON()) as! QuoteNode
      #expect(importedDefault.isShadowRoot() == false)
    }
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > collapseAtStart() lifts blocks out of a shadow root quote"
    ))
  func collapseAtStartLiftsBlocks() throws {
    let editor = try buildEditor()
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let root = try getRoot()
      let quoteNode = try createQuoteNode(shadowRoot: true)
      try quoteNode.append(
        createParagraphNode().append(createTextNode("a")),
        createParagraphNode().append(createTextNode("b")))
      try root.clear().append(quoteNode)
      _ = try quoteNode.collapseAtStart(createRangeSelection())
      let children = try root.getChildren()
      #expect(children.count == 2)
      #expect(children.allSatisfy(isParagraphNode))
      #expect(try children.map { try $0.getTextContent() } == ["a", "b"])
    }
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > getTopLevelElement() stops at a shadow root quote"
    ))
  func topLevelElementStopsAtShadowRoot() throws {
    let editor = try buildEditor()
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let quoteNode = try createQuoteNode(shadowRoot: true)
      let paragraph = try createParagraphNode().append(createTextNode("a"))
      try quoteNode.append(paragraph)
      try getRoot().clear().append(quoteNode)
      #expect(try paragraph.getTopLevelElementOrThrow().is(paragraph))
      try quoteNode.setIsShadowRoot(false)
      #expect(try paragraph.getTopLevelElementOrThrow().is(quoteNode))
    }
  }

  // A pasted <blockquote>text</blockquote> is a quote of inline content; an
  // app that makes every quote a shadow root leaves the wrapping to the
  // transform, with the caret where the paste left it, after the quote's text.
  private func caretStaysInWrappedText(_ offset: Int) throws {
    let editor = try buildEditor()
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let text = try createTextNode("Quoted bare text")
      try getRoot().clear().append(
        createParagraphNode().append(createTextNode("Intro line.")),
        createQuoteNode().append(text))
      _ = try text.select(offset, offset)
    }
    try makeLastQuoteAShadowRoot(editor)
    try editor.read { () throws in
      let paragraph = try lastQuote().getFirstChildOrThrow()
      #expect(isParagraphNode(paragraph))
      #expect(try paragraph.getTextContent() == "Quoted bare text")
      let selection = try #require(try getSelection() as? RangeSelection)
      #expect(selection.isCollapsed())
      #expect(selection.anchor.type == .text)
      #expect(try selection.anchor.getNode().getTextContent() == "Quoted bare text")
      #expect(selection.anchor.offset == offset)
    }
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > the caret stays at the end of text the transform wraps in a paragraph"
    ))
  func caretStaysAtEndOfWrappedText() throws {
    try caretStaysInWrappedText(16)
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > the caret stays inside text the transform wraps in a paragraph"
    ))
  func caretStaysInsideWrappedText() throws {
    try caretStaysInWrappedText(6)
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > a range from the first child of a run to a later child stays on the text"
    ))
  func rangeAcrossARunStaysOnTheText() throws {
    let editor = try buildEditor()
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let first = try createTextNode("aaa")
      let second = try createTextNode("bbb").toggleFormat("bold")
      try getRoot().clear().append(createQuoteNode().append(first, second))
      let selection = try first.select(1, 1)
      try selection.focus.set(second.getKey(), 2, .text)
    }
    try makeLastQuoteAShadowRoot(editor)
    try editor.read { () throws in
      let selection = try #require(try getSelection() as? RangeSelection)
      #expect(try textPoint(selection.anchor) == TextPoint(type: .text, text: "aaa", offset: 1))
      #expect(try textPoint(selection.focus) == TextPoint(type: .text, text: "bbb", offset: 2))
    }
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > the caret stays in the first child of a run that follows a block"
    ))
  func caretStaysInARunAfterABlock() throws {
    let editor = try buildEditor()
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let text = try createTextNode("ddd")
      try getRoot().clear().append(
        createQuoteNode().setIsShadowRoot(true).append(
          createParagraphNode().append(createTextNode("ppp")), text))
      _ = try text.select(2, 2)
    }
    try editor.read { () throws in
      let children = try lastQuote().getChildren().map { [$0.getType(), try $0.getTextContent()] }
      #expect(children == [["paragraph", "ppp"], ["paragraph", "ddd"]])
      let selection = try #require(try getSelection() as? RangeSelection)
      #expect(try textPoint(selection.anchor) == TextPoint(type: .text, text: "ddd", offset: 2))
    }
  }

  // An element point on the quote counts its children, which the transform
  // regroups: it stays in the same gap, now inside the new paragraph.
  private func elementPointStaysInPlace(_ offset: Int) throws {
    let editor = try buildEditor()
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let quote = try createQuoteNode().append(
        createTextNode("aaa"),
        createTextNode("bbb").toggleFormat("bold"),
        createTextNode("ccc").toggleFormat("italic"))
      try getRoot().clear().append(quote)
      let selection = createRangeSelection()
      try selection.anchor.set(quote.getKey(), offset, .element)
      try selection.focus.set(quote.getKey(), offset, .element)
      try setSelection(selection)
    }
    try makeLastQuoteAShadowRoot(editor)
    try editor.read { () throws in
      let paragraph = try lastQuote().getFirstChildOrThrow()
      #expect(isParagraphNode(paragraph))
      let selection = try #require(try getSelection() as? RangeSelection)
      for point in [selection.anchor, selection.focus] {
        #expect(point.type == .element)
        #expect(point.key == paragraph.getKey())
        #expect(point.offset == offset)
      }
    }
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > an element point on the quote between two children of the run stays in place"
    ))
  func elementPointBetweenChildrenStaysInPlace() throws {
    try elementPointStaysInPlace(1)
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > an element point on the quote after the last child of the run stays in place"
    ))
  func elementPointAfterLastChildStaysInPlace() throws {
    try elementPointStaysInPlace(3)
  }
}

/// The root's last child, which must be a quote.
private func lastQuote() throws -> QuoteNode {
  try #require(try getRoot().getLastChild() as? QuoteNode, "Expected a QuoteNode")
}

/// `quote.setIsShadowRoot(true)` on the root's last child, in an update of
/// its own.
private func makeLastQuoteAShadowRoot(_ editor: Editor) throws {
  try editor.update(discrete: true) {
    try lastQuote().setIsShadowRoot(true)
  }
}

private struct TextPoint: Equatable {
  var type: PointType
  var text: String
  var offset: Int
}

/// `[point.type, point.getNode().getTextContent(), point.offset]`.
private func textPoint(_ point: Point) throws -> TextPoint {
  TextPoint(type: point.type, text: try point.getNode().getTextContent(), offset: point.offset)
}
