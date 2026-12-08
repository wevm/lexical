import Lexical
import LexicalHTML
import LexicalHistory
import LexicalList
import LexicalTesting
import Testing

// Port of packages/lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts
// and the cases of listEditCases.ts. Upstream reads the numbers a browser
// draws from the live DOM; the port keeps no DOM between commits, so
// `drawnAndModel` rebuilds each number list's `<ol>` and `<li>` from their
// `createDOM` on the committed state, and draws as a browser would: an
// item's `value`, else the list's `start` or the previous item's number
// plus one.

private func item(_ text: String, _ children: LexicalNode...) throws -> ListItemNode {
  let item = try createListItemNode()
  if !text.isEmpty {
    try item.append(createTextNode(text))
  }
  return try item.append(contentsOf: children)
}

/// `a`, `p` holding text and a nested list, `n`, `m`.
private func mixedList(_ start: Int = 1) throws -> ListNode {
  try createListNode("number", start: start).append(
    item("a"), item("p", createListNode("number").append(item("x"), item("y"))), item("n"),
    item("m"))
}

/// `a`, a wrapper holding a nested list, `n`, `m`.
private func wrapperList(_ start: Int = 1) throws -> ListNode {
  try createListNode("number", start: start).append(
    item("a"), item("", createListNode("number").append(item("x"))), item("n"), item("m"))
}

private func topList() throws -> ListNode {
  try #require(try getRoot().getFirstChild() as? ListNode)
}

private func at(_ index: Int, _ list: ListNode? = nil) throws -> ListItemNode {
  try #require(try (list ?? topList()).getChildAtIndex(index) as? ListItemNode)
}

private func nestedList(_ index: Int) throws -> ListNode {
  try #require(try at(index).getFirstChildOrThrow() as? ListNode)
}

private func paragraph(_ text: String) throws -> ParagraphNode {
  try createParagraphNode().append(createTextNode(text))
}

struct ListEditCase: CustomTestStringConvertible, Sendable {
  let name: String
  /// The model's numbers right after `build`, where the build is an import.
  var built: [String]? = nil
  let build: @Sendable () throws -> [LexicalNode]
  let edit: @Sendable () throws -> Void
  var testDescription: String { name }
}

