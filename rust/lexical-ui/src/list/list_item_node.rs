//! `LexicalListItemNode.ts`: `ListItemNode`, `$createListItemNode` and
//! `$isListItemNode`.

use super::format_list::{handle_indent, handle_outdent, merge_lists};
use super::generated_json::{
    export_compact_list_item_node, export_list_item_node, update_list_item_node,
};
use super::list_node::{ListType, create_list_node, is_list_node};
use super::utils::{get_new_list_start, is_nested_list_node};
use crate::LexicalError;
use crate::caret::{CaretDirection, get_sibling_caret};
use crate::caret_utils::{
    SplitAtPointCaretNextOptions, insert_node_to_nearest_root_at_caret, rewind_sibling_caret,
};
use crate::error::invariant;
use crate::json::Object;
use crate::json::Value;
use crate::lexical_selection::{PointType, SelectionRef, Which, get_selection};
use crate::lexical_utils::{copy_node, set_node_key, with_writable};
use crate::node::{self, LexicalNode, NodeBase, NodeRef};
use crate::node_state::{StateConfig, create_state, get_state, set_state};
use crate::nodes::element::{ElementData, is_root_or_shadow_root};
use crate::nodes::paragraph::{ParagraphNode, create_paragraph_node};
use crate::schema::{
    NodeSchema, NumberValueOptions, boolean_value, node_schema, number_value, optional,
    schema_getter, schema_setter, with_accessors, with_field,
};

/// `ListItemNode`: an item of a [`ListNode`](super::ListNode). It holds
/// inline content, or, to nest a list, only that list.
#[derive(Clone, Debug)]
pub struct ListItemNode {
    base: NodeBase,
    pub(super) element: ElementData,
    pub(super) value: f64,
    pub(super) checked: Option<bool>,
}

impl Default for ListItemNode {
    /// `new ListItemNode()`: value 1, not a checkbox.
    fn default() -> Self {
        ListItemNode {
            base: NodeBase::default(),
            element: ElementData::default(),
            value: 1.0,
            checked: None,
        }
    }
}

/// `$createListItemNode(checked)`: `Some` makes it a checkbox, checked or
/// not.
pub fn create_list_item_node(checked: Option<bool>) -> NodeRef {
    crate::lexical_utils::replaced(set_node_key(Box::new(ListItemNode {
        checked,
        ..ListItemNode::default()
    })))
}

/// `$isListItemNode(node)`.
pub fn is_list_item_node(node: &NodeRef) -> bool {
    node.get_latest().is::<ListItemNode>()
}

thread_local! {
    /// `taskListItemState`: marks a task item of a bullet or number list,
    /// and whether it is checked. GFM decides per item whether it is a task
    /// (`- [x] done` next to `- plain`), and a task list can be ordered. A
    /// ListItemNode's `checked` only means something in a check list, where
    /// every item is a task, so a task item of any other list keeps its
    /// checkbox here instead.
    static TASK_LIST_ITEM_STATE: StateConfig<String> =
        create_state("listTaskItem", |v: &Value| match v.as_str() {
            Some(s @ ("checked" | "unchecked")) => s.to_owned(),
            _ => String::new(),
        });
    /// `exportingListItemValues`: set while `exportDOM` builds an item, so
    /// the exported `<li>` carries its `value` as it always did.
    #[cfg(feature = "html")]
    pub(super) static EXPORTING_LIST_ITEM_VALUES: std::cell::Cell<bool> =
        const { std::cell::Cell::new(false) };
}

fn task_list_item_state() -> StateConfig<String> {
    TASK_LIST_ITEM_STATE.with(Clone::clone)
}

/// `$getTaskListItemChecked(listItem)`: whether a list item is a task, and
/// whether it is checked: `None` for a plain item. Every item of a check
/// list is a task, so there this is `getChecked()`. In a bullet or number
/// list only an item made a task with [`set_task_list_item_checked`] is one.
pub fn get_task_list_item_checked(list_item: &NodeRef) -> Option<bool> {
    let checked = list_item.get_checked();
    if checked.is_some() || !list_item.get_parent().is_some_and(|p| is_list_node(&p)) {
        return checked;
    }
    match get_state(list_item, &task_list_item_state())
        .expect("listTaskItem")
        .as_str()
    {
        "" => None,
        task => Some(task == "checked"),
    }
}

/// `$adoptTaskListItem(listItem)`: makes a task item of a bullet or number
/// list that is now in a check list (a paste, or a list made a check list
/// with `setListType`) one of its items, which keep their checked state
/// themselves, so the item keeps its tick there. A checked state set in the
/// check list before this runs wins, as when the `[x] ` shortcut makes the
/// list a check list and checks the item in one update.
/// [`set_task_list_item_checked`] clears the checked state, so one left from
/// before the item was a task does not win. Called for each item by the
/// list's transform and by the item's own.
pub(super) fn adopt_task_list_item(list_item: &NodeRef) -> Result<(), LexicalError> {
    let state = task_list_item_state();
    let task = get_state(list_item, &state)?;
    if !task.is_empty() {
        if with_item(list_item, |i| i.checked).flatten().is_none() {
            list_item.set_checked(Some(task == "checked"));
        }
        set_state(list_item, &state, String::new())?;
    }
    Ok(())
}

