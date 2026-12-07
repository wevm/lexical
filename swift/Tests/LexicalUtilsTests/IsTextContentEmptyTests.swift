import Lexical
import LexicalExtension
import LexicalTesting
import LexicalText
import Testing

// Ports of packages/lexical-react/src/__tests__/unit/useLexicalIsTextContentEmpty.test.tsx
// and useLexicalIsTextContentEmptyResync.test.tsx. The hook reads
// `$isRootTextContentEmptyCurry` from the editor state when it mounts and
// after every update; these assert the values it reports.

/// The value `useLexicalIsTextContentEmpty(editor, trim)` reports.
@MainActor
private func isTextContentEmpty(_ editor: Editor, trim: Bool = true) throws -> Bool {
  try editor.read(.latest, isRootTextContentEmptyCurry(editor.isComposing(), trim: trim))
}

@MainActor
private func makeEditor(_ text: String) throws -> Editor {
  let editor = try createMountedTestEditor()
  try update(editor) {
    let paragraph = try createParagraphNode()
    if !text.isEmpty { try paragraph.append(createTextNode(text)) }
    _ = try getRoot().clear().append(paragraph)
  }
  return editor
}

// getTextContent can depend on the editor, e.g. to read an extension's config
// (https://github.com/meta/lexical/issues/9934).
private final class EditorReadingParagraphNode: ParagraphNode {
  override class func config() -> NodeConfig? {
    NodeConfig(
      EditorReadingParagraphNode.self, type: "editor-reading-paragraph",
      extends: ParagraphNode.self)
  }

  override func getTextContent() throws -> String {
    _ = try getEditor()
    return try super.getTextContent()
  }
}

@MainActor
@Suite struct IsTextContentEmptyTests {
  // The editor has no root element, so no reconciled text is cached and the
  // read reaches the paragraph's own getTextContent. The hook reads the
  // update's state with `editor.read(editorState, fn)`.
  @Test(
    .upstream(
      "lexical-react/src/__tests__/unit/useLexicalIsTextContentEmpty.test.tsx::useLexicalIsTextContentEmpty > reads the text of an update with the active editor"
    ))
  func readsTheTextOfAnUpdateWithTheActiveEditor() throws {
    let editor = try buildEditorFromExtensions(
      defineExtension(name: "test", nodes: { [.klass(EditorReadingParagraphNode.self)] }))
    defer { editor.dispose() }
    var isEmpty = try isTextContentEmpty(editor)
    #expect(isEmpty)
    var failure: (any Error)?
    let unregister = editor.registerUpdateListener { [unowned editor] payload in
      do {
        isEmpty = try payload.editorState.read(
          editor: editor, isRootTextContentEmptyCurry(editor.isComposing(), trim: true))
      } catch {
        failure = error
      }
    }
    defer { unregister() }
    try editor.update(discrete: true) {
      try getRoot().clear().append(
        create(EditorReadingParagraphNode.self).append(createTextNode("foo")))
    }
    #expect(failure == nil)
    #expect(isEmpty == false)
  }

  @Test(
    .upstream(
      "lexical-react/src/__tests__/unit/useLexicalIsTextContentEmpty.test.tsx::useLexicalIsTextContentEmpty > hook works"
    ))
  func hookWorks() throws {
    let editor = try createMountedTestEditor()
    var reported = [try isTextContentEmpty(editor)]
    let unregister = editor.registerUpdateListener { _ in
      reported.append((try? isTextContentEmpty(editor)) ?? true)
    }
    defer { unregister() }
    try update(editor) {
      let paragraph = try createParagraphNode()
      try getRoot().append(paragraph)
      try paragraph.append(createTextNode("foo"))
    }
    #expect(reported == [true, false])
  }

  @Test(
    .upstream(
      "lexical-react/src/__tests__/unit/useLexicalIsTextContentEmptyResync.test.tsx::useLexicalIsTextContentEmpty re-derives its value > follows a change of the trim argument"
    ))
  func followsTheTrimArgument() throws {
    // Whitespace-only content is empty when trimmed and not empty otherwise.
    let editor = try makeEditor("   ")
    #expect(try isTextContentEmpty(editor, trim: false) == false)
    #expect(try isTextContentEmpty(editor, trim: true) == true)
  }

  @Test(
    .upstream(
      "lexical-react/src/__tests__/unit/useLexicalIsTextContentEmptyResync.test.tsx::useLexicalIsTextContentEmpty re-derives its value > follows a change of the editor"
    ))
  func followsTheEditor() throws {
    #expect(try isTextContentEmpty(makeEditor("hello")) == false)
    #expect(try isTextContentEmpty(makeEditor("")) == true)
  }
}
