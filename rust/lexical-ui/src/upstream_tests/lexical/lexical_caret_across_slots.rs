//! Ports of `packages/lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts`.
//! `TestBlockableDecoratorNode` stands in for upstream's `TestDecoratorNode`
//! made a block with `setIsInline(false)`.

#![cfg(feature = "extension")]

use crate::caret::{
    CaretDirection, CommonAncestorAcrossSlotsResult as R, CommonAncestorResult, PointCaret,
    compare_point_caret_next_across_slots, get_child_caret, get_common_ancestor,
    get_common_ancestor_across_slots, get_sibling_caret, get_text_point_caret,
};
use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::upstream_tests::support::{
    TestBlockableDecoratorNode, TestShadowRootNode, create_test_blockable_decorator_node,
    create_test_shadow_root_node, set_is_inline, update,
};
use crate::{
    LexicalExtension, NodeClass, NodeRef, create_paragraph_node, create_text_node,
    define_extension, get_node_by_key, get_root, set_slot,
};
use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::Rc;

type Keys = Rc<RefCell<HashMap<String, String>>>;

thread_local! {
    static KEYS: Keys = Rc::default();
}

// root -> paragraph "Before"
//      -> host paragraph with slots 'aside' ("Aside"), 'title' ("Title",
//         whose paragraph has slot 'note' ("Note")) and children paragraphs
//         "Body" and "More"
//      -> decorator with slots 'caption' ("Caption") and 'credit' ("Credit")
fn build_editor() -> LexicalEditorWithDispose {
    let editor = build_editor_from_extensions([define_extension(LexicalExtension {
        nodes: vec![
            NodeClass::of::<TestShadowRootNode>(),
            NodeClass::of::<TestBlockableDecoratorNode>(),
        ],
        ..LexicalExtension::<(), (), ()>::new("[caret-across-slots]", ())
    })
    .into()])
    .unwrap();
    update(&editor, || {
        let keys = KEYS.with(Clone::clone);
        let slot_value = |name: &str, text: &str| -> NodeRef {
            let value = create_test_shadow_root_node();
            let text_node = create_text_node(text);
            let paragraph = create_paragraph_node();
            paragraph.append(std::slice::from_ref(&text_node)).unwrap();
            value.append(std::slice::from_ref(&paragraph)).unwrap();
            let mut keys = keys.borrow_mut();
            keys.insert(name.to_owned(), value.get_key().to_owned());
            keys.insert(format!("{name}Paragraph"), paragraph.get_key().to_owned());
            keys.insert(format!("{name}Text"), text_node.get_key().to_owned());
            value
        };
        let paragraph = |name: &str, text: &str| -> NodeRef {
            let text_node = create_text_node(text);
            let paragraph = create_paragraph_node();
            paragraph.append(std::slice::from_ref(&text_node)).unwrap();
            let mut keys = keys.borrow_mut();
            keys.insert(name.to_owned(), paragraph.get_key().to_owned());
            keys.insert(format!("{name}Text"), text_node.get_key().to_owned());
            paragraph
        };
        let host = create_paragraph_node();
        host.append(&[paragraph("body", "Body"), paragraph("more", "More")])?;
        let title = slot_value("title", "Title");
        // A slot nested in a slot value: on the title's paragraph.
        let note = slot_value("note", "Note");
        set_slot(&node("titleParagraph"), "note", &note)?;
        set_slot(&host, "title", &title)?;
        set_slot(&host, "aside", &slot_value("aside", "Aside"))?;
        let decorator = create_test_blockable_decorator_node();
        set_is_inline(&decorator, false);
        set_slot(&decorator, "credit", &slot_value("credit", "Credit"))?;
        set_slot(&decorator, "caption", &slot_value("caption", "Caption"))?;
        get_root().clear()?;
        get_root().append(&[
            paragraph("before", "Before"),
            host.clone(),
            decorator.clone(),
        ])?;
        let mut keys = keys.borrow_mut();
        keys.insert("host".to_owned(), host.get_key().to_owned());
        keys.insert("decorator".to_owned(), decorator.get_key().to_owned());
        Ok(())
    });
    editor
}

/// `$node(name)`.
fn node(name: &str) -> NodeRef {
    if name == "root" {
        return get_root();
    }
    let key = KEYS.with(|k| k.borrow().get(name).cloned()).expect(name);
    get_node_by_key(&key).expect(name)
}

/// `$text(name, offset)`.
fn text(name: &str, offset: usize) -> PointCaret {
    get_text_point_caret(&node(&format!("{name}Text")), CaretDirection::Next, offset).unwrap()
}

