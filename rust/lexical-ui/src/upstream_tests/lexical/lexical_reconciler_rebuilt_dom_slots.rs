//! Ports of `packages/lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts`
//! and `LexicalReconcilerRebuiltDOMSlotSources.test.ts`, their model half
//! ([`rebuilt_dom`](super::rebuilt_dom)): what a commit that builds a
//! node's DOM anew destroys, keeps and creates, and the key map it leaves.
//! Where upstream checks that a node keeps its DOM, the reconciler's record
//! for the key stands for the DOM. Upstream's comparison with a fresh
//! render's HTML, the nested editor's rendered HTML and the mounted slot
//! containers are skipped in `rust/parity/skips.json`.

#![cfg(feature = "extension")]

use super::rebuilt_dom::{Changes, Harness, check_map, check_removed, dom_of, has_dom, state_keys};
use crate::upstream_tests::support::{
    TestBlockableDecoratorNode, TestElementNode, TestUpdateDOMTrueHostNode,
    create_test_blockable_decorator_node, create_test_element_node,
    create_test_update_dom_true_host_node, set_toggle, toggle_of, update_with,
};
use crate::{
    EditorReadMode, LexicalError, NodeClass, NodeKey, NodeMutation, NodeRef, create_paragraph_node,
    create_text_node, get_node_by_key, get_root, get_selection, get_slot, remove_slot, set_slot,
};
use std::rc::Rc;

fn setup() -> Harness {
    Harness::new(
        "lexical-reconciler-rebuilt-dom-slots",
        vec![
            NodeClass::of::<TestElementNode>(),
            NodeClass::of::<TestUpdateDOMTrueHostNode>(),
            NodeClass::of::<TestBlockableDecoratorNode>(),
        ],
        &[
            "test_block",
            "test_update_dom_true_host",
            "test_decorator",
            "paragraph",
            "text",
        ],
    )
}

/// `$paragraph(text)`.
fn paragraph(text: &str) -> NodeRef {
    let paragraph = create_paragraph_node();
    paragraph.append(&[create_text_node(text)]).unwrap();
    paragraph
}

fn node(key: &str) -> NodeRef {
    get_node_by_key(key).unwrap()
}

fn key(node: &NodeRef) -> NodeKey {
    node.get_key().to_owned()
}

/// `element.append(...children)`, returning `element`.
fn with(element: NodeRef, children: &[NodeRef]) -> NodeRef {
    element.append(children).unwrap();
    element
}

/// `[value, value's first child]`.
fn subtree(value: &NodeRef) -> Vec<NodeKey> {
    vec![key(value), key(&value.get_first_child().unwrap())]
}

