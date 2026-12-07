//! Ports of `packages/lexical-link/src/__tests__/unit/ToggleLinkOnAutoLink.test.ts`.
//!
//! `$toggleLink(url)` inside an `AutoLinkNode` set the autolink's URL in
//! place and left it an `AutoLinkNode`, whose URL `AutoLinkExtension`
//! re-derives from its text on the next transform of its text node: the URL
//! the user set was lost (https://github.com/meta/lexical/issues/9821). It
//! now makes the autolink a `LinkNode` with the same children.

use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::link::{
    AutoLinkAttributes, AutoLinkConfigOverrides, LinkAttributes, LinkMatcher, auto_link_extension,
    create_link_matcher_with_reg_exp, create_link_node, is_auto_link_node, is_link_node,
    link_extension, toggle_link,
};
use crate::{
    LexicalExtension, NodeRef, PointType, UpdateOptions, Which, config_extension,
    create_node_selection, create_paragraph_node, create_range_selection, create_text_node,
    define_extension, get_root, get_selection, set_selection,
};
use regex::Regex;
use std::rc::Rc;

fn matcher() -> LinkMatcher {
    create_link_matcher_with_reg_exp(
        Regex::new(r"t\d+z").unwrap(),
        Some(Rc::new(|text: &str| format!("https://al.test/{text}"))),
    )
}

fn build_editor_with(name: &str, matchers: Vec<LinkMatcher>) -> LexicalEditorWithDispose {
    build_editor_from_extensions([define_extension(LexicalExtension {
        dependencies: vec![
            link_extension().into(),
            config_extension(
                &auto_link_extension(),
                [AutoLinkConfigOverrides {
                    matchers: Some(matchers),
                    ..AutoLinkConfigOverrides::default()
                }],
            ),
        ],
        ..LexicalExtension::<(), (), ()>::new(name, ())
    })
    .into()])
    .unwrap()
}

fn build_editor() -> LexicalEditorWithDispose {
    build_editor_with("toggle-link-on-autolink-host", vec![matcher()])
}

fn discrete() -> UpdateOptions {
    UpdateOptions {
        discrete: true,
        ..UpdateOptions::default()
    }
}

fn paragraph() -> NodeRef {
    let paragraph = get_root().get_first_child().expect("a paragraph");
    assert!(paragraph.is_element(), "expected a paragraph");
    paragraph
}

/// `$link()`.
fn link() -> NodeRef {
    paragraph()
        .get_children()
        .into_iter()
        .find(is_link_node)
        .expect("expected a link")
}

fn set_up(editor: &LexicalEditorWithDispose) {
    editor
        .update(
            || {
                let root = get_root();
                root.clear()?;
                let paragraph = create_paragraph_node();
                paragraph.append(&[create_text_node("see t30z now")])?;
                root.append(&[paragraph])
            },
            discrete(),
        )
        .unwrap();
}

/// Selects the text of the link's first child, 0 to 4, and toggles `url`.
fn toggle_in_link(
    editor: &LexicalEditorWithDispose,
    url: &'static str,
    attributes: LinkAttributes,
) {
    editor
        .update(
            move || {
                let text = link().get_first_child().expect("a child");
                assert!(text.is_text(), "expected a TextNode");
                text.select(Some(0), Some(4))?;
                toggle_link(Some(url), &attributes)
            },
            discrete(),
        )
        .unwrap();
}

