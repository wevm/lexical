//! Ports of `packages/lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts`,
//! its model half ([`rebuilt_dom`](super::rebuilt_dom)). Upstream's
//! comparison with a fresh render's HTML is not ported.

#![cfg(feature = "extension")]

use super::rebuilt_dom::{Changes, Harness, check_map, dom_of, state_keys};
use crate::upstream_tests::support::{
    TestBlockableDecoratorNode, TestElementNode, TestUpdateDOMTrueHostNode,
    create_test_blockable_decorator_node, create_test_element_node,
    create_test_update_dom_true_host_node, set_is_inline, update_with,
};
use crate::{
    Editor, LexicalError, NodeClass, NodeKey, NodeMutation, NodeRef, create_paragraph_node,
    create_text_node, get_node_by_key, get_root, remove_slot, set_slot,
};
use std::cell::Cell;
use std::rc::Rc;

fn setup() -> Harness {
    Harness::new(
        "lexical-reconciler-rebuilt-dom-decorators",
        vec![
            NodeClass::of::<TestBlockableDecoratorNode>(),
            NodeClass::of::<TestElementNode>(),
            NodeClass::of::<TestUpdateDOMTrueHostNode>(),
        ],
        &[
            "test_decorator",
            "test_block",
            "test_update_dom_true_host",
            "paragraph",
            "text",
        ],
    )
}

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

