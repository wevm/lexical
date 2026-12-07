//! Ports of `packages/lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts`.
//!
//! `CodePrismExtension` with Prism; here with [`PrismLikeTokenizer`], and
//! an app's tokenizer over it ([`AppTokenizer`]).
//!
//! Text inside a code block can carry NodeState of its own (comment ids, a
//! suggestion: collaboration stores them on the text). When the highlighter
//! tokenizes the block again, the new tokens keep it: a token is split where
//! the state changes, and each part has the state of the text it came from.

#![cfg(all(feature = "extension", feature = "rich-text"))]

use super::super::support::update;
use super::support::{TestTokenizer, code_prism_extension_with};
use crate::code::{
    CodeHighlightNode, CodeLanguageState, CodeToken, Tokenizer, create_code_highlight_node,
    create_code_node, is_code_highlight_node,
};
use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::generated_json::export_text_node;
use crate::json::{Object, Value};
use crate::lexical_selection::{PointType, Which, get_selection};
use crate::lexical_utils::with_writable;
use crate::node_state::{RequiredNodeStateConfig, StateConfig, StateValueConfig};
use crate::nodes::line_break::create_line_break_node;
use crate::nodes::tab::create_tab_node;
use crate::nodes::text::{TextData, TextNode, create_text_node};
use crate::rich_text::create_quote_node;
use crate::{
    InitialEditorStateType, LexicalError, LexicalExtension, LexicalNode, LexicalNodeReplacement,
    NodeBase, NodeClass, NodeRef, UpdateOptions, create, create_paragraph_node,
    create_range_selection, create_state, create_state_with, define_extension, get_root, get_state,
    set_selection, set_state,
};
use std::rc::Rc;

fn parse_string(value: &Value) -> String {
    value.as_str().unwrap_or("").to_owned()
}

/// A set-valued state, as a suggestion's or a comment's members are.
fn members_config() -> StateValueConfig<Vec<String>> {
    StateValueConfig {
        parse: Rc::new(|value: &Value| {
            value
                .as_array()
                .map(|a| {
                    a.iter()
                        .filter_map(|v| v.as_str().map(str::to_owned))
                        .collect()
                })
                .unwrap_or_default()
        }),
        unparse: Rc::new(|v: &Vec<String>| {
            Value::Array(v.iter().map(|s| Value::from(s.as_str())).collect())
        }),
        is_equal: Rc::new(|a, b| a == b),
        reset_on_copy_node: false,
        derived: false,
        schema: None,
    }
}

thread_local! {
    static NOTE_STATE: StateConfig<String> = create_state("note", parse_string);
    static MEMBERS_STATE: StateConfig<Vec<String>> = create_state_with("members", members_config());
    static CREATED_STATE: StateConfig<String> = create_state("created", parse_string);
    static OWNED_STATE: StateConfig<String> = create_state("owned", parse_string);
    static OTHER_OWNED_STATE: StateConfig<String> = create_state("owned", parse_string);
    static KIND_STATE: StateConfig<String> = create_state("kind", parse_string);
    static FIELD_NAMED_STATE: StateConfig<String> = create_state("app", parse_string);
}

fn note_state() -> StateConfig<String> {
    NOTE_STATE.with(Clone::clone)
}
fn members_state() -> StateConfig<Vec<String>> {
    MEMBERS_STATE.with(Clone::clone)
}
/// A state the replacement classes below set when they are made.
fn created_state() -> StateConfig<String> {
    CREATED_STATE.with(Clone::clone)
}
/// A key the replacement classes below have a StateConfig of their own for.
fn owned_state() -> StateConfig<String> {
    OWNED_STATE.with(Clone::clone)
}
/// Another StateConfig for the same key, as another module could make.
fn other_owned_state() -> StateConfig<String> {
    OTHER_OWNED_STATE.with(Clone::clone)
}
fn kind_state() -> StateConfig<String> {
    KIND_STATE.with(Clone::clone)
}
/// A NodeState value named as the app class's field.
fn field_named_state() -> StateConfig<String> {
    FIELD_NAMED_STATE.with(Clone::clone)
}

fn s(text: &str) -> String {
    text.to_owned()
}

/// Tokenizes `javascript` as Prism does the code these tests type: an
/// identifier is one token (`let`, `const` and `var` keywords, any other
/// plain text), runs of digits are numbers, `=` and `+` operators, and `;`,
/// `(` and `)` punctuation. (`support`'s [`TestTokenizer`] splits the
/// digits out of `t78z`, which Prism reads as one identifier.)
#[derive(Default)]
struct PrismLikeTokenizer(TestTokenizer);