/// `$setTaskListItemChecked(listItem, checked)`: makes a list item a task,
/// checked or not, or a plain item with `None`. In a check list this is
/// `setChecked`, as every item there is a task. In a bullet or number list
/// the item gets a checkbox of its own, like `- [x] done` next to `- plain`
/// in GFM. A list command (such as `INSERT_UNORDERED_LIST_COMMAND`) makes
/// the whole list one kind again.
pub fn set_task_list_item_checked(
    list_item: &NodeRef,
    checked: Option<bool>,
) -> Result<NodeRef, LexicalError> {
    if list_item.get_parent().and_then(|p| p.get_list_type()) == Some(ListType::Check) {
        list_item.set_checked(checked);
        return Ok(list_item.clone());
    }
    // The item can still hold a checked state here: from a check list it was
    // in earlier in this update, or from setChecked(), which only hides it
    // outside a check list. It must not win over the task state in
    // adoptTaskListItem.
    if with_item(list_item, |i| i.checked).flatten().is_some() {
        list_item.set_checked(None);
    }
    let task = match checked {
        None => "",
        Some(true) => "checked",
        Some(false) => "unchecked",
    };
    set_state(list_item, &task_list_item_state(), task.to_owned())
}

fn with_item<R>(node: &NodeRef, f: impl FnOnce(&ListItemNode) -> R) -> Option<R> {
    node.get_latest().downcast_ref::<ListItemNode>().map(f)
}

fn set_item(node: &NodeRef, f: impl FnOnce(&mut ListItemNode)) {
    if is_list_item_node(node) {
        with_writable(node.get_key(), |n| {
            f(n.downcast_mut::<ListItemNode>().expect("a list item"))
        });
    }
}

impl NodeRef {
    /// `ListItemNode.getValue()`; `None` for any other node.
    pub fn get_list_item_value(&self) -> Option<f64> {
        with_item(self, |i| i.value)
    }

    /// `ListItemNode.setValue(value)`. Does nothing to any other node.
    pub fn set_list_item_value(&self, value: f64) {
        set_item(self, |i| i.value = value);
    }

    /// `ListItemNode.getChecked()`: whether the item is checked when its
    /// list is a check list, `None` otherwise (and for any other node).
    pub fn get_checked(&self) -> Option<bool> {
        let checked = with_item(self, |i| i.checked)?;
        let list_type = self.get_parent().and_then(|p| p.get_list_type());
        (list_type == Some(ListType::Check)).then_some(checked == Some(true))
    }

    /// `ListItemNode.setChecked(checked)`. Does nothing to any other node.
    pub fn set_checked(&self, checked: Option<bool>) {
        set_item(self, |i| i.checked = checked);
    }

    /// `ListItemNode.toggleChecked()`. Does nothing to any other node.
    pub fn toggle_checked(&self) {
        set_item(self, |i| i.checked = Some(i.checked != Some(true)));
    }
}

/// `ListItemNode.getIndent()`: how deep the item is nested in lists, or its
/// own `__indent` when it isn't attached.
fn get_list_item_indent(this: &NodeRef, own: f64) -> Result<f64, LexicalError> {
    // If we don't have a parent, we are likely serializing
    let Some(parent) = this.get_parent() else {
        return Ok(own);
    };
    if !this.is_attached() {
        return Ok(own);
    }
    // ListItemNode should always have a ListNode for a parent.
    let mut list_node_parent = parent.get_parent_or_throw()?;
    let mut indent_level = 0.0;
    while is_list_item_node(&list_node_parent) {
        list_node_parent = list_node_parent
            .get_parent_or_throw()?
            .get_parent_or_throw()?;
        indent_level += 1.0;
    }
    Ok(indent_level)
}

impl ListItemNode {
    pub fn value(&self) -> f64 {
        self.value
    }

    /// `__checked`, whatever the list's type.
    pub fn checked(&self) -> Option<bool> {
        self.checked
    }

    /// `getChecked()` and `getIndent()` for the export, which JS reads off
    /// the tree. An item whose parent is the root can't have an indent
    /// (`getParentOrThrow()` throws on the root), which JS's export throws
    /// on too.
    fn exported_checked_and_indent(&self) -> (Option<bool>, f64) {
        let this = NodeRef::new(self.base.key.clone());
        let checked = this.get_checked();
        let indent =
            get_list_item_indent(&this, self.element.indent).unwrap_or_else(|e| panic!("{e}"));
        (checked, indent)
    }

    /// `ListItemNode.canMergeWith(node)`.
    fn can_merge_with(node: &NodeRef) -> bool {
        is_list_item_node(node) || node.get_latest().is::<ParagraphNode>()
    }
}

