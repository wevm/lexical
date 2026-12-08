import Lexical
import LexicalExtension
import LexicalList
import LexicalTesting
import Testing

// Port of packages/lexical-list/src/__tests__/unit/ListTypeChangeRemovedItem.test.ts.
// Changing a list's type makes the reconciler build the list's DOM anew. An
// item removed in the same update must leave the editor's DOM map (the
// reconciler's `_keyToDOMMap`) and report "destroyed" to mutation listeners.
// That needs the reconciler's fix of upstream 5cdac2891 (#9773), which the
// core reconciler's port brings; until then the failure is a known issue.

@Suite struct ListTypeChangeRemovedItemTests {
  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/ListTypeChangeRemovedItem.test.ts::an item removed in the update that changes its list's type leaves the DOM map"
    ))
  func removedItemLeavesTheDOMMap() throws {
    let editor = try buildEditorFromExtensions(
      defineExtension(name: "[list-type-change-removed-item]", dependencies: [ListExtension]))
    defer { editor.dispose() }
    try editor.setRootElement(TestRootElement())
    var destroyed: [NodeKey] = []
    _ = try editor.registerMutationListener(
      ListItemNode.self,
      { mutations, _ in
        for (key, mutation) in mutations where mutation == "destroyed" {
          destroyed.append(key)
        }
      }, skipInitialization: true)
    var keys: [String: NodeKey] = [:]
    try editor.update(discrete: true) {
      let kept = try createListItemNode().append(createTextNode("kept"))
      let gone = try createListItemNode().append(createTextNode("gone"))
      let list = try createListNode("bullet").append(kept, gone)
      keys["list"] = list.getKey()
      keys["gone"] = gone.getKey()
      keys["goneText"] = try gone.getFirstChildOrThrow().getKey()
      try getRoot().clear().append(list)
    }
    try editor.update(discrete: true) {
      try #require(try getNodeByKey(keys["list"]!) as? ListNode).setListType("number")
      try getNodeByKey(keys["gone"]!)!.remove()
    }
    let nodeMap = editor.getEditorState()._nodeMap
    withKnownIssue("upstream 5cdac2891: the reconciler's rebuilt-DOM destroy is not ported yet") {
      #expect(editor._keyToDOMMap.map(\.0).filter { !nodeMap.has($0) } == [])
      #expect(!editor._keyToDOMMap.has(keys["gone"]!))
      #expect(!editor._keyToDOMMap.has(keys["goneText"]!))
      #expect(destroyed == [keys["gone"]!])
    }
    #expect(
      try editor.read {
        let list = try #require(try getRoot().getFirstChild() as? ListNode)
        return try (list.getTag(), list.getTextContent())
      } == ("ol", "kept"))
  }
}
