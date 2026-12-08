//! Ports of `packages/lexical-list/src/__tests__/unit/ListItemCheckedOutsideCheckList.test.ts`.
//! ListItemNode's transform clears `checked` on an item outside a check
//! list. It tested `getChecked()`, which is `None` outside a check list, so
//! it never did; it tests the field now.

use super::support::{build, discrete};
use crate::list::{
    ListItemNode, ListType, create_list_item_node, create_list_node, list_extension,
};
use crate::{NodeRef, UpdateOptions, create_text_node, get_root};

fn item() -> NodeRef {
    get_root()
        .get_first_child()
        .unwrap()
        .get_first_child()
        .unwrap()
}

fn checked_field() -> Option<bool> {
    item()
        .get_latest()
        .downcast_ref::<ListItemNode>()
        .unwrap()
        .checked()
}

fn loses_a_checked_value_once_an_update_edits_it(list_type: ListType) {
    let editor = build("list-item-checked-host", vec![list_extension().into()]);
    // As a read without transforms leaves it.
    editor
        .update(
            move || {
                let list = create_list_node(list_type, 1.0);
                let checked = create_list_item_node(Some(true));
                checked.append(&[create_text_node("one")])?;
                list.append(&[checked])?;
                get_root().clear()?;
                get_root().append(&[list])
            },
            UpdateOptions {
                skip_transforms: true,
                ..discrete()
            },
        )
        .unwrap();
    assert_eq!(editor.read(checked_field).unwrap(), Some(true));
    // An edit of the item itself (its alignment).
    editor
        .update(
            || {
                item().set_element_format("center");
                Ok(())
            },
            discrete(),
        )
        .unwrap();
    assert_eq!(editor.read(checked_field).unwrap(), None);
    // And it does not show checked when its list becomes a check list.
    editor
        .update(
            || {
                get_root()
                    .get_first_child()
                    .unwrap()
                    .set_list_type(ListType::Check);
                Ok(())
            },
            discrete(),
        )
        .unwrap();
    assert_eq!(editor.read(|| item().get_checked()).unwrap(), Some(false));
    editor.dispose();
}

// upstream: lexical-list/src/__tests__/unit/ListItemCheckedOutsideCheckList.test.ts::a list item outside a check list > in a number list loses a checked value once an update edits it
#[test]
fn in_a_number_list_loses_a_checked_value_once_an_update_edits_it() {
    loses_a_checked_value_once_an_update_edits_it(ListType::Number);
}

// upstream: lexical-list/src/__tests__/unit/ListItemCheckedOutsideCheckList.test.ts::a list item outside a check list > in a bullet list loses a checked value once an update edits it
#[test]
fn in_a_bullet_list_loses_a_checked_value_once_an_update_edits_it() {
    loses_a_checked_value_once_an_update_edits_it(ListType::Bullet);
}