/// `ListItemNode.INTERNAL_$liftsFromStructure(child, explicit)`: a nested
/// list may only be all a list item holds; next to other content it is
/// lifted out, the item split around it. In an update's normalization, only
/// an item the update creates or changes itself is lifted (one that already
/// held such a list keeps it through an edit elsewhere); the normalization of
/// what code changed without transforms (`explicit`) lifts every such item.
fn lifts_from_structure(
    this: &NodeRef,
    child: &NodeRef,
    explicit: bool,
) -> Result<bool, LexicalError> {
    if !is_list_node(child) || this.get_children_size() <= 1 {
        return Ok(false);
    }
    if explicit {
        return Ok(true);
    }
    let Some(editor) = crate::updates::get_active_editor() else {
        return Ok(true);
    };
    let committed = editor.get_editor_state();
    // `editor._cloneNotNeeded.has(key)`: the node was made writable (or
    // created) in this update.
    let written_now =
        this.get_latest().base().written_in == crate::updates::get_active_editor_state().0.id;
    Ok(!committed.0.node_map.borrow().contains_key(this.get_key()) || written_now)
}

/// `$pointsAround(parent, items)`: for the selection's element points in
/// `parent`, which holds the consecutive `items`, what puts each of them
/// back once the items are moved into a list inserted in their place (a
/// point before or after them stays so in `parent`; one between two of them
/// goes to the end of the first).
#[allow(clippy::type_complexity)]
fn points_around(
    parent: &NodeRef,
    items: &[NodeRef],
) -> Result<Option<Box<dyn FnOnce() -> Result<(), LexicalError>>>, LexicalError> {
    let Some(selection) = get_selection().filter(SelectionRef::is_range) else {
        return Ok(None);
    };
    let parent_key = parent.get_key().to_owned();
    let first = items[0].get_index_within_parent().unwrap_or(0);
    let saved: Vec<(Which, usize)> = [Which::Anchor, Which::Focus]
        .into_iter()
        .filter_map(|which| {
            let point = selection.point(which).expect("a range selection");
            (point.point_type == PointType::Element && point.key == parent_key)
                .then_some((which, point.offset))
        })
        .collect();
    if saved.is_empty() {
        return Ok(None);
    }
    let items = items.to_vec();
    Ok(Some(Box::new(move || {
        for (which, offset) in saved {
            if offset <= first {
                selection.point_set(which, &parent_key, offset, PointType::Element)?;
            } else if offset < first + items.len() {
                let item = &items[offset - first - 1];
                selection.point_set(
                    which,
                    item.get_key(),
                    item.get_children_size(),
                    PointType::Element,
                )?;
            } else {
                selection.point_set(
                    which,
                    &parent_key,
                    offset - items.len() + 1,
                    PointType::Element,
                )?;
            }
        }
        Ok(())
    })))
}

thread_local! {
    static LIST_ITEM_NODE_SCHEMA: NodeSchema =
        build_list_item_node_schema().expect("ListItemNode's schema");
}

/// `MAX_LIST_ITEM_INDENT`: the deepest list nesting `setIndent` walks to.
const MAX_LIST_ITEM_INDENT: f64 = 128.0;

/// `listItemNodeSchema`: `checked`, read with `getChecked` (from the
/// parent list's type) and written to the field; `indent`, ElementNode's
/// bounded and clamped, read with `getIndent` (from the nesting) and
/// derived; `value`, derived. JS applies `indent` with `setIndent`, which
/// on the new node `importJSON` gives it (no parent) changes nothing, so
/// the item keeps its own.
pub fn list_item_node_schema() -> NodeSchema {
    LIST_ITEM_NODE_SCHEMA.with(Clone::clone)
}

fn build_list_item_node_schema() -> Result<NodeSchema, LexicalError> {
    node_schema(vec![
        (
            "checked",
            with_accessors(
                optional(boolean_value(false), false)?,
                Some(schema_getter(|n: &ListItemNode| {
                    n.exported_checked_and_indent()
                        .0
                        .map_or(Value::Undefined, Value::from)
                })),
                Some(schema_setter(|n: &mut ListItemNode, value| {
                    n.checked = value.as_bool();
                })),
            )?,
        ),
        (
            "indent",
            with_accessors(
                number_value(
                    0.0,
                    NumberValueOptions {
                        clamp: true,
                        integer: true,
                        max: Some(MAX_LIST_ITEM_INDENT),
                        min: Some(0.0),
                    },
                )?,
                Some(schema_getter(|n: &ListItemNode| {
                    n.exported_checked_and_indent().1.into()
                })),
                Some(schema_setter(|_: &mut ListItemNode, _| {})),
            )?
            .derived(),
        ),
        (
            "value",
            with_field(
                number_value(1.0, NumberValueOptions::default())?,
                |n: &ListItemNode| &n.value,
                |n: &mut ListItemNode| &mut n.value,
            )?
            .derived(),
        ),
    ])
}

impl LexicalNode for ListItemNode {
    fn json_schema_chain(&self) -> Vec<NodeSchema> {
        vec![
            list_item_node_schema(),
            crate::nodes::element::element_node_schema(),
        ]
    }
    /// The `$config()` of `ListItemNode`: `children: ['inline', ListNode]`,
    /// and its schema's derived `indent` and `value`.
    fn static_node_config_chain(&self) -> Vec<crate::structure::NodeConfigLink> {
        use crate::structure::{
            NodeChildEntry, NodeChildrenConfig, NodeClassRef, NodeConfigLink, StaticNodeConfig,
        };
        vec![NodeConfigLink::new(
            "listitem",
            StaticNodeConfig {
                children: Some(NodeChildrenConfig::List(vec![
                    NodeChildEntry::Inline,
                    NodeChildEntry::Class(NodeClassRef::of::<super::ListNode>()),
                ])),
                ..StaticNodeConfig::default()
            },
        )]
    }

