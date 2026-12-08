//! Ports of `packages/lexical-list`'s unit tests.

#[cfg(feature = "rich-text")]
mod format_list;
mod insert_list_keeps_list_state;
mod issue7032_repro;
mod lexical_format_list_slots;
#[cfg(feature = "html")]
mod lexical_list_item_node;
mod lexical_list_node;
#[cfg(feature = "rich-text")]
mod list_extension;
#[cfg(feature = "html")]
mod list_import_extension;
mod list_item_checked_outside_check_list;
#[cfg(all(feature = "html", feature = "history"))]
mod list_item_drawn_numbers;
#[cfg(feature = "html")]
mod list_item_value_attribute;
#[cfg(feature = "rich-text")]
mod list_nested_item_structure;
mod list_splice_keeps_formatting;
mod list_type_change_removed_item;
mod register_list_backspace_decorator;
#[cfg(feature = "html")]
mod register_list_strict_indent_transform;
mod remove_list_keeps_item_state;
mod remove_list_keeps_selection;
mod support;
#[cfg(feature = "rich-text")]
mod task_list_items;
mod utils;