/// `LIST_EDIT_CASES`: each starts from `build` and makes one edit in one
/// update.
let listEditCases: [ListEditCase] = [
  ListEditCase(
    name: "item becomes a wrapper, then an item is inserted above it",
    build: { [try mixedList()] },
    edit: {
      try at(1).getFirstChild()!.remove()
      try at(0).insertAfter(item("b"))
    }),
  ListEditCase(
    name: "item inserted above a wrapper", build: { [try wrapperList()] },
    edit: { try at(0).insertAfter(item("b")) }),
  ListEditCase(
    name: "item removed above a wrapper",
    build: {
      [
        try createListNode("number").append(
          item("a"), item("b"), item("", createListNode("number").append(item("x"))), item("n"))
      ]
    },
    edit: { try at(1).remove() }),
  ListEditCase(
    name: "wrapper becomes a normal item again", build: { [try wrapperList()] },
    edit: { try at(1).getFirstChildOrThrow().insertBefore(createTextNode("w")) }),
  ListEditCase(
    name: "item becomes a wrapper", build: { [try mixedList()] },
    edit: { try at(1).getFirstChild()!.remove() }),
  ListEditCase(
    name: "start changes on a list with a wrapper", build: { [try wrapperList()] },
    edit: { try topList().setStart(7) }),
  ListEditCase(
    name: "start changes on a list with a mixed item", build: { [try mixedList()] },
    edit: { try topList().setStart(25) }),
  ListEditCase(
    name: "list split after a wrapper", build: { [try wrapperList()] },
    edit: {
      // Split the list before `n`: a paragraph between two lists.
      let list = try topList()
      let tail = try createListNode("number")
      let n = try at(2)
      let m = try at(3)
      try tail.append(n, m)
      try list.insertAfter(paragraph("cut"))
      try list.getNextSibling()!.insertAfter(tail)
    }),
  ListEditCase(
    name: "two lists merge after a wrapper",
    build: {
      [
        try wrapperList(), try paragraph("gap"),
        try createListNode("number").append(item("q"), item("r")),
      ]
    },
    edit: {
      // Merge the second list into the first, as deleting the gap does.
      let children = try getRoot().getChildren()
      let first = try #require(children[0] as? ListNode)
      let second = try #require(children[2] as? ListNode)
      try children[1].remove()
      try first.append(contentsOf: second.getChildren())
      try second.remove()
    }),
  ListEditCase(
    name: "item moved from another list to above a wrapper",
    build: {
      [
        try wrapperList(), try paragraph("gap"),
        try createListNode("number").append(item("q"), item("r")),
      ]
    },
    edit: {
      let second = try #require(try getRoot().getLastChild() as? ListNode)
      try at(0).insertAfter(second.getFirstChildOrThrow())
    }),
  ListEditCase(
    name: "item after a wrapper indented", build: { [try wrapperList()] },
    edit: { try at(2).setIndent(1) }),
  ListEditCase(
    name: "nested item outdented out of a wrapper", build: { [try wrapperList()] },
    edit: { try at(0, nestedList(1)).setIndent(0) }),
  ListEditCase(
    name: "numbered list with a wrapper becomes a check list", build: { [try wrapperList()] },
    edit: { try topList().setListType("check") }),
  ListEditCase(
    name: "check list with a wrapper becomes a numbered list",
    build: {
      [
        try createListNode("check").append(
          item("a"), item("", createListNode("check").append(item("x"))), item("n"))
      ]
    },
    edit: { try topList().setListType("number") }),
  ListEditCase(
    name: "item inserted above two consecutive wrappers",
    build: {
      [
        try createListNode("number").append(
          item("a"), item("", createListNode("number").append(item("x"))),
          item("", createListNode("number").append(item("y"))), item("n"), item("m"))
      ]
    },
    edit: { try at(0).insertAfter(item("b")) }),
  ListEditCase(
    name: "item removed above two consecutive wrappers",
    build: {
      [
        try createListNode("number").append(
          item("a"), item("b"), item("", createListNode("number").append(item("x"))),
          item("", createListNode("number").append(item("y"))), item("n"))
      ]
    },
    edit: { try at(1).remove() }),
  ListEditCase(
    name: "wrapper as the first item, then an item inserted after it",
    build: {
      [
        try createListNode("number", start: 4).append(
          item("", createListNode("number").append(item("x"))), item("n"), item("m"))
      ]
    },
    edit: { try at(1).insertBefore(item("b")) }),
  ListEditCase(
    name: "wrapper as the last item, then an item inserted above it",
    build: {
      [
        try createListNode("number").append(
          item("a"), item("n"), item("", createListNode("number").append(item("x"))))
      ]
    },
    edit: { try at(0).insertAfter(item("b")) }),
  ListEditCase(
    name: "whole wrapper deleted", build: { [try wrapperList()] }, edit: { try at(1).remove() }),
  ListEditCase(
    name: "start changes on a nested list inside a wrapper", build: { [try wrapperList()] },
    edit: {
      let nested = try nestedList(1)
      try nested.append(item("y"))
      try nested.setStart(5)
    }),
  ListEditCase(
    name: "check and bullet lists nested in numbered wrappers, insert above",
    build: {
      [
        try createListNode("number").append(
          item("a"), item("", createListNode("check").append(item("x"))),
          item("", createListNode("bullet").append(item("y"))), item("n"))
      ]
    },
    edit: { try at(0).insertAfter(item("b")) }),
  ListEditCase(
    name: "numbered list nested in a check list, item inserted",
    build: {
      [
        try createListNode("check").append(
          item("a"), item("", createListNode("number", start: 3).append(item("x"), item("y"))),
          item("n"))
      ]
    },
    edit: { try nestedList(1).getFirstChildOrThrow().insertBefore(item("w")) }),
  ListEditCase(
    name: "nested list's type changes while its wrapper stays numbered",
    build: { [try wrapperList()] }, edit: { try nestedList(1).setListType("bullet") }),
  ListEditCase(
    name:
      "pasted HTML list (values on every item, a gap the import renumbers), then the bot's edit",
    built: ["1 a", "2 p", "3 n", "4 m", "1 x"],
    build: {
      let dom = DOMParser().parseFromString(
        #"<ol><li value="1">a</li><li value="2">p<ol><li value="1">x</li></ol></li>"#
          + #"<li value="5">n</li><li value="6">m</li></ol>"#, "text/html")
      return try generateNodesFromDOM(getEditor(), dom)
    },
    edit: {
      let p = try at(1)
      let holder = try at(2)
      try p.getFirstChildOrThrow().remove()
      try p.append(holder.getFirstChildOrThrow())
      try holder.remove()
      try at(0).insertAfter(item("b"))
    }),
]

private func ownText(_ item: ListItemNode) throws -> String {
  try item.getChildren().filter { !isListNode($0) }.map { try $0.getTextContent() }.joined()
}

/// `drawnAndModel(editor)`: what a browser draws for every marker of every
/// numbered list, and the model's numbers.
func drawnAndModel(_ editor: Editor) throws -> (drawn: [String], model: [String]) {
  try editor.read {
    var drawn: [String] = []
    var model: [String] = []
    func walk(_ node: LexicalNode) throws {
      if let list = node as? ListNode, try list.getListType() == "number" {
        let ol = try list.createDOM(editor._config)
        let start = ol.getAttribute("start").flatMap { Int($0) } ?? 1
        var previous: Int?
        for case let child as ListItemNode in try list.getChildren() {
          let li = try child.createDOM(editor._config)
          let shown =
            li.getAttribute("value").flatMap { Int($0) } ?? previous.map { $0 + 1 } ?? start
          previous = shown
          if try isListNode(child.getFirstChild()) {
            continue
          }
          drawn.append("\(shown) \(try ownText(child))")
          model.append("\(try child.getValue()) \(try ownText(child))")
        }
      }
      if let element = node as? ElementNode {
        for child in try element.getChildren() {
          try walk(child)
        }
      }
    }
    try walk(getRoot())
    return (drawn, model)
  }
}

@Suite struct ListItemDrawnNumbersTests {
  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > item becomes a wrapper, then an item is inserted above it, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > item inserted above a wrapper, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > item removed above a wrapper, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > wrapper becomes a normal item again, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > item becomes a wrapper, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > start changes on a list with a wrapper, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > start changes on a list with a mixed item, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > list split after a wrapper, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > two lists merge after a wrapper, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > item moved from another list to above a wrapper, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > item after a wrapper indented, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > nested item outdented out of a wrapper, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > numbered list with a wrapper becomes a check list, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > check list with a wrapper becomes a numbered list, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > item inserted above two consecutive wrappers, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > item removed above two consecutive wrappers, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > wrapper as the first item, then an item inserted after it, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > wrapper as the last item, then an item inserted above it, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > whole wrapper deleted, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > start changes on a nested list inside a wrapper, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > check and bullet lists nested in numbered wrappers, insert above, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > numbered list nested in a check list, item inserted, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > nested list's type changes while its wrapper stays numbered, then undo and redo"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > pasted HTML list (values on every item, a gap the import renumbers), then the bot's edit, then undo and redo"
    ),
    arguments: listEditCases)
  func drawsEveryItemsOwnNumber(_ c: ListEditCase) throws {
    let editor = try createMountedTestEditor(nodes: listTestNodes)
    defer { editor.dispose() }
    let unregister = try registerHistory(editor, createEmptyHistoryState(), 0)
    defer { unregister() }
    try editor.update(discrete: true) { try getRoot().append(contentsOf: c.build()) }
    let built = try drawnAndModel(editor)
    #expect(built.drawn == built.model)
    if let expected = c.built {
      #expect(built.model == expected, "as built")
    }

    try editor.update(tag: HISTORY_PUSH_TAG, discrete: true) { try c.edit() }
    let edited = try drawnAndModel(editor)
    #expect(edited.drawn == edited.model, "after the edit")

    _ = try editor.dispatchCommand(UNDO_COMMAND)
    let undone = try drawnAndModel(editor)
    #expect(undone.drawn == undone.model, "after undo")
    #expect(undone.model == built.model, "undo restores the numbers")

    _ = try editor.dispatchCommand(REDO_COMMAND)
    let redone = try drawnAndModel(editor)
    #expect(redone.drawn == redone.model, "after redo")
    #expect(redone.model == edited.model, "redo restores the numbers")
  }
}