fn across(a: &str, b: &str) -> Option<R> {
    get_common_ancestor_across_slots(&node(a), &node(b))
}

/// `returns the CommonAncestorResult shape for $label`.
fn plain_shape(a: &str, b: &str, kind: &str) {
    let editor = build_editor();
    editor
        .read(|| {
            let result = across(a, b).unwrap();
            let expected = get_common_ancestor(&node(a), &node(b)).unwrap();
            match (&result, &expected) {
                (
                    R::Same { common_ancestor },
                    CommonAncestorResult::Same { common_ancestor: e },
                ) => {
                    assert_eq!(kind, "same");
                    assert_eq!(common_ancestor, e);
                }
                (
                    R::Ancestor { common_ancestor },
                    CommonAncestorResult::Ancestor { common_ancestor: e },
                ) => {
                    assert_eq!(kind, "ancestor");
                    assert_eq!(common_ancestor, e);
                }
                (
                    R::Descendant { common_ancestor },
                    CommonAncestorResult::Descendant { common_ancestor: e },
                ) => {
                    assert_eq!(kind, "descendant");
                    assert_eq!(common_ancestor, e);
                }
                (
                    R::Branch {
                        common_ancestor,
                        a,
                        b,
                    },
                    CommonAncestorResult::Branch {
                        common_ancestor: ec,
                        a: ea,
                        b: eb,
                    },
                ) => {
                    assert_eq!(kind, "branch");
                    assert_eq!((common_ancestor, a, b), (ec, ea, eb));
                }
                _ => panic!("{result:?} is not {expected:?}"),
            }
        })
        .unwrap();
}

// upstream: lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns the CommonAncestorResult shape for the same node
#[test]
fn shape_for_the_same_node() {
    plain_shape("bodyText", "bodyText", "same");
}

// upstream: lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns the CommonAncestorResult shape for two children of one parent
#[test]
fn shape_for_two_children_of_one_parent() {
    plain_shape("body", "more", "branch");
}

// upstream: lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns the CommonAncestorResult shape for an element host and its child
#[test]
fn shape_for_an_element_host_and_its_child() {
    plain_shape("host", "bodyText", "ancestor");
}

// upstream: lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns the CommonAncestorResult shape for a child and its element host
#[test]
fn shape_for_a_child_and_its_element_host() {
    plain_shape("bodyText", "host", "descendant");
}

// upstream: lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns slot-ancestor with the slot name for a host and its slot content
#[test]
fn slot_ancestor_for_a_host_and_its_slot_content() {
    let editor = build_editor();
    editor
        .read(|| {
            assert_eq!(
                across("host", "titleText"),
                Some(R::SlotAncestor {
                    common_ancestor: node("host"),
                    b: node("title"),
                    b_slot: "title".to_owned(),
                })
            );
            assert_eq!(
                across("decorator", "caption"),
                Some(R::SlotAncestor {
                    common_ancestor: node("decorator"),
                    b: node("caption"),
                    b_slot: "caption".to_owned(),
                })
            );
        })
        .unwrap();
}

// upstream: lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns plain results for slot content below the common ancestor
#[test]
fn plain_results_for_slot_content_below_the_common_ancestor() {
    let editor = build_editor();
    editor
        .read(|| {
            assert_eq!(
                across("root", "captionText"),
                Some(R::Ancestor {
                    common_ancestor: node("root"),
                })
            );
            assert_eq!(
                across("captionText", "noteText"),
                Some(R::Branch {
                    common_ancestor: node("root"),
                    a: node("decorator"),
                    b: node("host"),
                })
            );
        })
        .unwrap();
}

// upstream: lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > reports the slot crossed last, at the common ancestor
#[test]
fn reports_the_slot_crossed_last() {
    let editor = build_editor();
    editor
        .read(|| {
            assert_eq!(
                across("host", "noteText"),
                Some(R::SlotAncestor {
                    common_ancestor: node("host"),
                    b: node("title"),
                    b_slot: "title".to_owned(),
                })
            );
            assert_eq!(
                across("titleText", "noteText"),
                Some(R::SlotBranch {
                    common_ancestor: node("titleParagraph"),
                    a: node("titleText"),
                    a_slot: None,
                    b: node("note"),
                    b_slot: Some("note".to_owned()),
                })
            );
        })
        .unwrap();
}

// upstream: lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns slot-descendant with the slot name for slot content and its host
#[test]
fn slot_descendant_for_slot_content_and_its_host() {
    let editor = build_editor();
    editor
        .read(|| {
            assert_eq!(
                across("captionText", "decorator"),
                Some(R::SlotDescendant {
                    common_ancestor: node("decorator"),
                    a: node("caption"),
                    a_slot: "caption".to_owned(),
                })
            );
        })
        .unwrap();
}

