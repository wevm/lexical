//! Ports of `packages/lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts`,
//! its model half ([`rebuilt_dom`](super::rebuilt_dom)): a slot value
//! moved out of its slot in the update that removes the slot (or its host,
//! or gives the slot another value) commits without an error, every node
//! keeps a record in the key map, removed nodes leave it, and the moved
//! value is neither destroyed nor created. `Host` is [`TestElementNode`],
//! `RebuiltHost` [`TestUpdateDOMTrueHostNode`] and `DecoratorHost` a block
//! [`TestBlockableDecoratorNode`]. Upstream's comparison with a fresh
//! render's HTML and the tests of mounted slot containers and the root
//! element's place in the page are skipped in `rust/parity/skips.json`.

#![cfg(feature = "extension")]

use super::rebuilt_dom::{Harness, check_map, dom_of, stale_keys};
use crate::upstream_tests::support::{
    TestBlockableDecoratorNode, TestElementNode, TestUpdateDOMTrueHostNode,
    create_test_blockable_decorator_node, create_test_element_node,
    create_test_update_dom_true_host_node, set_is_inline, update_with,
};
use crate::{
    NodeClass, NodeKey, NodeMutation, NodeRef, create_paragraph_node, create_text_node,
    get_node_by_key, get_root, remove_slot, set_slot,
};
use std::cell::RefCell;
use std::rc::Rc;

fn mount() -> Harness {
    Harness::new(
        "slot-moved-out",
        vec![
            NodeClass::of::<TestBlockableDecoratorNode>(),
            NodeClass::of::<TestElementNode>(),
            NodeClass::of::<TestUpdateDOMTrueHostNode>(),
        ],
        &["paragraph"],
    )
}

/// `$text(text)`.
fn text(text: &str) -> NodeRef {
    let paragraph = create_paragraph_node();
    paragraph.append(&[create_text_node(text)]).unwrap();
    paragraph
}

/// `new Host().append($text(text))`.
fn host_with(content: &str) -> NodeRef {
    let host = create_test_element_node();
    host.append(&[text(content)]).unwrap();
    host
}

fn node(key: &str) -> NodeRef {
    get_node_by_key(key).unwrap()
}

fn key(node: &NodeRef) -> NodeKey {
    node.get_key().to_owned()
}

/// `$getRoot().clear().append(...nodes)`.
fn replace_root(nodes: &[NodeRef]) -> Result<(), crate::LexicalError> {
    get_root().clear()?;
    get_root().append(nodes)
}