    fn get_type(&self) -> &'static str {
        "listitem"
    }
    #[cfg(feature = "html")]
    fn create_dom(
        &self,
        this: &NodeRef,
        config: &crate::EditorConfig,
        _editor: &crate::Editor,
    ) -> Result<crate::dom::DomNode, LexicalError> {
        list_item_dom::create_dom(self, this, config)
    }
    #[cfg(feature = "html")]
    fn export_dom(
        &self,
        this: &NodeRef,
        editor: &crate::Editor,
    ) -> Result<crate::lexical_dom::DomExportOutput, LexicalError> {
        list_item_dom::export_dom(self, this, editor)
    }
    #[cfg(feature = "html")]
    fn import_dom(&self) -> Option<crate::lexical_dom::DomConversionMap> {
        Some(list_item_dom::import_dom())
    }
    fn base(&self) -> &NodeBase {
        &self.base
    }
    fn base_mut(&mut self) -> &mut NodeBase {
        &mut self.base
    }
    fn element(&self) -> Option<&ElementData> {
        Some(&self.element)
    }
    fn element_mut(&mut self) -> Option<&mut ElementData> {
        Some(&mut self.element)
    }

    /// `ListItemNode.isParentRequired()`.
    fn is_parent_required(&self) -> bool {
        true
    }

    /// `ListItemNode.createParentElementNode()`: a bullet list.
    fn create_parent_element_node(&self) -> NodeRef {
        create_list_node(ListType::Bullet, 1.0)
    }

    /// `ListItemNode.canMergeWhenEmpty()`.
    fn can_merge_when_empty(&self) -> bool {
        true
    }

    /// `ListItemNode.extractWithChild(child, selection)`: an item goes with
    /// a child of a range selection inside it that covers all of its text
    /// (compared by UTF-16 length, as JS does).
    fn extract_with_child(
        &self,
        this: &NodeRef,
        _: &NodeRef,
        selection: Option<&SelectionRef>,
        _: &str,
    ) -> Result<bool, LexicalError> {
        let Some(selection) = selection.filter(|s| s.is_range()) else {
            return Ok(false);
        };
        let range = selection.range().expect("a range selection");
        let anchor_node = range.anchor.get_node()?;
        let focus_node = range.focus.get_node()?;
        Ok(this.is_parent_of(&anchor_node)
            && this.is_parent_of(&focus_node)
            && crate::utf16::len(&this.get_text_content())
                == crate::utf16::len(&selection.get_text_content()?))
    }

    /// `exportListItemNode` and `exportCompactListItemNode`.
    fn generated_export_json(&self, compact: bool) -> Option<Object> {
        let (checked, indent) = self.exported_checked_and_indent();
        Some(if compact {
            export_compact_list_item_node(self, checked, indent)
        } else {
            export_list_item_node(self, checked, indent)
        })
    }

    /// `updateListItemNode`.
    fn generated_update_from_json(&mut self, json: &Object) -> bool {
        update_list_item_node(self, json);
        true
    }

    /// `ListItemNode.append(...nodes)`: a list item or paragraph appended
    /// gives its children instead (`canMergeWith`), and is removed.
    fn append(&self, this: &NodeRef, nodes: &[NodeRef]) -> Result<(), LexicalError> {
        for node in nodes {
            if node.is_element() && Self::can_merge_with(node) {
                let children = node.get_children();
                this.append(&children)?;
                node.remove(false)?;
            } else {
                // `super.append(node)`.
                this.splice(this.get_children_size(), 0, std::slice::from_ref(node))?;
            }
        }
        Ok(())
    }

    /// `ListItemNode.replace(replaceWithNode, includeChildren)`: replaced by
    /// anything but a list item, the item is outdented and the node goes
    /// beside its list, splitting it if the item is in the middle.
    fn replace(
        &self,
        this: &NodeRef,
        replace_with: &NodeRef,
        include_children: bool,
    ) -> Result<NodeRef, LexicalError> {
        if is_list_item_node(replace_with) {
            return node::replace(this, replace_with, false);
        }
        this.set_indent(0.0)?;
        let list = this.get_parent_or_throw()?;
        if !is_list_node(&list) {
            return Ok(replace_with.clone());
        }
        if list.get_first_child().as_ref() == Some(this) {
            list.insert_before(replace_with, true)?;
        } else if list.get_last_child().as_ref() == Some(this) {
            list.insert_after(replace_with, true)?;
        } else {
            // Split the list
            let new_list = copy_node(&list);
            let mut next_sibling = this.get_next_sibling();
            while let Some(node_to_append) = next_sibling {
                next_sibling = node_to_append.get_next_sibling();
                new_list.append(std::slice::from_ref(&node_to_append))?;
            }
            list.insert_after(replace_with, true)?;
            replace_with.insert_after(&new_list, true)?;
        }
        let to_replace_key = this.get_key().to_owned();
        let mut prev_size_before_children_transfer = 0;
        if include_children {
            invariant!(
                replace_with.is_element(),
                "includeChildren should only be true for ElementNodes"
            );
            prev_size_before_children_transfer = replace_with.get_children_size();
            replace_with.splice(prev_size_before_children_transfer, 0, &this.get_children())?;
        }
        // The base LexicalNode.replace remaps element-anchored selection
        // points from the replaced node to the replacement, but this
        // override skips super and the trailing this.remove() would
        // otherwise drop selection onto a sibling list item via
        // moveSelectionPointToSibling. Mirror the base behavior here for
        // the element-anchored case.
        if include_children
            && replace_with.is_element()
            && let Some(selection) = get_selection().filter(SelectionRef::is_range)
        {
            for which in [Which::Anchor, Which::Focus] {
                let point = selection.point(which).expect("a range selection");
                if point.key == to_replace_key && point.point_type == PointType::Element {
                    selection.point_set(
                        which,
                        replace_with.get_key(),
                        prev_size_before_children_transfer + point.offset,
                        PointType::Element,
                    )?;
                }
            }
        }
        this.remove(false)?;
        if list.get_children_size() == 0 {
            list.remove(false)?;
        }
        Ok(replace_with.clone())
    }

    /// `ListItemNode.insertAfter(node, restoreSelection)`: anything but a
    /// list item goes after the list, which splits around it.
    fn insert_after(
        &self,
        this: &NodeRef,
        node: &NodeRef,
        restore_selection: bool,
    ) -> Result<NodeRef, LexicalError> {
        let list_node = this.get_parent_or_throw()?;
        invariant!(
            is_list_node(&list_node),
            "insertAfter: list node is not parent of list item node"
        );
        if is_list_item_node(node) {
            return node::insert_after(this, node, restore_selection);
        }
        let siblings = this.get_next_siblings();
        // Split the lists and insert the node in between them
        list_node.insert_after(node, restore_selection)?;
        if let Some(first_sibling) = siblings.first() {
            let new_list_node = copy_node(&list_node);
            // $copyNode carries the original list's start, which would
            // restart the numbering at the split. The items moving into the
            // new list keep the numbers they were already rendered with, so
            // the new list has to start from the first of them (see issue
            // #7032).
            if new_list_node.get_list_type() == Some(ListType::Number)
                && is_list_item_node(first_sibling)
            {
                new_list_node.set_list_start(get_new_list_start(&list_node, first_sibling));
            }
            for sibling in &siblings {
                new_list_node.append(std::slice::from_ref(sibling))?;
            }
            node.insert_after(&new_list_node, restore_selection)?;
        }
        Ok(node.clone())
    }

    /// `ListItemNode.remove(preserveEmptyParent)`: the nested lists on
    /// either side, if of the same type, are joined.
    fn remove(&self, this: &NodeRef, preserve_empty_parent: bool) -> Result<(), LexicalError> {
        let prev_sibling = this.get_previous_sibling();
        let next_sibling = this.get_next_sibling();
        node::remove(this, preserve_empty_parent)?;
        if let (Some(prev), Some(next)) = (prev_sibling, next_sibling)
            && is_nested_list_node(&prev)
            && is_nested_list_node(&next)
        {
            let prev_list = prev.get_first_child().expect("a nested list");
            let next_list = next.get_first_child().expect("a nested list");
            // Only join the surrounding sublists when they are the same kind
            // of list, otherwise the second one loses its listType.
            if prev_list.get_list_type() == next_list.get_list_type() {
                merge_lists(&prev_list, &next_list)?;
                next.remove(false)?;
            }
        }
        Ok(())
    }

    /// `ListItemNode.resetOnCopyNodeFrom(original)`: a copy of a checked
    /// item is unchecked.
    fn reset_on_copy_node_from(&self, this: &NodeRef, original: &NodeRef) {
        if original.get_checked() == Some(true) {
            this.set_checked(Some(false));
        }
        // The same for a task item of a bullet or number list: a copy of it
        // (the next item, after Enter) is an unchecked task.
        let state = task_list_item_state();
        if get_state(original, &state).is_ok_and(|task| task == "checked") {
            set_state(this, &state, "unchecked".to_owned()).expect("listTaskItem");
        }
    }

    /// `ListItemNode.insertNewAfter(selection, restoreSelection)`: a copy of
    /// the item after it.
    fn insert_new_after(
        &self,
        this: &NodeRef,
        _: &SelectionRef,
        restore_selection: bool,
    ) -> Result<Option<NodeRef>, LexicalError> {
        let new_element = copy_node(this);
        this.insert_after(&new_element, restore_selection)?;
        Ok(Some(new_element))
    }

    /// `ListItemNode.collapseAtStart(selection)`: a nested item outdents;
    /// otherwise the item becomes a paragraph after its list, which splits.
    fn collapse_at_start(&self, this: &NodeRef, _: &SelectionRef) -> Result<bool, LexicalError> {
        if is_nested_list_node(this) {
            return Ok(false);
        }
        let list_node = this.get_parent_or_throw()?;
        let list_node_parent = list_node.get_parent_or_throw()?;
        if is_list_item_node(&list_node_parent) {
            handle_outdent(this)?;
            return Ok(true);
        }
        let paragraph = create_paragraph_node();
        paragraph.append(&this.get_children())?;
        let next_siblings = this.get_next_siblings();
        if !next_siblings.is_empty() {
            let new_list = copy_node(&list_node);
            new_list.append(&next_siblings)?;
            list_node.insert_after(&new_list, true)?;
        }
        list_node.insert_after(&paragraph, true)?;
        this.remove(false)?;
        if list_node.get_children_size() == 0 {
            list_node.remove(false)?;
        }
        paragraph.select_start()?;
        Ok(true)
    }

    /// `ListItemNode.getIndent()`.
    fn get_indent(&self, this: &NodeRef) -> Result<f64, LexicalError> {
        get_list_item_indent(this, self.element.indent)
    }

    /// `ListItemNode.setIndent(indent)`: nests or unwraps the item in lists
    /// one level at a time until it is `indent` deep.
    fn set_indent(&self, this: &NodeRef, indent: f64) -> Result<(), LexicalError> {
        let indent = indent.floor();
        // `indent >= 0`, which NaN fails.
        invariant!(
            indent.partial_cmp(&0.0).is_some_and(|o| o.is_ge()),
            "Indent value must be non-negative."
        );
        let target = indent;
        let mut current_indent = this.get_indent()?;
        while current_indent != target {
            if current_indent < target {
                handle_indent(this)?;
                current_indent += 1.0;
            } else {
                handle_outdent(this)?;
                current_indent -= 1.0;
            }
        }
        Ok(())
    }

    /// `ListItemNode.INTERNAL_$liftsFromStructure(child, explicit)`.
    fn internal_lifts_from_structure(&self) -> Option<crate::structure::LiftsFromStructure> {
        Some(lifts_from_structure)
    }

    /// The `$transform` of `ListItemNode.$config()`: an item outside a list
    /// is wrapped, with the items beside it, in the list
    /// `createParentElementNode` makes, lifted out of blocks to the nearest
    /// root. Where `NodeStructureExtension` enforces declared structure, it
    /// lifts the new list itself, and the selection's element points in the
    /// parent move with the items (`$pointsAround`).
    fn transform(&self, this: &NodeRef) -> Result<(), LexicalError> {
        let Some(parent) = this.get_parent() else {
            return Ok(());
        };
        if is_list_node(&parent) {
            // The field, not getChecked(), which is None outside a check
            // list: a value an update without transforms left there would
            // otherwise show again once the list becomes a check list.
            if parent.get_list_type() != Some(ListType::Check)
                && with_item(this, |i| i.checked).flatten().is_some()
            {
                this.set_checked(None);
            }
            if parent.get_list_type() == Some(ListType::Check) {
                adopt_task_list_item(this)?;
            }
            return Ok(());
        }
        let new_parent = this.create_parent_element_node();
        invariant!(
            is_list_node(&new_parent),
            "ListItemNode.createParentElementNode() must return a ListNode"
        );
        // Insert an empty ListNode at the orphan's position, splitting any
        // enclosing non-shadow-root blocks so the ListNode lifts to a valid
        // container before we move the orphan in. The ListNode $transform
        // merges adjacent same-type lists, so neighbouring orphans will
        // coalesce once their own transforms run.
        let mut children = vec![this.clone()];
        for next in [false, true] {
            children.reverse();
            let mut sibling = if next {
                this.get_next_sibling()
            } else {
                this.get_previous_sibling()
            };
            while let Some(origin) = sibling.filter(is_list_item_node) {
                sibling = if next {
                    origin.get_next_sibling()
                } else {
                    origin.get_previous_sibling()
                };
                children.push(origin);
            }
        }
        let enforced = crate::structure::is_structure_enforced_on_active_editor();
        let points = if enforced {
            points_around(&parent, &children)?
        } else {
            None
        };
        this.insert_before(&new_parent, true)?;
        new_parent.splice(0, 0, &children)?;
        if let Some(points) = points {
            points()?;
        }
        if enforced {
            // The ancestors' own transforms run on the result (a list that
            // holds the parent renumbers its items), as after a repair of
            // the normalization.
            let mut n = Some(parent.clone());
            while let Some(current) = n.filter(|n| !is_root_or_shadow_root(&*n.get_latest())) {
                current.mark_dirty();
                n = current.get_parent();
            }
        }
        if !is_root_or_shadow_root(&*parent.get_latest()) && !enforced {
            insert_node_to_nearest_root_at_caret(
                &new_parent,
                &rewind_sibling_caret(&get_sibling_caret(&new_parent, CaretDirection::Next))?,
                &SplitAtPointCaretNextOptions {
                    should_split: |_, _| false,
                    remove_empty_destination: true,
                    ..SplitAtPointCaretNextOptions::default()
                },
            )?;
            if parent.is_empty() && parent.is_attached() {
                parent.remove(false)?;
            }
        }
        Ok(())
    }
}