fn toggle(host: &str) {
    set_toggle(&node(host), 1);
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: slots of a node whose DOM is built anew > a slot moved from a removed child to its rebuilt ancestor keeps its new live container
#[test]
fn a_slot_moved_from_a_removed_child_to_its_rebuilt_ancestor_keeps_its_new_live_container() {
    let h = setup();
    let [host, source, slot] = update_with(&h.editor, || {
        let host = create_test_update_dom_true_host_node();
        let source = create_test_element_node();
        let value = paragraph("moved slot");
        set_slot(&source, "title", &value)?;
        host.append(std::slice::from_ref(&source))?;
        get_root().append(std::slice::from_ref(&host))?;
        Ok([key(&host), key(&source), key(&value)])
    });
    let previous_slot_dom = dom_of(&h.editor, &slot).unwrap();
    let changes = h.update(move || {
        toggle(&host);
        let source = node(&source);
        set_slot(&node(&host), "title", &get_slot(&source, "title").unwrap())?;
        source.remove(false)
    });
    assert!(Rc::ptr_eq(
        &dom_of(&h.editor, &slot).unwrap(),
        &previous_slot_dom
    ));
    assert_eq!(changes.get(&slot), Some(NodeMutation::Updated));
    check_map(&h.editor);
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: slots of a node whose DOM is built anew > a remove of a slot on a host whose updateDOM returns true destroys the previous slot subtree
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: slots of a node whose DOM is built anew > a replace of a slot on a host whose updateDOM returns true destroys the previous slot subtree
#[test]
fn a_remove_or_replace_of_a_slot_on_a_host_whose_update_dom_returns_true_destroys_the_previous_slot_subtree()
 {
    for replace in [false, true] {
        let h = setup();
        let (host, removed) = update_with(&h.editor, || {
            let host = create_test_update_dom_true_host_node();
            let value = paragraph("old slot");
            host.append(&[paragraph("body")])?;
            set_slot(&host, "title", &value)?;
            get_root().append(std::slice::from_ref(&host))?;
            Ok((key(&host), subtree(&value)))
        });
        let changes = h.update(move || {
            toggle(&host);
            if replace {
                set_slot(&node(&host), "title", &paragraph("new slot"))?;
            } else {
                remove_slot(&node(&host), "title")?;
            }
            Ok(())
        });
        check_removed(&h.editor, &changes, &removed);
        check_map(&h.editor);
    }
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: slots of a node whose DOM is built anew > a slot removed from a kept element below a rebuilt ancestor is destroyed
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: slots of a node whose DOM is built anew > a slot removed from a kept decorator below a rebuilt ancestor is destroyed
#[test]
fn a_slot_removed_from_a_kept_element_or_decorator_below_a_rebuilt_ancestor_is_destroyed() {
    for decorator in [false, true] {
        let h = setup();
        let (host, child, removed) = update_with(&h.editor, move || {
            let host = create_test_update_dom_true_host_node();
            let child = if decorator {
                create_test_blockable_decorator_node()
            } else {
                with(create_test_element_node(), &[paragraph("body")])
            };
            let value = paragraph("old slot");
            set_slot(&child, "title", &value)?;
            host.append(std::slice::from_ref(&child))?;
            get_root().append(std::slice::from_ref(&host))?;
            Ok((key(&host), key(&child), subtree(&value)))
        });
        let changes = h.update(move || {
            toggle(&host);
            remove_slot(&node(&child), "title")?;
            Ok(())
        });
        check_removed(&h.editor, &changes, &removed);
        check_map(&h.editor);
    }
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > inverting two rebuilt ancestors cleans both old child lists without destroying either survivor
#[test]
fn inverting_two_rebuilt_ancestors_cleans_both_old_child_lists_without_destroying_either_survivor()
{
    let h = setup();
    let (outer, inner, removed) = update_with(&h.editor, || {
        let outer = create_test_update_dom_true_host_node();
        let inner = create_test_update_dom_true_host_node();
        let outer_gone = paragraph("outer gone");
        let inner_gone = paragraph("inner gone");
        let removed = [subtree(&outer_gone), subtree(&inner_gone)].concat();
        inner.append(&[inner_gone])?;
        outer.append(&[inner.clone(), paragraph("kept"), outer_gone])?;
        get_root().append(std::slice::from_ref(&outer))?;
        Ok((key(&outer), key(&inner), removed))
    });
    let changes = h.update({
        let (outer, inner, removed) = (outer.clone(), inner.clone(), removed.clone());
        move || {
            toggle(&outer);
            toggle(&inner);
            get_root().append(&[node(&inner)])?;
            node(&inner).append(&[node(&outer)])?;
            node(&removed[0]).remove(false)?;
            node(&removed[2]).remove(false)
        }
    });
    check_removed(&h.editor, &changes, &removed);
    for key in [&outer, &inner] {
        assert_eq!(changes.get(key), Some(NodeMutation::Updated));
        assert_eq!(changes.deliveries(key), 1);
    }
    check_map(&h.editor);
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > cleanup also applies to ordinary children of a host with an unchanged slot
#[test]
fn cleanup_also_applies_to_ordinary_children_of_a_host_with_an_unchanged_slot() {
    let h = setup();
    let (host, child, slot, removed) = update_with(&h.editor, || {
        let host = create_test_update_dom_true_host_node();
        let child = paragraph("remove");
        let value = paragraph("kept slot");
        set_slot(&host, "title", &value)?;
        host.append(&[paragraph("kept"), child.clone()])?;
        get_root().append(std::slice::from_ref(&host))?;
        Ok((key(&host), key(&child), key(&value), subtree(&child)))
    });
    let slot_dom = dom_of(&h.editor, &slot).unwrap();
    let changes = h.update(move || {
        toggle(&host);
        node(&child).remove(false)
    });
    check_removed(&h.editor, &changes, &removed);
    assert!(Rc::ptr_eq(&dom_of(&h.editor, &slot).unwrap(), &slot_dom));
    assert_ne!(changes.get(&slot), Some(NodeMutation::Destroyed));
    check_map(&h.editor);
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > removing a subtree below 1 levels of re-creation preserves every survivor and delivers one destruction
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > removing a subtree below 5 levels of re-creation preserves every survivor and delivers one destruction
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > removing a subtree below 30 levels of re-creation preserves every survivor and delivers one destruction
#[test]
fn removing_a_subtree_below_levels_of_re_creation_preserves_every_survivor_and_delivers_one_destruction()
 {
    for depth in [1, 5, 30] {
        let h = setup();
        let (host, removed_root, kept_text) = update_with(&h.editor, move || {
            let host = create_test_update_dom_true_host_node();
            let mut parent = host.clone();
            for _ in 0..depth {
                let next = create_test_element_node();
                parent.append(std::slice::from_ref(&next))?;
                parent = next;
            }
            let kept = paragraph("keep");
            let gone = with(create_test_element_node(), &[paragraph("gone")]);
            set_slot(&gone, "alsoGone", &paragraph("slot gone"))?;
            let kept_text = kept.get_first_child().unwrap();
            parent.append(&[kept, gone.clone()])?;
            get_root().append(std::slice::from_ref(&host))?;
            kept_text.select(Some(2), Some(2))?;
            Ok((key(&host), key(&gone), key(&kept_text)))
        });
        let previous = state_keys(&h.editor);
        let changes = h.update(move || {
            toggle(&host);
            node(&removed_root).remove(false)
        });
        let next = state_keys(&h.editor);
        let (survivors, removed): (Vec<NodeKey>, Vec<NodeKey>) =
            previous.into_iter().partition(|key| next.contains(key));
        check_removed(&h.editor, &changes, &removed);
        for key in &survivors {
            assert_ne!(changes.get(key), Some(NodeMutation::Destroyed), "{key}");
        }
        let selected = h
            .editor
            .read_with_mode(EditorReadMode::Latest, || {
                key(&get_selection().unwrap().get_nodes().unwrap()[0])
            })
            .unwrap();
        assert_eq!(selected, kept_text);
        check_map(&h.editor);
    }
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > a kept child moves before a rebuilt host while its grandchild is removed
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > a kept child moves after a rebuilt host while its grandchild is removed
#[test]
fn a_kept_child_moves_before_or_after_a_rebuilt_host_while_its_grandchild_is_removed() {
    for before in [true, false] {
        let h = setup();
        let (host, moved, removed) = update_with(&h.editor, || {
            let host = create_test_update_dom_true_host_node();
            let moved = with(
                create_test_element_node(),
                &[paragraph("kept"), paragraph("gone")],
            );
            let removed = subtree(&moved.get_last_child().unwrap());
            host.append(std::slice::from_ref(&moved))?;
            get_root().append(&[host.clone(), paragraph("tail")])?;
            Ok((key(&host), key(&moved), removed))
        });
        let changes = h.update({
            let (moved, removed) = (moved.clone(), removed.clone());
            move || {
                toggle(&host);
                node(&removed[0]).remove(false)?;
                if before {
                    node(&host).insert_before(&node(&moved), true)?;
                } else {
                    node(&host).insert_after(&node(&moved), true)?;
                }
                Ok(())
            }
        });
        check_removed(&h.editor, &changes, &removed);
        assert_eq!(changes.get(&moved), Some(NodeMutation::Updated));
        check_map(&h.editor);
    }
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > a slot value moves before its old host while both hosts are rebuilt and one grandchild leaves
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > a slot value moves after its old host while both hosts are rebuilt and one grandchild leaves
#[test]
fn a_slot_value_moves_before_or_after_its_old_host_while_both_hosts_are_rebuilt_and_one_grandchild_leaves()
 {
    for before in [true, false] {
        let h = setup();
        let (source, target, value, removed) = update_with(&h.editor, move || {
            let source = create_test_update_dom_true_host_node();
            let target = create_test_update_dom_true_host_node();
            let value = with(
                create_test_element_node(),
                &[paragraph("kept"), paragraph("gone")],
            );
            let removed = subtree(&value.get_last_child().unwrap());
            set_slot(&source, "title", &value)?;
            if before {
                get_root().append(&[target.clone(), source.clone()])?;
            } else {
                get_root().append(&[source.clone(), target.clone()])?;
            }
            Ok((key(&source), key(&target), key(&value), removed))
        });
        let value_dom = dom_of(&h.editor, &value).unwrap();
        let changes = h.update({
            let removed = removed.clone();
            move || {
                toggle(&source);
                toggle(&target);
                node(&removed[0]).remove(false)?;
                let value = get_slot(&node(&source), "title").unwrap();
                set_slot(&node(&target), "title", &value)?;
                Ok(())
            }
        });
        check_removed(&h.editor, &changes, &removed);
        assert!(Rc::ptr_eq(&dom_of(&h.editor, &value).unwrap(), &value_dom));
        assert_eq!(changes.get(&value), Some(NodeMutation::Updated));
        check_map(&h.editor);
    }
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > an element moves into a rebuilt subtree from a parent rendered before it
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > an element moves into a rebuilt subtree from a parent rendered after it
#[test]
fn an_element_moves_into_a_rebuilt_subtree_from_a_parent_rendered_before_or_after_it() {
    for before in [true, false] {
        let h = setup();
        let (source, target, moved, removed) = update_with(&h.editor, move || {
            let source = create_test_element_node();
            let target = create_test_update_dom_true_host_node();
            let moved = with(
                create_test_element_node(),
                &[paragraph("kept"), paragraph("gone")],
            );
            let removed = subtree(&moved.get_last_child().unwrap());
            source.append(&[moved.clone(), paragraph("source tail")])?;
            target.append(&[paragraph("target child")])?;
            if before {
                get_root().append(&[source.clone(), target.clone()])?;
            } else {
                get_root().append(&[target.clone(), source.clone()])?;
            }
            Ok((key(&source), key(&target), key(&moved), removed))
        });
        let moved_dom = dom_of(&h.editor, &moved).unwrap();
        let changes = h.update({
            let (moved, removed) = (moved.clone(), removed.clone());
            move || {
                toggle(&target);
                node(&removed[0]).remove(false)?;
                node(&target).append(&[node(&moved)])
            }
        });
        check_removed(&h.editor, &changes, &removed);
        assert!(Rc::ptr_eq(&dom_of(&h.editor, &moved).unwrap(), &moved_dom));
        assert_eq!(changes.get(&moved), Some(NodeMutation::Updated));
        assert!(has_dom(&h.editor, &source));
        check_map(&h.editor);
    }
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > a kept decorator keeps its value and a removed decorator clears pending decorators
#[test]
fn a_kept_decorator_keeps_its_value_and_a_removed_decorator_clears_pending_decorators() {
    let h = setup();
    let [host, kept, gone] = update_with(&h.editor, || {
        let host = create_test_update_dom_true_host_node();
        let kept = create_test_blockable_decorator_node();
        let gone = create_test_blockable_decorator_node();
        host.append(&[kept.clone(), gone.clone()])?;
        get_root().append(std::slice::from_ref(&host))?;
        Ok([key(&host), key(&kept), key(&gone)])
    });
    let text = |editor: &crate::Editor, key: &str| {
        editor
            .get_decorators()
            .get(key)
            .and_then(|value| value.downcast_ref::<&str>().copied())
    };
    let value = text(&h.editor, &kept);
    assert_eq!(value, Some("Hello world"));
    let changes = h.update({
        let gone = gone.clone();
        move || {
            toggle(&host);
            node(&gone).remove(false)
        }
    });
    check_removed(&h.editor, &changes, std::slice::from_ref(&gone));
    assert_eq!(text(&h.editor, &kept), value);
    assert!(h.editor.get_decorators().get(&gone).is_none());
    assert!(h.editor.0.pending_decorators.borrow().is_none());
    assert_eq!(changes.get(&kept), Some(NodeMutation::Created));
    check_map(&h.editor);
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > new keys get created, unchanged rebuilt children retain the pre-existing created notification
#[test]
fn new_keys_get_created_unchanged_rebuilt_children_retain_the_pre_existing_created_notification() {
    let h = setup();
    let [host, kept] = update_with(&h.editor, || {
        let host = create_test_update_dom_true_host_node();
        let kept = paragraph("kept");
        host.append(std::slice::from_ref(&kept))?;
        get_root().append(std::slice::from_ref(&host))?;
        Ok([key(&host), key(&kept)])
    });
    let added = Rc::new(std::cell::RefCell::new(String::new()));
    let changes = h.update({
        let (host, added) = (host.clone(), added.clone());
        move || {
            toggle(&host);
            let paragraph = paragraph("added");
            *added.borrow_mut() = key(&paragraph);
            node(&host).append(&[paragraph])
        }
    });
    assert_eq!(changes.get(&added.borrow()), Some(NodeMutation::Created));
    assert_eq!(changes.get(&kept), Some(NodeMutation::Created));
    assert_eq!(changes.get(&host), Some(NodeMutation::Updated));
    assert!(changes.each_delivered_once());
    check_map(&h.editor);
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > setEditorState with shared keys and a removed child cleans the previous map
#[test]
fn set_editor_state_with_shared_keys_and_a_removed_child_cleans_the_previous_map() {
    let h = setup();
    let (host, removed) = update_with(&h.editor, || {
        let host = create_test_update_dom_true_host_node();
        let gone = paragraph("gone");
        host.append(&[paragraph("kept"), gone.clone()])?;
        get_root().append(std::slice::from_ref(&host))?;
        Ok((key(&host), subtree(&gone)))
    });
    let other = setup();
    other
        .editor
        .set_editor_state(
            &h.editor.get_editor_state().clone_with_selection(Some(None)),
            None,
        )
        .unwrap();
    other.update({
        let removed = removed.clone();
        move || {
            toggle(&host);
            node(&removed[0]).remove(false)
        }
    });
    h.editor
        .set_editor_state(
            &other
                .editor
                .get_editor_state()
                .clone_with_selection(Some(None)),
            None,
        )
        .unwrap();
    for key in &removed {
        assert!(!has_dom(&h.editor, key), "{key}");
    }
    check_map(&h.editor);
    // JSON has fresh keys; the old tree is wholly destroyed, not shared.
    let json = crate::json::stringify(&h.editor.get_editor_state().to_json(false)).unwrap();
    let parsed = h.editor.parse_editor_state(&json).unwrap();
    h.editor.set_editor_state(&parsed, None).unwrap();
    check_map(&h.editor);
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > a transform removes children from several re-created hosts in one commit
#[test]
fn a_transform_removes_children_from_several_re_created_hosts_in_one_commit() {
    let h = setup();
    let (hosts, removed) = update_with(&h.editor, || {
        let mut hosts = Vec::new();
        let mut removed = Vec::new();
        for _ in 0..8 {
            let host = create_test_update_dom_true_host_node();
            let gone = paragraph("gone");
            hosts.push(key(&host));
            removed.extend(subtree(&gone));
            host.append(&[paragraph("kept"), gone])?;
            get_root().append(&[host])?;
        }
        Ok((hosts, removed))
    });
    let unregister = h
        .editor
        .register_node_transform("test_update_dom_true_host", |host| {
            if toggle_of(host) == 1 && host.get_children_size() == 2 {
                host.get_last_child().unwrap().remove(false)?;
            }
            Ok::<(), LexicalError>(())
        });
    let changes = h.update(move || {
        for host in &hosts {
            toggle(host);
        }
        Ok(())
    });
    unregister();
    check_removed(&h.editor, &changes, &removed);
    check_map(&h.editor);
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > rebuilding 10,000 items makes a linear number of previous-map lookups
#[test]
fn rebuilding_10000_items_leaves_a_clean_map() {
    // Upstream counts the previous node map's lookups; Rust can't spy on
    // the map, so this checks the result of the same commit.
    let h = setup();
    let (host, removed) = update_with(&h.editor, || {
        let host = create_test_update_dom_true_host_node();
        for i in 0..10_000 {
            host.append(&[paragraph(&i.to_string())])?;
        }
        let removed = subtree(&host.get_last_child().unwrap());
        get_root().append(std::slice::from_ref(&host))?;
        Ok((key(&host), removed))
    });
    let changes = h.update({
        let removed = removed.clone();
        move || {
            toggle(&host);
            node(&removed[0]).remove(false)
        }
    });
    check_removed(&h.editor, &changes, &removed);
    assert_eq!(
        h.editor.0.key_to_dom_map.borrow().len(),
        state_keys(&h.editor).len()
    );
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlotSources.test.ts::removing the sole child of a rebuilt host destroys its subtree
#[test]
fn removing_the_sole_child_of_a_rebuilt_host_destroys_its_subtree() {
    let h = setup();
    let (host, removed) = update_with(&h.editor, || {
        let host = create_test_update_dom_true_host_node();
        let value = paragraph("sole child");
        host.append(std::slice::from_ref(&value))?;
        get_root().append(std::slice::from_ref(&host))?;
        Ok((key(&host), subtree(&value)))
    });
    let changes: Changes = h.update({
        let removed = removed.clone();
        move || {
            toggle(&host);
            node(&removed[0]).remove(false)
        }
    });
    for key in &removed {
        assert!(!has_dom(&h.editor, key), "{key}");
        assert_eq!(changes.get(key), Some(NodeMutation::Destroyed), "{key}");
    }
    assert!(changes.each_delivered_once());
    check_map(&h.editor);
}
