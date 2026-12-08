import Lexical
import LexicalTesting
import Testing

// Port of src/__tests__/unit/SkipTransformsMutationRevert.test.ts: the
// updates other than the MutationObserver's revert that join a pending state
// made with `skipTransforms` run transforms. The revert itself is DOM-only
// (parity/skips.json). Where JS awaits a microtask, `drainMicrotasks()` runs
// the queued commit.

private final class Seen: @unchecked Sendable {
  var texts: [String] = []
}

/// A mounted editor with one paragraph, and the texts its transform saw.
private func mount() throws -> (Editor, Seen) {
  let editor = try createMountedTestEditor()
  let seen = Seen()
  _ = try editor.registerNodeTransform(TextNode.self) { seen.texts.append(try $0.getTextContent()) }
  try editor.update(discrete: true) {
    try getRoot().clear().append(createParagraphNode().append(createTextNode("start")))
  }
  seen.texts = []
  return (editor, seen)
}

private func setText(_ text: String) -> () throws -> Void {
  { _ = try #require(try getRoot().getFirstDescendant() as? TextNode).setTextContent(text) }
}

private func committedText(_ editor: Editor) throws -> String {
  try editor.read { try getRoot().getTextContent() }
}

@Suite(.serialized) struct SkipTransformsMutationRevertTests {
  @Test(
    .upstream(
      "lexical/src/__tests__/unit/SkipTransformsMutationRevert.test.ts::other updates that join a pending state made with skipTransforms run transforms > an update queued after it in the same task"
    ))
  func queuedUpdateRunsTransforms() throws {
    let (editor, seen) = try mount()
    try editor.update(skipTransforms: true, setText("remote"))
    try editor.update {
      try getRoot().append(createParagraphNode().append(createTextNode("mine")))
    }
    drainMicrotasks()
    #expect(try committedText(editor) == "remote\n\nmine")
    #expect(seen.texts.contains("mine"))
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/SkipTransformsMutationRevert.test.ts::other updates that join a pending state made with skipTransforms run transforms > registerNodeTransform's pass over the existing nodes"
    ))
  func registerNodeTransformPass() throws {
    let (editor, _) = try mount()
    try editor.update(skipTransforms: true, setText("remote"))
    let registered = Seen()
    _ = try editor.registerNodeTransform(TextNode.self) {
      registered.texts.append(try $0.getTextContent())
    }
    drainMicrotasks()
    #expect(registered.texts.contains("remote"))
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/SkipTransformsMutationRevert.test.ts::other updates that join a pending state made with skipTransforms run transforms > edits a SELECTION_CHANGE_COMMAND handler makes as it commits"
    ))
  func selectionChangeHandlerEdits() throws {
    let (editor, seen) = try mount()
    var handled = false
    editor.registerCommand(
      SELECTION_CHANGE_COMMAND,
      { _, _ in
        if !handled {
          handled = true
          try getRoot().append(createParagraphNode().append(createTextNode("handler")))
        }
        return false
      }, COMMAND_PRIORITY_EDITOR)
    try editor.update(discrete: true, skipTransforms: true) {
      try setText("remote")()
      if let paragraph = try getRoot().getFirstChild() as? ParagraphNode {
        _ = try paragraph.selectEnd()
      }
    }
    #expect(handled)
    #expect(try committedText(editor).contains("handler"))
    #expect(seen.texts.contains("handler"))
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/SkipTransformsMutationRevert.test.ts::the next update cycle runs transforms"
    ))
  func nextUpdateCycleRunsTransforms() throws {
    let (editor, seen) = try mount()
    try editor.update(discrete: true, skipTransforms: true, setText("remote"))
    try editor.update(discrete: true, setText("local"))
    #expect(seen.texts == ["local"])
  }
}
