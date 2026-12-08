//! Ports of `packages/lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts`
//! and the cases of `listEditCases.ts`. Upstream reads the numbers a browser
//! draws from the live DOM; the Rust editor keeps no DOM between commits, so
//! [`drawn_and_model`] builds each number list's `<ol>` and `<li>`s with
//! their `createDOM` on the committed state and draws as a browser would: an
//! item's `value`, else the list's `start` or the previous item's number
//! plus one.

use crate::dom::parse_from_string;
use crate::history::{create_empty_history_state, register_history};
use crate::html::generate_nodes_from_dom;
use crate::list::{
    ListType, create_list_item_node, create_list_node, is_list_item_node, is_list_node,
};
use crate::upstream_tests::support::initialize_unit_test;
use crate::{
    CreateEditorArgs, Editor, HISTORY_PUSH_TAG, LexicalError, NodeRef, REDO_COMMAND, UNDO_COMMAND,
    UpdateOptions, create_paragraph_node, create_text_node, get_editor, get_root,
};

fn item(text: &str, children: &[NodeRef]) -> NodeRef {
    let item = create_list_item_node(None);
    if !text.is_empty() {
        item.append(&[create_text_node(text)]).unwrap();
    }
    item.append(children).unwrap();
    item
}

fn list_of(list_type: ListType, start: f64, items: &[NodeRef]) -> NodeRef {
    let list = create_list_node(list_type, start);
    list.append(items).unwrap();
    list
}

fn number(start: f64, items: &[NodeRef]) -> NodeRef {
    list_of(ListType::Number, start, items)
}

/// `$mixedList()`: `a`, `p` holding text and a nested list, `n`, `m`.
fn mixed_list(start: f64) -> NodeRef {
    number(
        start,
        &[
            item("a", &[]),
            item("p", &[number(1.0, &[item("x", &[]), item("y", &[])])]),
            item("n", &[]),
            item("m", &[]),
        ],
    )
}

/// `$wrapperList()`: `a`, a wrapper holding a nested list, `n`, `m`.
fn wrapper_list(start: f64) -> NodeRef {
    number(
        start,
        &[
            item("a", &[]),
            item("", &[number(1.0, &[item("x", &[])])]),
            item("n", &[]),
            item("m", &[]),
        ],
    )
}

fn paragraph(text: &str) -> NodeRef {
    let paragraph = create_paragraph_node();
    paragraph.append(&[create_text_node(text)]).unwrap();
    paragraph
}

fn top_list() -> NodeRef {
    get_root()
        .get_first_child()
        .filter(is_list_node)
        .expect("a list")
}

fn at_in(index: usize, list: &NodeRef) -> NodeRef {
    list.get_child_at_index(index)
        .filter(is_list_item_node)
        .expect("a list item")
}

fn at(index: usize) -> NodeRef {
    at_in(index, &top_list())
}

fn nested_list(index: usize) -> NodeRef {
    at(index)
        .get_first_child()
        .filter(is_list_node)
        .expect("a nested list")
}

fn own_text(item: &NodeRef) -> String {
    item.get_children()
        .iter()
        .filter(|c| !is_list_node(c))
        .map(NodeRef::get_text_content)
        .collect()
}

/// `drawnAndModel(editor)`: what a browser draws for every marker of every
/// numbered list, and the model's numbers.
fn drawn_and_model(editor: &Editor) -> (Vec<String>, Vec<String>) {
    fn walk(node: &NodeRef, editor: &Editor, drawn: &mut Vec<String>, model: &mut Vec<String>) {
        if node.get_list_type() == Some(ListType::Number) {
            let ol = node
                .get_latest()
                .create_dom(node, editor.config(), editor)
                .unwrap();
            let start = ol
                .get_attribute("start")
                .and_then(|s| s.parse::<i64>().ok())
                .unwrap_or(1);
            let mut previous: Option<i64> = None;
            for child in node.get_children().iter().filter(|c| is_list_item_node(c)) {
                let li = child
                    .get_latest()
                    .create_dom(child, editor.config(), editor)
                    .unwrap();
                let shown = li
                    .get_attribute("value")
                    .and_then(|v| v.parse::<i64>().ok())
                    .unwrap_or_else(|| previous.map_or(start, |p| p + 1));
                previous = Some(shown);
                if child.get_first_child().is_some_and(|c| is_list_node(&c)) {
                    continue;
                }
                drawn.push(format!("{shown} {}", own_text(child)));
                model.push(format!(
                    "{} {}",
                    child.get_list_item_value().unwrap(),
                    own_text(child)
                ));
            }
        }
        for child in node.get_children() {
            walk(&child, editor, drawn, model);
        }
    }
    let e = editor.clone();
    editor
        .read(move || {
            let (mut drawn, mut model) = (Vec::new(), Vec::new());
            walk(&get_root(), &e, &mut drawn, &mut model);
            (drawn, model)
        })
        .unwrap()
}