// The DOM side of `ListItemNode` (the `html` feature).

#[cfg(feature = "html")]
pub(super) mod list_item_dom {
    use super::super::list_node::{ListType, is_list_node};
    use super::super::utils::is_nested_list_node;
    use super::{
        EXPORTING_LIST_ITEM_VALUES, ListItemNode, create_list_item_node,
        get_task_list_item_checked, is_list_item_node,
    };
    use crate::dom::DomNode;
    use crate::json::{Object, Value};
    use crate::lexical_dom::{
        DomConversionNode, DomConversionOutput, DomExportOutput, get_document,
        normalize_class_names, set_direction_from_dom, set_format_from_dom,
    };
    use crate::node::NodeRef;
    use crate::nodes::paragraph::ParagraphNode;
    use crate::set_dom_style::{get_style_object_from_css, set_dom_style_from_css};
    use crate::{EditorConfig, LexicalError};

    /// `ListItemNode.createDOM(config)`: an `<li>`, through
    /// `updateListItemDOM(null, element, config)`.
    pub(crate) fn create_dom(
        node: &ListItemNode,
        this: &NodeRef,
        config: &EditorConfig,
    ) -> Result<DomNode, LexicalError> {
        let dom = get_document().create_element("li");
        update_list_item_checked(&dom, this);
        update_list_item_value_dom(&dom, node, this);
        set_list_item_theme_class_names(&dom, &config.theme, this);
        let style = node.element.get_style();
        if !style.is_empty() {
            set_dom_style_from_css(&dom.style(), style, "");
        }
        apply_marker_styles(&dom, node);
        Ok(dom)
    }

