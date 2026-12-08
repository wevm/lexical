import Lexical
import LexicalExtension
import LexicalHistory
import Testing

// Port of packages/lexical-history/src/__tests__/unit/HistoryActiveEditor.test.ts.

// exportJSON can depend on the editor, e.g. to read an extension's config
// (https://github.com/meta/lexical/issues/9934).
private final class EditorReadingTextNode: TextNode {
  override class func config() -> NodeConfig? {
    NodeConfig(EditorReadingTextNode.self, type: "editor-reading-text", extends: TextNode.self)
  }

  override func exportJSON(_ compact: Bool = false) throws -> JSONObject {
    _ = try getEditor()
    return try super.exportJSON(compact)
  }
}

private func createEditor() throws -> Editor {
  let editor = try buildEditorFromExtensions(
    defineExtension(
      name: "test",
      dependencies: [
        configExtension(HistoryExtension) {
          $0.delay = 1000
          $0.disabled = false
          $0.now = { 0 }
        }
      ], nodes: { [.klass(EditorReadingTextNode.self)] }))
  try editor.update(discrete: true) {
    try getRoot().clear().append(
      createParagraphNode().append(create(EditorReadingTextNode.self).setTextContent("ab")))
  }
  return editor
}

private func undoDepth(_ editor: Editor) throws -> Int {
  try getExtensionDependencyFromEditor(editor, HistoryExtension).output.historyState.peek()
    .undoStack.count
}

private func markTextDirty() throws {
  try getRoot().getAllTextNodes()[0].markDirty()
}

@Suite struct HistoryActiveEditorTests {
  @Test(
    .upstream(
      "lexical-history/src/__tests__/unit/HistoryActiveEditor.test.ts::HistoryExtension serializes nodes with the active editor > when an unchanged TextNode is the only dirty leaf"
    ))
  func unchangedTextNodeIsTheOnlyDirtyLeaf() throws {
    let editor = try createEditor()
    defer { editor.dispose() }
    let depth = try undoDepth(editor)
    try editor.update(discrete: true, markTextDirty)
    // Unchanged, so merged into the current entry rather than pushed.
    #expect(try undoDepth(editor) == depth)
    #expect(try editor.read { try getRoot().getTextContent() } == "ab")
  }

  @Test(
    .upstream(
      "lexical-history/src/__tests__/unit/HistoryActiveEditor.test.ts::HistoryExtension serializes nodes with the active editor > when a composition ends without changing its nodes"
    ))
  func compositionEndsWithoutChangingItsNodes() throws {
    let editor = try createEditor()
    defer { editor.dispose() }
    let depth = try undoDepth(editor)
    try editor.update(tag: COMPOSITION_START_TAG, discrete: true, markTextDirty)
    try editor.update(tag: COMPOSITION_END_TAG, discrete: true, markTextDirty)
    #expect(try undoDepth(editor) == depth)
    #expect(try editor.read { try getRoot().getTextContent() } == "ab")
  }
}