fn run_case(
    built_numbers: Option<&[&str]>,
    build: fn() -> Vec<NodeRef>,
    edit: fn() -> Result<(), LexicalError>,
) {
    let editor = initialize_unit_test(CreateEditorArgs::default());
    let _unregister = register_history(
        &editor,
        &create_empty_history_state(),
        0.0,
        None,
        None,
        None,
    );
    editor
        .update(
            move || get_root().append(&build()),
            UpdateOptions {
                discrete: true,
                ..UpdateOptions::default()
            },
        )
        .unwrap();
    let built = drawn_and_model(&editor);
    assert_eq!(built.0, built.1);
    if let Some(expected) = built_numbers {
        assert_eq!(built.1, expected, "as built");
    }

    editor
        .update(
            edit,
            UpdateOptions {
                discrete: true,
                tags: vec![HISTORY_PUSH_TAG.to_owned()],
                ..UpdateOptions::default()
            },
        )
        .unwrap();
    let edited = drawn_and_model(&editor);
    assert_eq!(edited.0, edited.1, "after the edit");

    editor.dispatch_command(&UNDO_COMMAND, ()).unwrap();
    let undone = drawn_and_model(&editor);
    assert_eq!(undone.0, undone.1, "after undo");
    assert_eq!(undone.1, built.1, "undo restores the numbers");

    editor.dispatch_command(&REDO_COMMAND, ()).unwrap();
    let redone = drawn_and_model(&editor);
    assert_eq!(redone.0, redone.1, "after redo");
    assert_eq!(redone.1, edited.1, "redo restores the numbers");
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > item becomes a wrapper, then an item is inserted above it, then undo and redo
#[test]
fn item_becomes_a_wrapper_then_an_item_is_inserted_above_it() {
    run_case(
        None,
        || vec![mixed_list(1.0)],
        || {
            at(1).get_first_child().unwrap().remove(false)?;
            at(0).insert_after(&item("b", &[]), true)?;
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > item inserted above a wrapper, then undo and redo
#[test]
fn item_inserted_above_a_wrapper() {
    run_case(
        None,
        || vec![wrapper_list(1.0)],
        || {
            at(0).insert_after(&item("b", &[]), true)?;
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > item removed above a wrapper, then undo and redo
#[test]
fn item_removed_above_a_wrapper() {
    run_case(
        None,
        || {
            vec![number(
                1.0,
                &[
                    item("a", &[]),
                    item("b", &[]),
                    item("", &[number(1.0, &[item("x", &[])])]),
                    item("n", &[]),
                ],
            )]
        },
        || {
            at(1).remove(false)?;
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > wrapper becomes a normal item again, then undo and redo
#[test]
fn wrapper_becomes_a_normal_item_again() {
    run_case(
        None,
        || vec![wrapper_list(1.0)],
        || {
            at(1)
                .get_first_child_or_throw()?
                .insert_before(&create_text_node("w"), true)?;
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > item becomes a wrapper, then undo and redo
#[test]
fn item_becomes_a_wrapper() {
    run_case(
        None,
        || vec![mixed_list(1.0)],
        || {
            at(1).get_first_child().unwrap().remove(false)?;
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > start changes on a list with a wrapper, then undo and redo
#[test]
fn start_changes_on_a_list_with_a_wrapper() {
    run_case(
        None,
        || vec![wrapper_list(1.0)],
        || {
            top_list().set_list_start(7.0);
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > start changes on a list with a mixed item, then undo and redo
#[test]
fn start_changes_on_a_list_with_a_mixed_item() {
    run_case(
        None,
        || vec![mixed_list(1.0)],
        || {
            top_list().set_list_start(25.0);
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > list split after a wrapper, then undo and redo
#[test]
fn list_split_after_a_wrapper() {
    run_case(
        None,
        || vec![wrapper_list(1.0)],
        || {
            // Split the list before `n`: a paragraph between two lists.
            let list = top_list();
            let tail = create_list_node(ListType::Number, 1.0);
            let n = at(2);
            let m = at(3);
            tail.append(&[n, m])?;
            list.insert_after(&paragraph("cut"), true)?;
            list.get_next_sibling().unwrap().insert_after(&tail, true)?;
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > two lists merge after a wrapper, then undo and redo
#[test]
fn two_lists_merge_after_a_wrapper() {
    run_case(
        None,
        || {
            vec![
                wrapper_list(1.0),
                paragraph("gap"),
                number(1.0, &[item("q", &[]), item("r", &[])]),
            ]
        },
        || {
            // Merge the second list into the first, as deleting the gap does.
            let children = get_root().get_children();
            children[1].remove(false)?;
            children[0].append(&children[2].get_children())?;
            children[2].remove(false)?;
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > item moved from another list to above a wrapper, then undo and redo
#[test]
fn item_moved_from_another_list_to_above_a_wrapper() {
    run_case(
        None,
        || {
            vec![
                wrapper_list(1.0),
                paragraph("gap"),
                number(1.0, &[item("q", &[]), item("r", &[])]),
            ]
        },
        || {
            let second = get_root().get_last_child().unwrap();
            at(0).insert_after(&second.get_first_child_or_throw()?, true)?;
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > item after a wrapper indented, then undo and redo
#[test]
fn item_after_a_wrapper_indented() {
    run_case(
        None,
        || vec![wrapper_list(1.0)],
        || {
            at(2).set_indent(1.0)?;
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > nested item outdented out of a wrapper, then undo and redo
#[test]
fn nested_item_outdented_out_of_a_wrapper() {
    run_case(
        None,
        || vec![wrapper_list(1.0)],
        || {
            at_in(0, &nested_list(1)).set_indent(0.0)?;
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > numbered list with a wrapper becomes a check list, then undo and redo
#[test]
fn numbered_list_with_a_wrapper_becomes_a_check_list() {
    run_case(
        None,
        || vec![wrapper_list(1.0)],
        || {
            top_list().set_list_type(ListType::Check);
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > check list with a wrapper becomes a numbered list, then undo and redo
#[test]
fn check_list_with_a_wrapper_becomes_a_numbered_list() {
    run_case(
        None,
        || {
            vec![list_of(
                ListType::Check,
                1.0,
                &[
                    item("a", &[]),
                    item("", &[list_of(ListType::Check, 1.0, &[item("x", &[])])]),
                    item("n", &[]),
                ],
            )]
        },
        || {
            top_list().set_list_type(ListType::Number);
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > item inserted above two consecutive wrappers, then undo and redo
#[test]
fn item_inserted_above_two_consecutive_wrappers() {
    run_case(
        None,
        || {
            vec![number(
                1.0,
                &[
                    item("a", &[]),
                    item("", &[number(1.0, &[item("x", &[])])]),
                    item("", &[number(1.0, &[item("y", &[])])]),
                    item("n", &[]),
                    item("m", &[]),
                ],
            )]
        },
        || {
            at(0).insert_after(&item("b", &[]), true)?;
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > item removed above two consecutive wrappers, then undo and redo
#[test]
fn item_removed_above_two_consecutive_wrappers() {
    run_case(
        None,
        || {
            vec![number(
                1.0,
                &[
                    item("a", &[]),
                    item("b", &[]),
                    item("", &[number(1.0, &[item("x", &[])])]),
                    item("", &[number(1.0, &[item("y", &[])])]),
                    item("n", &[]),
                ],
            )]
        },
        || {
            at(1).remove(false)?;
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > wrapper as the first item, then an item inserted after it, then undo and redo
#[test]
fn wrapper_as_the_first_item_then_an_item_inserted_after_it() {
    run_case(
        None,
        || {
            vec![number(
                4.0,
                &[
                    item("", &[number(1.0, &[item("x", &[])])]),
                    item("n", &[]),
                    item("m", &[]),
                ],
            )]
        },
        || {
            at(1).insert_before(&item("b", &[]), true)?;
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > wrapper as the last item, then an item inserted above it, then undo and redo
#[test]
fn wrapper_as_the_last_item_then_an_item_inserted_above_it() {
    run_case(
        None,
        || {
            vec![number(
                1.0,
                &[
                    item("a", &[]),
                    item("n", &[]),
                    item("", &[number(1.0, &[item("x", &[])])]),
                ],
            )]
        },
        || {
            at(0).insert_after(&item("b", &[]), true)?;
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > whole wrapper deleted, then undo and redo
#[test]
fn whole_wrapper_deleted() {
    run_case(
        None,
        || vec![wrapper_list(1.0)],
        || {
            at(1).remove(false)?;
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > start changes on a nested list inside a wrapper, then undo and redo
#[test]
fn start_changes_on_a_nested_list_inside_a_wrapper() {
    run_case(
        None,
        || vec![wrapper_list(1.0)],
        || {
            let nested = nested_list(1);
            nested.append(&[item("y", &[])])?;
            nested.set_list_start(5.0);
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > check and bullet lists nested in numbered wrappers, insert above, then undo and redo
#[test]
fn check_and_bullet_lists_nested_in_numbered_wrappers_insert_above() {
    run_case(
        None,
        || {
            vec![number(
                1.0,
                &[
                    item("a", &[]),
                    item("", &[list_of(ListType::Check, 1.0, &[item("x", &[])])]),
                    item("", &[list_of(ListType::Bullet, 1.0, &[item("y", &[])])]),
                    item("n", &[]),
                ],
            )]
        },
        || {
            at(0).insert_after(&item("b", &[]), true)?;
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > numbered list nested in a check list, item inserted, then undo and redo
#[test]
fn numbered_list_nested_in_a_check_list_item_inserted() {
    run_case(
        None,
        || {
            vec![list_of(
                ListType::Check,
                1.0,
                &[
                    item("a", &[]),
                    item("", &[number(3.0, &[item("x", &[]), item("y", &[])])]),
                    item("n", &[]),
                ],
            )]
        },
        || {
            nested_list(1)
                .get_first_child_or_throw()?
                .insert_before(&item("w", &[]), true)?;
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > nested list's type changes while its wrapper stays numbered, then undo and redo
#[test]
fn nested_list_s_type_changes_while_its_wrapper_stays_numbered() {
    run_case(
        None,
        || vec![wrapper_list(1.0)],
        || {
            nested_list(1).set_list_type(ListType::Bullet);
            Ok(())
        },
    );
}

// upstream: lexical-list/src/__tests__/unit/ListItemDrawnNumbers.test.ts::a numbered list draws every item’s own number > pasted HTML list (values on every item, a gap the import renumbers), then the bot's edit, then undo and redo
#[test]
fn pasted_html_list_values_on_every_item_a_gap_the_import_renumbers_then_the_bot_s_edit() {
    run_case(
        Some(&["1 a", "2 p", "3 n", "4 m", "1 x"]),
        || {
            let dom = parse_from_string(concat!(
                r#"<ol><li value="1">a</li><li value="2">p<ol><li value="1">x</li></ol></li>"#,
                r#"<li value="5">n</li><li value="6">m</li></ol>"#
            ));
            generate_nodes_from_dom(&get_editor(), &dom).unwrap()
        },
        || {
            let p = at(1);
            let holder = at(2);
            p.get_first_child_or_throw()?.remove(false)?;
            p.append(&[holder.get_first_child_or_throw()?])?;
            holder.remove(false)?;
            at(0).insert_after(&item("b", &[]), true)?;
            Ok(())
        },
    );
}
