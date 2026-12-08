//! Ports of `packages/lexical-list/src/__tests__/unit/TaskListItems.test.tsx`.
//! GFM decides per item whether a list item is a task, so a bullet or
//! number list can hold task items next to plain ones (`- plain` /
//! `- [x] done`). [`set_task_list_item_checked`] makes an item of such a
//! list a task; a check list makes every item one, as before. Where upstream
//! reads the mounted `<li>`s, these read each item's `createDOM`. The click
//! tests are skipped (rust/parity/skips.json).

use super::support::discrete;
use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::list::{
    INSERT_CHECK_LIST_COMMAND, INSERT_ORDERED_LIST_COMMAND, INSERT_UNORDERED_LIST_COMMAND,
    ListType, check_list_extension, create_list_item_node, create_list_node,
    get_task_list_item_checked, is_list_item_node, set_task_list_item_checked,
};
use crate::rich_text::rich_text_extension;
use crate::{
    InitialEditorStateType, LexicalError, LexicalExtension, NodeRef, create_text_node,
    define_extension, get_root,
};
use std::rc::Rc;

/// A list of `plain`, `todo` (unchecked task) and `done` (checked task).
fn build_editor(list_type: ListType) -> LexicalEditorWithDispose {
    build_editor_from_extensions([define_extension(LexicalExtension {
        initial_editor_state: Some(InitialEditorStateType::Update(Rc::new(move |_| {
            let list = create_list_node(list_type, 1.0);
            for text in ["plain", "todo", "done"] {
                let item = create_list_item_node(None);
                item.append(&[create_text_node(text)])?;
                list.append(&[item])?;
            }
            get_root().append(&[list])?;
            let items = items();
            set_task_list_item_checked(&items[1], Some(false))?;
            set_task_list_item_checked(&items[2], Some(true))?;
            Ok(())
        }))),
        dependencies: vec![check_list_extension().into(), rich_text_extension().into()],
        theme: Some(
            crate::json::parse(
                r#"{"list":{"listitem":"item","listitemChecked":"checked","listitemUnchecked":"unchecked"}}"#,
            )
            .unwrap()
            .as_object()
            .unwrap()
            .clone(),
        ),
        ..LexicalExtension::<(), (), ()>::new("[task-items-test]", ())
    })
    .into()])
    .unwrap()
}

fn items() -> Vec<NodeRef> {
    get_root()
        .get_first_child()
        .unwrap()
        .get_children()
        .into_iter()
        .filter(is_list_item_node)
        .collect()
}

fn read_checked(editor: &LexicalEditorWithDispose) -> Vec<Option<bool>> {
    editor
        .read(|| items().iter().map(get_task_list_item_checked).collect())
        .unwrap()
}

fn read_list_type(editor: &LexicalEditorWithDispose) -> Option<ListType> {
    editor
        .read(|| get_root().get_first_child().unwrap().get_list_type())
        .unwrap()
}

fn set_list_type(list_type: ListType) {
    get_root()
        .get_first_child()
        .unwrap()
        .set_list_type(list_type);
}

fn update(
    editor: &LexicalEditorWithDispose,
    f: impl FnOnce() -> Result<(), LexicalError> + 'static,
) {
    editor.update(f, discrete()).unwrap();
}

fn keeps_checked_state_of_task_items_only(list_type: ListType) {
    let editor = build_editor(list_type);
    assert_eq!(read_list_type(&editor), Some(list_type));
    assert_eq!(read_checked(&editor), [None, Some(false), Some(true)]);
    editor.dispose();
}

fn leaves_get_checked_and_set_checked(list_type: ListType) {
    let editor = build_editor(list_type);
    // getChecked() is only defined in a check list, as before.
    assert_eq!(
        editor
            .read(|| items().iter().map(NodeRef::get_checked).collect::<Vec<_>>())
            .unwrap(),
        [None, None, None]
    );
    // A checked state set the old way still does not show outside a check
    // list, and does not make the item a task.
    update(&editor, || {
        items()[0].set_checked(Some(true));
        Ok(())
    });
    assert_eq!(read_checked(&editor), [None, Some(false), Some(true)]);
    editor.dispose();
}

