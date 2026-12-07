//! Ports of `packages/lexical-table/src/__tests__/unit/RaggedTableSelectionTrailingRows.test.ts`.

use super::support_a::{cell_texts, first_table, read, row, table, text_paragraph, update};
use super::support_d::discrete_skip_transforms;
use crate::clipboard::{get_clipboard_data_from_selection, insert_data_transfer_for_rich_text};
use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::table::{
    TableCellHeaderStates, TableConfigOverrides, create_table_cell_node,
    create_table_selection_from, is_table_cell_node, table_extension,
};
use crate::upstream_tests::support::mount_in_jsdom;
use crate::{
    Editor, LexicalExtension, NodeRef, config_extension, create_paragraph_node, define_extension,
    get_editor, get_root, get_selection, set_selection,
};

// A table whose rows have different numbers of cells, as collaborators'
// concurrent row and column inserts can leave it (remote updates skip the
// table transform). Cells are [text, colSpan, rowSpan].
type Spec = &'static [&'static [(&'static str, f64, f64)]];

/// `build(rows)`.
fn build(rows: Spec) -> LexicalEditorWithDispose {
    let editor = build_editor_from_extensions([define_extension(LexicalExtension {
        dependencies: vec![config_extension(
            &table_extension(),
            [TableConfigOverrides {
                has_nested_tables: Some(true),
                ..TableConfigOverrides::default()
            }],
        )],
        // Lexical clipboard data pastes into an editor of the same namespace.
        namespace: Some("ragged-table-selection-trailing-rows".to_owned()),
        theme: Some(
            crate::json::parse(r#"{"tableScrollableWrapper":"table-scrollable-wrapper"}"#)
                .unwrap()
                .as_object()
                .unwrap()
                .clone(),
        ),
        ..LexicalExtension::<(), (), ()>::new("[ragged-table-selection-trailing-rows]", ())
    })
    .into()])
    .unwrap();
    // `afterRegistration`: the table selection observer, which handles the
    // commands below, needs the editor to have a root element.
    mount_in_jsdom(&editor);
    editor
        .update(
            move || {
                let rows: Vec<_> = rows
                    .iter()
                    .map(|specs| {
                        let cells: Vec<_> = specs
                            .iter()
                            .map(|&(text, col_span, row_span)| {
                                let cell = create_table_cell_node(
                                    TableCellHeaderStates::NO_STATUS,
                                    1.0,
                                    None,
                                );
                                cell.set_col_span(col_span);
                                cell.set_row_span(row_span);
                                cell.append(&[text_paragraph(text)]).unwrap();
                                cell
                            })
                            .collect();
                        row(&cells)
                    })
                    .collect();
                get_root().clear()?;
                get_root().append(&[table(&rows), create_paragraph_node()])
            },
            discrete_skip_transforms(),
        )
        .unwrap();
    editor
}

/// `$cell(name)`.
fn cell(name: &str) -> NodeRef {
    let cell = first_table()
        .get_children()
        .iter()
        .flat_map(NodeRef::get_children)
        .find(|node| node.get_text_content() == name);
    let cell = cell.unwrap_or_else(|| panic!("expected a cell {name}"));
    assert!(is_table_cell_node(&cell), "expected a cell {name}");
    cell
}

/// `select(editor, anchor, focus)`.
fn select(editor: &Editor, anchor: &'static str, focus: &'static str) {
    update(editor, move || {
        set_selection(Some(create_table_selection_from(
            &first_table(),
            &cell(anchor),
            &cell(focus),
        )?));
        Ok(())
    });
}

/// `$texts()`.
fn texts() -> Vec<Vec<String>> {
    cell_texts(&first_table())
}

/// `paste(source, target, a, f, targetA, targetF, mime)`.
fn paste(
    source: &Editor,
    target: &Editor,
    (a, f): (&'static str, &'static str),
    (target_a, target_f): (&'static str, Option<&'static str>),
    mime: &'static str,
) {
    select(source, a, f);
    let copied = read(source, || {
        get_clipboard_data_from_selection(get_selection().as_ref()).unwrap()
    });
    let value = copied
        .iter()
        .find(|(k, _)| k == mime)
        .map(|(_, v)| v.clone())
        .expect("copied data of the type");
    update(target, move || {
        let data = crate::DataTransfer::new();
        data.set_data(mime, &value);
        let selection = match target_f {
            Some(target_f) => {
                create_table_selection_from(&first_table(), &cell(target_a), &cell(target_f))?
            }
            None => cell(target_a).select_start()?,
        };
        set_selection(Some(selection.clone()));
        insert_data_transfer_for_rich_text(&data, &selection, &get_editor())
    });
}

fn strings(rows: &[&[&str]]) -> Vec<Vec<String>> {
    rows.iter()
        .map(|cells| cells.iter().map(|s| (*s).to_owned()).collect())
        .collect()
}

fn a_trailing_hole_beside_a_selected_rowspan_retains_the_pasted_span(mime: &'static str) {
    let source = build(&[
        &[("OUT", 1.0, 1.0), ("A", 1.0, 2.0), ("B", 1.0, 1.0)],
        &[("OUT2", 1.0, 1.0)],
    ]);
    let target = build(&[
        &[("X", 1.0, 1.0), ("Y", 1.0, 1.0)],
        &[("OLD", 1.0, 1.0), ("KEEP", 1.0, 1.0)],
    ]);
    paste(&source, &target, ("A", "B"), ("X", None), mime);
    assert_eq!(read(&target, texts), strings(&[&["A", "B"], &["KEEP"]]));
    source.dispose();
    target.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionTrailingRows.test.ts::a trailing hole beside a selected rowspan retains the pasted span (application/x-lexical-editor)
#[test]
fn a_trailing_hole_beside_a_selected_rowspan_retains_the_pasted_span_lexical() {
    a_trailing_hole_beside_a_selected_rowspan_retains_the_pasted_span(
        "application/x-lexical-editor",
    );
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionTrailingRows.test.ts::a trailing hole beside a selected rowspan retains the pasted span (text/html)
#[test]
fn a_trailing_hole_beside_a_selected_rowspan_retains_the_pasted_span_html() {
    a_trailing_hole_beside_a_selected_rowspan_retains_the_pasted_span("text/html");
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionTrailingRows.test.ts::plain-text copy and paste keeps B in its source row
#[test]
fn plain_text_copy_and_paste_keeps_b_in_its_source_row() {
    let source = build(&[
        &[("OUT0", 1.0, 1.0), ("A", 1.0, 1.0)],
        &[("OUT1", 1.0, 1.0)],
        &[("OUT2", 1.0, 1.0), ("B", 1.0, 1.0)],
    ]);
    let target = build(&[
        &[("X", 1.0, 1.0)],
        &[("KEEP", 1.0, 1.0)],
        &[("Y", 1.0, 1.0)],
    ]);
    paste(&source, &target, ("A", "B"), ("X", Some("Y")), "text/plain");
    assert_eq!(read(&target, texts)[2], ["B"]);
    source.dispose();
    target.dispose();
}
