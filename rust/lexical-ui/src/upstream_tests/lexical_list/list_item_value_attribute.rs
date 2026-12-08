//! Ports of `packages/lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts`.
//! Upstream reads the `value` of the mounted editor's `<li>`s; the Rust
//! editor keeps no DOM between commits, so [`value_attributes`] takes each
//! item's `createDOM` on the committed state, in document order. "A live
//! item whose number the browser draws reads li.value 0" is the same check:
//! an `<li>` without a `value` attribute reads 0.

use crate::list::{ListType, create_list_item_node, create_list_node, is_list_item_node};
use crate::upstream_tests::support::{initialize_unit_test, update};
use crate::{
    CreateEditorArgs, Editor, NodeRef, UpdateOptions, create_paragraph_node, create_text_node,
    get_root,
};

fn item(text: &str) -> NodeRef {
    let item = create_list_item_node(None);
    item.append(&[create_text_node(text)]).unwrap();
    item
}

fn list_of(list_type: ListType, start: f64, items: &[NodeRef]) -> NodeRef {
    let list = create_list_node(list_type, start);
    list.append(items).unwrap();
    list
}

fn editor() -> Editor {
    initialize_unit_test(CreateEditorArgs::default())
}

fn themed(theme: &str) -> Editor {
    initialize_unit_test(CreateEditorArgs {
        theme: crate::json::parse(theme)
            .unwrap()
            .as_object()
            .unwrap()
            .clone(),
        ..CreateEditorArgs::default()
    })
}

fn value_attributes(editor: &Editor) -> Vec<Option<String>> {
    fn walk(node: &NodeRef, editor: &Editor, out: &mut Vec<Option<String>>) {
        if is_list_item_node(node) {
            let li = node
                .get_latest()
                .create_dom(node, editor.config(), editor)
                .unwrap();
            out.push(li.get_attribute("value"));
        }
        for child in node.get_children() {
            walk(&child, editor, out);
        }
    }
    let e = editor.clone();
    editor
        .read(move || {
            let mut out = Vec::new();
            walk(&get_root(), &e, &mut out);
            out
        })
        .unwrap()
}

fn top_list() -> NodeRef {
    get_root().get_first_child().unwrap()
}

fn exported(editor: &Editor, item: &NodeRef) -> crate::dom::DomNode {
    item.get_latest()
        .export_dom(item, editor)
        .unwrap()
        .element
        .unwrap()
}

fn discrete() -> UpdateOptions {
    UpdateOptions {
        discrete: true,
        ..UpdateOptions::default()
    }
}

fn none(n: usize) -> Vec<Option<String>> {
    vec![None; n]
}

// upstream: lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode value attribute > a number list writes no value where the browser count matches
#[test]
fn a_number_list_writes_no_value_where_the_browser_count_matches() {
    let editor = editor();
    update(&editor, || {
        get_root().append(&[list_of(
            ListType::Number,
            1.0,
            &[item("a"), item("b"), item("c")],
        )])
    });
    assert_eq!(value_attributes(&editor), none(3));
}

// upstream: lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode value attribute > a list with a start relies on <ol start>
#[test]
fn a_list_with_a_start_relies_on_ol_start() {
    let editor = editor();
    update(&editor, || {
        get_root().append(&[list_of(ListType::Number, 4.0, &[item("a"), item("b")])])
    });
    let e = editor.clone();
    let start = editor
        .read(move || {
            let list = top_list();
            list.get_latest()
                .create_dom(&list, e.config(), &e)
                .unwrap()
                .get_attribute("start")
        })
        .unwrap();
    assert_eq!(start.as_deref(), Some("4"));
    assert_eq!(value_attributes(&editor), none(2));
}

// upstream: lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode value attribute > inserting an item at the top writes no value on any item
#[test]
fn inserting_an_item_at_the_top_writes_no_value_on_any_item() {
    let editor = editor();
    update(&editor, || {
        get_root().append(&[list_of(
            ListType::Number,
            1.0,
            &[item("a"), item("b"), item("c")],
        )])
    });
    update(&editor, || {
        top_list()
            .get_first_child_or_throw()?
            .insert_before(&item("top"), true)?;
        Ok(())
    });
    assert_eq!(value_attributes(&editor), none(4));
}

// upstream: lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode value attribute > the item after a nested list keeps its number
#[test]
fn the_item_after_a_nested_list_keeps_its_number() {
    let editor = editor();
    update(&editor, || {
        let nested = create_list_item_node(None);
        nested.append(&[list_of(ListType::Number, 1.0, &[item("x"), item("y")])])?;
        get_root().append(&[list_of(
            ListType::Number,
            1.0,
            &[item("a"), item("b"), nested, item("c")],
        )])
    });
    // a, b, (nested: x, y), c: the browser counts the nested list's item, so
    // only "c" carries a value, the 3 Lexical numbers it with.
    let mut expected = none(5);
    expected.push(Some("3".to_owned()));
    assert_eq!(value_attributes(&editor), expected);
}