impl Tokenizer for PrismLikeTokenizer {
    fn default_language(&self) -> Option<&str> {
        self.0.default_language()
    }
    fn language_state(&self, language: &str) -> CodeLanguageState {
        self.0.language_state(language)
    }
    fn tokenize(&self, code: &str, _language: &str) -> Vec<CodeToken> {
        let is_ident = |c: char| c.is_alphanumeric() || c == '_' || c == '$';
        let mut tokens = Vec::new();
        let mut plain = String::new();
        let mut rest = code;
        while let Some(first) = rest.chars().next() {
            let (token, len) = if first.is_alphabetic() || first == '_' || first == '$' {
                let len = rest.find(|c: char| !is_ident(c)).unwrap_or(rest.len());
                let word = &rest[..len];
                (
                    matches!(word, "let" | "const" | "var").then_some("keyword"),
                    len,
                )
            } else if first.is_ascii_digit() {
                let len = rest
                    .find(|c: char| !c.is_ascii_digit())
                    .unwrap_or(rest.len());
                (Some("number"), len)
            } else if first == '=' || first == '+' {
                (Some("operator"), 1)
            } else if matches!(first, ';' | '(' | ')') {
                (Some("punctuation"), 1)
            } else {
                (None, first.len_utf8())
            };
            match token {
                Some(token_type) => {
                    if !plain.is_empty() {
                        tokens.push(CodeToken::Text(std::mem::take(&mut plain)));
                    }
                    tokens.push(CodeToken::token(token_type, &rest[..len]));
                }
                None => plain.push_str(&rest[..len]),
            }
            rest = &rest[len..];
        }
        if !plain.is_empty() {
            tokens.push(CodeToken::Text(plain));
        }
        tokens
    }
}

/// An app's tokenizer: [`PrismLikeTokenizer`]'s tokens, each highlight node
/// mapped by `map` (through `$tokenize`, the public Tokenizer API).
struct AppTokenizer {
    base: PrismLikeTokenizer,
    map: fn(NodeRef) -> NodeRef,
}

impl AppTokenizer {
    fn new(map: fn(NodeRef) -> NodeRef) -> Self {
        Self {
            base: PrismLikeTokenizer::default(),
            map,
        }
    }
}

impl Tokenizer for AppTokenizer {
    fn default_language(&self) -> Option<&str> {
        self.base.default_language()
    }
    fn language_state(&self, language: &str) -> CodeLanguageState {
        self.base.language_state(language)
    }
    fn tokenize(&self, code: &str, language: &str) -> Vec<CodeToken> {
        self.base.tokenize(code, language)
    }
    fn tokenize_code_node(&self, code_node: &NodeRef, language: Option<&str>) -> Vec<NodeRef> {
        self.base
            .tokenize_code_node(code_node, language)
            .into_iter()
            .map(|node| {
                if is_code_highlight_node(&node) {
                    (self.map)(node)
                } else {
                    node
                }
            })
            .collect()
    }
}

fn build(tokenizer: Rc<dyn Tokenizer>, nodes: Vec<NodeClass>) -> LexicalEditorWithDispose {
    build_editor_from_extensions([define_extension(LexicalExtension {
        initial_editor_state: Some(InitialEditorStateType::Null),
        dependencies: vec![
            crate::rich_text::rich_text_extension().into(),
            code_prism_extension_with(tokenizer),
        ],
        nodes,
        ..LexicalExtension::<(), (), ()>::new("retokenize-keeps-state", ())
    })
    .into()])
    .unwrap()
}

fn editor_with_code() -> LexicalEditorWithDispose {
    build(Rc::new(PrismLikeTokenizer::default()), vec![])
}

/// An update with no transforms, as a collaborator's change is read.
fn update_without_transforms(
    editor: &crate::Editor,
    f: impl FnOnce() -> Result<(), LexicalError> + 'static,
) {
    editor
        .update(
            f,
            UpdateOptions {
                discrete: true,
                skip_transforms: true,
                ..UpdateOptions::default()
            },
        )
        .unwrap();
}

/// A paragraph inserted right after the first block makes the highlighter
/// tokenize it again.
fn insert_paragraph_after_block(editor: &crate::Editor) {
    update(editor, || {
        let paragraph = create_paragraph_node();
        paragraph.append(&[create_text_node("x")])?;
        get_root()
            .get_first_child_or_throw()?
            .insert_after(&paragraph, true)?;
        Ok(())
    });
}

fn first_block_children() -> Vec<NodeRef> {
    get_root().get_first_child().unwrap().get_children()
}

/// Whether every child of the first block is a code highlight node.
fn all_tokens(editor: &crate::Editor) -> bool {
    editor
        .read(|| first_block_children().iter().all(is_code_highlight_node))
        .unwrap()
}

/// Each text node of the first block: text, then its states if any.
fn show(editor: &crate::Editor) -> Vec<String> {
    editor
        .read(|| {
            first_block_children()
                .iter()
                .map(|node| {
                    let note = get_state(node, &note_state()).unwrap();
                    let members = get_state(node, &members_state()).unwrap();
                    let mut out = node.get_text_content();
                    if !note.is_empty() {
                        out += &format!("[note={note}]");
                    }
                    if !members.is_empty() {
                        out += &format!("[members={}]", members.join(","));
                    }
                    out
                })
                .collect()
        })
        .unwrap()
}

fn text_nodes(texts: &[&str]) -> Vec<NodeRef> {
    get_root()
        .get_all_text_nodes()
        .into_iter()
        .filter(|node| texts.contains(&node.get_text_content().as_str()))
        .collect()
}

fn code_block(children: &[NodeRef]) -> Result<NodeRef, LexicalError> {
    let code = create_code_node(Some("javascript"), None);
    code.append(children)?;
    Ok(code)
}

