//! `@lexical/markdown` (the `markdown` feature), from
//! `packages/lexical-markdown/src`: markdown import
//! (`$convertFromMarkdownString`), export (`$convertToMarkdownString`,
//! `$convertSelectionToMarkdownString`), the transformers
//! (`MarkdownTransformers.ts`) and the markdown shortcuts
//! (`registerMarkdownShortcuts`).
//!
//! Upstream's transformers are JS regular expressions, and custom
//! transformers bring their own; [`RegExp`] is a small JS regular
//! expression engine of this module's, so the feature needs no
//! third-party crate (rust/PARITY.md).

mod import_text_format_transformer;
mod import_text_match_transformer;
mod import_text_transformers;
mod is_cjk_character;
mod markdown_export;
mod markdown_import;
mod markdown_shortcuts;
mod markdown_transformers;
mod reg_exp;
mod reg_exp_tables;
mod utils;

pub use markdown_export::traverse_blocks;
pub use markdown_import::import_markdown_nodes;
pub use markdown_shortcuts::register_markdown_shortcuts;
pub use markdown_transformers::{
    CodeSpanDelimiter, ElementExport, ElementReplace, ElementTransformer, ExportChildren,
    ExportFormat, GetEndIndex, HandleImportAfterStartMatch, MultilineElementTransformer,
    MultilineImportArgs, MultilineImportResult, MultilineReplace, RegExpEnd, TextFormatTransformer,
    TextMatchExport, TextMatchReplace, TextMatchTransformer, Transformer, bold_italic_star,
    bold_italic_underscore, bold_star, bold_underscore, check_list, code, code_fence_state,
    code_meta_state, create_markdown_line_break_node, element_transformers,
    get_code_span_delimiter, get_link_label_opener, hard_line_break_state, heading, highlight,
    inline_code, is_table_row_divider, italic_star, italic_underscore, link, list_marker_state,
    multiline_element_transformers, normalize_markdown, ordered_list,
    parse_markdown_hard_line_break, quote, strikethrough, text_format_transformers,
    text_match_transformers, transformers, unordered_list,
};
pub use reg_exp::{RegExp, RegExpMatch};
pub use utils::PunctuationMode;
#[cfg(test)]
pub(crate) use utils::unescape_text;

use crate::{LexicalError, NodeRef, SelectionRef, get_root, get_selection};

/// `MarkdownImportOptions`: options for markdown import.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct MarkdownImportOptions {
    /// `shouldPreserveNewLines`: preserve new lines between conversions.
    pub should_preserve_new_lines: bool,
    /// `shouldMergeAdjacentLines`: merge adjacent non-empty lines into one
    /// paragraph, as CommonMark does. Not applicable with
    /// `should_preserve_new_lines`.
    pub should_merge_adjacent_lines: bool,
    /// `punctuation`: how emphasis markers beside punctuation are read.
    /// `None` (JS `undefined`) is the mode of the import this one runs
    /// within, by default [`PunctuationMode::CjkFriendly`], which reads
    /// markdown such as `**你好。**世界` as its CJK writer meant and
    /// everything else as CommonMark does.
    pub punctuation: Option<PunctuationMode>,
}

/// `MarkdownExportOptions`: options for markdown export.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct MarkdownExportOptions {
    /// `shouldPreserveNewLines`: preserve new lines between conversions.
    pub should_preserve_new_lines: bool,
    /// `punctuation`: which readers the emphasis markers are written for.
    /// `None` (JS `undefined`) is the mode of the export this one runs
    /// within, by default [`PunctuationMode::StrictCommonMark`], which
    /// writes a character reference where a marker beside punctuation
    /// would otherwise not open or close (`**你好。**&#19990;界`), so that
    /// every CommonMark, GFM and CJK-friendly reader reads it the same way
    /// (but for the corner cases upstream's `MarkdownExportOptions` lists).
    /// [`PunctuationMode::CjkFriendly`] writes such CJK text as typed
    /// (`**你好。**世界`), for readers that follow the CJK-friendly
    /// amendment, such as import here.
    pub punctuation: Option<PunctuationMode>,
}

/// `$importMarkdown(markdown, container, transformers, options)`.
fn import_markdown(
    markdown: &str,
    container: &NodeRef,
    transformers: &[Transformer],
    options: MarkdownImportOptions,
) -> Result<(), LexicalError> {
    utils::with_import_punctuation(options.punctuation, || {
        let sanitized_markdown = if options.should_preserve_new_lines {
            markdown.to_owned()
        } else {
            normalize_markdown(markdown, options.should_merge_adjacent_lines)
        };
        import_markdown_nodes(
            &sanitized_markdown,
            container,
            transformers,
            options.should_preserve_new_lines,
        )
    })
}