/// Every node of the committed state has a record in the key map.
fn assert_attached(h: &Harness) {
    let state = h.editor.get_editor_state();
    let keys: Vec<NodeKey> = state
        .0
        .node_map
        .borrow()
        .keys()
        .map(str::to_owned)
        .collect();
    for key in keys {
        assert!(dom_of(&h.editor, &key).is_some(), "{key} has a DOM");
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Target {
    New,
    Existing,
    Rebuilt,
}

#[derive(Clone, Copy, PartialEq)]
enum Into {
    Child,
    NewSlot,
    ReplacedSlotValue,
}

#[derive(Clone, Copy, PartialEq)]
enum Leaves {
    SlotRemoved,
    HostRemoved,
    SlotGetsANewValue,
}

fn moved_out(new_place_first: bool, target: Target, into: Into, leaves: Leaves) {
    let h = mount();
    let (a, t, value) = update_with(&h.editor, move || {
        let a = host_with("a");
        let value = text("moved");
        set_slot(&a, "s0", &value)?;
        let t = if target == Target::Rebuilt {
            create_test_update_dom_true_host_node()
        } else {
            create_test_element_node()
        };
        t.append(&[text("t")])?;
        if into == Into::ReplacedSlotValue {
            set_slot(&t, "s1", &text("replaced"))?;
        }
        let tail = text("tail");
        if target == Target::New {
            replace_root(&[a.clone(), tail])?;
        } else if new_place_first {
            replace_root(&[t.clone(), a.clone(), tail])?;
        } else {
            replace_root(&[a.clone(), t.clone(), tail])?;
        }
        Ok((key(&a), key(&t), key(&value)))
    });
    let t_key = Rc::new(RefCell::new(t));
    let changes = h.update({
        let (a, value, t_key) = (a.clone(), value.clone(), t_key.clone());
        move || {
            let a = node(&a);
            let value = node(&value);
            let t = if target == Target::New {
                let t = host_with("t");
                if new_place_first {
                    a.insert_before(&t, true)?;
                } else {
                    a.insert_after(&t, true)?;
                }
                *t_key.borrow_mut() = key(&t);
                t
            } else {
                node(&t_key.borrow())
            };
            remove_slot(&a, "s0")?;
            if leaves == Leaves::SlotGetsANewValue {
                set_slot(&a, "s0", &text("new value"))?;
            }
            match into {
                Into::Child => t.append(&[value])?,
                Into::NewSlot => {
                    set_slot(&t, "s2", &value)?;
                }
                Into::ReplacedSlotValue => {
                    set_slot(&t, "s1", &value)?;
                }
            }
            if leaves == Leaves::HostRemoved {
                a.remove(false)?;
            }
            Ok(())
        }
    });
    let t = t_key.borrow().clone();
    // Removed nodes leave the DOM map, also under an element built anew
    // (upstream leaves that one alone; meta/lexical#9773 fixed it).
    assert_eq!(stale_keys(&h.editor), Vec::<NodeKey>::new());
    assert_attached(&h);
    check_map(&h.editor);
    // The moved value is neither destroyed nor created again.
    assert_ne!(changes.get(&value), Some(NodeMutation::Destroyed));
    assert_ne!(changes.get(&value), Some(NodeMutation::Created));
    // A later update that inserts next to the new place works.
    h.update(move || {
        node(&t).insert_before(&text("later"), true)?;
        Ok(())
    });
    check_map(&h.editor);
}

// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a child, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a child, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a child, slot gets a new value
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a new slot, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a new slot, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a new slot, slot gets a new value
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a replaced slot value, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a replaced slot value, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a replaced slot value, slot gets a new value
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a child, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a child, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a child, slot gets a new value
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a new slot, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a new slot, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a new slot, slot gets a new value
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a replaced slot value, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a replaced slot value, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a replaced slot value, slot gets a new value
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a child, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a child, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a child, slot gets a new value
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a new slot, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a new slot, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a new slot, slot gets a new value
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a replaced slot value, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a replaced slot value, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a replaced slot value, slot gets a new value
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a child, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a child, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a child, slot gets a new value
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a new slot, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a new slot, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a new slot, slot gets a new value
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a replaced slot value, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a replaced slot value, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a replaced slot value, slot gets a new value
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a child, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a child, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a child, slot gets a new value
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a new slot, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a new slot, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a new slot, slot gets a new value
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a replaced slot value, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a replaced slot value, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a replaced slot value, slot gets a new value
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a child, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a child, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a child, slot gets a new value
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a new slot, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a new slot, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a new slot, slot gets a new value
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a replaced slot value, slot removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a replaced slot value, host removed
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a replaced slot value, slot gets a new value
#[test]
fn a_slot_value_moved_out_of_its_slot_in_one_update() {
    for new_place_first in [true, false] {
        for target in [Target::New, Target::Existing, Target::Rebuilt] {
            for into in [Into::Child, Into::NewSlot, Into::ReplacedSlotValue] {
                for leaves in [
                    Leaves::SlotRemoved,
                    Leaves::HostRemoved,
                    Leaves::SlotGetsANewValue,
                ] {
                    moved_out(new_place_first, target, into, leaves);
                }
            }
        }
    }
}

// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a decorator slot value moved into an element rendered before its old host keeps that element and its own DOM
#[test]
fn a_decorator_slot_value_moved_into_an_element_rendered_before_its_old_host_keeps_that_element_and_its_own_dom()
 {
    let h = mount();
    let [host_key, dest, value] = update_with(&h.editor, || {
        let host = host_with("a");
        let dest = host_with("destination");
        let value = set_is_inline(&create_test_blockable_decorator_node(), false);
        set_slot(&host, "s0", &value)?;
        replace_root(&[dest.clone(), host.clone(), text("tail")])?;
        Ok([key(&host), key(&dest), key(&value)])
    });
    let dest_dom = dom_of(&h.editor, &dest).unwrap();
    let value_dom = dom_of(&h.editor, &value).unwrap();
    h.update({
        let (dest, value) = (dest.clone(), value.clone());
        move || {
            remove_slot(&node(&host_key), "s0")?;
            node(&dest).append(&[node(&value)])
        }
    });
    assert!(Rc::ptr_eq(&dom_of(&h.editor, &dest).unwrap(), &dest_dom));
    assert!(Rc::ptr_eq(&dom_of(&h.editor, &value).unwrap(), &value_dom));
    check_map(&h.editor);
}

// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::slot values swapped in one update > between two slots of one host
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::slot values swapped in one update > between two hosts, the later host first in the update
// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::slot values swapped in one update > between two hosts, the earlier host first in the update
#[test]
fn slot_values_swapped_in_one_update() {
    for shape in 0..3 {
        let h = mount();
        let [first, second, v, w] = update_with(&h.editor, move || {
            let first = host_with("first");
            let second = if shape == 0 {
                first.clone()
            } else {
                host_with("second")
            };
            let v = text("v");
            let w = text("w");
            set_slot(&first, "s0", &v)?;
            set_slot(&second, "s1", &w)?;
            if shape == 0 {
                replace_root(&[first.clone(), text("tail")])?;
            } else {
                replace_root(&[first.clone(), second.clone(), text("tail")])?;
            }
            Ok([key(&first), key(&second), key(&v), key(&w)])
        });
        let v_dom = dom_of(&h.editor, &v).unwrap();
        let w_dom = dom_of(&h.editor, &w).unwrap();
        h.update({
            let (v, w) = (v.clone(), w.clone());
            move || {
                let (first, second) = (node(&first), node(&second));
                if shape == 1 {
                    remove_slot(&second, "s1")?;
                    remove_slot(&first, "s0")?;
                } else {
                    remove_slot(&first, "s0")?;
                    remove_slot(&second, "s1")?;
                }
                set_slot(&first, "s0", &node(&w))?;
                set_slot(&second, "s1", &node(&v))?;
                Ok(())
            }
        });
        assert!(Rc::ptr_eq(&dom_of(&h.editor, &v).unwrap(), &v_dom));
        assert!(Rc::ptr_eq(&dom_of(&h.editor, &w).unwrap(), &w_dom));
        check_map(&h.editor);
    }
}

// upstream: lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a new element rendered before the old host that is removed in the same update keeps its DOM
#[test]
fn a_new_element_rendered_before_the_old_host_that_is_removed_in_the_same_update_keeps_its_dom() {
    let h = mount();
    let [x, host_key, value] = update_with(&h.editor, || {
        let x = text("x");
        let host = host_with("a");
        let value = text("moved");
        set_slot(&host, "s0", &value)?;
        replace_root(&[x.clone(), host.clone(), text("tail")])?;
        Ok([key(&x), key(&host), key(&value)])
    });
    let t = update_with(&h.editor, move || {
        let host = node(&host_key);
        let t = host_with("t");
        node(&x).insert_before(&t, true)?;
        remove_slot(&host, "s0")?;
        t.append(&[node(&value)])?;
        host.remove(false)?;
        Ok(key(&t))
    });
    assert!(dom_of(&h.editor, &t).is_some());
    check_map(&h.editor);
}