    /// `applyMarkerStyles(dom, node, null)`: the text style as
    /// `--listitem-marker-*` properties.
    fn apply_marker_styles(dom: &DomNode, node: &ListItemNode) {
        let style = dom.style();
        for (k, v) in get_style_object_from_css(node.element.get_text_style()).iter() {
            style.set_property(&format!("--listitem-marker-{k}"), v, "");
        }
    }

    /// `ListItemNode.exportDOM(editor)`: `createDOM`'s element with the
    /// alignment and the direction. A nested list's item moves its
    /// children into the item before it.
    pub(crate) fn export_dom(
        node: &ListItemNode,
        this: &NodeRef,
        editor: &crate::Editor,
    ) -> Result<DomExportOutput, LexicalError> {
        // Exported HTML keeps every item's value, so pasted lists number as
        // before, written where `createDOM` always wrote it.
        let was_exporting = EXPORTING_LIST_ITEM_VALUES.replace(true);
        let element = create_dom(node, this, editor.config());
        EXPORTING_LIST_ITEM_VALUES.set(was_exporting);
        let element = element?;
        let format_type = node.element.get_format_type();
        if !format_type.is_empty() {
            element.style().set_property("text-align", format_type, "");
        }
        if let Some(direction) = node.element.get_direction() {
            element.set_dir(direction.as_str());
        }
        if is_nested_list_node(this) {
            return Ok(DomExportOutput {
                element: Some(element),
                after: Some(Box::new(|container: &DomNode| {
                    if container.is_element()
                        && let Some(prev_sibling) = container.previous_element_sibling()
                        && prev_sibling.node_name() == "LI"
                    {
                        while let Some(child) = container.first_child() {
                            prev_sibling.append_child(&child);
                        }
                        container.remove();
                    }
                    Ok(Some(container.clone()))
                })),
                ..DomExportOutput::default()
            });
        }
        Ok(DomExportOutput::element(element))
    }