/// `$convertFromMarkdownString(markdown, transformers, node,
/// shouldPreserveNewLines, shouldMergeAdjacentLines)`: replaces the
/// children of `node` (the root by default) with the markdown's nodes, and
/// moves a selection, if there is one, to the start.
/// `should_merge_adjacent_lines` merges adjacent non-empty lines as
/// CommonMark does, unless `should_preserve_new_lines`.
/// [`convert_from_markdown_string_with_options`] takes
/// [`MarkdownImportOptions`] instead.
pub fn convert_from_markdown_string(
    markdown: &str,
    transformers: &[Transformer],
    node: Option<&NodeRef>,
    should_preserve_new_lines: bool,
    should_merge_adjacent_lines: bool,
) -> Result<(), LexicalError> {
    convert_from_markdown_string_with_options(
        markdown,
        transformers,
        node,
        MarkdownImportOptions {
            should_preserve_new_lines,
            should_merge_adjacent_lines,
            punctuation: None,
        },
    )
}

/// `$convertFromMarkdownString(markdown, transformers, node, options)`:
/// [`convert_from_markdown_string`] with [`MarkdownImportOptions`], which
/// JS takes in the place of `shouldPreserveNewLines`.
pub fn convert_from_markdown_string_with_options(
    markdown: &str,
    transformers: &[Transformer],
    node: Option<&NodeRef>,
    options: MarkdownImportOptions,
) -> Result<(), LexicalError> {
    let root = node.cloned().unwrap_or_else(get_root);
    root.clear()?;
    import_markdown(markdown, &root, transformers, options)?;
    if get_selection().is_some() {
        root.select_start()?;
    }
    Ok(())
}

/// `$generateNodesFromMarkdownString(markdown, transformers,
/// shouldPreserveNewLines, shouldMergeAdjacentLines)`: the markdown's
/// nodes, imported into an `ArtificialNode__DO_NOT_USE` and taken out of
/// it, not attached to the document, for the caller to insert (with
/// `selection.insertNodes()`, say).
/// [`generate_nodes_from_markdown_string_with_options`] takes
/// [`MarkdownImportOptions`] instead.
pub fn generate_nodes_from_markdown_string(
    markdown: &str,
    transformers: &[Transformer],
    should_preserve_new_lines: bool,
    should_merge_adjacent_lines: bool,
) -> Result<Vec<NodeRef>, LexicalError> {
    generate_nodes_from_markdown_string_with_options(
        markdown,
        transformers,
        MarkdownImportOptions {
            should_preserve_new_lines,
            should_merge_adjacent_lines,
            punctuation: None,
        },
    )
}

/// `$generateNodesFromMarkdownString(markdown, transformers, options)`:
/// [`generate_nodes_from_markdown_string`] with [`MarkdownImportOptions`].
pub fn generate_nodes_from_markdown_string_with_options(
    markdown: &str,
    transformers: &[Transformer],
    options: MarkdownImportOptions,
) -> Result<Vec<NodeRef>, LexicalError> {
    let container = crate::nodes::artificial::create_artificial_node();
    import_markdown(markdown, &container, transformers, options)?;
    Ok(container.get_children())
}

/// `$convertToMarkdownString(transformers, node, shouldPreserveNewLines)`:
/// the markdown of `node`'s children (the root's by default).
/// [`convert_to_markdown_string_with_options`] takes
/// [`MarkdownExportOptions`] instead.
pub fn convert_to_markdown_string(
    transformers: &[Transformer],
    node: Option<&NodeRef>,
    should_preserve_new_lines: bool,
) -> Result<String, LexicalError> {
    convert_to_markdown_string_with_options(
        transformers,
        node,
        MarkdownExportOptions {
            should_preserve_new_lines,
            punctuation: None,
        },
    )
}

/// `$convertToMarkdownString(transformers, node, options)`:
/// [`convert_to_markdown_string`] with [`MarkdownExportOptions`].
pub fn convert_to_markdown_string_with_options(
    transformers: &[Transformer],
    node: Option<&NodeRef>,
    options: MarkdownExportOptions,
) -> Result<String, LexicalError> {
    utils::with_export_punctuation(options.punctuation, || {
        markdown_export::export_markdown(transformers, options.should_preserve_new_lines, node)
    })
}

/// `$convertSelectionToMarkdownString(transformers, selection,
/// shouldPreserveNewLines)`: the markdown of the selected content; empty
/// for no selection or a collapsed range.
/// [`convert_selection_to_markdown_string_with_options`] takes
/// [`MarkdownExportOptions`] instead.
pub fn convert_selection_to_markdown_string(
    transformers: &[Transformer],
    selection: Option<&SelectionRef>,
    should_preserve_new_lines: bool,
) -> Result<String, LexicalError> {
    convert_selection_to_markdown_string_with_options(
        transformers,
        selection,
        MarkdownExportOptions {
            should_preserve_new_lines,
            punctuation: None,
        },
    )
}

/// `$convertSelectionToMarkdownString(transformers, selection, options)`:
/// [`convert_selection_to_markdown_string`] with [`MarkdownExportOptions`].
pub fn convert_selection_to_markdown_string_with_options(
    transformers: &[Transformer],
    selection: Option<&SelectionRef>,
    options: MarkdownExportOptions,
) -> Result<String, LexicalError> {
    let Some(selection) = selection else {
        return Ok(String::new());
    };
    if selection.range().is_some_and(|r| r.is_collapsed()) {
        return Ok(String::new());
    }
    utils::with_export_punctuation(options.punctuation, || {
        markdown_export::export_selection_markdown(
            transformers,
            options.should_preserve_new_lines,
            selection,
        )
    })
}
