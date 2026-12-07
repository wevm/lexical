//! Ports of `packages/lexical-table/src/__tests__/unit/NestedTableSelectionText.test.ts`.

use super::support_a::{read, row, table, text_paragraph};
use super::support_d::discrete_skip_transforms;
use crate::clipboard::get_clipboard_data_from_selection;
use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::table::{
    TableCellHeaderStates, TableConfigOverrides, create_table_cell_node,
    create_table_selection_from, is_table_cell_node, is_table_node, is_table_row_node,
    table_extension,
};
use crate::{
    Editor, LexicalExtension, NodeRef, SelectionRef, config_extension, define_extension, get_root,
};

/// `CellSpec`: a cell's text, spans, and the text of a table nested in it.
#[derive(Clone, Copy)]
struct CellSpec {
    text: &'static str,
    col_span: f64,
    row_span: f64,
    nested: Option<&'static str>,
}

/// A spec of only `text`.
const fn t(text: &'static str) -> CellSpec {
    CellSpec {
        text,
        col_span: 1.0,
        row_span: 1.0,
        nested: None,
    }
}

/// `$createCell(spec)`.
fn create_cell(spec: &CellSpec) -> NodeRef {
    let cell = create_table_cell_node(TableCellHeaderStates::NO_STATUS, 1.0, None);
    cell.set_col_span(spec.col_span);
    cell.set_row_span(spec.row_span);
    cell.append(&[text_paragraph(spec.text)]).unwrap();
    if let Some(nested) = spec.nested {
        let inner = create_table_cell_node(TableCellHeaderStates::NO_STATUS, 1.0, None);
        inner.append(&[text_paragraph(nested)]).unwrap();
        cell.append(&[table(&[row(&[inner])])]).unwrap();
    }
    cell
}

/// `buildEditor(rows)`.
fn build_editor(rows: Vec<Vec<CellSpec>>) -> LexicalEditorWithDispose {
    let editor = build_editor_from_extensions([define_extension(LexicalExtension {
        dependencies: vec![config_extension(
            &table_extension(),
            [TableConfigOverrides {
                has_nested_tables: Some(true),
                ..TableConfigOverrides::default()
            }],
        )],
        ..LexicalExtension::<(), (), ()>::new("[nested-table-selection-text]", ())
    })
    .into()])
    .unwrap();
    editor
        .update(
            move || {
                let rows: Vec<_> = rows
                    .iter()
                    .map(|specs| row(&specs.iter().map(create_cell).collect::<Vec<_>>()))
                    .collect();
                get_root().clear()?;
                get_root().append(&[table(&rows)])
            },
            discrete_skip_transforms(),
        )
        .unwrap();
    editor
}

/// `$selectionBetween(first, last)`.
fn selection_between(first: &str, last: &str) -> SelectionRef {
    let table = get_root().get_first_child().expect("a child");
    assert!(is_table_node(&table));
    let cells: Vec<NodeRef> = table
        .get_children()
        .into_iter()
        .filter(is_table_row_node)
        .flat_map(|row| row.get_children().into_iter().filter(is_table_cell_node))
        .collect();
    let cell_with_text = |text: &str| {
        cells
            .iter()
            .find(|node| node.get_first_child_or_throw().unwrap().get_text_content() == text)
            .expect("a cell")
            .clone()
    };
    create_table_selection_from(&table, &cell_with_text(first), &cell_with_text(last)).unwrap()
}

/// `textBetween(editor, first, last)`.
fn text_between(editor: &Editor, first: &'static str, last: &'static str) -> String {
    read(editor, || {
        selection_between(first, last).get_text_content().unwrap()
    })
}

/// `occurrences(haystack, needle)`.
fn occurrences(haystack: Option<&str>, needle: &str) -> usize {
    haystack.unwrap_or("").matches(needle).count()
}

// upstream: lexical-table/src/__tests__/unit/NestedTableSelectionText.test.ts::the plain text of a table selection holding a nested table (#9755) > has the nested text once in every clipboard format of the copy
#[test]
fn has_the_nested_text_once_in_every_clipboard_format_of_the_copy() {
    let editor = build_editor(vec![
        vec![
            CellSpec {
                nested: Some("INNER"),
                ..t("A")
            },
            t("B"),
        ],
        vec![t("C"), t("D")],
    ]);
    read(&editor, || {
        let data = get_clipboard_data_from_selection(Some(&selection_between("A", "D"))).unwrap();
        let get = |k: &str| {
            data.iter()
                .find(|(key, _)| key == k)
                .map(|(_, v)| v.as_str())
        };
        assert_eq!(get("text/plain"), Some("A\n\nINNER\tB\nC\tD\n"));
        assert_eq!(occurrences(get("text/html"), "INNER"), 1);
        assert_eq!(occurrences(get("application/x-lexical-editor"), "INNER"), 1);
    });
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/NestedTableSelectionText.test.ts::the plain text of a table selection holding a nested table (#9755) > has the nested text once in a cell that spans columns
#[test]
fn has_the_nested_text_once_in_a_cell_that_spans_columns() {
    let editor = build_editor(vec![
        vec![CellSpec {
            col_span: 2.0,
            nested: Some("INNER"),
            ..t("A")
        }],
        vec![t("C"), t("D")],
    ]);
    assert_eq!(text_between(&editor, "A", "D"), "A\n\nINNER\nC\tD\n");
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/NestedTableSelectionText.test.ts::the plain text of a table selection holding a nested table (#9755) > has the nested text once in a cell that spans rows
#[test]
fn has_the_nested_text_once_in_a_cell_that_spans_rows() {
    let editor = build_editor(vec![
        vec![
            CellSpec {
                nested: Some("INNER"),
                row_span: 2.0,
                ..t("A")
            },
            t("B"),
        ],
        vec![t("C")],
    ]);
    assert_eq!(text_between(&editor, "A", "C"), "A\n\nINNER\tB\nC\n");
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/NestedTableSelectionText.test.ts::the plain text of a table selection holding a nested table (#9755) > has the nested text once in a ragged table
#[test]
fn has_the_nested_text_once_in_a_ragged_table() {
    let editor = build_editor(vec![
        vec![
            CellSpec {
                nested: Some("INNER"),
                ..t("A")
            },
            t("B"),
        ],
        vec![t("C")],
    ]);
    assert_eq!(text_between(&editor, "A", "C"), "A\n\nINNER\nC\n");
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/NestedTableSelectionText.test.ts::the plain text of a table selection holding a nested table (#9755) > has no nested text when the selection leaves the nested cell out
#[test]
fn has_no_nested_text_when_the_selection_leaves_the_nested_cell_out() {
    let editor = build_editor(vec![
        vec![
            CellSpec {
                nested: Some("INNER"),
                ..t("A")
            },
            t("B"),
        ],
        vec![t("C"), t("D")],
    ]);
    assert_eq!(text_between(&editor, "C", "D"), "C\tD\n");
    editor.dispose();
}
