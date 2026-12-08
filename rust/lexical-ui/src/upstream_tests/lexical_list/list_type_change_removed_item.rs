//! Ports of `packages/lexical-list/src/__tests__/unit/ListTypeChangeRemovedItem.test.ts`.
//! Changing a list's type makes the reconciler build the list's DOM anew.
//! An item removed in the same update must leave the editor's DOM map (the
//! reconciler's `key_to_dom_map`) and report `destroyed` to mutation
//! listeners. That needs the reconciler's fix of upstream 5cdac2891
//! (#9773), which the core reconciler's port brings; until then the test is
//! ignored.

use super::support::{build, discrete};
use crate::list::{ListType, create_list_item_node, create_list_node, list_extension};
use crate::upstream_tests::support::set_test_root_element;
use crate::{
    MutationListenerOptions, NodeKey, NodeMutation, create_text_node, get_node_by_key, get_root,
};
use std::cell::RefCell;
use std::rc::Rc;

// upstream: lexical-list/src/__tests__/unit/ListTypeChangeRemovedItem.test.ts::an item removed in the update that changes its list's type leaves the DOM map
#[test]
#[ignore = "upstream 5cdac2891: the reconciler's rebuilt-DOM destroy is not ported yet"]
fn an_item_removed_in_the_update_that_changes_its_list_type_leaves_the_dom_map() {
    let editor = build(
        "[list-type-change-removed-item]",
        vec![list_extension().into()],
    );
    set_test_root_element(&editor);
    let destroyed = Rc::new(RefCell::new(Vec::<NodeKey>::new()));
    let record = destroyed.clone();
    let _unregister = editor
        .register_mutation_listener(
            "listitem",
            move |mutations, _| {
                for (key, mutation) in mutations {
                    if *mutation == NodeMutation::Destroyed {
                        record.borrow_mut().push(key.clone());
                    }
                }
            },
            MutationListenerOptions {
                skip_initialization: true,
            },
        )
        .unwrap();
    let keys = Rc::new(RefCell::new(Vec::<NodeKey>::new()));
    let k = keys.clone();
    editor
        .update(
            move || {
                let kept = create_list_item_node(None);
                kept.append(&[create_text_node("kept")])?;
                let gone = create_list_item_node(None);
                gone.append(&[create_text_node("gone")])?;
                let list = create_list_node(ListType::Bullet, 1.0);
                list.append(&[kept, gone.clone()])?;
                *k.borrow_mut() = vec![
                    list.get_key().to_owned(),
                    gone.get_key().to_owned(),
                    gone.get_first_child_or_throw()?.get_key().to_owned(),
                ];
                get_root().clear()?;
                get_root().append(&[list])
            },
            discrete(),
        )
        .unwrap();
    let [list, gone, gone_text] = <[NodeKey; 3]>::try_from(keys.borrow().clone()).unwrap();
    let (l, g) = (list.clone(), gone.clone());
    editor
        .update(
            move || {
                get_node_by_key(&l).unwrap().set_list_type(ListType::Number);
                get_node_by_key(&g).unwrap().remove(false)
            },
            discrete(),
        )
        .unwrap();
    let state = editor.get_editor_state();
    {
        let dom_map = editor.0.key_to_dom_map.borrow();
        let stale: Vec<_> = dom_map
            .keys()
            .filter(|k| state.read(|| get_node_by_key(k).is_none()))
            .collect();
        assert!(stale.is_empty(), "{stale:?}");
        assert!(!dom_map.contains_key(&gone));
        assert!(!dom_map.contains_key(&gone_text));
    }
    assert_eq!(*destroyed.borrow(), vec![gone]);
    let (tag, text) = editor
        .read(|| {
            let list = get_root().get_first_child().unwrap();
            (list.get_list_tag(), list.get_text_content())
        })
        .unwrap();
    assert_eq!((tag, text.as_str()), (Some("ol"), "kept"));
    editor.dispose();
}