/// `checkCommit(editor, root, previousKeys, changes)`.
fn check_commit(editor: &Editor, previous_keys: &[NodeKey], changes: &Changes) {
    let next = state_keys(editor);
    for key in previous_keys {
        if next.contains(key) {
            assert_ne!(
                changes.get(key),
                Some(NodeMutation::Destroyed),
                "surviving {key}"
            );
        } else {
            assert_eq!(
                changes.get(key),
                Some(NodeMutation::Destroyed),
                "removed {key}"
            );
            assert_eq!(changes.deliveries(key), 1);
        }
    }
    for key in &next {
        if !previous_keys.contains(key) {
            assert_eq!(changes.get(key), Some(NodeMutation::Created), "new {key}");
        }
    }
    assert!(changes.each_delivered_once());
    check_map(editor);
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::a decorator whose own updateDOM returns true cleans a remove of its slot
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::a decorator whose own updateDOM returns true cleans a replace of its slot
#[test]
fn a_decorator_whose_own_update_dom_returns_true_cleans_a_remove_or_replace_of_its_slot() {
    for replace in [false, true] {
        let h = setup();
        let [host, value, text] = update_with(&h.editor, || {
            let host = create_test_blockable_decorator_node();
            let value = paragraph("old");
            set_slot(&host, "title", &value)?;
            get_root().append(&[host.clone(), create_paragraph_node()])?;
            Ok([
                key(&host),
                key(&value),
                key(&value.get_first_child().unwrap()),
            ])
        });
        let previous_keys = state_keys(&h.editor);
        let old_host_dom = dom_of(&h.editor, &host).unwrap();
        let changes = h.update({
            let host = host.clone();
            move || {
                let host = node(&host);
                // changes span to div: updateDOM returns true
                set_is_inline(&host, false);
                if replace {
                    set_slot(&host, "title", &paragraph("new"))?;
                } else {
                    remove_slot(&host, "title")?;
                }
                Ok(())
            }
        });
        assert!(!Rc::ptr_eq(
            &dom_of(&h.editor, &host).unwrap(),
            &old_host_dom
        ));
        for key in [&value, &text] {
            assert!(dom_of(&h.editor, key).is_none(), "{key}");
            assert_eq!(changes.get(key), Some(NodeMutation::Destroyed), "{key}");
        }
        assert_eq!(changes.get(&host), Some(NodeMutation::Updated));
        assert!(h.editor.get_decorators().get(&host).is_some());
        assert!(h.editor.0.pending_decorators.borrow().is_none());
        check_commit(&h.editor, &previous_keys, &changes);
    }
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::re-registering transforms dirties existing hosts and cleans their removed children
#[test]
fn re_registering_transforms_dirties_existing_hosts_and_cleans_their_removed_children() {
    // Upstream registers the transform on a subclass with the host's type,
    // as a module reload makes; Rust registers transforms by type.
    let h = setup();
    let host = update_with(&h.editor, || {
        let host = create_test_update_dom_true_host_node();
        host.append(&[paragraph("kept"), paragraph("first removed")])?;
        get_root().append(std::slice::from_ref(&host))?;
        Ok(key(&host))
    });
    for pass in 0..2 {
        let previous_keys = state_keys(&h.editor);
        let unregister = h
            .editor
            .register_node_transform("test_update_dom_true_host", |host| {
                if host.get_children_size() > 1 {
                    host.get_last_child().unwrap().remove(false)?;
                }
                Ok::<(), LexicalError>(())
            });
        // Flush the pending update scheduled by transform registration.
        let changes = h.update(|| Ok(()));
        unregister();
        check_commit(&h.editor, &previous_keys, &changes);
        if pass == 0 {
            let host = host.clone();
            h.update(move || node(&host).append(&[paragraph("second removed")]));
        }
    }
}

/// `random(n)` of the seeded generator upstream's forests use.
fn generator(seed: u32) -> impl Fn(u32) -> usize {
    let state = Cell::new(seed);
    move |n| {
        state.set(
            state
                .get()
                .wrapping_mul(1_664_525)
                .wrapping_add(1_013_904_223),
        );
        (state.get() % n) as usize
    }
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 1
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 2
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 3
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 4
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 5
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 6
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 7
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 8
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 9
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 10
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 11
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 12
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 13
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 14
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 15
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 16
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 17
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 18
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 19
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 20
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 21
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 22
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 23
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 24
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 25
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 26
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 27
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 28
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 29
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 30
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 31
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 32
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 33
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 34
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 35
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 36
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 37
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 38
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 39
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 40
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 41
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 42
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 43
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 44
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 45
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 46
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 47
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 48
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 49
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 50
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 51
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 52
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 53
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 54
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 55
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 56
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 57
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 58
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 59
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 60
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 61
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 62
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 63
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 64
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 65
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 66
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 67
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 68
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 69
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 70
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 71
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 72
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 73
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 74
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 75
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 76
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 77
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 78
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 79
// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 80
#[test]
fn shared_key_forest_reshuffle() {
    // Two different forests with shared keys: removed ancestors with
    // surviving descendants, ancestor inversions, moves in both render
    // orders, several rebuilds, and nodes moved while their old ancestor
    // renders.
    for seed in 1..=80 {
        let random = Rc::new(generator(seed));
        let h = setup();
        let keys = update_with(&h.editor, {
            let random = random.clone();
            move || {
                let mut nodes: Vec<NodeRef> = Vec::new();
                for i in 0..24u32 {
                    let node = if random(3) == 0 {
                        create_test_update_dom_true_host_node()
                    } else {
                        create_test_element_node()
                    };
                    node.append(&[paragraph(&format!("item {i}"))])?;
                    let parent = random(i + 1);
                    if parent == i as usize {
                        get_root().append(std::slice::from_ref(&node))?;
                    } else {
                        nodes[parent].append(std::slice::from_ref(&node))?;
                    }
                    nodes.push(node);
                }
                Ok(nodes.iter().map(key).collect::<Vec<_>>())
            }
        });
        let previous_keys = state_keys(&h.editor);
        let changes = h.update(move || {
            let mut nodes: Vec<NodeRef> = keys
                .iter()
                .filter(|_| random(5) != 0)
                .map(|key| node(key))
                .collect();
            // Release all old parent links before building the new acyclic
            // tree.
            for node in &nodes {
                node.clear()?;
            }
            get_root().clear()?;
            for i in (1..nodes.len()).rev() {
                let j = random(i as u32 + 1);
                nodes.swap(i, j);
            }
            for (i, node) in nodes.iter().enumerate() {
                node.append(&[paragraph(&format!("next {i}"))])?;
                let parent = random(i as u32 + 1);
                if parent == i {
                    get_root().append(std::slice::from_ref(node))?;
                } else {
                    nodes[parent].append(std::slice::from_ref(node))?;
                }
            }
            Ok(())
        });
        check_commit(&h.editor, &previous_keys, &changes);
    }
}
