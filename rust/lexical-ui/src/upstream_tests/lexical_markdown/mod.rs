//! Ports of `packages/lexical-markdown`'s unit tests.

mod code_block_fence_indent;
mod code_block_info_string;
mod code_block_leading_blank_line;
mod code_block_line_breaks;
mod escaped_backslash_hard_line_break;
mod issue5366_repro;
#[allow(clippy::module_inception)]
mod lexical_markdown;
mod markdown_empty_paragraph;
mod markdown_escaping;
mod markdown_punctuation;
mod markdown_shortcuts_active_editor;
mod markdown_shortcuts_replaced_node;
mod markdown_transformers;
mod retained_text_match_import;
mod support;
