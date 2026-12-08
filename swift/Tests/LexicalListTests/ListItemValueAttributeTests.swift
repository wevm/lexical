import Lexical
import LexicalList
import LexicalTesting
import Testing

// Port of packages/lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts.
// Upstream reads the `value` of the mounted editor's `<li>`s; the port keeps
// no DOM between commits, so `valueAttributes` takes each item's `createDOM`
// on the committed state, in document order. "A live item whose number the
// browser draws reads li.value 0" is the same check: an `<li>` without a
// `value` attribute reads 0.

private func item(_ text: String) throws -> ListItemNode {
  try createListItemNode().append(createTextNode(text))
}

private func valueAttributes(_ editor: Editor) throws -> [String?] {
  try editor.read {
    var out: [String?] = []
    func walk(_ node: LexicalNode) throws {
      if let item = node as? ListItemNode {
        out.append(try item.createDOM(editor._config).getAttribute("value"))
      }
      if let element = node as? ElementNode {
        for child in try element.getChildren() { try walk(child) }
      }
    }
    try walk(getRoot())
    return out
  }
}

private func topList() throws -> ListNode {
  try #require(try getRoot().getFirstChildOrThrow() as? ListNode)
}

@Suite struct ListItemValueAttributeTests {
  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode value attribute > a number list writes no value where the browser count matches"
    ))
  func numberListWritesNoValue() throws {
    let editor = try createMountedTestEditor(nodes: listTestNodes)
    try update(editor) {
      try getRoot().append(createListNode("number").append(item("a"), item("b"), item("c")))
    }
    #expect(try valueAttributes(editor) == [nil, nil, nil])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode value attribute > a list with a start relies on <ol start>"
    ))
  func listWithStartReliesOnOlStart() throws {
    let editor = try createMountedTestEditor(nodes: listTestNodes)
    try update(editor) {
      try getRoot().append(createListNode("number", start: 4).append(item("a"), item("b")))
    }
    #expect(
      try editor.read { try topList().createDOM(editor._config).getAttribute("start") } == "4")
    #expect(try valueAttributes(editor) == [nil, nil])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode value attribute > inserting an item at the top writes no value on any item"
    ))
  func insertingAtTopWritesNoValue() throws {
    let editor = try createMountedTestEditor(nodes: listTestNodes)
    try update(editor) {
      try getRoot().append(createListNode("number").append(item("a"), item("b"), item("c")))
    }
    try update(editor) { try topList().getFirstChildOrThrow().insertBefore(item("top")) }
    #expect(try valueAttributes(editor) == [nil, nil, nil, nil])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode value attribute > the item after a nested list keeps its number"
    ))
  func itemAfterNestedListKeepsItsNumber() throws {
    let editor = try createMountedTestEditor(nodes: listTestNodes)
    try update(editor) {
      let nested = try createListItemNode().append(
        createListNode("number").append(item("x"), item("y")))
      try getRoot().append(
        createListNode("number").append(item("a"), item("b"), nested, item("c")))
    }
    // a, b, (nested: x, y), c: the browser counts the nested list's item, so
    // only "c" carries a value, the 3 Lexical numbers it with.
    #expect(try valueAttributes(editor) == [nil, nil, nil, nil, nil, "3"])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode value attribute > removing the nested list clears the value it needed"
    ))
  func removingNestedListClearsValue() throws {
    let editor = try createMountedTestEditor(nodes: listTestNodes)
    try update(editor) {
      let nested = try createListItemNode().append(createListNode("number").append(item("x")))
      try getRoot().append(createListNode("number").append(item("a"), nested, item("b")))
    }
    try update(editor) { try topList().getChildAtIndex(1)!.remove() }
    #expect(try valueAttributes(editor) == [nil, nil])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode value attribute > bullet and check items never carry a value"
    ))
  func bulletAndCheckItemsNeverCarryValue() throws {
    let editor = try createMountedTestEditor(nodes: listTestNodes)
    try update(editor) {
      try getRoot().append(
        createListNode("bullet").append(item("a"), item("b")),
        createListNode("check").append(item("c"), item("d")))
    }
    #expect(try valueAttributes(editor) == [nil, nil, nil, nil])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode value attribute > exportDOM keeps every item value"
    ))
  func exportDOMKeepsEveryValue() throws {
    let editor = try createMountedTestEditor(nodes: listTestNodes)
    try update(editor) {
      try getRoot().append(createListNode("number").append(item("a"), item("b"), item("c")))
    }
    let values = try editor.read {
      try topList().getChildren().map {
        try $0.exportDOM(editor).element.flatMap { ($0 as? DOMElement)?.getAttribute("value") }
      }
    }
    #expect(values == ["1", "2", "3"])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode exportDOM > writes value before the theme classes, as before"
    ))
  func exportWritesValueBeforeClasses() throws {
    let editor = try createMountedTestEditor(
      nodes: listTestNodes, theme: ["list": ["listitem": "item", "olDepth": ["ol1"]]])
    try editor.update(discrete: true) {
      try getRoot().append(createListNode("number").append(item("a")))
    }
    let html = try editor.read {
      try #require(try topList().getFirstChildOrThrow().exportDOM(editor).element as? DOMElement)
        .outerHTML
    }
    #expect(html == #"<li value="1" class="item"></li>"#)
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode exportDOM > every exported item keeps its value, in the same place, in every list type"
    ))
  func everyExportedItemKeepsValue() throws {
    let editor = try createMountedTestEditor(
      nodes: listTestNodes,
      theme: ["list": ["listitem": "item", "nested": ["listitem": "holder"]]])
    try editor.update(discrete: true) {
      try getRoot().append(
        createListNode("number").append(
          item("a"), createListItemNode().append(createListNode("number").append(item("x"))),
          item("b")),
        createListNode("bullet").append(item("c"), item("d")),
        createListNode("check").append(item("e"), item("f")))
    }
    let exported = try editor.read {
      try getRoot().getChildren().flatMap { try ($0 as! ListNode).getChildren() }.map {
        let element = try #require(try $0.exportDOM(editor).element as? DOMElement)
        return element.getAttributeNames().filter { $0 == "value" || $0 == "class" }
          .joined(separator: ",")
      }
    }
    // As before: `value` first on every item, then the theme classes.
    #expect(exported == Array(repeating: "value,class", count: 7))
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode exportDOM > a live item whose number the browser draws reads li.value 0"
    ))
  func liveItemCarriesNoValue() throws {
    let editor = try createMountedTestEditor(nodes: listTestNodes)
    try editor.update(discrete: true) {
      try getRoot().append(createListNode("number").append(item("a"), item("b")))
    }
    // No `value` attribute, which `li.value` reads as 0.
    #expect(try valueAttributes(editor) == [nil, nil])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode exportDOM > an item after a non-item child writes its value"
    ))
  func itemAfterNonItemWritesValue() throws {
    // Only reachable with the list transforms skipped (a remote apply): the
    // browser does not count the stray child, so the item says its number.
    let editor = try createMountedTestEditor(nodes: listTestNodes)
    try editor.update(discrete: true) {
      try getRoot().append(createListNode("number").append(item("a"), item("b"), item("c")))
    }
    try editor.update(discrete: true, skipTransforms: true) {
      try topList().getChildAtIndex(1)!.insertBefore(
        createParagraphNode().append(createTextNode("x")))
    }
    #expect(try valueAttributes(editor) == [nil, "2", nil])
  }
}