    fn class_names_of(value: Option<&Value>) -> Vec<String> {
        value
            .and_then(Value::as_str)
            .map(|v| normalize_class_names(&[v]))
            .unwrap_or_default()
    }

    /// `$setListItemThemeClassNames(dom, editorThemeClasses, node)`.
    fn set_list_item_theme_class_names(dom: &DomNode, theme: &Object, this: &NodeRef) {
        let Some(list_theme) = theme.get("list").filter(|t| {
            !matches!(t, Value::Undefined | Value::Null | Value::Bool(false))
                && t.as_str() != Some("")
        }) else {
            return;
        };
        let list_item_class_name = list_theme.get("listitem");
        let nested_list_item_class_name = list_theme.get("nested").and_then(|n| n.get("listitem"));
        // Defined for every item of a check list, and for a task item of a
        // bullet or number list.
        let checked = get_task_list_item_checked(this);
        let is_nested = this.get_children().iter().any(is_list_node);
        let mut classes_to_remove = class_names_of(list_theme.get("listitemChecked"));
        classes_to_remove.extend(class_names_of(list_theme.get("listitemUnchecked")));
        classes_to_remove.extend(class_names_of(nested_list_item_class_name));
        if !classes_to_remove.is_empty() {
            dom.class_list().remove(&classes_to_remove);
        }
        let mut classes_to_add = class_names_of(list_item_class_name);
        if let Some(checked) = checked {
            let key = if checked {
                "listitemChecked"
            } else {
                "listitemUnchecked"
            };
            classes_to_add.extend(class_names_of(list_theme.get(key)));
        }
        if is_nested {
            classes_to_add.extend(class_names_of(nested_list_item_class_name));
        }
        if !classes_to_add.is_empty() {
            dom.class_list().add(&classes_to_add);
        }
    }

