//! Ports of `packages/lexical-selection/src/__tests__/unit/StyleRoundTrip.property.test.ts`.
//!
//! `$patchStyle` parses a style with `getStyleObjectFromCSS`, changes the
//! object, and writes it back with `getCSSFromStyleObject`. Property test
//! over styles of up to three declarations whose values are built from
//! pieces that are easy to get wrong (quotes, parentheses, comments, `;`,
//! `:`, backslashes), well formed or not:
//!
//! - parsing what was written gives back what was parsed;
//! - a patched property reads back with its new value, and the others keep
//!   theirs;
//! - patching again with the same value writes the same string.
//!
//! Upstream draws the styles with fast-check (seed 42, 200 runs), which the
//! crate cannot depend on. This port draws them from the same distributions
//! with a seeded generator (mulberry32), without shrinking. Upstream's
//! `STYLE_ROUND_TRIP_RUNS` override is not ported.

use crate::extension::build_editor_from_extensions;
use crate::selection::{
    StylePatchTarget, StylePatchValue, get_css_from_style_object, patch_style_text,
};
use crate::{
    LexicalExtension, StyleObject, UpdateOptions, create_paragraph_node, create_text_node,
    define_extension, get_root, get_style_object_from_css,
};
use std::cell::RefCell;
use std::collections::BTreeMap;
use std::rc::Rc;

const RUNS: usize = 200;

const VALUE_PIECES: &[&str] = &[
    "red",
    "Arial",
    "\"Courier New\"",
    "'A'",
    "12px",
    "url(a.png)",
    "calc(1px + 2px)",
    "!important",
    "\"",
    "'",
    "(",
    ")",
    ";",
    ":",
    " ",
    "\\",
    "/*c*/",
    "/*",
    "*/",
    "/",
    "*",
];

const PROPERTIES: &[&str] = &["color", "font-family", "margin"];

/// `mulberry32(seed)`.
fn mulberry32(seed: u32) -> impl FnMut() -> f64 {
    let mut a = seed;
    move || {
        a = a.wrapping_add(0x6d2b_79f5);
        let mut t = a;
        t = (t ^ (t >> 15)).wrapping_mul(t | 1);
        t ^= t.wrapping_add((t ^ (t >> 7)).wrapping_mul(t | 61));
        f64::from(t ^ (t >> 14)) / 4_294_967_296.0
    }
}

/// `styleArbitrary`: up to three declarations (`property: value`, the
/// value up to six pieces), joined with `; `.
fn styles(count: usize) -> Vec<String> {
    let mut rnd = mulberry32(42);
    let mut pick = move |n: usize| (rnd() * n as f64) as usize;
    (0..count)
        .map(|_| {
            (0..pick(4))
                .map(|_| {
                    let property = PROPERTIES[pick(PROPERTIES.len())];
                    let value: String = (0..pick(7))
                        .map(|_| VALUE_PIECES[pick(VALUE_PIECES.len())])
                        .collect();
                    format!("{property}: {value}")
                })
                .collect::<Vec<_>>()
                .join("; ")
        })
        .collect()
}

/// The properties, not their order, as `toEqual` compares them.
fn properties(styles: &StyleObject) -> BTreeMap<String, String> {
    styles
        .iter()
        .map(|(k, v)| (k.to_owned(), v.to_owned()))
        .collect()
}

/// `patch(css, key, value)`.
fn patch(css: &str, key: &str, value: &str) -> String {
    let mut styles = get_style_object_from_css(css);
    styles.insert(key, value);
    get_css_from_style_object(&styles)
}

// upstream: lexical-selection/src/__tests__/unit/StyleRoundTrip.property.test.ts::style round trip > parsing what was written gives back what was parsed
#[test]
fn parsing_what_was_written_gives_back_what_was_parsed() {
    for css in styles(RUNS) {
        let parsed = get_style_object_from_css(&css);
        assert_eq!(
            properties(&get_style_object_from_css(&get_css_from_style_object(
                &parsed
            ))),
            properties(&parsed),
            "{css}"
        );
    }
}

// upstream: lexical-selection/src/__tests__/unit/StyleRoundTrip.property.test.ts::style round trip > a patch reads back, keeps the other properties and is stable
#[test]
fn a_patch_reads_back_keeps_the_other_properties_and_is_stable() {
    for css in styles(RUNS) {
        let mut expected = get_style_object_from_css(&css);
        expected.insert("color", "blue");
        let once = patch(&css, "color", "blue");
        assert_eq!(
            properties(&get_style_object_from_css(&once)),
            properties(&expected),
            "{css}"
        );
        assert_eq!(patch(&once, "color", "blue"), once, "{css}");
    }
}

/// The parametrized `$patchStyleText on a style left open at the end`.
fn patch_style_text_on_a_style_left_open(style: &'static str) {
    let editor = build_editor_from_extensions([define_extension(
        LexicalExtension::<(), (), ()>::new("style-round-trip", ()),
    )
    .into()])
    .unwrap();
    let discrete = || UpdateOptions {
        discrete: true,
        ..UpdateOptions::default()
    };
    editor
        .update(
            move || {
                let text = create_text_node("hello");
                text.set_style(style);
                let paragraph = create_paragraph_node();
                paragraph.append(&[text])?;
                get_root().append(&[paragraph])
            },
            discrete(),
        )
        .unwrap();
    let mut styles = vec![];
    let seen: Rc<RefCell<Vec<Option<String>>>> = Rc::default();
    for color in ["red", "blue", "blue"] {
        let seen = seen.clone();
        editor
            .update(
                move || {
                    let text = get_root().get_all_text_nodes()[0].clone();
                    let selection = text.select(Some(0), Some(text.get_text_content_size()))?;
                    let compute = move |current: Option<&str>, _: &StylePatchTarget<'_>| {
                        seen.borrow_mut().push(current.map(str::to_owned));
                        color.to_owned()
                    };
                    patch_style_text(
                        &selection,
                        &[("color", StylePatchValue::Compute(Rc::new(compute)))],
                    )
                },
                discrete(),
            )
            .unwrap();
        styles.push(
            editor
                .read(|| {
                    get_root().get_all_text_nodes()[0]
                        .get_latest()
                        .text()
                        .expect("a text node")
                        .get_style()
                        .to_owned()
                })
                .unwrap(),
        );
    }
    assert_eq!(
        get_style_object_from_css(&styles[0]).get("color"),
        Some("red")
    );
    assert_eq!(
        get_style_object_from_css(&styles[1]).get("color"),
        Some("blue")
    );
    // The patch function sees the color the previous patch wrote.
    assert_eq!(
        *seen.borrow(),
        [None, Some("red".to_owned()), Some("blue".to_owned())]
    );
    assert_eq!(styles[2], styles[1]);
}

// upstream: lexical-selection/src/__tests__/unit/StyleRoundTrip.property.test.ts::$patchStyleText on a style left open at the end > font-family: "Arial
#[test]
fn patch_style_text_on_an_open_string() {
    patch_style_text_on_a_style_left_open("font-family: \"Arial");
}

// upstream: lexical-selection/src/__tests__/unit/StyleRoundTrip.property.test.ts::$patchStyleText on a style left open at the end > background-image: url(a.png
#[test]
fn patch_style_text_on_an_open_url() {
    patch_style_text_on_a_style_left_open("background-image: url(a.png");
}
