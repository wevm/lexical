//! The editor and checks the ports of upstream's
//! `LexicalReconcilerRebuiltDOM*.test.ts` and `LexicalSlotValueMovedOut.test.ts`
//! share: an editor on a no-op root element whose mutation listeners record
//! each update's mutations, and the model half of their checks (the
//! reconciler's key map against the node map, each removed key destroyed
//! once, each element's cached text). The rendered HTML upstream compares
//! with a fresh render is not kept; the key map stands for it.

#![cfg(feature = "extension")]

use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::upstream_tests::support::{set_test_root_element, update};
use crate::{
    Editor, EditorReadMode, LexicalError, LexicalExtension, MutationListenerOptions, NodeClass,
    NodeKey, NodeMutation, define_extension, get_node_by_key,
};
use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::Rc;

/// An editor built from extensions with `nodes`, on a root element, whose
/// mutation listeners on `listen` record every mutation of an update.
pub(super) struct Harness {
    pub(super) editor: LexicalEditorWithDispose,
    log: Rc<RefCell<Vec<(NodeKey, NodeMutation)>>>,
}

/// The mutations one update delivered, in order.
#[derive(Debug, Default)]
pub(super) struct Changes(pub(super) Vec<(NodeKey, NodeMutation)>);

impl Changes {
    /// `mutations.get(key)`: the last kind delivered for `key`.
    pub(super) fn get(&self, key: &str) -> Option<NodeMutation> {
        self.0.iter().rev().find(|(k, _)| k == key).map(|(_, m)| *m)
    }

    /// `deliveries.get(key)`: how many times `key` was delivered.
    pub(super) fn deliveries(&self, key: &str) -> usize {
        self.0.iter().filter(|(k, _)| k == key).count()
    }

    /// Whether every delivered key was delivered once.
    pub(super) fn each_delivered_once(&self) -> bool {
        let mut counts = HashMap::<&str, usize>::new();
        for (key, _) in &self.0 {
            *counts.entry(key).or_default() += 1;
        }
        counts.values().all(|&count| count == 1)
    }

    /// Whether a key was delivered with two different kinds (upstream's
    /// `'conflict'`).
    pub(super) fn has_conflict(&self) -> bool {
        let mut kinds = HashMap::<&str, NodeMutation>::new();
        self.0
            .iter()
            .any(|(key, m)| *kinds.entry(key).or_insert(*m) != *m)
    }
}

impl Harness {
    pub(super) fn new(name: &str, nodes: Vec<NodeClass>, listen: &[&str]) -> Self {
        let editor = build_editor_from_extensions([define_extension(LexicalExtension {
            nodes,
            ..LexicalExtension::<(), (), ()>::new(name, ())
        })
        .into()])
        .unwrap();
        set_test_root_element(&editor);
        let log = Rc::new(RefCell::new(Vec::new()));
        for node_type in listen {
            let log = log.clone();
            let _ = editor
                .register_mutation_listener(
                    node_type,
                    move |mutations, _| {
                        let mut log = log.borrow_mut();
                        for (key, mutation) in mutations {
                            log.push((key.clone(), *mutation));
                        }
                    },
                    MutationListenerOptions {
                        skip_initialization: true,
                    },
                )
                .unwrap();
        }
        Self { editor, log }
    }

    /// `update(fn)`: a discrete update, and the mutations it delivered.
    pub(super) fn update(&self, f: impl FnOnce() -> Result<(), LexicalError> + 'static) -> Changes {
        self.log.borrow_mut().clear();
        update(&self.editor, f);
        Changes(self.log.take())
    }
}

/// The committed state's keys, sorted.
pub(super) fn state_keys(editor: &Editor) -> Vec<NodeKey> {
    let mut keys: Vec<NodeKey> = editor
        .get_editor_state()
        .0
        .node_map
        .borrow()
        .keys()
        .map(str::to_owned)
        .collect();
    keys.sort();
    keys
}

/// `editor._keyToDOMMap`'s keys, sorted.
pub(super) fn dom_keys(editor: &Editor) -> Vec<NodeKey> {
    let mut keys: Vec<NodeKey> = editor.0.key_to_dom_map.borrow().keys().cloned().collect();
    keys.sort();
    keys
}

/// Keys in the DOM map whose node is no longer in the editor state.
pub(super) fn stale_keys(editor: &Editor) -> Vec<NodeKey> {
    let state = state_keys(editor);
    dom_keys(editor)
        .into_iter()
        .filter(|key| !state.contains(key))
        .collect()
}

/// `editor.getElementByKey(key) !== null`.
pub(super) fn has_dom(editor: &Editor, key: &str) -> bool {
    editor.0.key_to_dom_map.borrow().contains_key(key)
}

/// What the reconciler keeps for `key`, which stands for its DOM: the same
/// record means the same DOM.
pub(super) fn dom_of(editor: &Editor, key: &str) -> Option<Rc<crate::reconciler::ReconciledNode>> {
    editor.0.key_to_dom_map.borrow().get(key).cloned()
}

/// Whether `editor`'s committed state has `key`.
pub(super) fn in_state(editor: &Editor, key: &str) -> bool {
    editor
        .get_editor_state()
        .0
        .node_map
        .borrow()
        .contains_key(key)
}

/// `checkRemoved(editor, changes, keys)`.
pub(super) fn check_removed(editor: &Editor, changes: &Changes, keys: &[NodeKey]) {
    for key in keys {
        assert!(!in_state(editor, key), "{key} left the state");
        assert!(!has_dom(editor, key), "{key} left the DOM map");
        assert_eq!(changes.get(key), Some(NodeMutation::Destroyed), "{key}");
        assert_eq!(changes.deliveries(key), 1, "{key} delivered once");
    }
}

/// The model half of `checkDOM` / `checkMap`: the DOM map holds exactly the
/// state's keys, and each element's cached text (`__lexicalTextContent`) is
/// its text.
pub(super) fn check_map(editor: &Editor) {
    assert_eq!(dom_keys(editor), state_keys(editor), "DOM map keys");
    let state = editor.get_editor_state();
    let elements: Vec<NodeKey> = state
        .0
        .node_map
        .borrow()
        .iter()
        .filter(|(key, node)| *key != "root" && node.element().is_some())
        .map(|(key, _)| key.to_owned())
        .collect();
    for key in elements {
        let text = editor
            .read_with_mode(EditorReadMode::Latest, || {
                get_node_by_key(&key).unwrap().get_text_content()
            })
            .unwrap();
        let dom = dom_of(editor, &key).unwrap();
        if let Some(cached) = dom.text_content() {
            assert_eq!(cached, text, "cached text of {key}");
        }
    }
}
