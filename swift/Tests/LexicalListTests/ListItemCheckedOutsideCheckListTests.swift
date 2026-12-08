import Lexical
import LexicalExtension
import LexicalList
import LexicalTesting
import Testing

// Port of packages/lexical-list/src/__tests__/unit/ListItemCheckedOutsideCheckList.test.ts.
// ListItemNode's transform clears `checked` on an item outside a check list.
// It tested getChecked(), which is nil outside a check list, so it never
// did; it tests the field now.

private func item() throws -> ListItemNode {
  let list = try #require(try getRoot().getFirstChild() as? ListNode)
  return try #require(try list.getFirstChild() as? ListItemNode)
}

@Suite struct ListItemCheckedOutsideCheckListTests {
  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemCheckedOutsideCheckList.test.ts::a list item outside a check list > in a number list loses a checked value once an update edits it"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemCheckedOutsideCheckList.test.ts::a list item outside a check list > in a bullet list loses a checked value once an update edits it"
    ), arguments: ["number", "bullet"] as [ListType])
  func losesCheckedValueOnceEdited(_ listType: ListType) throws {
    let editor = try buildEditorFromExtensions(
      defineExtension(name: "list-item-checked-host", dependencies: [ListExtension]))
    defer { editor.dispose() }
    // As a read without transforms leaves it.
    try editor.update(discrete: true, skipTransforms: true) {
      try getRoot().clear().append(
        createListNode(listType).append(createListItemNode(true).append(createTextNode("one"))))
    }
    #expect(try editor.read { try item().getLatest().__checked } == true)
    // An edit of the item itself (its alignment).
    try editor.update(discrete: true) { try item().setFormat("center") }
    #expect(try editor.read { try item().getLatest().__checked } == nil)
    // And it does not show checked when its list becomes a check list.
    try editor.update(discrete: true) {
      try #require(try getRoot().getFirstChild() as? ListNode).setListType("check")
    }
    #expect(try editor.read { try item().getChecked() } == false)
  }
}