// upstream: lexical-link/src/__tests__/unit/ToggleLinkOnAutoLink.test.ts::$toggleLink inside an autolink > keeps the URL it set after an edit of the text
#[test]
fn keeps_the_url_it_set_after_an_edit_of_the_text() {
    let editor = build_editor();
    set_up(&editor);
    assert!(editor.read(|| is_auto_link_node(&link())).unwrap());
    toggle_in_link(&editor, "https://u1.test", LinkAttributes::default());
    assert_eq!(
        editor.read(|| link().get_url()).unwrap().as_deref(),
        Some("https://u1.test")
    );
    assert!(!editor.read(|| is_auto_link_node(&link())).unwrap());
    assert_eq!(editor.read(|| link().get_text_content()).unwrap(), "t30z");
    // The next transform of the link's text (an edit; a load).
    editor
        .update(
            || {
                link().get_first_child_or_throw()?.mark_dirty();
                Ok(())
            },
            discrete(),
        )
        .unwrap();
    assert_eq!(
        editor.read(|| link().get_url()).unwrap().as_deref(),
        Some("https://u1.test")
    );
    // And AutoLink does not make an autolink of its text again.
    assert!(
        editor
            .read(|| link().get_children().iter().all(NodeRef::is_text))
            .unwrap()
    );
}

fn url_target_title() -> (Option<String>, Option<String>, Option<String>) {
    let link = link();
    (link.get_url(), link.get_target(), link.get_title())
}

// upstream: lexical-link/src/__tests__/unit/ToggleLinkOnAutoLink.test.ts::$toggleLink inside an autolink > keeps the target and title of the autolink unless it sets them
#[test]
fn keeps_the_target_and_title_of_the_autolink_unless_it_sets_them() {
    let with_attrs = matcher();
    let editor = build_editor_with(
        "toggle-link-on-autolink-attrs-host",
        vec![Rc::new(move |text: &str| {
            let mut result = with_attrs(text)?;
            result.attributes = Some(AutoLinkAttributes {
                target: Some(Some("_blank".to_owned())),
                title: Some(Some("Match".to_owned())),
                ..AutoLinkAttributes::default()
            });
            Some(result)
        })],
    );
    set_up(&editor);
    toggle_in_link(&editor, "https://u1.test", LinkAttributes::default());
    assert_eq!(
        editor.read(url_target_title).unwrap(),
        (
            Some("https://u1.test".to_owned()),
            Some("_blank".to_owned()),
            Some("Match".to_owned())
        )
    );
    toggle_in_link(
        &editor,
        "https://u2.test",
        LinkAttributes {
            target: Some(None),
            title: Some(Some("Mine".to_owned())),
            ..LinkAttributes::default()
        },
    );
    assert_eq!(
        editor.read(url_target_title).unwrap(),
        (
            Some("https://u2.test".to_owned()),
            None,
            Some("Mine".to_owned())
        )
    );
}

fn selected_text() -> Option<String> {
    get_selection().map(|selection| selection.get_text_content().unwrap())
}

// upstream: lexical-link/src/__tests__/unit/ToggleLinkOnAutoLink.test.ts::$toggleLink inside an autolink > with the autolink itself selected, keeps what it holds selected
#[test]
fn with_the_autolink_itself_selected_keeps_what_it_holds_selected() {
    let editor = build_editor();
    set_up(&editor);
    editor
        .update(
            || {
                let selection = create_node_selection();
                selection.add(link().get_key());
                set_selection(Some(selection));
                toggle_link(Some("https://u1.test"), &LinkAttributes::default())
            },
            discrete(),
        )
        .unwrap();
    assert_eq!(
        editor
            .read(|| {
                let link = link();
                (is_auto_link_node(&link), link.get_url(), selected_text())
            })
            .unwrap(),
        (
            false,
            Some("https://u1.test".to_owned()),
            Some("t30z".to_owned())
        )
    );
    // The link holds the text, not the autolink (a link around it).
    assert!(
        editor
            .read(|| link().get_children().iter().all(NodeRef::is_text))
            .unwrap()
    );
}