fn gives_a_task_item_a_checkbox(list_type: ListType) {
    let editor = build_editor(list_type);
    let e: crate::Editor = (*editor).clone();
    let (tag, doms) = editor
        .read(move || {
            let dom = |n: &NodeRef| n.get_latest().create_dom(n, e.config(), &e).unwrap();
            let list = get_root().get_first_child().unwrap();
            (
                dom(&list).tag_name(),
                items().iter().map(dom).collect::<Vec<_>>(),
            )
        })
        .unwrap();
    assert_eq!(
        tag,
        if list_type == ListType::Number {
            "OL"
        } else {
            "UL"
        }
    );
    let attr = |i: usize, name: &str| doms[i].get_attribute(name);
    assert_eq!(attr(0, "role"), None);
    assert_eq!(attr(0, "aria-checked"), None);
    assert_eq!(doms[0].class_name(), "item");
    assert_eq!(attr(1, "role").as_deref(), Some("checkbox"));
    assert_eq!(attr(1, "aria-checked").as_deref(), Some("false"));
    assert_eq!(doms[1].class_name(), "item unchecked");
    assert_eq!(attr(2, "role").as_deref(), Some("checkbox"));
    assert_eq!(attr(2, "aria-checked").as_deref(), Some("true"));
    assert_eq!(doms[2].class_name(), "item checked");
    editor.dispose();
}

fn adds_plain_after_plain_and_task_after_task(list_type: ListType) {
    let editor = build_editor(list_type);
    update(&editor, || {
        let all = items();
        let selection = all[0].select_end()?;
        all[0].insert_new_after(&selection, true)?;
        let selection = all[2].select_end()?;
        all[2].insert_new_after(&selection, true)?;
        Ok(())
    });
    assert_eq!(
        read_checked(&editor),
        [None, None, Some(false), Some(true), Some(false)]
    );
    editor.dispose();
}

