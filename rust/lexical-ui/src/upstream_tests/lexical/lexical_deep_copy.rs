//! Ports of `packages/lexical/src/__tests__/unit/LexicalDeepCopy.test.ts`.

#![cfg(feature = "extension")]

use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::json::Value;
use crate::nodes::element::ElementData;
use crate::upstream_tests::support::update;
use crate::{
    Editor, LexicalError, LexicalExtension, LexicalNode, NodeBase, NodeClass, NodeRef, StateConfig,
    StateValueConfig, copy_node, create, create_paragraph_node, create_state_with,
    create_text_node, deep_copy, define_extension, get_root, get_slot, get_slot_names, get_state,
    set_slot, set_state,
};
use std::collections::HashSet;
use std::rc::Rc;

fn string_or_empty(v: &Value) -> String {
    v.as_str().unwrap_or("").to_owned()
}

/// `colorState`.
fn color_state() -> StateConfig<String> {
    create_state_with("deep-copy-color", StateValueConfig::new(string_or_empty))
}

/// `resetState`: reset by `$copyNode`, so it tells the two copies apart.
fn reset_state() -> StateConfig<String> {
    let mut config = StateValueConfig::new(string_or_empty);
    config.reset_on_copy_node = true;
    create_state_with("deep-copy-reset", config)
}

/// `SlotDecoratorNode`: a decorator, to check that slots on a non-element
/// host are copied.
#[derive(Clone, Debug, Default)]
struct SlotDecoratorNode {
    base: NodeBase,
}

impl LexicalNode for SlotDecoratorNode {
    fn get_type(&self) -> &'static str {
        "deep_copy_slot_decorator"
    }
    fn base(&self) -> &NodeBase {
        &self.base
    }
    fn base_mut(&mut self) -> &mut NodeBase {
        &mut self.base
    }
    fn is_decorator(&self) -> bool {
        true
    }
    fn decorate(&self, _editor: &Editor) -> Option<Rc<dyn std::any::Any>> {
        None
    }
}

/// `SlotContainerNode`: a shadow-root block used as a slot value.
#[derive(Clone, Debug, Default)]
struct SlotContainerNode {
    base: NodeBase,
    element: ElementData,
}

impl LexicalNode for SlotContainerNode {
    fn get_type(&self) -> &'static str {
        "deep_copy_slot_container"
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
    fn is_shadow_root(&self) -> bool {
        true
    }
}

/// `UncopiedWrapperNode`: an inline wrapper that asks to be dropped from
/// clones, keeping its children.
#[derive(Clone, Debug, Default)]
struct UncopiedWrapperNode {
    base: NodeBase,
    element: ElementData,
}

impl LexicalNode for UncopiedWrapperNode {
    fn get_type(&self) -> &'static str {
        "deep_copy_uncopied_wrapper"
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
    fn is_inline(&self) -> bool {
        true
    }
    fn exclude_from_copy(&self, destination: &str) -> bool {
        destination == "clone"
    }
}

fn build_editor() -> LexicalEditorWithDispose {
    build_editor_from_extensions([define_extension(LexicalExtension {
        nodes: vec![
            NodeClass::of::<SlotContainerNode>(),
            NodeClass::of::<SlotDecoratorNode>(),
            NodeClass::of::<UncopiedWrapperNode>(),
        ],
        ..LexicalExtension::<(), (), ()>::new("[deep-copy]", ())
    })
    .into()])
    .unwrap()
}

fn paragraph_of(children: &[NodeRef]) -> NodeRef {
    let paragraph = create_paragraph_node();
    paragraph.append(children).unwrap();
    paragraph
}

fn bold(text: &str) -> NodeRef {
    let node = create_text_node(text);
    node.toggle_format("bold");
    node
}

fn has_format(node: &NodeRef, format: &str) -> bool {
    node.has_format(format)
}

/// The keys of node and everything below it, slots included.
fn keys(node: &NodeRef) -> Vec<String> {
    let mut keys = vec![node.get_key().to_owned()];
    for name in get_slot_names(node) {
        let slot = get_slot(node, &name).expect("slot resolves");
        keys.extend(self::keys(&slot));
    }
    if node.is_element() {
        for child in node.get_children() {
            keys.extend(self::keys(&child));
        }
    }
    keys
}

