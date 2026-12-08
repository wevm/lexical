//! Ports of `packages/lexical-react/src/__tests__/unit/LexicalTableOfContentsPlugin.test.tsx`,
//! through [`register_table_of_contents`], the logic of the plugin: the
//! entries it reports are the renders the plugin's children get.

#![cfg(all(feature = "rich-text", feature = "extension"))]

use super::super::support::set_test_root_element;
use crate::extension::build_editor_from_extensions;
use crate::nodes::element::ElementData;
use crate::rich_text::{
    HeadingTagType, TableOfContentsEntry, create_heading_node, register_table_of_contents,
    rich_text_extension,
};
use crate::{
    LexicalExtension, LexicalNode, NodeBase, NodeClass, TextData, UpdateOptions, create,
    define_extension, get_editor, get_root,
};
use std::cell::RefCell;
use std::rc::Rc;

/// `EditorReadingTextNode`: getTextContent can depend on the editor, e.g. to
/// read an extension's config (https://github.com/meta/lexical/issues/9934).
#[derive(Clone, Debug, Default)]
struct EditorReadingTextNode {
    base: NodeBase,
    text: TextData,
}

impl LexicalNode for EditorReadingTextNode {
    fn get_type(&self) -> &'static str {
        "editor-reading-text"
    }
    fn base(&self) -> &NodeBase {
        &self.base
    }
    fn base_mut(&mut self) -> &mut NodeBase {
        &mut self.base
    }
    fn text(&self) -> Option<&TextData> {
        Some(&self.text)
    }
    fn text_mut(&mut self) -> Option<&mut TextData> {
        Some(&mut self.text)
    }
    fn get_text_content(&self) -> String {
        get_editor();
        self.text.text.clone()
    }
}

/// `SectionNode`: a block container, so that a heading is inside a dirty
/// top-level element.
#[derive(Clone, Debug, Default)]
struct SectionNode {
    base: NodeBase,
    element: ElementData,
}

impl LexicalNode for SectionNode {
    fn get_type(&self) -> &'static str {
        "section"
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
    #[cfg(feature = "html")]
    fn create_dom(
        &self,
        _this: &crate::NodeRef,
        _config: &crate::EditorConfig,
        _editor: &crate::Editor,
    ) -> Result<crate::dom::DomNode, crate::LexicalError> {
        Ok(crate::lexical_dom::get_document().create_element("section"))
    }
}

// upstream: lexical-react/src/__tests__/unit/LexicalTableOfContentsPlugin.test.tsx::TableOfContentsPlugin > reads headings of an update with the active editor
#[test]
fn reads_headings_of_an_update_with_the_active_editor() {
    let editor = build_editor_from_extensions([define_extension(LexicalExtension {
        dependencies: vec![rich_text_extension().into()],
        nodes: vec![
            NodeClass::of::<EditorReadingTextNode>(),
            NodeClass::of::<SectionNode>(),
        ],
        ..LexicalExtension::<(), (), ()>::new("TableOfContentsTest", ())
    })
    .into()])
    .unwrap();
    set_test_root_element(&editor);
    let renders: Rc<RefCell<Vec<Vec<TableOfContentsEntry>>>> = Rc::default();
    let log = renders.clone();
    let unregister = register_table_of_contents(&editor, move |entries| {
        log.borrow_mut().push(entries.to_vec());
    })
    .unwrap();

    editor
        .update(
            || {
                let root = get_root();
                root.clear()?;
                let text = create::<EditorReadingTextNode>();
                text.set_text_content("Title");
                let heading = create_heading_node(HeadingTagType::H1);
                heading.append(&[text])?;
                let section = create::<SectionNode>();
                section.append(&[heading])?;
                root.append(&[section])
            },
            UpdateOptions {
                discrete: true,
                ..UpdateOptions::default()
            },
        )
        .unwrap();
    let last = renders.borrow().last().cloned().unwrap_or_default();
    assert_eq!(
        last.iter()
            .map(|entry| (entry.text.as_str(), entry.tag.as_str()))
            .collect::<Vec<_>>(),
        [("Title", "h1")]
    );
    unregister();
}
