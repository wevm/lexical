import Lexical
import LexicalExtension
import LexicalList
import LexicalRichText
import LexicalTesting
import Testing

// Port of packages/lexical-list/src/__tests__/unit/TaskListItems.test.tsx.
// GFM decides per item whether a list item is a task, so a bullet or number
// list can hold task items next to plain ones (`- plain` / `- [x] done`).
// setTaskListItemChecked makes an item of such a list a task; a check list
// makes every item one, as before. Where upstream reads the mounted `<li>`s,
// the port reads each item's `createDOM`. The click tests are skipped
// (dom-only): they hit-test the `<li>`'s `::before` marker.

/// A list of `plain`, `todo` (unchecked task) and `done` (checked task).
private func buildEditor(_ listType: ListType = "bullet") throws -> Editor {
  try buildEditorFromExtensions(
    defineExtension(
      name: "[task-items-test]", dependencies: [CheckListExtension, RichTextExtension],
      editorConfig: InitialEditorConfig(
        theme: [
          "list": [
            "listitem": "item", "listitemChecked": "checked", "listitemUnchecked": "unchecked",
          ]
        ],
        initialEditorState: .update { _ in
          let list = try createListNode(listType).append(
            createListItemNode().append(createTextNode("plain")),
            createListItemNode().append(createTextNode("todo")),
            createListItemNode().append(createTextNode("done")))
          try getRoot().append(list)
          let items = try list.getChildren().compactMap { $0 as? ListItemNode }
          try setTaskListItemChecked(items[1], false)
          try setTaskListItemChecked(items[2], true)
        })))
}

private func items() throws -> [ListItemNode] {
  let list = try #require(try getRoot().getFirstChildOrThrow() as? ListNode)
  return try list.getChildren().compactMap { $0 as? ListItemNode }
}

private func readChecked(_ editor: Editor) throws -> [Bool?] {
  try editor.read { try items().map(getTaskListItemChecked) }
}