/// `$title(text)`.
fn title(text: &str) -> NodeRef {
    let container = create::<SlotContainerNode>();
    container
        .append(&[paragraph_of(&[create_text_node(text)])])
        .unwrap();
    container
}

fn expect_no_shared_keys(original: &NodeRef, copy: &NodeRef) {
    let original_keys: HashSet<String> = keys(original).into_iter().collect();
    for key in keys(copy) {
        assert!(!original_keys.contains(&key), "shared key {key}");
    }
}

fn set_root(children: &[NodeRef]) -> Result<(), LexicalError> {
    get_root().clear()?;
    get_root().append(children)
}

fn is_type<T: LexicalNode>(node: &NodeRef) -> bool {
    node.get_latest().as_any().is::<T>()
}

// upstream: lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > copies the node and all of its descendants with new keys
#[test]
fn copies_the_node_and_all_of_its_descendants_with_new_keys() {
    let editor = build_editor();
    update(&editor, || {
        let original = paragraph_of(&[bold("Hello "), create_text_node("world")]);
        set_root(std::slice::from_ref(&original))?;
        let copy = deep_copy(&original)?;
        get_root().append(std::slice::from_ref(&copy))?;
        assert_eq!(copy.get_type(), "paragraph");
        assert_eq!(copy.get_text_content(), "Hello world");
        let children = copy.get_children();
        assert!(children[0].is_text() && children[1].is_text());
        assert!(has_format(&children[0], "bold"));
        assert!(!has_format(&children[1], "bold"));
        expect_no_shared_keys(&original, &copy);
        Ok(())
    });
}

// upstream: lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > returns a detached copy that does not alias the original
#[test]
fn returns_a_detached_copy_that_does_not_alias_the_original() {
    let editor = build_editor();
    update(&editor, || {
        let original = paragraph_of(&[create_text_node("original")]);
        set_root(std::slice::from_ref(&original))?;
        let copy = deep_copy(&original)?;
        assert!(copy.get_parent().is_none());
        get_root().append(std::slice::from_ref(&copy))?;
        let text = copy.get_first_child().unwrap();
        assert!(text.is_text());
        text.set_text_content("changed");
        assert_eq!(original.get_text_content(), "original");
        assert_eq!(copy.get_text_content(), "changed");
        Ok(())
    });
}

// upstream: lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > keeps NodeState on the node and its descendants
#[test]
fn keeps_node_state_on_the_node_and_its_descendants() {
    let editor = build_editor();
    update(&editor, || {
        let color = color_state();
        let text = set_state(&create_text_node("text"), &color, "blue".to_owned())?;
        let original = set_state(&paragraph_of(&[text]), &color, "red".to_owned())?;
        set_root(std::slice::from_ref(&original))?;
        let copy = deep_copy(&original)?;
        assert_eq!(get_state(&copy, &color)?, "red");
        let copied_text = copy.get_first_child().unwrap();
        assert!(copied_text.is_text());
        assert_eq!(get_state(&copied_text, &color)?, "blue");
        Ok(())
    });
}

// upstream: lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > copies named slots
#[test]
fn copies_named_slots() {
    let editor = build_editor();
    update(&editor, || {
        let original = paragraph_of(&[create_text_node("body")]);
        let title_node = title("Title");
        set_slot(&original, "title", &title_node)?;
        set_root(std::slice::from_ref(&original))?;
        let copy = deep_copy(&original)?;
        get_root().append(std::slice::from_ref(&copy))?;
        let copied_title = get_slot(&copy, "title").unwrap();
        assert!(is_type::<SlotContainerNode>(&copied_title));
        assert_ne!(copied_title.get_key(), title_node.get_key());
        assert_eq!(copied_title.get_text_content(), "Title");
        assert_eq!(copy.get_text_content(), original.get_text_content());
        // The original slot is untouched.
        assert_eq!(
            get_slot(&original, "title").unwrap().get_key(),
            title_node.get_key()
        );
        Ok(())
    });
}

