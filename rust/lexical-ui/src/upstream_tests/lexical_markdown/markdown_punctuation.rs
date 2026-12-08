//! Ports of `packages/lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts`.
//!
//! Each upstream test also reads the markdown back with `@lexical/mdast`,
//! which the Rust port does not have (rust/PARITY.md); those assertions are
//! left out, and every assertion on `@lexical/markdown` is kept.

use super::support::{Cases, j, markdown_test_editor, run_cases};
use crate::constants::{IS_BOLD, IS_ITALIC, IS_STRIKETHROUGH};
use crate::link::{LinkAttributes, create_link_node};
use crate::markdown::{
    MarkdownExportOptions, MarkdownImportOptions, MultilineElementTransformer, PunctuationMode,
    RegExp, RegExpEnd, RegExpMatch, TextMatchTransformer, Transformer,
    convert_from_markdown_string, convert_from_markdown_string_with_options,
    convert_selection_to_markdown_string_with_options, convert_to_markdown_string,
    convert_to_markdown_string_with_options, generate_nodes_from_markdown_string,
    generate_nodes_from_markdown_string_with_options, transformers,
};
use crate::rich_text::{create_quote_node, is_quote_node};
use crate::upstream_tests::support::update;
use crate::{
    Editor, EditorReadMode, LexicalError, NodeRef, create_paragraph_node, create_text_node,
    get_root, get_selection, select_all,
};
use std::rc::Rc;

const FILE: &str = "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts";
const SOURCE: &str = include_str!("markdown_punctuation.rs");
const NAME: &str = "Markdown punctuation modes";

const BOLD: i32 = IS_BOLD;
const ITALIC: i32 = IS_ITALIC;
const STRIKETHROUGH: i32 = IS_STRIKETHROUGH;

type Runs = Vec<(&'static str, i32)>;
type OwnedRuns = Vec<(String, i32)>;

const CJK_FRIENDLY: PunctuationMode = PunctuationMode::CjkFriendly;
const STRICT: PunctuationMode = PunctuationMode::StrictCommonMark;

fn owned(runs: &Runs) -> OwnedRuns {
    runs.iter().map(|(t, f)| ((*t).to_owned(), *f)).collect()
}

/// `$runs()`: each text node's text and format.
fn current_runs() -> OwnedRuns {
    get_root()
        .get_all_text_nodes()
        .iter()
        .map(|n| (n.get_text_content(), n.text_data().get_format() as i32))
        .collect()
}

fn read_latest<R: 'static>(editor: &Editor, f: impl FnOnce() -> R) -> R {
    editor.read_with_mode(EditorReadMode::Latest, f).unwrap()
}

/// `importRuns(markdown, punctuation)`.
fn import_runs(markdown: &str, punctuation: Option<PunctuationMode>) -> OwnedRuns {
    let editor = markdown_test_editor();
    let markdown = markdown.to_owned();
    update(&editor, move || {
        convert_from_markdown_string_with_options(
            &markdown,
            &transformers(),
            None,
            MarkdownImportOptions {
                punctuation,
                ..Default::default()
            },
        )
    });
    read_latest(&editor, current_runs)
}

/// `exportRuns(runs, punctuation)`.
fn export_runs(runs: &[(String, i32)], punctuation: Option<PunctuationMode>) -> String {
    let editor = markdown_test_editor();
    let runs = runs.to_vec();
    update(&editor, move || {
        let paragraph = create_paragraph_node();
        let children: Vec<NodeRef> = runs
            .iter()
            .map(|(t, f)| {
                let node = create_text_node(t);
                node.set_format(f64::from(*f));
                node
            })
            .collect();
        paragraph.append(&children)?;
        let root = get_root();
        root.clear()?;
        root.append(&[paragraph])
    });
    read_latest(&editor, move || {
        convert_to_markdown_string_with_options(
            &transformers(),
            None,
            MarkdownExportOptions {
                punctuation,
                ..Default::default()
            },
        )
        .unwrap()
    })
}