// upstream: lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns slot-branch for two slots, or a slot and a child, of one host
#[test]
fn slot_branch_for_two_slots_or_a_slot_and_a_child() {
    let editor = build_editor();
    editor
        .read(|| {
            assert_eq!(
                across("asideText", "titleText"),
                Some(R::SlotBranch {
                    common_ancestor: node("host"),
                    a: node("aside"),
                    a_slot: Some("aside".to_owned()),
                    b: node("title"),
                    b_slot: Some("title".to_owned()),
                })
            );
            assert_eq!(
                across("moreText", "asideText"),
                Some(R::SlotBranch {
                    common_ancestor: node("host"),
                    a: node("more"),
                    a_slot: None,
                    b: node("aside"),
                    b_slot: Some("aside".to_owned()),
                })
            );
            assert_eq!(
                across("creditText", "captionText"),
                Some(R::SlotBranch {
                    common_ancestor: node("decorator"),
                    a: node("credit"),
                    a_slot: Some("credit".to_owned()),
                    b: node("caption"),
                    b_slot: Some("caption".to_owned()),
                })
            );
        })
        .unwrap();
}

// upstream: lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns null for nodes with no common ancestor
#[test]
fn null_for_nodes_with_no_common_ancestor() {
    let editor = build_editor();
    update(&editor, || {
        let detached = create_text_node("detached");
        assert_eq!(
            get_common_ancestor_across_slots(&detached, &node("titleText")),
            None
        );
        Ok(())
    });
}

// upstream: lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots result types > keep the argument types
#[test]
fn result_types_keep_the_argument_types() {
    // Upstream checks TypeScript's narrowing; each variant here holds the
    // nodes passed in.
    let editor = build_editor();
    editor
        .read(|| {
            let host = node("host");
            let text = node("titleText");
            let Some(R::SlotAncestor {
                common_ancestor, ..
            }) = get_common_ancestor_across_slots(&host, &text)
            else {
                panic!("expected slot-ancestor");
            };
            assert_eq!(common_ancestor, host);
            let Some(R::SlotDescendant {
                common_ancestor, ..
            }) = get_common_ancestor_across_slots(&text, &host)
            else {
                panic!("expected slot-descendant");
            };
            assert_eq!(common_ancestor, host);
            let Some(R::Same { common_ancestor }) = get_common_ancestor_across_slots(&text, &text)
            else {
                panic!("expected same");
            };
            assert_eq!(common_ancestor, text);
            let Some(R::SlotBranch { a, .. }) =
                get_common_ancestor_across_slots(&text, &node("noteText"))
            else {
                panic!("expected slot-branch");
            };
            assert_eq!(a, text);
        })
        .unwrap();
}

// upstream: lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$comparePointCaretNextAcrossSlots > orders points before a host, in its slots in slot order, in its children, and after it
#[test]
fn orders_points_across_slots() {
    let editor = build_editor();
    editor
        .read(|| {
            let host = node("host");
            let next = CaretDirection::Next;
            let ordered: Vec<(&str, PointCaret)> = vec![
                ("before", text("before", 2)),
                (
                    "aside child caret",
                    get_child_caret(&node("aside"), next).unwrap(),
                ),
                ("aside start", text("aside", 0)),
                ("aside end", text("aside", 5)),
                (
                    "aside sibling caret",
                    get_sibling_caret(&node("aside"), next),
                ),
                ("note", text("note", 1)),
                (
                    "title paragraph child caret",
                    get_child_caret(&node("titleParagraph"), next).unwrap(),
                ),
                ("title", text("title", 1)),
                ("host child caret", get_child_caret(&host, next).unwrap()),
                ("body", text("body", 1)),
                ("more", text("more", 1)),
                ("host sibling caret", get_sibling_caret(&host, next)),
                (
                    "caption child caret",
                    get_child_caret(&node("caption"), next).unwrap(),
                ),
                ("caption", text("caption", 1)),
                (
                    "caption sibling caret",
                    get_sibling_caret(&node("caption"), next),
                ),
                ("credit", text("credit", 1)),
                (
                    "decorator sibling caret",
                    get_sibling_caret(&node("decorator"), next),
                ),
            ];
            for (i, (a_label, a)) in ordered.iter().enumerate() {
                for (j, (b_label, b)) in ordered.iter().enumerate() {
                    assert_eq!(
                        (
                            a_label,
                            b_label,
                            compare_point_caret_next_across_slots(a, b)
                        ),
                        (a_label, b_label, Some(i.cmp(&j))),
                    );
                }
            }
        })
        .unwrap();
}