// upstream: lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > drops descendants excluded from clones and keeps their children
#[test]
fn drops_descendants_excluded_from_clones_and_keeps_their_children() {
    let editor = build_editor();
    update(&editor, || {
        let italic = create_text_node("c");
        italic.toggle_format("italic");
        let wrapper = create::<UncopiedWrapperNode>();
        wrapper.append(&[create_text_node("b"), italic])?;
        let original = paragraph_of(&[create_text_node("a"), wrapper, create_text_node("d")]);
        set_root(std::slice::from_ref(&original))?;
        let copy = deep_copy(&original)?;
        get_root().append(std::slice::from_ref(&copy))?;
        assert!(
            !copy
                .get_children()
                .iter()
                .any(is_type::<UncopiedWrapperNode>)
        );
        assert_eq!(copy.get_text_content(), "abcd");
        assert_eq!(original.get_children_size(), 3);
        Ok(())
    });
}

// upstream: lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > always copies the node passed in, even if it is excluded from clones
#[test]
fn always_copies_the_node_passed_in_even_if_it_is_excluded_from_clones() {
    let editor = build_editor();
    update(&editor, || {
        let wrapper = create::<UncopiedWrapperNode>();
        wrapper.append(&[create_text_node("inside")])?;
        set_root(&[paragraph_of(std::slice::from_ref(&wrapper))])?;
        let copy = deep_copy(&wrapper)?;
        assert!(is_type::<UncopiedWrapperNode>(&copy));
        assert_eq!(copy.get_text_content(), "inside");
        Ok(())
    });
}

// upstream: lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > copies a text node and an empty element
#[test]
fn copies_a_text_node_and_an_empty_element() {
    let editor = build_editor();
    update(&editor, || {
        let text = bold("leaf");
        let empty = create_paragraph_node();
        set_root(&[paragraph_of(std::slice::from_ref(&text)), empty.clone()])?;
        let text_copy = deep_copy(&text)?;
        assert!(text_copy.is_text());
        assert_ne!(text_copy.get_key(), text.get_key());
        assert_eq!(text_copy.get_text_content(), "leaf");
        assert!(has_format(&text_copy, "bold"));
        assert!(text_copy.get_parent().is_none());
        let empty_copy = deep_copy(&empty)?;
        assert_eq!(empty_copy.get_type(), "paragraph");
        assert_ne!(empty_copy.get_key(), empty.get_key());
        assert_eq!(empty_copy.get_children_size(), 0);
        Ok(())
    });
}

// upstream: lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > copies slots on a decorator host
#[test]
fn copies_slots_on_a_decorator_host() {
    let editor = build_editor();
    update(&editor, || {
        let original = create::<SlotDecoratorNode>();
        set_slot(&original, "title", &title("Caption"))?;
        set_root(std::slice::from_ref(&original))?;
        let copy = deep_copy(&original)?;
        get_root().append(std::slice::from_ref(&copy))?;
        assert!(is_type::<SlotDecoratorNode>(&copy));
        let copied_title = get_slot(&copy, "title").unwrap();
        assert!(is_type::<SlotContainerNode>(&copied_title));
        assert_eq!(copied_title.get_text_content(), "Caption");
        expect_no_shared_keys(&original, &copy);
        Ok(())
    });
}

// upstream: lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > copies slots nested inside slots and children, all with new keys
#[test]
fn copies_slots_nested_inside_slots_and_children_all_with_new_keys() {
    let editor = build_editor();
    update(&editor, || {
        let inner = paragraph_of(&[create_text_node("inner")]);
        set_slot(&inner, "note", &title("Note"))?;
        let title_node = create::<SlotContainerNode>();
        title_node.append(std::slice::from_ref(&inner))?;
        let original = paragraph_of(&[create_text_node("body")]);
        set_slot(&original, "title", &title_node)?;
        set_root(std::slice::from_ref(&original))?;
        let copy = deep_copy(&original)?;
        get_root().append(std::slice::from_ref(&copy))?;
        let copied_title = get_slot(&copy, "title").unwrap();
        assert!(is_type::<SlotContainerNode>(&copied_title));
        let copied_inner = copied_title.get_first_child().unwrap();
        assert_eq!(copied_inner.get_type(), "paragraph");
        // Text content includes slot text, so it is the note and then the
        // body.
        assert_eq!(copied_inner.get_text_content(), inner.get_text_content());
        let copied_note = get_slot(&copied_inner, "note").unwrap();
        assert!(is_type::<SlotContainerNode>(&copied_note));
        assert_eq!(copied_note.get_text_content(), "Note");
        assert_eq!(keys(&copy).len(), keys(&original).len());
        expect_no_shared_keys(&original, &copy);
        Ok(())
    });
}