// upstream: lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode value attribute > removing the nested list clears the value it needed
#[test]
fn removing_the_nested_list_clears_the_value_it_needed() {
    let editor = editor();
    update(&editor, || {
        let nested = create_list_item_node(None);
        nested.append(&[list_of(ListType::Number, 1.0, &[item("x")])])?;
        get_root().append(&[list_of(
            ListType::Number,
            1.0,
            &[item("a"), nested, item("b")],
        )])
    });
    update(&editor, || {
        top_list().get_child_at_index(1).unwrap().remove(false)
    });
    assert_eq!(value_attributes(&editor), none(2));
}

// upstream: lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode value attribute > bullet and check items never carry a value
#[test]
fn bullet_and_check_items_never_carry_a_value() {
    let editor = editor();
    update(&editor, || {
        get_root().append(&[
            list_of(ListType::Bullet, 1.0, &[item("a"), item("b")]),
            list_of(ListType::Check, 1.0, &[item("c"), item("d")]),
        ])
    });
    assert_eq!(value_attributes(&editor), none(4));
}

// upstream: lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode value attribute > exportDOM keeps every item value
#[test]
fn export_dom_keeps_every_item_value() {
    let editor = editor();
    update(&editor, || {
        get_root().append(&[list_of(
            ListType::Number,
            1.0,
            &[item("a"), item("b"), item("c")],
        )])
    });
    let e = editor.clone();
    let values = editor
        .read(move || {
            top_list()
                .get_children()
                .iter()
                .map(|li| exported(&e, li).get_attribute("value"))
                .collect::<Vec<_>>()
        })
        .unwrap();
    assert_eq!(values, ["1", "2", "3"].map(|v| Some(v.to_owned())).to_vec());
}

// upstream: lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode exportDOM > writes value before the theme classes, as before
#[test]
fn export_dom_writes_value_before_the_theme_classes() {
    let editor = themed(r#"{"list":{"listitem":"item","olDepth":["ol1"]}}"#);
    editor
        .update(
            || get_root().append(&[list_of(ListType::Number, 1.0, &[item("a")])]),
            discrete(),
        )
        .unwrap();
    let e = editor.clone();
    let html = editor
        .read(move || exported(&e, &top_list().get_first_child().unwrap()).outer_html())
        .unwrap();
    assert_eq!(html, r#"<li value="1" class="item"></li>"#);
}

// upstream: lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode exportDOM > every exported item keeps its value, in the same place, in every list type
#[test]
fn every_exported_item_keeps_its_value_in_every_list_type() {
    let editor = themed(r#"{"list":{"listitem":"item","nested":{"listitem":"holder"}}}"#);
    editor
        .update(
            || {
                let holder = create_list_item_node(None);
                holder.append(&[list_of(ListType::Number, 1.0, &[item("x")])])?;
                get_root().append(&[
                    list_of(ListType::Number, 1.0, &[item("a"), holder, item("b")]),
                    list_of(ListType::Bullet, 1.0, &[item("c"), item("d")]),
                    list_of(ListType::Check, 1.0, &[item("e"), item("f")]),
                ])
            },
            discrete(),
        )
        .unwrap();
    let e = editor.clone();
    let names = editor
        .read(move || {
            get_root()
                .get_children()
                .iter()
                .flat_map(NodeRef::get_children)
                .map(|li| {
                    exported(&e, &li)
                        .attributes()
                        .into_iter()
                        .map(|(name, _)| name)
                        .filter(|n| n == "value" || n == "class")
                        .collect::<Vec<_>>()
                        .join(",")
                })
                .collect::<Vec<_>>()
        })
        .unwrap();
    // As before: `value` first on every item, then the theme classes.
    assert_eq!(names, vec!["value,class"; 7]);
}

// upstream: lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode exportDOM > a live item whose number the browser draws reads li.value 0
#[test]
fn a_live_item_whose_number_the_browser_draws_has_no_value() {
    let editor = editor();
    editor
        .update(
            || get_root().append(&[list_of(ListType::Number, 1.0, &[item("a"), item("b")])]),
            discrete(),
        )
        .unwrap();
    // No `value` attribute, which `li.value` reads as 0.
    assert_eq!(value_attributes(&editor), none(2));
}

// upstream: lexical-list/src/__tests__/unit/ListItemValueAttribute.test.ts::ListItemNode exportDOM > an item after a non-item child writes its value
#[test]
fn an_item_after_a_non_item_child_writes_its_value() {
    // Only reachable with the list transforms skipped (a remote apply): the
    // browser does not count the stray child, so the item says its number.
    let editor = editor();
    editor
        .update(
            || {
                get_root().append(&[list_of(
                    ListType::Number,
                    1.0,
                    &[item("a"), item("b"), item("c")],
                )])
            },
            discrete(),
        )
        .unwrap();
    editor
        .update(
            || {
                let paragraph = create_paragraph_node();
                paragraph.append(&[create_text_node("x")])?;
                top_list()
                    .get_child_at_index(1)
                    .unwrap()
                    .insert_before(&paragraph, true)?;
                Ok(())
            },
            UpdateOptions {
                skip_transforms: true,
                ..discrete()
            },
        )
        .unwrap();
    assert_eq!(
        value_attributes(&editor),
        vec![None, Some("2".to_owned()), None]
    );
}
