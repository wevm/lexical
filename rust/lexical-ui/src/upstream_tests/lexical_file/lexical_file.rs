//! Ports of `packages/lexical-file/src/__tests__/unit/LexicalFile.test.ts`.

use crate::extension::build_editor_from_extensions;
use crate::file::{SerializedDocumentConfig, serialized_document_from_editor_state};
use crate::json::{Object, Value};
use crate::{
    LexicalExtension, LexicalNode, NodeBase, NodeClass, TextData, UpdateOptions, create,
    create_paragraph_node, define_extension, get_editor, get_root,
};

/// `EditorReadingTextNode`: exportJSON can depend on the editor, e.g. to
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
    fn export_json(&self, compact: bool) -> Object {
        let mut json = crate::schema::export_node_json_once(self, compact);
        json.insert("text", get_editor().get_key().into());
        json
    }
}

// upstream: lexical-file/src/__tests__/unit/LexicalFile.test.ts::serializedDocumentFromEditorState > exports with the given editor active
#[test]
fn exports_with_the_given_editor_active() {
    let editor = build_editor_from_extensions([define_extension(LexicalExtension {
        nodes: vec![NodeClass::of::<EditorReadingTextNode>()],
        ..LexicalExtension::<(), (), ()>::new("editor-reading-file", ())
    })
    .into()])
    .unwrap();
    editor
        .update(
            || {
                let root = get_root();
                root.clear()?;
                let paragraph = create_paragraph_node();
                paragraph.append(&[create::<EditorReadingTextNode>()])?;
                root.append(&[paragraph])
            },
            UpdateOptions {
                discrete: true,
                ..UpdateOptions::default()
            },
        )
        .unwrap();
    let document = serialized_document_from_editor_state(
        &editor.get_editor_state(),
        &SerializedDocumentConfig {
            editor: Some((*editor).clone()),
            last_saved: Some(1.0),
            ..SerializedDocumentConfig::default()
        },
    );
    let Value::Object(state) = &document.editor_state else {
        panic!("an object");
    };
    let text = state
        .get("root")
        .and_then(|root| root.get("children"))
        .and_then(|children| children.as_array()?.first())
        .and_then(|paragraph| paragraph.get("children"))
        .and_then(|children| children.as_array()?.first())
        .and_then(|text| text.get("text"))
        .and_then(Value::as_str);
    assert_eq!(text, Some(editor.get_key()));
}