// upstream: lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > does not reset state the way $copyNode does
#[test]
fn does_not_reset_state_the_way_copy_node_does() {
    let editor = build_editor();
    update(&editor, || {
        let reset = reset_state();
        let text = set_state(&create_text_node("text"), &reset, "child".to_owned())?;
        let original = set_state(&paragraph_of(&[text]), &reset, "parent".to_owned())?;
        set_root(std::slice::from_ref(&original))?;
        assert_eq!(get_state(&copy_node(&original), &reset)?, "");
        let copy = deep_copy(&original)?;
        assert_eq!(get_state(&copy, &reset)?, "parent");
        let copied_text = copy.get_first_child().unwrap();
        assert!(copied_text.is_text());
        assert_eq!(get_state(&copied_text, &reset)?, "child");
        Ok(())
    });
}

// upstream: lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > drops the slots and state of a descendant excluded from clones
#[test]
fn drops_the_slots_and_state_of_a_descendant_excluded_from_clones() {
    let editor = build_editor();
    update(&editor, || {
        let color = color_state();
        let wrapper = create::<UncopiedWrapperNode>();
        wrapper.append(&[create_text_node("kept")])?;
        let wrapper = set_state(&wrapper, &color, "red".to_owned())?;
        set_slot(&wrapper, "title", &title("dropped"))?;
        let original = paragraph_of(std::slice::from_ref(&wrapper));
        set_root(std::slice::from_ref(&original))?;
        let copy = deep_copy(&original)?;
        get_root().append(std::slice::from_ref(&copy))?;
        let children = copy.get_children();
        assert!(children[0].is_text());
        assert_eq!(children[0].get_text_content(), "kept");
        // The wrapper's slot and state must not move onto the copied parent.
        assert!(get_slot_names(&copy).is_empty());
        assert_eq!(get_state(&copy, &color)?, "");
        // Text content includes slot text, so a leaked slot would show here.
        assert_eq!(copy.get_text_content(), "kept");
        assert_eq!(copy.get_children_size(), 1);
        // The original still has its wrapper and slot.
        assert!(get_slot(&wrapper, "title").is_some());
        Ok(())
    });
}

// upstream: lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > leaves the original untouched when the copy is never inserted
#[test]
fn leaves_the_original_untouched_when_the_copy_is_never_inserted() {
    let editor = build_editor();
    update(&editor, || {
        let original = paragraph_of(&[create_text_node("a"), bold("b")]);
        set_slot(&original, "title", &title("Title"))?;
        set_root(std::slice::from_ref(&original))?;
        let keys_before = keys(&original);
        deep_copy(&original)?;
        assert_eq!(keys(&original), keys_before);
        for child in original.get_children() {
            assert_eq!(child.get_parent().unwrap().get_key(), original.get_key());
        }
        let root_children = get_root().get_children();
        assert_eq!(root_children.len(), 1);
        assert_eq!(root_children[0].get_key(), original.get_key());
        Ok(())
    });
}

// upstream: lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > refuses to copy the RootNode and leaves the document unchanged
#[test]
fn refuses_to_copy_the_root_node_and_leaves_the_document_unchanged() {
    let editor = build_editor();
    update(&editor, || {
        let paragraph = paragraph_of(&[create_text_node("x")]);
        set_root(std::slice::from_ref(&paragraph))?;
        let error = deep_copy(&get_root()).unwrap_err();
        assert!(
            error.to_string().contains("the RootNode cannot be copied"),
            "{error}"
        );
        let children = get_root().get_children();
        assert_eq!(children.len(), 1);
        assert_eq!(children[0].get_key(), paragraph.get_key());
        assert_eq!(get_root().get_text_content(), "x");
        Ok(())
    });
}

// upstream: lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > throws in a read-only context
#[test]
fn throws_in_a_read_only_context() {
    let editor = build_editor();
    update(&editor, || {
        set_root(&[paragraph_of(&[create_text_node("x")])])
    });
    editor
        .read(|| {
            let paragraph = get_root().get_first_child().unwrap();
            let error = deep_copy(&paragraph).unwrap_err();
            assert!(error.to_string().contains("read-only"), "{error}");
        })
        .unwrap();
}