fn keeps_task_items_in_a_saved_editor_state(list_type: ListType) {
    let editor = build_editor(list_type);
    // `read` commits the initial state first, as the mounted editor has.
    editor.read(|| ()).unwrap();
    let json = crate::json::stringify(&editor.get_editor_state().to_json(false)).unwrap();
    update(&editor, || get_root().clear());
    let state = editor.parse_editor_state(&json).unwrap();
    editor.set_editor_state(&state, None).unwrap();
    assert_eq!(read_checked(&editor), [None, Some(false), Some(true)]);
    editor.dispose();
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a bullet list > keeps the checked state of the task items only
#[test]
fn bullet_keeps_checked_state_of_task_items_only() {
    keeps_checked_state_of_task_items_only(ListType::Bullet);
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a number list > keeps the checked state of the task items only
#[test]
fn number_keeps_checked_state_of_task_items_only() {
    keeps_checked_state_of_task_items_only(ListType::Number);
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a bullet list > leaves getChecked() and setChecked() as they were
#[test]
fn bullet_leaves_get_checked_and_set_checked() {
    leaves_get_checked_and_set_checked(ListType::Bullet);
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a number list > leaves getChecked() and setChecked() as they were
#[test]
fn number_leaves_get_checked_and_set_checked() {
    leaves_get_checked_and_set_checked(ListType::Number);
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a bullet list > gives a task item a checkbox and a plain item none
#[test]
fn bullet_gives_a_task_item_a_checkbox() {
    gives_a_task_item_a_checkbox(ListType::Bullet);
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a number list > gives a task item a checkbox and a plain item none
#[test]
fn number_gives_a_task_item_a_checkbox() {
    gives_a_task_item_a_checkbox(ListType::Number);
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a bullet list > adds a plain item after a plain item, and a task after a task
#[test]
fn bullet_adds_plain_after_plain_and_task_after_task() {
    adds_plain_after_plain_and_task_after_task(ListType::Bullet);
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a number list > adds a plain item after a plain item, and a task after a task
#[test]
fn number_adds_plain_after_plain_and_task_after_task() {
    adds_plain_after_plain_and_task_after_task(ListType::Number);
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a bullet list > keeps the task items in a saved editor state
#[test]
fn bullet_keeps_task_items_in_a_saved_editor_state() {
    keeps_task_items_in_a_saved_editor_state(ListType::Bullet);
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > in a number list > keeps the task items in a saved editor state
#[test]
fn number_keeps_task_items_in_a_saved_editor_state() {
    keeps_task_items_in_a_saved_editor_state(ListType::Number);
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > a list command makes the whole list one kind > a bullet list makes every item plain
#[test]
fn a_bullet_list_makes_every_item_plain() {
    let editor = build_editor(ListType::Number);
    update(&editor, || items()[0].select_start().map(|_| ()));
    editor
        .dispatch_command(&INSERT_UNORDERED_LIST_COMMAND, ())
        .unwrap();
    assert_eq!(read_list_type(&editor), Some(ListType::Bullet));
    assert_eq!(read_checked(&editor), [None, None, None]);
    editor.dispose();
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > a list command makes the whole list one kind > a number list makes every item plain
#[test]
fn a_number_list_makes_every_item_plain() {
    let editor = build_editor(ListType::Bullet);
    update(&editor, || items()[0].select_start().map(|_| ()));
    editor
        .dispatch_command(&INSERT_ORDERED_LIST_COMMAND, ())
        .unwrap();
    assert_eq!(read_list_type(&editor), Some(ListType::Number));
    assert_eq!(read_checked(&editor), [None, None, None]);
    editor.dispose();
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > a list command makes the whole list one kind > a task item moved into a check list keeps its tick
#[test]
fn a_task_item_moved_into_a_check_list_keeps_its_tick() {
    let editor = build_editor(ListType::Bullet);
    update(&editor, || {
        let done = items()[2].clone();
        let other = create_list_item_node(None);
        other.append(&[create_text_node("other")])?;
        let check = create_list_node(ListType::Check, 1.0);
        check.append(&[other, done])?;
        get_root().append(&[check])
    });
    let checked = editor
        .read(|| {
            get_root()
                .get_last_child()
                .unwrap()
                .get_children()
                .iter()
                .filter(|c| is_list_item_node(c))
                .map(NodeRef::get_checked)
                .collect::<Vec<_>>()
        })
        .unwrap();
    assert_eq!(checked, [Some(false), Some(true)]);
    editor.dispose();
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > a list command makes the whole list one kind > a check list makes every item a task and keeps the ticks
#[test]
fn a_check_list_makes_every_item_a_task_and_keeps_the_ticks() {
    let editor = build_editor(ListType::Bullet);
    update(&editor, || items()[0].select_start().map(|_| ()));
    editor
        .dispatch_command(&INSERT_CHECK_LIST_COMMAND, ())
        .unwrap();
    assert_eq!(read_list_type(&editor), Some(ListType::Check));
    assert_eq!(
        read_checked(&editor),
        [Some(false), Some(false), Some(true)]
    );
    editor.dispose();
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > a list command makes the whole list one kind > setListType keeps the ticks in a check list, and leaves none behind
#[test]
fn set_list_type_keeps_the_ticks_in_a_check_list_and_leaves_none_behind() {
    let editor = build_editor(ListType::Bullet);
    // setListType marks only the list, not its items.
    update(&editor, || {
        set_list_type(ListType::Check);
        Ok(())
    });
    assert_eq!(
        read_checked(&editor),
        [Some(false), Some(false), Some(true)]
    );
    update(&editor, || {
        set_list_type(ListType::Bullet);
        Ok(())
    });
    assert_eq!(read_checked(&editor), [None, None, None]);
    editor.dispose();
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > when the list becomes a check list > the task state wins over a checked state set the old way
#[test]
fn the_task_state_wins_over_a_checked_state_set_the_old_way() {
    // Outside a check list, setChecked() only hides the value, so an item
    // can still hold one when it is made a task.
    let editor = build_editor(ListType::Bullet);
    update(&editor, || {
        items()[1].set_checked(Some(true));
        Ok(())
    });
    update(&editor, || {
        set_task_list_item_checked(&items()[1], Some(false))?;
        Ok(())
    });
    update(&editor, || {
        set_list_type(ListType::Check);
        Ok(())
    });
    assert_eq!(
        read_checked(&editor),
        [Some(false), Some(false), Some(true)]
    );
    editor.dispose();
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > when the list becomes a check list > the task state wins over the tick of a check list left in the same update
#[test]
fn the_task_state_wins_over_the_tick_of_a_check_list_left_in_the_same_update() {
    let editor = build_editor(ListType::Check);
    update(&editor, || {
        set_list_type(ListType::Bullet);
        set_task_list_item_checked(&items()[2], Some(false))?;
        set_list_type(ListType::Check);
        Ok(())
    });
    assert_eq!(
        read_checked(&editor),
        [Some(false), Some(false), Some(false)]
    );
    editor.dispose();
}

// upstream: lexical-list/src/__tests__/unit/TaskListItems.test.tsx::task items in bullet and number lists > when the list becomes a check list > a checked state set in the check list wins over the task state
#[test]
fn a_checked_state_set_in_the_check_list_wins_over_the_task_state() {
    // As the `[x] ` shortcut does on a task item: the list becomes a check
    // list, then the item is checked, before the transforms run.
    let editor = build_editor(ListType::Bullet);
    update(&editor, || {
        set_list_type(ListType::Check);
        items()[1].set_checked(Some(true));
        Ok(())
    });
    assert_eq!(read_checked(&editor), [Some(false), Some(true), Some(true)]);
    editor.dispose();
}
