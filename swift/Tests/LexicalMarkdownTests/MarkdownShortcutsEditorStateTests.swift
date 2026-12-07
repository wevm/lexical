import Lexical
import LexicalExtension
import LexicalMarkdown
import LexicalRichText
import LexicalTesting
import Testing

// Ports of packages/lexical-markdown/src/__tests__/unit/
// MarkdownShortcutsActiveEditor.test.ts and
// MarkdownShortcutsReplacedNode.test.ts.

/// `EditorReadingTextNode`: getTextContent can depend on the editor, e.g.
/// to read an extension's config
/// (https://github.com/meta/lexical/issues/9934).
private final class EditorReadingTextNode: TextNode {
  override class func config() throws -> NodeConfig? {
    NodeConfig(EditorReadingTextNode.self, type: "editor-reading-text", extends: TextNode.self)
  }

  override func getTextContent() throws -> String {
    _ = try getEditor()
    return try super.getTextContent()
  }
}

private let ShortcutsTestExtension = defineExtension(
  name: "ShortcutsActiveEditorTest", dependencies: [MarkdownTestExtension],
  nodes: { [.klass(EditorReadingTextNode.self)] },
  register: { editor, _, _ in try registerMarkdownShortcuts(editor) })

/// `createEditor(after)`: a paragraph of an `EditorReadingTextNode` and, if
/// `after` is not empty, a text node of `after`, with the caret at the end.
private func createActiveEditorTestEditor(_ after: String) throws -> Editor {
  let editor = try buildEditorFromExtensions(ShortcutsTestExtension)
  try editor.update(discrete: true) {
    let custom = try create(EditorReadingTextNode.self).setTextContent("ab")
    let paragraph = try createParagraphNode().append(custom)
    try getRoot().clear().append(paragraph)
    if after.isEmpty {
      try custom.selectEnd()
    } else {
      let text = try createTextNode(after)
      try paragraph.append(text)
      try text.selectEnd()
    }
  }
  return editor
}

/// `type(editor, text, tag)`.
private func typeText(_ editor: Editor, _ text: String, _ tag: UpdateTag? = nil) throws {
  try editor.update(
    {
      let selection = try #require(try getSelection() as? RangeSelection)
      try selection.insertText(text)
    }, EditorUpdateOptions(tag: tag.map { [$0] } ?? [], discrete: true))
}

@Suite struct MarkdownShortcutsActiveEditorTests {
  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownShortcutsActiveEditor.test.ts::registerMarkdownShortcuts reads nodes with the active editor > when measuring the text before the caret"
    ))
  func whenMeasuringTextBeforeCaret() throws {
    let editor = try createActiveEditorTestEditor("cd")
    try typeText(editor, "e")
    #expect(try editor.read { try getRoot().getTextContent() } == "abcde")
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownShortcutsActiveEditor.test.ts::registerMarkdownShortcuts reads nodes with the active editor > when a composition ends"
    ))
  func whenCompositionEnds() throws {
    let editor = try createActiveEditorTestEditor("")
    try typeText(editor, "*", COMPOSITION_END_TAG)
    #expect(try editor.read { try getRoot().getTextContent() } == "ab*")
  }
}

/// The errors the editor reported, and whether to read the document again
/// on the next update.
private final class ReadAgainState {
  var errors: [any Error] = []
  var readAgainNext = false
}

/// `editorReadingAgainOnce()`: an editor with the markdown shortcuts and,
/// ahead of their listener, one that can read the document again once
/// (every node anew, under a new key), the way a collaboration binding that
/// rebuilds the editor state does.
private func editorReadingAgainOnce() throws -> (Editor, ReadAgainState) {
  let state = ReadAgainState()
  let ReadAgainExtension = defineExtension(
    name: "test/read-again",
    register: { editor, _, _ in
      editor.registerUpdateListener { payload in
        if !state.readAgainNext {
          return
        }
        state.readAgainNext = false
        try editor.setEditorState(editor.parseEditorState(payload.editorState.toJSON()))
      }
    })
  let editor = try buildEditorFromExtensions(
    defineExtension(
      // A dependency registers first, so its listener runs ahead of the
      // shortcut listener, which then reads a node the editor no longer has.
      name: "test/markdown-shortcuts-read-again",
      dependencies: [MarkdownTestExtension, ReadAgainExtension],
      editorConfig: InitialEditorConfig(onError: { error, _ in state.errors.append(error) }),
      register: { target, _, _ in try registerMarkdownShortcuts(target) }))
  return (editor, state)
}

private func startWith(_ editor: Editor, _ text: String) throws {
  try editor.update(discrete: true) {
    let root = try getRoot()
    try root.clear()
    let node = try createTextNode(text)
    try root.append(createParagraphNode().append(node))
    try node.select(text.utf16.count, text.utf16.count)
  }
}

private func typeCharacter(_ editor: Editor, _ character: String) throws {
  try editor.update(discrete: true) {
    if let selection = try getSelection() as? RangeSelection {
      try selection.insertText(character)
    }
  }
}

@Suite struct MarkdownShortcutsReplacedNodeTests {
  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownShortcutsReplacedNode.test.ts::registerMarkdownShortcuts > skips the shortcut, with no error, when the editor read the document again before its update ran"
    ))
  func skipsWhenDocumentReadAgain() throws {
    let (editor, state) = try editorReadingAgainOnce()
    try startWith(editor, "#")
    state.readAgainNext = true
    try typeCharacter(editor, " ")
    #expect(state.errors.isEmpty)
    let blocks = try editor.read {
      try getRoot().getChildren().map { [$0.getType(), try $0.getTextContent()] }
    }
    #expect(blocks == [["paragraph", "# "]])
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownShortcutsReplacedNode.test.ts::registerMarkdownShortcuts > transforms on the next keystroke in the node the editor read again"
    ))
  func transformsOnNextKeystroke() throws {
    let (editor, state) = try editorReadingAgainOnce()
    try startWith(editor, "#")
    state.readAgainNext = true
    try typeCharacter(editor, " ")
    // Back in the text node read again (the new editor state has no
    // selection): delete the space and type it again.
    try editor.update(discrete: true) {
      let paragraph = try getRoot().getFirstChild() as? ElementNode
      if let node = try paragraph?.getFirstChild() as? TextNode {
        try node.select(1, 2)
        if let selection = try getSelection() as? RangeSelection {
          try selection.removeText()
        }
      }
    }
    try typeCharacter(editor, " ")
    #expect(state.errors.isEmpty)
    #expect(try editor.read { try getRoot().getFirstChild() is HeadingNode })
  }
}
