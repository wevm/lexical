//! Ports of `packages/lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMChildren.test.ts`,
//! its model half ([`rebuilt_dom`](super::rebuilt_dom)): a child removed
//! under a node whose DOM is built anew leaves the key map and reports
//! destroyed, and the children that stay don't. Upstream's comparison with
//! a fresh render's HTML is not ported.

#![cfg(feature = "extension")]

use super::rebuilt_dom::{Changes, Harness, check_map, has_dom, stale_keys};
use crate::nodes::line_break::create_line_break_node;
use crate::upstream_tests::support::{
    TestBlockableDecoratorNode, TestElementNode, TestUpdateDOMTrueHostNode,
    create_test_blockable_decorator_node, create_test_element_node,
    create_test_update_dom_true_host_node, set_toggle, update_with,
};
use crate::{
    Editor, NodeClass, NodeKey, NodeMutation, NodeRef, create_paragraph_node, create_text_node,
    get_node_by_key, get_root,
};

const LISTEN: &[&str] = &[
    "paragraph",
    "text",
    "linebreak",
    "test_block",
    "test_update_dom_true_host",
    "test_decorator",
];

fn harness() -> Harness {
    Harness::new(
        "lexical-reconciler-rebuilt-dom-children",
        vec![
            NodeClass::of::<TestElementNode>(),
            NodeClass::of::<TestUpdateDOMTrueHostNode>(),
            NodeClass::of::<TestBlockableDecoratorNode>(),
        ],
        LISTEN,
    )
}

fn paragraph(text: &str) -> NodeRef {
    let paragraph = create_paragraph_node();
    paragraph.append(&[create_text_node(text)]).unwrap();
    paragraph
}

/// `$getRoot().clear().append(...nodes)`.
fn replace_root(nodes: &[NodeRef]) -> Result<(), crate::LexicalError> {
    get_root().clear()?;
    get_root().append(nodes)
}

fn node(key: &str) -> NodeRef {
    get_node_by_key(key).unwrap()
}