fn paragraph_of(text: &str) -> Result<NodeRef, LexicalError> {
    let paragraph = create_paragraph_node();
    paragraph.append(&[create_text_node(text)])?;
    Ok(paragraph)
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a code block tokenized again keeps the NodeState of its text > a text node with NodeState inside a code block, tokenized again by an insert next to the block
#[test]
fn a_text_node_with_node_state_inside_a_code_block_tokenized_again() {
    let editor = editor_with_code();
    update_without_transforms(&editor, || {
        let word = create_text_node("t78z");
        set_state(&word, &note_state(), s("kept"))?;
        set_state(&word, &members_state(), vec![s("s1")])?;
        let code = code_block(&[
            create_code_highlight_node("fetch( ", None),
            word,
            create_code_highlight_node(" t51z", None),
        ])?;
        get_root().append(&[code, paragraph_of("after")?])
    });
    insert_paragraph_after_block(&editor);
    // Known by its StateConfig on the new token, as on the text it came from.
    let known = editor
        .read(|| {
            text_nodes(&["t78z"])
                .iter()
                .map(|node| {
                    let latest = node.get_latest();
                    let state = latest.base().state.as_ref().unwrap().borrow();
                    let members = members_state().erased();
                    state.known_entries().iter().any(|(c, _)| c.is(&members))
                })
                .collect::<Vec<_>>()
        })
        .unwrap();
    assert_eq!(known, [true]);
    let nodes = show(&editor);
    assert_eq!(nodes.concat(), "fetch( t78z[note=kept][members=s1] t51z");
    assert!(nodes.contains(&s("t78z[note=kept][members=s1]")));
    assert!(all_tokens(&editor));
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a code block tokenized again keeps the NodeState of its text > a quote merged into a code block keeps the NodeState of its text
#[test]
fn a_quote_merged_into_a_code_block_keeps_the_node_state_of_its_text() {
    let editor = editor_with_code();
    update(&editor, || {
        let word = create_text_node("t50z");
        set_state(&word, &members_state(), vec![s("s1")])?;
        let quote = create_quote_node(false);
        quote.append(&[word])?;
        let code = code_block(&[create_code_highlight_node("const a = 1;", None)])?;
        get_root().append(&[code, quote])
    });
    update(&editor, || {
        let children = get_root().get_children();
        let (code, quote) = (&children[0], &children[1]);
        code.append(&quote.get_children())?;
        quote.remove(false)
    });
    assert_eq!(show(&editor).concat(), "const a = 1;t50z[members=s1]");
    assert!(all_tokens(&editor));
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a code block tokenized again keeps the NodeState of its text > a tab and a line break with NodeState inside a code block keep it, as the text around them does
#[test]
fn a_tab_and_a_line_break_with_node_state_inside_a_code_block_keep_it() {
    let editor = editor_with_code();
    update_without_transforms(&editor, || {
        let nodes = [
            create_text_node("foo"),
            create_tab_node(),
            create_text_node("bar"),
            create_line_break_node(),
            create_text_node("baz"),
        ];
        for node in &nodes {
            set_state(node, &note_state(), s("kept"))?;
        }
        get_root().append(&[code_block(&nodes)?, paragraph_of("after")?])
    });
    insert_paragraph_after_block(&editor);
    let rows = editor
        .read(|| {
            first_block_children()
                .iter()
                .map(|node| [s(node.get_type()), get_state(node, &note_state()).unwrap()])
                .collect::<Vec<_>>()
        })
        .unwrap();
    assert_eq!(
        rows,
        [
            ["code-highlight", "kept"],
            ["tab", "kept"],
            ["code-highlight", "kept"],
            ["linebreak", "kept"],
            ["code-highlight", "kept"],
        ]
        .map(|r| r.map(s))
    );
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a code block tokenized again keeps the NodeState of its text > without NodeState, the block is tokenized as before
#[test]
fn without_node_state_the_block_is_tokenized_as_before() {
    let editor = editor_with_code();
    update(&editor, || {
        get_root().append(&[code_block(&[
            create_code_highlight_node("fetch( ", None),
            create_text_node("t78z"),
            create_code_highlight_node(" t51z", None),
        ])?])
    });
    let plain = editor_with_code();
    update(&plain, || {
        get_root().append(&[code_block(&[create_code_highlight_node(
            "fetch( t78z t51z",
            None,
        )])?])
    });
    assert_eq!(show(&editor), show(&plain));
}

// The copies of NodeState (onto the new tokens, and onto text that leaves a
// code block) keep what the copy has of its own: where the old node has a
// state at its default value, the value the copy's class sets when it is
// made; and where the copy's class has a StateConfig of its own for a key,
// the value read with that one.

/// A TextNode replacement that sets a state of its own when it is made.
#[derive(Clone, Debug, Default)]
struct CreatedTextNode {
    base: NodeBase,
    text: TextData,
}

impl LexicalNode for CreatedTextNode {
    fn get_type(&self) -> &'static str {
        "test-retokenize-created-text"
    }
    fn super_types(&self) -> Vec<&'static str> {
        vec!["text"]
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
    fn state_configs(&self) -> Vec<RequiredNodeStateConfig> {
        vec![
            RequiredNodeStateConfig::new(&created_state(), false),
            RequiredNodeStateConfig::new(&owned_state(), false),
        ]
    }
}

/// A code highlight node replacement that sets a state of its own too.
#[derive(Clone, Debug, Default)]
struct CreatedHighlightNode {
    base: NodeBase,
    text: TextData,
}

impl LexicalNode for CreatedHighlightNode {
    fn get_type(&self) -> &'static str {
        "test-retokenize-created-highlight"
    }
    fn super_types(&self) -> Vec<&'static str> {
        vec!["code-highlight", "text"]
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
    fn state_configs(&self) -> Vec<RequiredNodeStateConfig> {
        vec![
            RequiredNodeStateConfig::new(&created_state(), false),
            RequiredNodeStateConfig::new(&owned_state(), false),
        ]
    }
}

fn editor_with_created_text() -> LexicalEditorWithDispose {
    build(
        Rc::new(PrismLikeTokenizer::default()),
        vec![
            NodeClass::of::<CreatedTextNode>(),
            LexicalNodeReplacement {
                replace: NodeClass::of::<TextNode>(),
                with: Rc::new(|node: &NodeRef| {
                    let new = create::<CreatedTextNode>();
                    new.set_text_content(&node.get_text_content());
                    set_state(&new, &created_state(), s("initialized"))
                }),
                with_klass: Some(NodeClass::of::<CreatedTextNode>()),
            }
            .into(),
        ],
    )
}

fn editor_with_created_highlight() -> LexicalEditorWithDispose {
    build(
        Rc::new(PrismLikeTokenizer::default()),
        vec![
            NodeClass::of::<CreatedHighlightNode>(),
            LexicalNodeReplacement {
                replace: NodeClass::of::<CodeHighlightNode>(),
                with: Rc::new(|node: &NodeRef| {
                    let new = create::<CreatedHighlightNode>();
                    new.set_text_content(&node.get_text_content());
                    set_state(&new, &created_state(), s("initialized"))
                }),
                with_klass: Some(NodeClass::of::<CreatedHighlightNode>()),
            }
            .into(),
        ],
    )
}

/// A code block whose text node `t78z` has the given states.
fn append_block_with_state(states: &[(StateConfig<String>, String)]) -> Result<(), LexicalError> {
    let word = create_text_node("t78z");
    for (config, value) in states {
        set_state(&word, config, value.clone())?;
    }
    get_root().append(&[code_block(&[
        create_code_highlight_node("fetch( ", None),
        word,
        create_code_highlight_node(" t51z", None),
    ])?])
}

/// A code block of one token with the given states.
fn append_token_with_state(states: &[(StateConfig<String>, String)]) -> Result<(), LexicalError> {
    let token = create_code_highlight_node("plain", None);
    for (config, value) in states {
        set_state(&token, config, value.clone())?;
    }
    let code = create_code_node(None, None);
    code.append(&[token])?;
    get_root().append(&[code])
}

/// `$getRoot().getFirstChildOrThrow().replace($createParagraphNode(), true)`.
fn replace_with_paragraph(editor: &crate::Editor) {
    update(editor, || {
        get_root()
            .get_first_child_or_throw()?
            .replace(&create_paragraph_node(), true)?;
        Ok(())
    });
}

fn rows_of(
    editor: &crate::Editor,
    texts: Option<&'static [&'static str]>,
    states: &'static [fn() -> StateConfig<String>],
) -> Vec<Vec<String>> {
    editor
        .read(move || {
            let nodes = match texts {
                Some(texts) => text_nodes(texts),
                None => get_root().get_all_text_nodes(),
            };
            nodes
                .iter()
                .map(|node| {
                    let mut row = vec![is_code_highlight_node(node).to_string()];
                    row.extend(
                        states
                            .iter()
                            .map(|state| get_state(node, &state()).unwrap()),
                    );
                    row
                })
                .collect()
        })
        .unwrap()
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::the NodeState copies keep what the copy has of its own > text leaving a code block keeps the state its class sets, where the token has that state at its default
#[test]
fn text_leaving_a_code_block_keeps_the_state_its_class_sets() {
    let editor = editor_with_created_text();
    // The note makes the token's state JSON not empty.
    update_without_transforms(&editor, || {
        append_token_with_state(&[(note_state(), s("kept")), (created_state(), s(""))])
    });
    replace_with_paragraph(&editor);
    assert_eq!(
        rows_of(&editor, None, &[note_state, created_state]),
        [["false", "kept", "initialized"].map(s)]
    );
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::the NodeState copies keep what the copy has of its own > text leaving a code block is read with the StateConfig its class has for a key
#[test]
fn text_leaving_a_code_block_is_read_with_the_state_config_its_class_has() {
    let editor = editor_with_created_text();
    update_without_transforms(&editor, || {
        append_token_with_state(&[(other_owned_state(), s("kept"))])
    });
    replace_with_paragraph(&editor);
    assert_eq!(
        rows_of(&editor, None, &[owned_state]),
        [["false", "kept"].map(s)]
    );
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::the NodeState copies keep what the copy has of its own > a new token keeps the state its class sets, where the text it comes from has that state at its default
#[test]
fn a_new_token_keeps_the_state_its_class_sets() {
    let editor = editor_with_created_highlight();
    update_without_transforms(&editor, || {
        append_block_with_state(&[(note_state(), s("kept")), (created_state(), s(""))])
    });
    insert_paragraph_after_block(&editor);
    assert_eq!(
        rows_of(&editor, Some(&["t78z"]), &[note_state, created_state]),
        [["true", "kept", "initialized"].map(s)]
    );
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::the NodeState copies keep what the copy has of its own > a new token is read with the StateConfig its class has for a key
#[test]
fn a_new_token_is_read_with_the_state_config_its_class_has() {
    let editor = editor_with_created_highlight();
    update_without_transforms(&editor, || {
        append_block_with_state(&[(other_owned_state(), s("kept"))])
    });
    insert_paragraph_after_block(&editor);
    assert_eq!(
        rows_of(&editor, Some(&["t78z"]), &[owned_state]),
        [["true", "kept"].map(s)]
    );
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::the NodeState copies keep what the copy has of its own > an untouched token keeps the value an app set for a state its class sets when it is made, where a new token gets another
#[test]
fn an_untouched_token_keeps_the_value_an_app_set() {
    let editor = editor_with_created_highlight();
    update(&editor, || {
        get_root().append(&[code_block(&[create_text_node("let x = 1;")])?])
    });
    // The app sets that state on the token for `let` to a value of its own.
    update(&editor, || {
        if let Some(token) = text_nodes(&["let"]).first() {
            set_state(token, &created_state(), s("C"))?;
        }
        Ok(())
    });
    insert_paragraph_after_block(&editor);
    assert_eq!(
        rows_of(&editor, Some(&["let"]), &[created_state]),
        [["true", "C"].map(s)]
    );
}

// An app's own highlight class, with a field of its own and a NodeState key
// it declares flat: an untouched token of that class is kept, with its
// class, its field and its NodeState; and where a token an app's tokenizer
// makes of that class is split at the boundary of a node with NodeState,
// each part is of that class, with its field.

/// An app's highlight class, with a field (`app`) and a flat NodeState key
/// (`note`). Rust has no subclassing: it holds `CodeHighlightNode`'s
/// `highlightType` and text itself, and writes them in its JSON.
#[derive(Clone, Debug, Default)]
struct AppHighlightNode {
    base: NodeBase,
    text: TextData,
    highlight_type: Option<String>,
    app: String,
}

impl LexicalNode for AppHighlightNode {
    fn get_type(&self) -> &'static str {
        "test-retokenize-app-highlight"
    }
    fn super_types(&self) -> Vec<&'static str> {
        vec!["code-highlight", "text"]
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
    fn state_configs(&self) -> Vec<RequiredNodeStateConfig> {
        vec![RequiredNodeStateConfig::new(&note_state(), true)]
    }
    fn generated_export_json(&self, _compact: bool) -> Option<Object> {
        let mut json = Object::new();
        json.insert(
            "highlightType",
            self.highlight_type
                .as_deref()
                .map_or(Value::Undefined, Value::from),
        );
        for (key, value) in export_text_node(self.get_type(), &self.text).iter() {
            json.insert(key, value.clone());
        }
        json.insert("app", Value::from(self.app.as_str()));
        Some(json)
    }
}

fn is_app(node: &NodeRef) -> bool {
    node.get_latest().is::<AppHighlightNode>()
}

fn get_app(node: &NodeRef) -> String {
    node.get_latest()
        .downcast_ref::<AppHighlightNode>()
        .map_or_else(String::new, |n| n.app.clone())
}

fn set_app(node: &NodeRef, app: &str) {
    with_writable(node.get_key(), |n| {
        n.downcast_mut::<AppHighlightNode>().unwrap().app = app.to_owned();
    });
}

/// A copy of `token` made of the app's class, with its field set.
fn app_token(token: NodeRef) -> NodeRef {
    let node = create::<AppHighlightNode>();
    node.set_text_content(&token.get_text_content());
    let highlight_type = token.get_highlight_type();
    with_writable(node.get_key(), |n| {
        n.downcast_mut::<AppHighlightNode>().unwrap().highlight_type = highlight_type;
    });
    node.set_style(token.text_data().get_style());
    set_app(&node, "app");
    node
}

fn editor_with_app_highlight(tokenizer: Rc<dyn Tokenizer>) -> LexicalEditorWithDispose {
    build(tokenizer, vec![NodeClass::of::<AppHighlightNode>()])
}

/// Each text node with one of `texts`: text, of the app's class, field,
/// note.
fn show_app(editor: &crate::Editor, texts: &'static [&'static str]) -> Vec<[String; 4]> {
    editor
        .read(|| {
            text_nodes(texts)
                .iter()
                .map(|node| {
                    [
                        node.get_text_content(),
                        is_app(node).to_string(),
                        get_app(node),
                        get_state(node, &note_state()).unwrap(),
                    ]
                })
                .collect()
        })
        .unwrap()
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::an app's own highlight class keeps its class and fields > an untouched token of an app's highlight class, with a field and a NodeState key it declares flat, keeps its class, its field and its value
#[test]
fn an_untouched_token_of_an_apps_highlight_class_keeps_its_class_and_field() {
    let editor = editor_with_app_highlight(Rc::new(PrismLikeTokenizer::default()));
    update(&editor, || {
        get_root().append(&[code_block(&[create_text_node("let t78z = 1;")])?])
    });
    // The highlighter's token for `let`, made of the app's class, with its
    // field and a note.
    update_without_transforms(&editor, || {
        if let Some(token) = text_nodes(&["let"]).into_iter().next() {
            let app = app_token(token.clone());
            set_state(&app, &note_state(), s("kept"))?;
            token.replace(&app, false)?;
        }
        Ok(())
    });
    let expected = [["let", "true", "app", "kept"].map(s)];
    assert_eq!(show_app(&editor, &["let"]), expected);
    insert_paragraph_after_block(&editor);
    assert_eq!(show_app(&editor, &["let"]), expected);
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::an app's own highlight class keeps its class and fields > a part of a token an app's tokenizer makes of its own class, split at the boundary of a node with NodeState, is of that class, with its field
#[test]
fn a_part_of_a_token_an_apps_tokenizer_makes_is_of_that_class() {
    let editor = editor_with_app_highlight(Rc::new(AppTokenizer::new(app_token)));
    // `le` and `t`, with different notes, which the highlighter makes one
    // token of (`let`).
    update_without_transforms(&editor, || {
        let le = create_text_node("le");
        set_state(&le, &note_state(), s("a"))?;
        let t = create_text_node("t");
        set_state(&t, &note_state(), s("b"))?;
        get_root().append(&[code_block(&[le, t, create_text_node(" t78z = 1;")])?])
    });
    insert_paragraph_after_block(&editor);
    assert_eq!(
        show_app(&editor, &["le", "t"]),
        [
            ["le", "true", "app", "a"].map(s),
            ["t", "true", "app", "b"].map(s)
        ]
    );
}

// A NodeState value an app's tokenizer sets on each token, derived from the
// token, is the tokenizer's after an edit: the old text's value is copied
// only for keys the token does not hold.

/// The value the tokenizers below derive from a token.
fn kind_of(node: &NodeRef) -> String {
    format!(
        "{}|{}",
        node.get_highlight_type().unwrap_or_default(),
        node.text_data().get_style()
    )
}

fn with_kind(node: NodeRef) -> NodeRef {
    let kind = kind_of(&node);
    set_state(&node, &kind_state(), kind).unwrap()
}

fn kind_tokenizer() -> Rc<dyn Tokenizer> {
    Rc::new(AppTokenizer::new(with_kind))
}

fn app_kind_tokenizer() -> Rc<dyn Tokenizer> {
    Rc::new(AppTokenizer::new(|node| with_kind(app_token(node))))
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a NodeState value an app's tokenizer sets > a NodeState value an app's tokenizer sets on each token, from the token, is the tokenizer's after an edit, not the old token's
#[test]
fn a_node_state_value_an_apps_tokenizer_sets_is_the_tokenizers_after_an_edit() {
    let editor = editor_with_app_highlight(kind_tokenizer());
    update(&editor, || {
        get_root().append(&[code_block(&[create_text_node("let x = 1;")])?])
    });
    // `let` (a keyword) becomes `lets` (a plain word).
    update(&editor, || {
        if let Some(token) = text_nodes(&["let"]).first() {
            token.select(Some(3), Some(3))?;
            get_selection().unwrap().insert_text("s")?;
        }
        Ok(())
    });
    assert_eq!(
        editor.read(|| get_root().get_text_content()).unwrap(),
        "lets x = 1;"
    );
    let wrong = editor
        .read(|| {
            get_root()
                .get_all_text_nodes()
                .iter()
                .filter(|node| {
                    is_code_highlight_node(node)
                        && get_state(node, &kind_state()).unwrap() != kind_of(node)
                })
                .map(NodeRef::get_text_content)
                .collect::<Vec<_>>()
        })
        .unwrap();
    assert!(wrong.is_empty(), "{wrong:?}");
}

// A token an app's tokenizer makes, over old tokens that have NodeState of
// their own: the highlighter writes the tokenizer's token, with the
// NodeState of the text it came from, where it adds to the old token and
// loses nothing of it; it keeps an old token that has something the new one
// does not.

/// A code block of `texts`, old tokens with members `c1`, `c2`, ... (and
/// `kind` set to `kind`, where given), read as a collaborator's change is,
/// then tokenized again.
fn retokenize_old_tokens(
    editor: &crate::Editor,
    texts: &'static [&'static str],
    kind: Option<&'static str>,
) {
    update_without_transforms(editor, move || {
        let mut tokens = Vec::new();
        for (i, text) in texts.iter().enumerate() {
            let token = create_code_highlight_node(text, None);
            set_state(&token, &members_state(), vec![format!("c{}", i + 1)])?;
            if let Some(kind) = kind {
                set_state(&token, &kind_state(), s(kind))?;
            }
            tokens.push(token);
        }
        get_root().append(&[code_block(&tokens)?])
    });
    insert_paragraph_after_block(editor);
}

/// [of the app's class, its field, whether its `kind` is the tokenizer's,
/// else its `kind`].
fn kind_row(node: &NodeRef) -> [String; 3] {
    let kind = get_state(node, &kind_state()).unwrap();
    let is_tokenizers = is_code_highlight_node(node) && kind == kind_of(node);
    [
        is_app(node).to_string(),
        get_app(node),
        if is_tokenizers { s("tokenizer") } else { kind },
    ]
}

/// The first block: each character with its members, and each distinct
/// kind of token.
fn tokens_of(editor: &crate::Editor) -> (String, Vec<[String; 3]>) {
    editor
        .read(|| {
            let mut chars = Vec::new();
            let mut kinds: Vec<[String; 3]> = Vec::new();
            for node in first_block_children() {
                let members = get_state(&node, &members_state()).unwrap().join(",");
                for ch in node.get_text_content().chars() {
                    chars.push(format!("{ch}:{members}"));
                }
                let row = kind_row(&node);
                if !kinds.contains(&row) {
                    kinds.push(row);
                }
            }
            (chars.join(" "), kinds)
        })
        .unwrap()
}

/// The stock tokenizer's tokens of `let x = 1;`, each mapped by `map` (old
/// tokens, as a collaborator's change is read).
fn append_stock_tokens(
    map: impl Fn(usize, NodeRef) -> Result<NodeRef, LexicalError>,
) -> Result<NodeRef, LexicalError> {
    let code = code_block(&[create_text_node("let x = 1;")])?;
    get_root().append(std::slice::from_ref(&code))?;
    let tokens = PrismLikeTokenizer::default().tokenize_code_node(&code, Some("javascript"));
    code.clear()?;
    let mut mapped = Vec::new();
    for (i, token) in tokens.into_iter().enumerate() {
        mapped.push(if is_code_highlight_node(&token) {
            map(i, token)?
        } else {
            token
        });
    }
    code.append(&mapped)?;
    Ok(code)
}

fn with_members(i: usize, token: NodeRef) -> Result<NodeRef, LexicalError> {
    set_state(&token, &members_state(), vec![format!("c{}", i + 1)])
}

const CHARS: &str = "a:c1 l:c1 p:c1 h:c1 a:c1  :c1 b:c2 e:c2 t:c2 a:c2";

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a token an app's tokenizer makes, over old tokens with NodeState > each part of a token an app's tokenizer makes of its own class is of that class, with its field and the tokenizer's NodeState, and has the NodeState of its own text
#[test]
fn each_part_of_a_token_of_an_apps_class_has_the_node_state_of_its_text() {
    let editor = editor_with_app_highlight(app_kind_tokenizer());
    retokenize_old_tokens(&editor, &["alpha ", "beta"], None);
    assert_eq!(
        tokens_of(&editor),
        (s(CHARS), vec![["true", "app", "tokenizer"].map(s)])
    );
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a token an app's tokenizer makes, over old tokens with NodeState > a NodeState value an app's tokenizer sets is on each token, beside the NodeState of its own text
#[test]
fn a_node_state_value_an_apps_tokenizer_sets_is_beside_the_node_state_of_its_text() {
    let editor = editor_with_app_highlight(kind_tokenizer());
    retokenize_old_tokens(&editor, &["alpha ", "beta"], None);
    assert_eq!(
        tokens_of(&editor),
        (s(CHARS), vec![["false", "", "tokenizer"].map(s)])
    );
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a token an app's tokenizer makes, over old tokens with NodeState > an old token with a NodeState value the new one has another value for is kept as it is
#[test]
fn an_old_token_with_a_value_the_new_one_has_another_value_for_is_kept() {
    // An app's tokenizer that colors nothing.
    let editor = editor_with_app_highlight(Rc::new(AppTokenizer::new(|node| {
        let node = with_kind(app_token(node));
        node.set_style("");
        node
    })));
    retokenize_old_tokens(&editor, &["alpha"], Some("set by the app"));
    assert_eq!(
        tokens_of(&editor),
        (
            s("a:c1 l:c1 p:c1 h:c1 a:c1"),
            vec![["false", "", "set by the app"].map(s)]
        )
    );
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a token an app's tokenizer makes, over old tokens with NodeState > among old tokens as the stock tokenizer makes them, each with a comment, the ones a new token adds to are replaced, one for one, and one with a value the app set is kept, on every pass
#[test]
fn old_tokens_a_new_token_adds_to_are_replaced_on_every_pass() {
    const PROTECTED_AT: usize = 2;
    let editor = editor_with_app_highlight(app_kind_tokenizer());
    update_without_transforms(&editor, || {
        append_stock_tokens(|i, token| {
            let token = with_members(i, token)?;
            if i == PROTECTED_AT {
                set_state(&token, &kind_state(), s("set by the app"))?;
            }
            Ok(token)
        })?;
        Ok(())
    });
    let rows = || {
        editor
            .read(|| {
                first_block_children()
                    .iter()
                    .map(|node| {
                        let mut row = kind_row(node).to_vec();
                        row.push(get_state(node, &members_state()).unwrap().join(","));
                        (s(node.get_key()), row)
                    })
                    .collect::<Vec<_>>()
            })
            .unwrap()
    };
    insert_paragraph_after_block(&editor);
    let first = rows();
    assert!(first.len() > PROTECTED_AT + 1);
    let expected: Vec<Vec<String>> = (0..first.len())
        .map(|i| {
            let members = format!("c{}", i + 1);
            if i == PROTECTED_AT {
                vec![s("false"), s(""), s("set by the app"), members]
            } else {
                vec![s("true"), s("app"), s("tokenizer"), members]
            }
        })
        .collect();
    assert_eq!(
        first.iter().map(|(_, row)| row.clone()).collect::<Vec<_>>(),
        expected
    );
    // Another pass replaces nothing.
    insert_paragraph_after_block(&editor);
    assert_eq!(rows(), first);
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a token an app's tokenizer makes, over old tokens with NodeState > an old token of the app's class with a field value of its own is kept, where the new token of that class has another, also with a NodeState value of the field's name
#[test]
fn an_old_token_of_the_apps_class_with_a_field_value_of_its_own_is_kept() {
    // The app's tokenizer, also setting a NodeState value named as the
    // class's field.
    let editor = editor_with_app_highlight(Rc::new(AppTokenizer::new(|node| {
        let node = with_kind(app_token(node));
        set_state(&node, &field_named_state(), s("from the tokenizer")).unwrap()
    })));
    update_without_transforms(&editor, || {
        append_stock_tokens(|i, token| {
            let token = app_token(token);
            set_app(&token, "set by the app");
            with_members(i, token)
        })?;
        Ok(())
    });
    insert_paragraph_after_block(&editor);
    let rows = editor
        .read(|| {
            first_block_children()
                .iter()
                .map(|node| {
                    [
                        get_app(node),
                        get_state(node, &field_named_state()).unwrap(),
                    ]
                })
                .collect::<Vec<_>>()
        })
        .unwrap();
    assert!(!rows.is_empty());
    assert!(
        rows.iter().all(|row| *row == [s("set by the app"), s("")]),
        "{rows:?}"
    );
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a token an app's tokenizer makes, over old tokens with NodeState > replacing old tokens a new token adds to keeps the selection where it was: a caret, a range forward and backward, and a range from outside the block
#[test]
fn replacing_old_tokens_keeps_the_selection_where_it_was() {
    // [anchor token, offset, focus token, offset], token -1: the paragraph
    // after the block.
    let cases: [(i32, usize, i32, usize); 4] =
        [(1, 1, 1, 1), (0, 1, 3, 1), (3, 1, 0, 1), (-1, 2, 1, 1)];
    for (anchor_at, anchor_offset, focus_at, focus_offset) in cases {
        let editor = editor_with_app_highlight(app_kind_tokenizer());
        update_without_transforms(&editor, move || {
            let code = append_stock_tokens(with_members)?;
            get_root().append(&[paragraph_of("after")?])?;
            let after = get_root().get_last_child_or_throw()?;
            let at = |i: i32| {
                if i < 0 {
                    after.get_first_child().unwrap()
                } else {
                    code.get_child_at_index(i as usize).unwrap()
                }
            };
            let selection = create_range_selection();
            selection.point_set(
                Which::Anchor,
                at(anchor_at).get_key(),
                anchor_offset,
                PointType::Text,
            )?;
            selection.point_set(
                Which::Focus,
                at(focus_at).get_key(),
                focus_offset,
                PointType::Text,
            )?;
            set_selection(Some(selection));
            Ok(())
        });
        let where_is = || {
            editor
                .read(|| {
                    let selection = get_selection().unwrap();
                    [Which::Anchor, Which::Focus].map(|which| {
                        let point = selection.point(which).unwrap();
                        let node = point.get_node().unwrap();
                        let block = node.get_top_level_element_or_throw().unwrap();
                        let before: usize = node
                            .get_previous_siblings()
                            .iter()
                            .map(NodeRef::get_text_content_size)
                            .sum();
                        (
                            block.get_index_within_parent().unwrap(),
                            before + point.offset,
                        )
                    })
                })
                .unwrap()
        };
        let before = where_is();
        insert_paragraph_after_block(&editor);
        // The tokens were replaced (of the app's class now), and the
        // selection is where it was: the paragraph after the block is now
        // the third block.
        assert!(
            editor
                .read(|| first_block_children().iter().all(is_app))
                .unwrap()
        );
        assert_eq!(
            where_is(),
            before.map(|(block, offset)| (if block == 0 { 0 } else { 2 }, offset))
        );
    }
}

// upstream: lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a token an app's tokenizer makes, over old tokens with NodeState > with a change inside the line that the highlighter replaces, the old tokens a new token adds to before and after it are replaced too, one for one
#[test]
fn old_tokens_around_a_change_are_replaced_too() {
    let editor = editor_with_app_highlight(app_kind_tokenizer());
    update_without_transforms(&editor, || {
        append_stock_tokens(with_members)?;
        Ok(())
    });
    let tokens_before = editor.read(|| first_block_children().len()).unwrap();
    // `1` becomes `1+2`, three tokens: the highlighter replaces it, and the
    // tokens before and after it, which the comparison keeps, are added to.
    update(&editor, || {
        if let Some(one) = text_nodes(&["1"]).first() {
            one.set_text_content("1+2");
        }
        Ok(())
    });
    let rows = editor
        .read(|| {
            first_block_children()
                .iter()
                .map(|node| {
                    (
                        node.get_text_content(),
                        is_app(node),
                        is_code_highlight_node(node)
                            && get_state(node, &kind_state()).unwrap() == kind_of(node),
                        get_state(node, &members_state()).unwrap().len(),
                    )
                })
                .collect::<Vec<_>>()
        })
        .unwrap();
    assert_eq!(
        rows.iter().map(|r| r.0.as_str()).collect::<String>(),
        "let x = 1+2;"
    );
    assert!(rows.len() > tokens_before);
    assert!(
        rows.iter()
            .all(|(_, app, kind, members)| *app && *kind && *members == 1),
        "{rows:?}"
    );
    // The first and the last tokens were kept by the comparison.
    assert_eq!(rows.first().unwrap().0, "let");
    assert_eq!(rows.last().unwrap().0, ";");
}