/// Vitest's `%j` of runs: `[["text",format],...]`.
fn runs_json(runs: &Runs) -> String {
    format!(
        "[{}]",
        runs.iter()
            .map(|(t, f)| format!("[{},{f}]", j(t)))
            .collect::<Vec<_>>()
            .join(",")
    )
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "**你好。**世界"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "中文**「强调」**"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "~~你好。~~세계"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "葛󠄀**(a)**"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "x **(b)**󠄀"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "a“︀**(b)**"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "**y“︁**b"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "**y“︀**b"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "𠀀︎**(y**"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "︎**y**"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "x ~~Done ✔︎~~ y"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "~~a.︀~~"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "x [*a](u)︎_b_*"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "x [*a](u)︎*_*「︎"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "*︎__a__*"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "[︎__a__](https://x.com)"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "b[︎__a__](https://x.com)"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "__「a」__世"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "a**“b”**c"
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports "x **(b)**ᄀ"
#[test]
fn imports() {
    let table: Vec<(&str, Runs, Runs)> = vec![
        (
            "**你好。**世界",
            vec![("你好。", BOLD), ("世界", 0)],
            vec![("**你好。**世界", 0)],
        ),
        (
            "中文**「强调」**",
            vec![("中文", 0), ("「强调」", BOLD)],
            vec![("中文**「强调」**", 0)],
        ),
        (
            "~~你好。~~세계",
            vec![("你好。", STRIKETHROUGH), ("세계", 0)],
            vec![("~~你好。~~세계", 0)],
        ),
        (
            "葛\u{e0100}**(a)**",
            vec![("葛\u{e0100}", 0), ("(a)", BOLD)],
            vec![("葛\u{e0100}**(a)**", 0)],
        ),
        (
            "x **(b)**\u{e0100}",
            vec![("x **(b)**\u{e0100}", 0)],
            vec![("x **(b)**\u{e0100}", 0)],
        ),
        (
            "a“\u{fe00}**(b)**",
            vec![("a“\u{fe00}", 0), ("(b)", BOLD)],
            vec![("a“\u{fe00}**(b)**", 0)],
        ),
        (
            "**y“\u{fe01}**b",
            vec![("y“\u{fe01}", BOLD), ("b", 0)],
            vec![("y“\u{fe01}", BOLD), ("b", 0)],
        ),
        (
            "**y“\u{fe00}**b",
            vec![("**y“\u{fe00}**b", 0)],
            vec![("y“\u{fe00}", BOLD), ("b", 0)],
        ),
        (
            "\u{20000}\u{fe0e}**(y**",
            vec![("\u{20000}\u{fe0e}", 0), ("(y", BOLD)],
            vec![("\u{20000}\u{fe0e}**(y**", 0)],
        ),
        (
            "\u{fe0e}**y**",
            vec![("\u{fe0e}", 0), ("y", BOLD)],
            vec![("\u{fe0e}", 0), ("y", BOLD)],
        ),
        (
            "x ~~Done \u{2714}\u{fe0e}~~ y",
            vec![
                ("x ", 0),
                ("Done \u{2714}\u{fe0e}", STRIKETHROUGH),
                (" y", 0),
            ],
            vec![
                ("x ", 0),
                ("Done \u{2714}\u{fe0e}", STRIKETHROUGH),
                (" y", 0),
            ],
        ),
        (
            "~~a.\u{fe00}~~",
            vec![("a.\u{fe00}", STRIKETHROUGH)],
            vec![("a.\u{fe00}", STRIKETHROUGH)],
        ),
        (
            "x [*a](u)\u{fe0e}_b_*",
            vec![
                ("x ", 0),
                ("*a", 0),
                ("\u{fe0e}", 0),
                ("b", ITALIC),
                ("*", 0),
            ],
            vec![("x ", 0), ("*a", 0), ("\u{fe0e}_b_*", 0)],
        ),
        (
            "x [*a](u)\u{fe0e}*_*「\u{fe0e}",
            vec![
                ("x ", 0),
                ("*a", 0),
                ("\u{fe0e}", 0),
                ("_", ITALIC),
                ("「\u{fe0e}", 0),
            ],
            vec![("x ", 0), ("*a", 0), ("\u{fe0e}*_*「\u{fe0e}", 0)],
        ),
        (
            "*\u{fe0e}__a__*",
            vec![("\u{fe0e}", ITALIC), ("a", ITALIC | BOLD)],
            vec![("\u{fe0e}__a__", ITALIC)],
        ),
        (
            "[\u{fe0e}__a__](https://x.com)",
            vec![("\u{fe0e}", 0), ("a", BOLD)],
            vec![("\u{fe0e}__a__", 0)],
        ),
        (
            "b[\u{fe0e}__a__](https://x.com)",
            vec![("b", 0), ("\u{fe0e}", 0), ("a", BOLD)],
            vec![("b", 0), ("\u{fe0e}__a__", 0)],
        ),
        (
            "__「a」__世",
            vec![("__「a」__世", 0)],
            vec![("__「a」__世", 0)],
        ),
        ("a**“b”**c", vec![("a**“b”**c", 0)], vec![("a**“b”**c", 0)]),
        (
            "x **(b)**\u{1100}",
            vec![("x ", 0), ("(b)", BOLD), ("\u{1100}", 0)],
            vec![("x **(b)**\u{1100}", 0)],
        ),
    ];
    let cases: Cases = table
        .into_iter()
        .map(|(markdown, cjk_friendly, strict)| {
            let name = format!("{NAME} > imports {}", j(markdown));
            let case: Box<dyn FnOnce()> = Box::new(move || {
                let (cjk_friendly, strict) = (owned(&cjk_friendly), owned(&strict));
                assert_eq!(import_runs(markdown, None), cjk_friendly);
                assert_eq!(import_runs(markdown, Some(CJK_FRIENDLY)), cjk_friendly);
                assert_eq!(import_runs(markdown, Some(STRICT)), strict);
            });
            (name, case)
        })
        .collect();
    run_cases(SOURCE, FILE, "imports", cases);
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > takes the import options in $generateNodesFromMarkdownString
#[test]
fn takes_the_import_options_in_generate_nodes_from_markdown_string() {
    let editor = markdown_test_editor();
    let formats = |punctuation: PunctuationMode| -> Vec<i32> {
        crate::upstream_tests::support::update_with(&editor, move || {
            let nodes = generate_nodes_from_markdown_string_with_options(
                "**你好。**世界",
                &transformers(),
                MarkdownImportOptions {
                    punctuation: Some(punctuation),
                    ..Default::default()
                },
            )?;
            let paragraph = &nodes[0];
            assert!(paragraph.is_element());
            Ok(paragraph
                .get_all_text_nodes()
                .iter()
                .map(|n| n.text_data().get_format() as i32)
                .collect())
        })
    };
    assert_eq!(formats(CJK_FRIENDLY), vec![BOLD, 0]);
    assert_eq!(formats(STRICT), vec![0]);
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > takes the export options in $convertSelectionToMarkdownString
#[test]
fn takes_the_export_options_in_convert_selection_to_markdown_string() {
    let editor = markdown_test_editor();
    update(&editor, || {
        let bold = create_text_node("你好。");
        bold.set_format(f64::from(BOLD));
        let paragraph = create_paragraph_node();
        paragraph.append(&[bold, create_text_node("世界")])?;
        let root = get_root();
        root.clear()?;
        root.append(&[paragraph])?;
        select_all()?;
        Ok(())
    });
    let export_selection = |punctuation: PunctuationMode| {
        read_latest(&editor, move || {
            convert_selection_to_markdown_string_with_options(
                &transformers(),
                get_selection().as_ref(),
                MarkdownExportOptions {
                    punctuation: Some(punctuation),
                    ..Default::default()
                },
            )
            .unwrap()
        })
    };
    assert_eq!(export_selection(CJK_FRIENDLY), "**你好。**世界");
    assert_eq!(export_selection(STRICT), "**你好。**&#19990;界");
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > converts nested content in the mode of the outer conversion
#[test]
fn converts_nested_content_in_the_mode_of_the_outer_conversion() {
    // A transformer that converts its content as one written before the
    // options would, with the positional flag.
    let nested = Transformer::MultilineElement(Rc::new(MultilineElementTransformer {
        handle_import_after_start_match: None,
        dependencies: vec!["quote"],
        export: Some(Rc::new(|node, _, _| {
            Ok(if is_quote_node(node) {
                Some(format!(
                    ":::\n{}\n:::",
                    convert_to_markdown_string(&transformers(), Some(node), false)?
                ))
            } else {
                None
            })
        })),
        reg_exp_start: RegExp::of("^:::$", ""),
        reg_exp_end: Some(RegExpEnd {
            optional: false,
            reg_exp: RegExp::of("^:::$", ""),
        }),
        replace: Rc::new(|root_node, _children, _start, _end, lines, _is_import| {
            let quote = create_quote_node(false);
            quote.append(&generate_nodes_from_markdown_string(
                &lines.unwrap_or_default().join("\n"),
                &transformers(),
                false,
                false,
            )?)?;
            root_node.append(&[quote])?;
            Ok(true)
        }),
    }));
    let mut all = vec![nested];
    all.extend(transformers());
    let editor = markdown_test_editor();
    let import_nested = |punctuation: PunctuationMode| {
        let all = all.clone();
        update(&editor, move || {
            convert_from_markdown_string_with_options(
                ":::\n**你好。**世界\n:::",
                &all,
                None,
                MarkdownImportOptions {
                    punctuation: Some(punctuation),
                    ..Default::default()
                },
            )
        });
        read_latest(&editor, current_runs)
    };
    assert_eq!(
        import_nested(CJK_FRIENDLY),
        owned(&vec![("你好。", BOLD), ("世界", 0)])
    );
    assert_eq!(import_nested(STRICT), owned(&vec![("**你好。**世界", 0)]));
    update(&editor, || {
        let bold = create_text_node("你好。");
        bold.set_format(f64::from(BOLD));
        let paragraph = create_paragraph_node();
        paragraph.append(&[bold, create_text_node("世界")])?;
        let quote = create_quote_node(false);
        quote.append(&[paragraph])?;
        let root = get_root();
        root.clear()?;
        root.append(&[quote])
    });
    let export_nested = |punctuation: PunctuationMode| {
        let all = all.clone();
        read_latest(&editor, move || {
            convert_to_markdown_string_with_options(
                &all,
                None,
                MarkdownExportOptions {
                    punctuation: Some(punctuation),
                    ..Default::default()
                },
            )
            .unwrap()
        })
    };
    assert_eq!(export_nested(CJK_FRIENDLY), ":::\n**你好。**世界\n:::");
    assert_eq!(export_nested(STRICT), ":::\n**你好。**&#19990;界\n:::");
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [["你好。",1],["世界",0]]
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [["中文",0],["「强调」",1]]
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [["你好。",4],["세계",0]]
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [["a",0],["“b”",1]]
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [["x",0],["︎",2],["b",0]]
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [["©︎",1],["2024",0]]
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [["︀",1],["b?계",2]]
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [["。",5],["0︎",1],["︀x",0]]
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [["。",4],["a︎b︎",0],["“y”",1]]
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [["p\u000b",0],[".",1],["\u000bq",0]]
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [["x ",0],["Done ✔︎",4],["next",0]]
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [["a<︎",4],["@x.co>",0]]
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [["a<︎",1],["@x.co>",0]]
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [["a&︎",4],["#65;",0]]
// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [["x😀",0],["。y",1],["z",0]]
#[test]
fn exports() {
    let table: Vec<(Runs, &str, &str)> = vec![
        (
            vec![("你好。", BOLD), ("世界", 0)],
            "**你好。**&#19990;界",
            "**你好。**世界",
        ),
        (
            vec![("中文", 0), ("「强调」", BOLD)],
            "中&#25991;**「强调」**",
            "中文**「强调」**",
        ),
        (
            vec![("你好。", STRIKETHROUGH), ("세계", 0)],
            "~~你好。~~&#49464;계",
            "~~你好。~~세계",
        ),
        (
            vec![("a", 0), ("“b”", BOLD)],
            "&#97;**“b”**",
            "&#97;**“b”**",
        ),
        (
            vec![("x", 0), ("\u{fe0e}", ITALIC), ("b", 0)],
            "x*\u{fe0e}*&#98;",
            "x*\u{fe0e}*&#98;",
        ),
        (
            vec![("©\u{fe0e}", BOLD), ("2024", 0)],
            "**©\u{fe0e}**&#50;024",
            "**©\u{fe0e}**&#50;024",
        ),
        (
            vec![("\u{fe00}", BOLD), ("b?계", ITALIC)],
            "**&#65024;***&#98;?계*",
            "**\u{fe00}***&#98;?계*",
        ),
        (
            vec![
                ("。", BOLD | STRIKETHROUGH),
                ("0\u{fe0e}", BOLD),
                ("\u{fe00}x", 0),
            ],
            "**~~。~~&#48;\u{fe0e}**&#65024;x",
            "**~~。~~0\u{fe0e}**\u{fe00}x",
        ),
        (
            vec![
                ("。", STRIKETHROUGH),
                ("a\u{fe0e}b\u{fe0e}", 0),
                ("“y”", BOLD),
            ],
            "~~。~~&#97;\u{fe0e}b&#65038;**“y”**",
            "~~。~~a\u{fe0e}b&#65038;**“y”**",
        ),
        (
            vec![("p\u{b}", 0), (".", BOLD), ("\u{b}q", 0)],
            "p\u{b}**.**\u{b}q",
            "p\u{b}**.**\u{b}q",
        ),
        (
            vec![
                ("x ", 0),
                ("Done \u{2714}\u{fe0e}", STRIKETHROUGH),
                ("next", 0),
            ],
            "x ~~Done \u{2714}&#65038;~~&#110;ext",
            "x ~~Done \u{2714}&#65038;~~&#110;ext",
        ),
        (
            vec![("a<\u{fe0e}", STRIKETHROUGH), ("@x.co>", 0)],
            "~~a<&#65038;~~@x.co>",
            "~~a<&#65038;~~@x.co>",
        ),
        (
            vec![("a<\u{fe0e}", BOLD), ("@x.co>", 0)],
            "**a<\u{fe0e}**@x.co>",
            "**a<\u{fe0e}**@x.co>",
        ),
        (
            vec![("a&\u{fe0e}", STRIKETHROUGH), ("#65;", 0)],
            "~~a&&#65038;~~#65;",
            "~~a&&#65038;~~#65;",
        ),
        (
            vec![("x😀", 0), ("。y", BOLD), ("z", 0)],
            "x&#128512;**。y**z",
            "x😀**。y**z",
        ),
    ];
    let cases: Cases = table
        .into_iter()
        .map(|(runs, strict, cjk_friendly)| {
            let name = format!("{NAME} > exports {}", runs_json(&runs));
            let case: Box<dyn FnOnce()> = Box::new(move || {
                let runs = owned(&runs);
                assert_eq!(export_runs(&runs, None), strict);
                assert_eq!(export_runs(&runs, Some(STRICT)), strict);
                assert_eq!(export_runs(&runs, Some(CJK_FRIENDLY)), cjk_friendly);
                for punctuation in [CJK_FRIENDLY, STRICT] {
                    assert_eq!(import_runs(strict, Some(punctuation)), runs);
                }
                assert_eq!(import_runs(cjk_friendly, None), runs);
            });
            (name, case)
        })
        .collect();
    run_cases(SOURCE, FILE, "exports", cases);
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > reads U+0000 as the U+FFFD that readers replace it with
#[test]
fn reads_u0000_as_the_ufffd_that_readers_replace_it_with() {
    let runs = owned(&vec![("a\0", BOLD), ("b", 0)]);
    for punctuation in [CJK_FRIENDLY, STRICT] {
        let markdown = export_runs(&runs, Some(punctuation));
        assert_eq!(markdown, "**a\0**&#98;");
        assert_eq!(import_runs(&markdown, Some(punctuation)), runs);
    }
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > writes a selector after U+0000 for both CJK-friendly readings
#[test]
fn writes_a_selector_after_u0000_for_both_cjk_friendly_readings() {
    // micromark-extension-cjk-friendly reads the selector as itself,
    // markdown-it-cjk-friendly as the U+FFFD.
    let cases: Vec<(Runs, &str)> = vec![
        (
            vec![("a\0\u{fe0e}", 0), ("“x”", BOLD), (" b", 0)],
            "a\0&#65038;**“x”** b",
        ),
        (
            vec![("x\0\u{fe0e}", BOLD), ("b", 0)],
            "**x\0\u{fe0e}**&#98;",
        ),
    ];
    for (runs, expected) in cases {
        let runs = owned(&runs);
        for punctuation in [CJK_FRIENDLY, STRICT] {
            let markdown = export_runs(&runs, Some(punctuation));
            assert_eq!(markdown, expected);
            assert_eq!(import_runs(&markdown, Some(punctuation)), runs);
        }
    }
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > writes U+0000 and a selector before CJK punctuation as typed
#[test]
fn writes_u0000_and_a_selector_before_cjk_punctuation_as_typed() {
    let runs = owned(&vec![("x\0\u{fe0e}", 0), ("。y", BOLD)]);
    let markdown = export_runs(&runs, Some(CJK_FRIENDLY));
    // Both CJK-friendly readings open the run after the selector, so the
    // selector is written as typed rather than as a reference.
    assert_eq!(markdown, "x\0\u{fe0e}**。y**");
    assert_eq!(import_runs(&markdown, None), runs);
}

/// A text match transformer whose `replace` replaces the node with the
/// node `make` returns, and returns that node's text, or its only child.
fn text_match(
    import_reg_exp: RegExp,
    reg_exp: &str,
    get_end_index: Option<crate::markdown::GetEndIndex>,
    make: impl Fn(&RegExpMatch) -> (NodeRef, NodeRef) + 'static,
) -> Transformer {
    Transformer::TextMatch(Rc::new(TextMatchTransformer {
        dependencies: vec![],
        export: None,
        import_reg_exp: Some(import_reg_exp),
        reg_exp: RegExp::of(reg_exp, ""),
        replace: Some(Rc::new(move |node: &NodeRef, m: &RegExpMatch| {
            let (replacement, text) = make(m);
            node.replace(&replacement, false)?;
            Ok::<_, LexicalError>(Some(text))
        })),
        get_end_index,
        trigger: None,
    }))
}

/// `$createTextNode(text)`, standing for itself.
fn plain(text: &str) -> (NodeRef, NodeRef) {
    let node = create_text_node(text);
    (node.clone(), node)
}

/// A link to `url` holding `text` with its backslash escapes taken out
/// (`text.replace(/\\(.)/g, '$1')`).
fn unescaped_link(url: &str, text: &str) -> (NodeRef, NodeRef) {
    let text = create_text_node(&RegExp::of(r"\\(.)", "g").replace(text, "$1"));
    let link = create_link_node(url, &LinkAttributes::default());
    link.append(std::slice::from_ref(&text)).unwrap();
    (link, text)
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > varies the syntax before link text read with its escapes out
#[test]
fn varies_the_syntax_before_link_text_read_with_its_escapes_out() {
    // A link whose text has its escapes taken out, which the URL holds too.
    let unescaped = text_match(
        RegExp::of(r"\[((?:\\.|[^\]\\])*)\]\(([^)]*)\)", ""),
        r"\[((?:\\.|[^\]\\])*)\]\(([^)]*)\)$",
        None,
        |m| unescaped_link(m.str(2), m.str(1)),
    );
    let mut all = vec![unescaped];
    all.extend(transformers());
    let editor = markdown_test_editor();
    update(&editor, move || {
        convert_from_markdown_string_with_options(
            "[\u{fe0e}\\_x_](u\u{fe0e}_x_)",
            &all,
            None,
            MarkdownImportOptions {
                punctuation: Some(CJK_FRIENDLY),
                ..Default::default()
            },
        )
    });
    // The selector varies the `[`, not the `u` before the copy in the URL.
    assert_eq!(
        read_latest(&editor, current_runs),
        owned(&vec![("\u{fe0e}", 0), ("x", ITALIC)])
    );
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > varies the character before content wherever it stands in the match
#[test]
fn varies_the_character_before_content_wherever_it_stands_in_the_match() {
    // Syntax with a letter before the content, content that starts the
    // match, and content after a selector in the syntax.
    let keyword = text_match(
        RegExp::of(r"\{@k ([^}]*)\}", ""),
        r"\{@k ([^}]*)\}$",
        None,
        |m| plain(m.str(1)),
    );
    let bangs = text_match(
        RegExp::of("(\u{fe0e}[^!]*)!!", ""),
        "(\u{fe0e}[^!]*)!!$",
        None,
        |m| plain(m.str(1)),
    );
    // A link whose text has its escapes taken out, found by its opening
    // alone, which getEndIndex ends.
    let opened_link = text_match(
        RegExp::of(r"\{\{([^|}]*)\|", ""),
        r"\{\{([^|}]*)\|[^}]*\}\}$",
        Some(Rc::new(|_node: &NodeRef, m: &RegExpMatch| {
            let input: Vec<u16> = m.input.encode_utf16().collect();
            Ok((m.index..input.len().saturating_sub(1))
                .find(|&i| input[i] == u16::from(b'}') && input[i + 1] == u16::from(b'}'))
                .map(|end| end + 2))
        })),
        |m| unescaped_link("u", m.str(1)),
    );
    // Upstream's QUESTIONS reads a regular expression without the `d`
    // flag, as in a browser without it; every Rust RegExp gives the ranges
    // of its groups, so this one finds the group as BANGS does.
    let questions = text_match(
        RegExp::of("(\u{fe0e}[^?]*)\\?\\?", ""),
        "(\u{fe0e}[^?]*)\\?\\?$",
        None,
        |m| plain(m.str(1)),
    );
    // Content that no group holds, and the same after a copy of it.
    let piped = text_match(
        RegExp::of("\u{fe0e}\\*\\*“x”\\*\\*\\|\u{fe0e}\\*\\*“x”\\*\\*", ""),
        "\u{fe0e}\\*\\*“x”\\*\\*\\|\u{fe0e}\\*\\*“x”\\*\\*$",
        None,
        |m| {
            let text = m.text();
            plain(&text[text.find('|').expect("a pipe") + 1..])
        },
    );
    let sliced_keyword = text_match(
        RegExp::of(r"\{@s [^}]*\}", ""),
        r"\{@s [^}]*\}$",
        None,
        |m| {
            let units: Vec<u16> = m.text().encode_utf16().collect();
            plain(&String::from_utf16(&units[4..units.len() - 1]).unwrap())
        },
    );
    // Content after a selector in the syntax.
    let wiki_link = text_match(
        RegExp::of(r"\[\[([^|\]]*)\|([^\]]*)\]\]", ""),
        r"\[\[([^|\]]*)\|([^\]]*)\]\]$",
        None,
        |m| plain(m.str(2)),
    );
    // The same, with group indices (`d`): the importer moves them with the
    // match it keeps for what is left of the text after an earlier match.
    let wiki_link_with_indices = text_match(
        RegExp::of(r"\(\(([^|)]*)\|([^)]*)\)\)", "d"),
        r"\(\(([^|)]*)\|([^)]*)\)\)$",
        None,
        |m| plain(m.str(2)),
    );
    let mut all = vec![
        keyword,
        bangs,
        wiki_link,
        wiki_link_with_indices,
        sliced_keyword,
        piped,
        questions,
        opened_link,
    ];
    all.extend(transformers());
    let editor = markdown_test_editor();
    let import_text = |markdown: &'static str| {
        let all = all.clone();
        update(&editor, move || {
            convert_from_markdown_string_with_options(
                markdown,
                &all,
                None,
                MarkdownImportOptions {
                    punctuation: Some(CJK_FRIENDLY),
                    ..Default::default()
                },
            )
        });
        read_latest(&editor, current_runs)
    };
    // The selector varies the space, not the `{`, so `**` stays literal.
    assert_eq!(
        import_text("{@k \u{fe0e}**“x”**}"),
        owned(&vec![("\u{fe0e}**“x”**", 0)])
    );
    // The selector varies the `中` before the match, so `**` opens.
    assert_eq!(
        import_text("中\u{fe0e}**“x”**!! b"),
        owned(&vec![("中\u{fe0e}", 0), ("“x”", BOLD), (" b", 0)])
    );
    // The selector varies the `|`, not the `u` before the selector in the
    // target, so `**` opens.
    assert_eq!(
        import_text("[[u\u{fe0e}y|\u{fe0e}**“x”**]]"),
        owned(&vec![("\u{fe0e}", 0), ("“x”", BOLD)])
    );
    // Nor the `a` before a copy of the text in the target.
    assert_eq!(
        import_text("[[a\u{fe0e}**“x”**|\u{fe0e}**“x”**]]"),
        owned(&vec![("\u{fe0e}", 0), ("“x”", BOLD)])
    );
    assert_eq!(
        import_text("{@s \u{fe0e}**“x”**}"),
        owned(&vec![("\u{fe0e}**“x”**", 0)])
    );
    // Found at the match's start, after the `中`.
    assert_eq!(
        import_text("中\u{fe0e}**“x”**??"),
        owned(&vec![("中\u{fe0e}", 0), ("“x”", BOLD)])
    );
    // The copy after the match's start, before which is the `|`.
    assert_eq!(
        import_text("a\u{fe0e}**“x”**|\u{fe0e}**“x”**"),
        owned(&vec![("a\u{fe0e}", 0), ("“x”", BOLD)])
    );
    // The `{`, not the `u` before a copy of the text after the `|`.
    assert_eq!(
        import_text("{{\u{fe0e}\\_x_|u\u{fe0e}_x_}}"),
        owned(&vec![("\u{fe0e}", 0), ("x", ITALIC)])
    );
    assert_eq!(
        import_text("a *b* ((u\u{fe0e}y|\u{fe0e}**“x”**))"),
        owned(&vec![
            ("a ", 0),
            ("b", ITALIC),
            (" \u{fe0e}", 0),
            ("“x”", BOLD)
        ])
    );
    // Content that starts the text of a link: the selector varies the `[`.
    assert_eq!(
        import_text("[\u{fe0e}**“x”**!!](u)"),
        owned(&vec![("\u{fe0e}", 0), ("“x”", BOLD)])
    );
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > reads null and an options object with the merge flag as before
#[test]
fn reads_the_flags_and_options_with_the_merge_flag_as_before() {
    // JS's `null` for the flag reads as `false`, which Rust passes as it
    // is; an options object with the positional merge flag is the options
    // form with `should_merge_adjacent_lines`.
    let editor = markdown_test_editor();
    let import_text = |options: Option<MarkdownImportOptions>,
                       should_merge_adjacent_lines: bool| {
        update(&editor, move || match options {
            None => convert_from_markdown_string(
                "a\nb",
                &transformers(),
                None,
                false,
                should_merge_adjacent_lines,
            ),
            Some(options) => convert_from_markdown_string_with_options(
                "a\nb",
                &transformers(),
                None,
                MarkdownImportOptions {
                    should_merge_adjacent_lines: options.should_merge_adjacent_lines
                        || should_merge_adjacent_lines,
                    ..options
                },
            ),
        });
        read_latest(&editor, || get_root().get_text_content())
    };
    assert_eq!(import_text(None, false), "a\nb");
    assert_eq!(import_text(None, true), "a b");
    assert_eq!(
        import_text(
            Some(MarkdownImportOptions {
                punctuation: Some(STRICT),
                ..Default::default()
            }),
            true
        ),
        "a b"
    );
    assert_eq!(
        read_latest(&editor, || convert_to_markdown_string(
            &transformers(),
            None,
            false
        )
        .unwrap()),
        "a b"
    );
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports a long paragraph of one-character pieces
#[test]
fn exports_a_long_paragraph_of_one_character_pieces() {
    let runs: Vec<(String, i32)> = (0..4000)
        .map(|i| ((i % 10).to_string(), if i % 2 == 1 { BOLD } else { ITALIC }))
        .collect();
    assert!(export_runs(&runs, None).starts_with("*0***1***2*"));
}
