import Lexical
import LexicalExtension
import LexicalRichText
import LexicalTesting
import Testing

// Port of packages/lexical/src/__tests__/unit/Issue9767Repro.test.ts: a
// programmatic shrink of a text node (spliceText without moveSelection,
// setTextContent) must not commit a range selection point past the end of
// the node.

private let ext = defineExtension(
  name: "[selection-past-end]", dependencies: [RichTextExtension])

private func setup() throws -> Editor {
  let editor = try buildEditorFromExtensions(ext)
  try editor.update(discrete: true) {
    let a = try createTextNode("ab").toggleFormat("bold")
    let t = try createTextNode("cde")
    try getRoot().clear().append(try createParagraphNode().append(a, t))
    let s = try t.select(3, 3)
    try s.anchor.set(a.getKey(), 1, .text)
  }
  return editor
}

private func first() throws -> TextNode {
  try #require(try getRoot().getFirstDescendant() as? TextNode, "no text")
}

private func text() throws -> TextNode {
  try #require(try getRoot().getLastDescendant() as? TextNode, "no text")
}

private enum Shrink {
  case setTextContent, spliceText, spliceTextMoveSelection

  func run() throws {
    switch self {
    case .setTextContent: _ = try text().setTextContent("a")
    case .spliceText: _ = try text().spliceText(1, 2, "")
    case .spliceTextMoveSelection: _ = try text().spliceText(1, 2, "", moveSelection: true)
    }
  }
}

private func staysInside(_ shrink: Shrink) throws {
  let editor = try setup()
  try editor.update(discrete: true) { try shrink.run() }
  try editor.getEditorState().read {
    let s = try #require(try getSelection() as? RangeSelection)
    let t = try text()
    if shrink == .spliceTextMoveSelection {
      #expect(s.anchor.key == t.getKey())
    } else {
      #expect(s.anchor.key == (try first()).getKey())
    }
    #expect(s.anchor.offset == 1)
    #expect(s.focus.key == t.getKey())
    #expect(s.focus.offset == (try t.getTextContentSize()))
  }
}

private func splitDoesNotThrow(_ editor: Editor) throws {
  var error: Error? = nil
  try editor.update(discrete: true) {
    do {
      _ = try first().splitText(1)
    } catch let e {
      error = e
    }
  }
  #expect(error == nil)
}

private func laterSplit(_ shrink: Shrink) throws {
  let editor = try setup()
  try editor.update(discrete: true) { try shrink.run() }
  try splitDoesNotThrow(editor)
}

@Suite struct Issue9767ReproTests {
  @Test(
    .upstream(
      "lexical/src/__tests__/unit/Issue9767Repro.test.ts::setTextContent > the committed selection stays inside the node"
    ))
  func setTextContentStaysInside() throws { try staysInside(.setTextContent) }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/Issue9767Repro.test.ts::setTextContent > a later splitText on the node does not throw"
    ))
  func setTextContentLaterSplit() throws { try laterSplit(.setTextContent) }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/Issue9767Repro.test.ts::spliceText > the committed selection stays inside the node"
    ))
  func spliceTextStaysInside() throws { try staysInside(.spliceText) }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/Issue9767Repro.test.ts::spliceText > a later splitText on the node does not throw"
    ))
  func spliceTextLaterSplit() throws { try laterSplit(.spliceText) }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/Issue9767Repro.test.ts::spliceText, moveSelection (control) > the committed selection stays inside the node"
    ))
  func spliceTextMoveSelectionStaysInside() throws { try staysInside(.spliceTextMoveSelection) }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/Issue9767Repro.test.ts::spliceText, moveSelection (control) > a later splitText on the node does not throw"
    ))
  func spliceTextMoveSelectionLaterSplit() throws { try laterSplit(.spliceTextMoveSelection) }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/Issue9767Repro.test.ts::control: an in-bounds selection and the same splitText"
    ))
  func controlInBounds() throws {
    let editor = try setup()
    try editor.update(discrete: true) {
      let s = try text().select(1, 1)
      try s.anchor.set(try first().getKey(), 1, .text)
    }
    try editor.update(discrete: true) { _ = try text().spliceText(1, 2, "") }
    try splitDoesNotThrow(editor)
  }
}