private func readListType(_ editor: Editor) throws -> ListType {
  try editor.read { try #require(try getRoot().getFirstChildOrThrow() as? ListNode).getListType() }
}

private func setListType(_ listType: ListType) throws {
  try #require(try getRoot().getFirstChildOrThrow() as? ListNode).setListType(listType)
}

@Suite struct TaskListItemsTests {
  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a bullet list > keeps the checked state of the task items only"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a number list > keeps the checked state of the task items only"
    ), arguments: ["bullet", "number"] as [ListType])
  func keepsCheckedStateOfTaskItemsOnly(_ listType: ListType) throws {
    let editor = try buildEditor(listType)
    defer { editor.dispose() }
    #expect(try readListType(editor) == listType)
    #expect(try readChecked(editor) == [nil, false, true])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a bullet list > leaves getChecked() and setChecked() as they were"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a number list > leaves getChecked() and setChecked() as they were"
    ), arguments: ["bullet", "number"] as [ListType])
  func leavesGetCheckedAndSetChecked(_ listType: ListType) throws {
    let editor = try buildEditor(listType)
    defer { editor.dispose() }
    // getChecked() is only defined in a check list, as before.
    #expect(try editor.read { try items().map { try $0.getChecked() } } == [nil, nil, nil])
    // A checked state set the old way still does not show outside a check
    // list, and does not make the item a task.
    try editor.update(discrete: true) { try items()[0].setChecked(true) }
    #expect(try readChecked(editor) == [nil, false, true])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a bullet list > gives a task item a checkbox and a plain item none"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a number list > gives a task item a checkbox and a plain item none"
    ), arguments: ["bullet", "number"] as [ListType])
  func givesTaskItemACheckbox(_ listType: ListType) throws {
    let editor = try buildEditor(listType)
    defer { editor.dispose() }
    let (tag, doms) = try editor.read {
      let list = try #require(try getRoot().getFirstChildOrThrow() as? ListNode)
      return try (
        list.createDOM(editor._config).tagName, items().map { try $0.createDOM(editor._config) }
      )
    }
    #expect(tag == (listType == "number" ? "OL" : "UL"))
    let (plain, todo, done) = (doms[0], doms[1], doms[2])
    #expect(plain.getAttribute("role") == nil)
    #expect(plain.getAttribute("aria-checked") == nil)
    #expect(plain.className == "item")
    #expect(todo.getAttribute("role") == "checkbox")
    #expect(todo.getAttribute("aria-checked") == "false")
    #expect(todo.className == "item unchecked")
    #expect(done.getAttribute("role") == "checkbox")
    #expect(done.getAttribute("aria-checked") == "true")
    #expect(done.className == "item checked")
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a bullet list > adds a plain item after a plain item, and a task after a task"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a number list > adds a plain item after a plain item, and a task after a task"
    ), arguments: ["bullet", "number"] as [ListType])
  func addsPlainAfterPlainAndTaskAfterTask(_ listType: ListType) throws {
    let editor = try buildEditor(listType)
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let all = try items()
      _ = try all[0].insertNewAfter(all[0].selectEnd())
      _ = try all[2].insertNewAfter(all[2].selectEnd())
    }
    #expect(try readChecked(editor) == [nil, nil, false, true, false])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a bullet list > keeps the task items in a saved editor state"
    ),
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a number list > keeps the task items in a saved editor state"
    ), arguments: ["bullet", "number"] as [ListType])
  func keepsTaskItemsInSavedState(_ listType: ListType) throws {
    let editor = try buildEditor(listType)
    defer { editor.dispose() }
    // `read` commits the initial state first, as the mounted editor has.
    try editor.read {}
    let json = try editor.getEditorState().toJSON()
    try editor.update(discrete: true) { try getRoot().clear() }
    try editor.setEditorState(editor.parseEditorState(json))
    #expect(try readChecked(editor) == [nil, false, true])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > a list command makes the whole list one kind > a bullet list makes every item plain"
    ))
  func bulletListMakesEveryItemPlain() throws {
    let editor = try buildEditor("number")
    defer { editor.dispose() }
    try editor.update(discrete: true) { _ = try items()[0].selectStart() }
    _ = try editor.dispatchCommand(INSERT_UNORDERED_LIST_COMMAND)
    #expect(try readListType(editor) == "bullet")
    #expect(try readChecked(editor) == [nil, nil, nil])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > a list command makes the whole list one kind > a number list makes every item plain"
    ))
  func numberListMakesEveryItemPlain() throws {
    let editor = try buildEditor("bullet")
    defer { editor.dispose() }
    try editor.update(discrete: true) { _ = try items()[0].selectStart() }
    _ = try editor.dispatchCommand(INSERT_ORDERED_LIST_COMMAND)
    #expect(try readListType(editor) == "number")
    #expect(try readChecked(editor) == [nil, nil, nil])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > a list command makes the whole list one kind > a task item moved into a check list keeps its tick"
    ))
  func taskItemMovedIntoCheckListKeepsTick() throws {
    let editor = try buildEditor("bullet")
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let done = try items()[2]
      try getRoot().append(
        createListNode("check").append(
          createListItemNode().append(createTextNode("other")), done))
    }
    let checked: [Bool?] = try editor.read {
      let check = try #require(try getRoot().getLastChildOrThrow() as? ListNode)
      return try check.getChildren().compactMap { $0 as? ListItemNode }.map { try $0.getChecked() }
    }
    #expect(checked == [false, true])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > a list command makes the whole list one kind > a check list makes every item a task and keeps the ticks"
    ))
  func checkListMakesEveryItemATask() throws {
    let editor = try buildEditor("bullet")
    defer { editor.dispose() }
    try editor.update(discrete: true) { _ = try items()[0].selectStart() }
    _ = try editor.dispatchCommand(INSERT_CHECK_LIST_COMMAND)
    #expect(try readListType(editor) == "check")
    #expect(try readChecked(editor) == [false, false, true])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > a list command makes the whole list one kind > setListType keeps the ticks in a check list, and leaves none behind"
    ))
  func setListTypeKeepsTicks() throws {
    let editor = try buildEditor("bullet")
    defer { editor.dispose() }
    // setListType marks only the list, not its items.
    try editor.update(discrete: true) { try setListType("check") }
    #expect(try readChecked(editor) == [false, false, true])
    try editor.update(discrete: true) { try setListType("bullet") }
    #expect(try readChecked(editor) == [nil, nil, nil])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > when the list becomes a check list > the task state wins over a checked state set the old way"
    ))
  func taskStateWinsOverOldCheckedState() throws {
    // Outside a check list, setChecked() only hides the value, so an item
    // can still hold one when it is made a task.
    let editor = try buildEditor("bullet")
    defer { editor.dispose() }
    try editor.update(discrete: true) { try items()[1].setChecked(true) }
    try editor.update(discrete: true) { try setTaskListItemChecked(items()[1], false) }
    try editor.update(discrete: true) { try setListType("check") }
    #expect(try readChecked(editor) == [false, false, true])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > when the list becomes a check list > the task state wins over the tick of a check list left in the same update"
    ))
  func taskStateWinsOverTickLeftInSameUpdate() throws {
    let editor = try buildEditor("check")
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      try setListType("bullet")
      try setTaskListItemChecked(items()[2], false)
      try setListType("check")
    }
    #expect(try readChecked(editor) == [false, false, false])
  }

  @Test(
    .upstream(
      "lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > when the list becomes a check list > a checked state set in the check list wins over the task state"
    ))
  func checkedStateSetInCheckListWins() throws {
    // As the `[x] ` shortcut does on a task item: the list becomes a check
    // list, then the item is checked, before the transforms run.
    let editor = try buildEditor("bullet")
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      try setListType("check")
      try items()[1].setChecked(true)
    }
    #expect(try readChecked(editor) == [false, true, true])
  }
}