    /// `$updateListItemChecked(dom, listItemNode, null)`: a leaf item of a
    /// check list, or a leaf task item of a bullet or number list, is a
    /// checkbox.
    fn update_list_item_checked(dom: &DomNode, this: &NodeRef) {
        let checked = get_task_list_item_checked(this);
        let is_checkbox =
            checked.is_some() && !this.get_first_child().is_some_and(|c| is_list_node(&c));
        if !is_checkbox {
            dom.remove_attribute("role");
            dom.remove_attribute("tabIndex");
            dom.remove_attribute("aria-checked");
        } else {
            dom.set_attribute("role", "checkbox");
            dom.set_attribute("tabIndex", "-1");
            dom.set_attribute(
                "aria-checked",
                if checked == Some(true) {
                    "true"
                } else {
                    "false"
                },
            );
        }
    }

    /// `$updateListItemValueDOM(dom, node)`: writes `li.value` only where
    /// the item's number differs from the one the browser draws from the
    /// list's own count: the `<ol start>` for the first item, otherwise the
    /// previous item's number plus one. Every item still shows its
    /// `__value`; bullet and check items never carry a `value`. `exportDOM`
    /// writes it on every item. (`dom.value` is a `long`, written as its
    /// attribute.)
    fn update_list_item_value_dom(dom: &DomNode, node: &ListItemNode, this: &NodeRef) {
        let value = crate::nodes::text::to_int32(node.value);
        if EXPORTING_LIST_ITEM_VALUES.get() {
            dom.set_attribute("value", &value.to_string());
            return;
        }
        if let Some(parent) = this.get_parent()
            && parent.get_list_type() == Some(ListType::Number)
        {
            let shown = match this.get_previous_sibling().filter(is_list_item_node) {
                Some(prev) => prev.get_list_item_value().unwrap_or(1.0) + 1.0,
                None => parent.get_list_start().unwrap_or(1.0),
            };
            if node.value != shown {
                dom.set_attribute("value", &value.to_string());
                return;
            }
        }
        if dom.has_attribute("value") {
            dom.remove_attribute("value");
        }
    }

    /// `ListItemNode`'s `importDOM`: `<li>`.
    pub(crate) fn import_dom() -> crate::lexical_dom::DomConversionMap {
        vec![(
            "li".to_owned(),
            crate::lexical_dom::importer(0, convert_list_item_element),
        )]
    }

    /// `$convertListItemElement(domNode)`: a list item, checked or not for
    /// a GitHub or Joplin task item or an `aria-checked` one.
    fn convert_list_item_element(
        dom_node: &DomNode,
    ) -> Result<Option<DomConversionOutput>, LexicalError> {
        if dom_node.class_list().contains("task-list-item") {
            for child in dom_node.children() {
                if child.tag_name() == "INPUT" {
                    return convert_checkbox_input(&child);
                }
            }
        }
        if dom_node.class_list().contains("joplin-checkbox") {
            for child in dom_node.children() {
                let grandchildren = child.children();
                if child.class_list().contains("checkbox-wrapper")
                    && grandchildren
                        .first()
                        .is_some_and(|c| c.tag_name() == "INPUT")
                {
                    return convert_checkbox_input(&grandchildren[0]);
                }
            }
        }
        let checked = match dom_node.get_attribute("aria-checked").as_deref() {
            Some("true") => Some(true),
            Some("false") => Some(false),
            _ => None,
        };
        let node = create_list_item_node(checked);
        set_format_from_dom(&node, dom_node);
        set_direction_from_dom(&node, dom_node);
        Ok(Some(with_format_from_children(node)))
    }

    /// `$convertCheckboxInput(domNode)`.
    fn convert_checkbox_input(
        dom_node: &DomNode,
    ) -> Result<Option<DomConversionOutput>, LexicalError> {
        if dom_node.get_attribute("type").as_deref() != Some("checkbox") {
            return Ok(Some(DomConversionOutput::node(None)));
        }
        let node = create_list_item_node(Some(dom_node.has_attribute("checked")));
        Ok(Some(with_format_from_children(node)))
    }

    /// `{after: setFormatFromChildren.bind(null, node), node}`: an item
    /// whose one child is an aligned paragraph (as Google Docs writes)
    /// takes the paragraph's alignment and its children.
    fn with_format_from_children(node: NodeRef) -> DomConversionOutput {
        let list_item_node = node.clone();
        DomConversionOutput {
            node: DomConversionNode::One(node),
            after: Some(Box::new(move |children: Vec<NodeRef>| {
                if let [first_child] = children.as_slice()
                    && first_child.get_latest().is::<ParagraphNode>()
                    && list_item_node.element_data().get_format_type().is_empty()
                {
                    let format_type = first_child.element_data().get_format_type();
                    if !format_type.is_empty() {
                        list_item_node.set_element_format(format_type);
                        return Ok(first_child.get_children());
                    }
                }
                Ok(children)
            })),
            ..DomConversionOutput::default()
        }
    }
}