// upstream: lexical-link/src/__tests__/unit/ToggleLinkOnAutoLink.test.ts::$toggleLink inside an autolink > with the autolink itself selected next to the same link, keeps its text selected
#[test]
fn with_the_autolink_itself_selected_next_to_the_same_link_keeps_its_text_selected() {
    let editor = build_editor();
    editor
        .update(
            || {
                let root = get_root();
                root.clear()?;
                // The attributes $toggleLink gives, so the links merge.
                let manual = create_link_node(
                    "https://u1.test",
                    &LinkAttributes {
                        rel: Some(Some("noreferrer".to_owned())),
                        ..LinkAttributes::default()
                    },
                );
                manual.append(&[create_text_node("see ")])?;
                let paragraph = create_paragraph_node();
                paragraph.append(&[manual, create_text_node("t30z now")])?;
                root.append(&[paragraph])
            },
            discrete(),
        )
        .unwrap();
    editor
        .update(
            || {
                let auto = paragraph()
                    .get_children()
                    .into_iter()
                    .find(is_auto_link_node)
                    .expect("expected an autolink");
                let selection = create_node_selection();
                selection.add(auto.get_key());
                set_selection(Some(selection));
                toggle_link(Some("https://u1.test"), &LinkAttributes::default())
            },
            discrete(),
        )
        .unwrap();
    assert_eq!(
        editor
            .read(|| {
                let paragraph = paragraph();
                (
                    paragraph
                        .get_children()
                        .iter()
                        .filter(|n| is_link_node(n))
                        .count(),
                    paragraph.get_text_content(),
                    selected_text(),
                )
            })
            .unwrap(),
        (1, "see t30z now".to_owned(), Some("t30z".to_owned()))
    );
}

/// The parametrized `with a selection ${name}, makes it a link and keeps
/// the URL`.
fn range_selection_makes_a_link(from: usize, to: usize, expected: &[&str]) {
    let editor = build_editor();
    set_up(&editor);
    editor
        .update(
            move || {
                let children = paragraph().get_children();
                let (plain, auto) = (&children[0], &children[1]);
                assert!(plain.is_text() && is_auto_link_node(auto), "expected text");
                let auto_text = auto.get_first_child().expect("a child");
                assert!(auto_text.is_text(), "expected a TextNode");
                let selection = create_range_selection();
                if from < 4 {
                    selection.point_set(Which::Anchor, plain.get_key(), from, PointType::Text)?;
                } else {
                    selection.point_set(
                        Which::Anchor,
                        auto_text.get_key(),
                        from - 4,
                        PointType::Text,
                    )?;
                }
                selection.point_set(Which::Focus, auto_text.get_key(), to - 4, PointType::Text)?;
                set_selection(Some(selection));
                toggle_link(Some("https://u1.test"), &LinkAttributes::default())
            },
            discrete(),
        )
        .unwrap();
    // The next transform of the text (an edit; a load).
    editor
        .update(
            || {
                for node in get_root().get_all_text_nodes() {
                    node.mark_dirty();
                }
                Ok(())
            },
            discrete(),
        )
        .unwrap();
    let shape = editor
        .read(|| {
            paragraph()
                .get_children()
                .iter()
                .map(|n| {
                    if is_link_node(n) {
                        format!(
                            "{}<{}>({})",
                            if is_auto_link_node(n) { "auto" } else { "link" },
                            n.get_url().unwrap_or_default(),
                            n.get_text_content()
                        )
                    } else {
                        format!("\"{}\"", n.get_text_content())
                    }
                })
                .collect::<Vec<_>>()
        })
        .unwrap();
    assert_eq!(shape, expected);
}

// upstream: lexical-link/src/__tests__/unit/ToggleLinkOnAutoLink.test.ts::$toggleLink inside an autolink > with a selection from plain text into the autolink, makes it a link and keeps the URL
#[test]
fn with_a_selection_from_plain_text_into_the_autolink_makes_it_a_link_and_keeps_the_url() {
    range_selection_makes_a_link(0, 6, &["link<https://u1.test>(see t30z)", "\" now\""]);
}

// upstream: lexical-link/src/__tests__/unit/ToggleLinkOnAutoLink.test.ts::$toggleLink inside an autolink > with a selection in part of the autolink, makes it a link and keeps the URL
#[test]
fn with_a_selection_in_part_of_the_autolink_makes_it_a_link_and_keeps_the_url() {
    range_selection_makes_a_link(
        5,
        7,
        &["\"see \"", "link<https://u1.test>(t30z)", "\" now\""],
    );
}