/// `expectCleanCommit(editor, root, mutations, removed, kept)`.
fn expect_clean_commit(editor: &Editor, changes: &Changes, removed: &[NodeKey], kept: &[NodeKey]) {
    assert_eq!(stale_keys(editor), Vec::<NodeKey>::new());
    for key in removed {
        assert!(!has_dom(editor, key), "{key} left the DOM map");
        assert_eq!(changes.get(key), Some(NodeMutation::Destroyed), "{key}");
    }
    for key in kept {
        assert!(has_dom(editor, key), "{key} kept its DOM");
        assert_ne!(changes.get(key), Some(NodeMutation::Destroyed), "{key}");
    }
    assert!(!changes.has_conflict());
    check_map(editor);
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMChildren.test.ts::LexicalReconciler: children of a node whose DOM is built anew > a child removed from an element whose updateDOM returns true
#[test]
fn a_child_removed_from_an_element_whose_update_dom_returns_true() {
    let h = harness();
    let [host, a, b, b_text] = update_with(&h.editor, || {
        let host = create_test_update_dom_true_host_node();
        let a = paragraph("a");
        let b = paragraph("b");
        let keys = [&host, &a, &b, &b.get_first_child().unwrap()].map(|n| n.get_key().to_owned());
        host.append(&[a, b])?;
        replace_root(&[host])?;
        Ok(keys)
    });
    let changes = h.update({
        let (host, b) = (host.clone(), b.clone());
        move || {
            set_toggle(&node(&host), 1);
            node(&b).remove(false)
        }
    });
    expect_clean_commit(&h.editor, &changes, &[b, b_text], &[host, a]);
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMChildren.test.ts::LexicalReconciler: children of a node whose DOM is built anew > a grandchild removed under a kept child of an element whose updateDOM returns true
#[test]
fn a_grandchild_removed_under_a_kept_child_of_an_element_whose_update_dom_returns_true() {
    let h = harness();
    let [host, p, a, br, b] = update_with(&h.editor, || {
        let host = create_test_update_dom_true_host_node();
        let bold = create_text_node("b");
        bold.toggle_format("bold");
        let p = create_paragraph_node();
        p.append(&[create_text_node("a"), create_line_break_node(), bold])?;
        let children = p.get_children();
        let keys =
            [&host, &p, &children[0], &children[1], &children[2]].map(|n| n.get_key().to_owned());
        host.append(&[p])?;
        replace_root(&[host])?;
        Ok(keys)
    });
    let changes = h.update({
        let (host, br, b) = (host.clone(), br.clone(), b.clone());
        move || {
            set_toggle(&node(&host), 1);
            node(&br).remove(false)?;
            node(&b).remove(false)
        }
    });
    expect_clean_commit(&h.editor, &changes, &[br, b], &[host, p, a]);
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMChildren.test.ts::LexicalReconciler: children of a node whose DOM is built anew > a child moved out of an element whose updateDOM returns true stays
#[test]
fn a_child_moved_out_of_an_element_whose_update_dom_returns_true_stays() {
    let h = harness();
    let [host, a, b, b_text] = update_with(&h.editor, || {
        let host = create_test_update_dom_true_host_node();
        let a = paragraph("a");
        let b = paragraph("b");
        let keys = [&host, &a, &b, &b.get_first_child().unwrap()].map(|n| n.get_key().to_owned());
        host.append(&[a, b])?;
        replace_root(&[host, create_paragraph_node()])?;
        Ok(keys)
    });
    let changes = h.update({
        let (host, b) = (host.clone(), b.clone());
        move || {
            set_toggle(&node(&host), 1);
            get_root().append(&[node(&b)])?;
            Ok(())
        }
    });
    expect_clean_commit(&h.editor, &changes, &[], &[host, a, b, b_text]);
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMChildren.test.ts::LexicalReconciler: children of a node whose DOM is built anew > a decorator removed from an element whose updateDOM returns true
#[test]
fn a_decorator_removed_from_an_element_whose_update_dom_returns_true() {
    let h = harness();
    let [host, p, decorator] = update_with(&h.editor, || {
        let host = create_test_update_dom_true_host_node();
        let decorator = create_test_blockable_decorator_node();
        let p = create_paragraph_node();
        p.append(&[create_text_node("a"), decorator.clone()])?;
        let keys = [&host, &p, &decorator].map(|n| n.get_key().to_owned());
        host.append(&[p])?;
        replace_root(&[host])?;
        Ok(keys)
    });
    let changes = h.update({
        let (host, decorator) = (host.clone(), decorator.clone());
        move || {
            set_toggle(&node(&host), 1);
            node(&decorator).remove(false)
        }
    });
    expect_clean_commit(
        &h.editor,
        &changes,
        std::slice::from_ref(&decorator),
        &[host, p],
    );
    assert!(h.editor.get_decorators().get(&decorator).is_none());
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMChildren.test.ts::LexicalReconciler: children of a node whose DOM is built anew > a node moved out of a parent's only child into its place, with a child removed
#[test]
fn a_node_moved_out_of_a_parents_only_child_into_its_place_with_a_child_removed() {
    let h = harness();
    let [inner, x, y, y_text, outer, wrapper, parent] = update_with(&h.editor, || {
        let inner = create_test_element_node();
        inner.append(&[paragraph("x"), paragraph("y")])?;
        let wrapper = create_test_element_node();
        wrapper.append(std::slice::from_ref(&inner))?;
        let outer = create_test_element_node();
        outer.append(std::slice::from_ref(&wrapper))?;
        let parent = create_test_element_node();
        parent.append(std::slice::from_ref(&outer))?;
        let x = inner.get_first_child().unwrap();
        let y = inner.get_last_child().unwrap();
        let y_text = y.get_first_child().unwrap();
        let keys =
            [&inner, &x, &y, &y_text, &outer, &wrapper, &parent].map(|n| n.get_key().to_owned());
        replace_root(&[parent, paragraph("tail")])?;
        Ok(keys)
    });
    let changes = h.update({
        let (y, parent, inner, outer) = (y.clone(), parent.clone(), inner.clone(), outer.clone());
        move || {
            node(&y).remove(false)?;
            node(&parent).append(&[node(&inner)])?;
            node(&outer).remove(false)
        }
    });
    expect_clean_commit(
        &h.editor,
        &changes,
        &[y, y_text, outer, wrapper],
        &[parent, inner, x],
    );
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMChildren.test.ts::LexicalReconciler: children of a node whose DOM is built anew > the DOM map does not grow when such updates repeat
#[test]
fn the_dom_map_does_not_grow_when_such_updates_repeat() {
    let h = harness();
    for _ in 0..50 {
        let [host, b] = update_with(&h.editor, || {
            let host = create_test_update_dom_true_host_node();
            let b = paragraph("b");
            let keys = [&host, &b].map(|n| n.get_key().to_owned());
            host.append(&[paragraph("a"), b])?;
            replace_root(&[host])?;
            Ok(keys)
        });
        h.update(move || {
            set_toggle(&node(&host), 1);
            node(&b).remove(false)
        });
    }
    assert_eq!(stale_keys(&h.editor), Vec::<NodeKey>::new());
    // root, the host, its kept paragraph and that paragraph's text
    assert_eq!(h.editor.0.key_to_dom_map.borrow().len(), 4);
}

// upstream: lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMChildren.test.ts::LexicalReconciler: children of a node whose DOM is built anew > the DOM map is cleaned also when no mutation listener is registered
#[test]
fn the_dom_map_is_cleaned_also_when_no_mutation_listener_is_registered() {
    let h = Harness::new(
        "lexical-reconciler-rebuilt-dom-children-no-listeners",
        vec![NodeClass::of::<TestUpdateDOMTrueHostNode>()],
        &[],
    );
    let [host, b] = update_with(&h.editor, || {
        let host = create_test_update_dom_true_host_node();
        let b = paragraph("b");
        let keys = [&host, &b].map(|n| n.get_key().to_owned());
        host.append(&[paragraph("a"), b])?;
        replace_root(&[host])?;
        Ok(keys)
    });
    assert!(!h.editor.has_mutation_listeners());
    h.update({
        let b = b.clone();
        move || {
            set_toggle(&node(&host), 1);
            node(&b).remove(false)
        }
    });
    assert_eq!(stale_keys(&h.editor), Vec::<NodeKey>::new());
    assert!(!has_dom(&h.editor, &b));
}
