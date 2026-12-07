//! Ports of `packages/lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts`.

use super::support_a::{cell_texts, first_table, grid, text_paragraph};
use super::support_d::{discrete, discrete_skip_transforms};
use crate::clipboard::{get_clipboard_data_from_selection, insert_data_transfer_for_rich_text};
use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::table::{
    TableCellHeaderStates, TableCellRectBoundary, TableConfigOverrides,
    compute_table_cell_rect_boundary, create_table_cell_node, create_table_node,
    create_table_row_node, create_table_selection_from, is_table_cell_node, is_table_node,
    table_extension,
};
use crate::upstream_tests::support::set_test_root_element;
use crate::{
    DataTransfer, Editor, KEY_DELETE_COMMAND, KeyboardEvent, LexicalExtension, NodeRef,
    config_extension, create_paragraph_node, define_extension, get_editor, get_root, get_selection,
    set_selection,
};
use std::rc::Rc;

/// A cell of a `Spec`: its text, or `[text, colSpan, rowSpan]`.
#[derive(Clone, Copy)]
struct CellSpec(&'static str, f64, f64);

/// A cell of `text` without spans.
const fn s(text: &'static str) -> CellSpec {
    CellSpec(text, 1.0, 1.0)
}

/// `build(rows)`: an editor whose table has exactly the given rows, as
/// collaborators' concurrent row and column inserts can leave it (remote
/// updates skip the table transform). The table selection observer, which
/// handles the commands below, needs the editor to have a root element.
fn build(rows: &[&[CellSpec]]) -> LexicalEditorWithDispose {
    let rows: Vec<Vec<CellSpec>> = rows.iter().map(|specs| specs.to_vec()).collect();
    let editor = build_editor_from_extensions([define_extension(LexicalExtension {
        dependencies: vec![config_extension(
            &table_extension(),
            [TableConfigOverrides {
                has_nested_tables: Some(true),
                ..TableConfigOverrides::default()
            }],
        )],
        // Lexical clipboard data pastes into an editor of the same namespace.
        namespace: Some("ragged-table-selection-clipboard".to_owned()),
        theme: Some(
            crate::json::parse(r#"{"tableScrollableWrapper":"table-scrollable-wrapper"}"#)
                .unwrap()
                .as_object()
                .unwrap()
                .clone(),
        ),
        ..LexicalExtension::<(), (), ()>::new("[ragged-table-selection-clipboard]", ())
    })
    .into()])
    .unwrap();
    set_test_root_element(&editor);
    editor
        .update(
            move || {
                let table = create_table_node();
                for specs in &rows {
                    let row = create_table_row_node(None);
                    for &CellSpec(text, col_span, row_span) in specs {
                        let cell = create_table_cell_node(0, col_span, None);
                        cell.set_row_span(row_span);
                        cell.append(&[text_paragraph(text)])?;
                        row.append(&[cell])?;
                    }
                    table.append(&[row])?;
                }
                let root = get_root();
                root.clear()?;
                root.append(&[table, create_paragraph_node()])
            },
            discrete_skip_transforms(),
        )
        .unwrap();
    editor
}

/// `$table()`.
fn table() -> NodeRef {
    first_table()
}

/// `$cell(name)`: the table's cell whose text is `name`.
fn cell(name: &str) -> NodeRef {
    let cell = table()
        .get_children()
        .iter()
        .flat_map(NodeRef::get_children)
        .find(|node| node.get_text_content() == name);
    let cell = cell.filter(is_table_cell_node);
    cell.unwrap_or_else(|| panic!("expected a cell {name}"))
}

/// `select(editor, anchor, focus)`.
fn select(editor: &Editor, anchor: &'static str, focus: &'static str) {
    editor
        .update(
            move || {
                set_selection(Some(create_table_selection_from(
                    &table(),
                    &cell(anchor),
                    &cell(focus),
                )?));
                Ok(())
            },
            discrete(),
        )
        .unwrap();
}

/// `$texts()`.
fn texts() -> Vec<Vec<String>> {
    cell_texts(&table())
}

fn strings(rows: &[&[&str]]) -> Vec<Vec<String>> {
    rows.iter()
        .map(|cells| cells.iter().map(|s| (*s).to_owned()).collect())
        .collect()
}

fn has_table() -> bool {
    get_root().get_children().iter().any(is_table_node)
}

/// `editor.update(() => editor.dispatchCommand(KEY_DELETE_COMMAND, new
/// KeyboardEvent('keydown')), {discrete: true})`.
fn delete(editor: &Editor) {
    editor
        .update(
            || {
                get_editor()
                    .dispatch_command(&KEY_DELETE_COMMAND, Rc::new(KeyboardEvent::default()))
                    .map(drop)
            },
            discrete(),
        )
        .unwrap();
}

const LEXICAL: &str = "application/x-lexical-editor";
const HTML: &str = "text/html";

/// `paste(source, target, a, f, targetA, targetF, mime)`.
fn paste(
    source: &Editor,
    target: &Editor,
    a: &'static str,
    f: &'static str,
    target_a: &'static str,
    target_f: Option<&'static str>,
    mime: &str,
) {
    select(source, a, f);
    let copied = source
        .read(|| get_clipboard_data_from_selection(get_selection().as_ref()))
        .unwrap()
        .unwrap();
    let (_, value) = copied
        .iter()
        .find(|(k, _)| k == mime)
        .unwrap_or_else(|| panic!("no {mime} data"));
    let data = DataTransfer::new();
    data.set_data(mime, value);
    target
        .update(
            move || {
                let selection = match target_f {
                    Some(target_f) => {
                        create_table_selection_from(&table(), &cell(target_a), &cell(target_f))?
                    }
                    None => cell(target_a).select_start()?,
                };
                set_selection(Some(selection.clone()));
                insert_data_transfer_for_rich_text(&data, &selection, &get_editor())
            },
            discrete(),
        )
        .unwrap();
}

fn full_selection_removes_the_table(rows: &[&[CellSpec]], a: &'static str, f: &'static str) {
    let editor = build(rows);
    editor
        .update(
            || {
                for row in table().get_children() {
                    for cell in row.get_children() {
                        if is_table_cell_node(&cell) {
                            let both = TableCellHeaderStates::BOTH;
                            cell.set_header_styles(both, both);
                        }
                    }
                }
                Ok(())
            },
            discrete_skip_transforms(),
        )
        .unwrap();
    select(&editor, a, f);
    delete(&editor);
    assert!(!editor.read(has_table).unwrap());
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::full rectangular selection removes the table, including header cells
#[test]
fn full_rectangular_selection_removes_the_table_including_header_cells() {
    full_selection_removes_the_table(&[&[s("A"), s("B")], &[s("C"), s("D")]], "A", "D");
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::full colspan selection removes the table, including header cells
#[test]
fn full_colspan_selection_removes_the_table_including_header_cells() {
    full_selection_removes_the_table(&[&[CellSpec("A", 2.0, 1.0)], &[s("B"), s("C")]], "A", "C");
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::full rowspan at the right edge selection removes the table, including header cells
#[test]
fn full_rowspan_at_the_right_edge_selection_removes_the_table_including_header_cells() {
    full_selection_removes_the_table(&[&[s("A"), CellSpec("B", 1.0, 2.0)], &[s("C")]], "A", "B");
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::full one merged cell selection removes the table, including header cells
#[test]
fn full_one_merged_cell_selection_removes_the_table_including_header_cells() {
    full_selection_removes_the_table(&[&[CellSpec("A", 2.0, 2.0)], &[]], "A", "A");
}

/// A one-cell table holding `INNER`.
fn inner_table() -> NodeRef {
    let cell = create_table_cell_node(0, 1.0, None);
    cell.append(&[text_paragraph("INNER")]).unwrap();
    let row = create_table_row_node(None);
    row.append(&[cell]).unwrap();
    let table = create_table_node();
    table.append(&[row]).unwrap();
    table
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::a partial outer selection containing a whole inner table does not remove the outer table
#[test]
fn a_partial_outer_selection_containing_a_whole_inner_table_does_not_remove_the_outer_table() {
    let editor = build(&[&[s("A"), s("B")], &[s("C"), s("D")]]);
    editor
        .update(
            || {
                cell("A").append(&[inner_table()])?;
                let first = table()
                    .get_first_child_or_throw()?
                    .get_first_child_or_throw()?;
                assert!(is_table_cell_node(&first));
                set_selection(Some(create_table_selection_from(
                    &table(),
                    &first,
                    &cell("B"),
                )?));
                Ok(())
            },
            discrete(),
        )
        .unwrap();
    delete(&editor);
    assert_eq!(
        editor.read(texts).unwrap(),
        strings(&[&["", ""], &["C", "D"]])
    );
    editor.dispose();
}

fn copy_paste_keeps_an_entirely_uncovered_middle_row(mime: &str) {
    let source = build(&[
        &[s("A"), s("B"), s("C")],
        &[s("D")],
        &[s("E"), s("F"), s("G")],
    ]);
    let target = build(&[&[s("T0")], &[s("KEEP")], &[s("T2")]]);
    paste(&source, &target, "B", "F", "T0", None, mime);
    assert_eq!(
        target.read(texts).unwrap(),
        strings(&[&["B"], &["KEEP"], &["F"]])
    );
    source.dispose();
    target.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::copy/paste keeps an entirely uncovered middle row at its original position (application/x-lexical-editor)
#[test]
fn copy_paste_keeps_an_entirely_uncovered_middle_row_at_its_original_position_lexical() {
    copy_paste_keeps_an_entirely_uncovered_middle_row(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::copy/paste keeps an entirely uncovered middle row at its original position (text/html)
#[test]
fn copy_paste_keeps_an_entirely_uncovered_middle_row_at_its_original_position_html() {
    copy_paste_keeps_an_entirely_uncovered_middle_row(HTML);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::pasting a ragged merged template next to holes preserves hole texts and resets a reversed selection
#[test]
fn pasting_a_ragged_merged_template_next_to_holes_preserves_hole_texts_and_resets_a_reversed_selection()
 {
    let source = build(&[&[CellSpec("M", 2.0, 1.0)], &[s("X")], &[s("Y"), s("Z")]]);
    let target = build(&[
        &[s("A"), s("B"), s("OUT0")],
        &[s("C"), s("KEEP"), s("OUT1")],
        &[s("D"), s("E"), s("OUT2")],
    ]);
    paste(&source, &target, "M", "Z", "E", Some("A"), LEXICAL);
    assert_eq!(
        target.read(texts).unwrap(),
        strings(&[&["M", "OUT0"], &["X", "KEEP", "OUT1"], &["Y", "Z", "OUT2"]])
    );
    let attached = target
        .read(|| {
            get_selection()
                .unwrap()
                .get_nodes()
                .unwrap()
                .iter()
                .all(NodeRef::is_attached)
        })
        .unwrap();
    assert!(attached);
    source.dispose();
    target.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::wider later rows grow the destination in both dimensions without duplicating text
#[test]
fn wider_later_rows_grow_the_destination_in_both_dimensions_without_duplicating_text() {
    let source = build(&[
        &[s("X")],
        &[s("Y"), s("Z"), s("W")],
        &[s("Q"), s("R"), s("S")],
    ]);
    let target = build(&[&[s("KEEP0"), s("KEEP1")], &[s("KEEP2"), s("START")]]);
    paste(&source, &target, "X", "S", "START", None, LEXICAL);
    assert_eq!(
        target.read(texts).unwrap(),
        strings(&[
            &["KEEP0", "KEEP1", "", ""],
            &["KEEP2", "X", "", ""],
            &["", "Y", "Z", "W"],
            &["", "Q", "R", "S"],
        ])
    );
    source.dispose();
    target.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::a table selection smaller than a ragged merged template clips it and keeps every outside cell
#[test]
fn a_table_selection_smaller_than_a_ragged_merged_template_clips_it_and_keeps_every_outside_cell() {
    let source = build(&[
        &[CellSpec("M", 3.0, 1.0)],
        &[s("X")],
        &[s("Y"), s("Z"), s("W")],
    ]);
    let target = build(&[
        &[s("A"), s("B"), s("OUT0")],
        &[s("C"), s("KEEP"), s("OUT1")],
        &[s("OUT2"), s("OUT3"), s("OUT4")],
    ]);
    paste(&source, &target, "M", "W", "A", Some("KEEP"), LEXICAL);
    assert_eq!(
        target.read(texts).unwrap(),
        strings(&[
            &["M", "OUT0"],
            &["X", "KEEP", "OUT1"],
            &["OUT2", "OUT3", "OUT4"],
        ])
    );
    source.dispose();
    target.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::an interior widest row pulled into the selection by a merge is fully pasted
#[test]
fn an_interior_widest_row_pulled_into_the_selection_by_a_merge_is_fully_pasted() {
    let source = build(&[
        &[s("X"), s("Y")],
        &[s("Z"), CellSpec("M", 2.0, 1.0)],
        &[s("Q"), s("R")],
    ]);
    let target = build(&[
        &[s("A"), s("B"), s("KEEP0")],
        &[s("C"), s("D"), s("E")],
        &[s("F"), s("G"), s("KEEP2")],
    ]);
    paste(&source, &target, "X", "R", "A", None, LEXICAL);
    assert_eq!(
        target.read(texts).unwrap(),
        strings(&[&["X", "Y", "KEEP0"], &["Z", "M"], &["Q", "R", "KEEP2"]])
    );
    source.dispose();
    target.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::rect boundary expands through a finite chain of overlapping merges and stops before unrelated cells
#[test]
fn rect_boundary_expands_through_a_finite_chain_of_overlapping_merges_and_stops_before_unrelated_cells()
 {
    let editor = build(&[
        &[s("A")],
        &[s("B"), s("C"), CellSpec("M", 2.0, 1.0), s("OUT")],
        &[s("D"), s("E"), s("F"), CellSpec("N", 2.0, 1.0)],
        &[s("G"), s("H"), s("I"), s("J"), s("K"), s("OUT2")],
    ]);
    editor
        .read(|| {
            let map = grid(&table());
            let a = map[1][1].as_ref().expect("a cell");
            let b = map[3][2].as_ref().expect("a cell");
            let boundary = compute_table_cell_rect_boundary(&map, a, b);
            assert_eq!(
                boundary,
                TableCellRectBoundary {
                    max_column: 4,
                    max_row: 3,
                    min_column: 1,
                    min_row: 1,
                }
            );
        })
        .unwrap();
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::a destination merge covered only by source holes keeps its cells and spans
#[test]
fn a_destination_merge_covered_only_by_source_holes_keeps_its_cells_and_spans() {
    let source = build(&[&[s("X"), s("Y"), s("Z")], &[s("Q")], &[s("R")]]);
    let target = build(&[
        &[s("A"), s("B"), s("C")],
        &[s("D"), CellSpec("KEEP", 2.0, 2.0)],
        &[s("E")],
    ]);
    paste(&source, &target, "Z", "R", "A", Some("KEEP"), LEXICAL);
    let spans = target
        .read(|| (cell("KEEP").get_col_span(), cell("KEEP").get_row_span()))
        .unwrap();
    assert_eq!(spans, (2.0, 2.0));
    assert_eq!(
        target.read(texts).unwrap(),
        strings(&[&["X", "Y", "Z"], &["Q", "KEEP"], &["R"]])
    );
    source.dispose();
    target.dispose();
}

// The old first/last-node test incorrectly removed this rectangular grid:
// A and C are its first and last physical cells, but B spans the other column.
// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::selecting first and last physical cells leaves an unselected rowspan cell intact
#[test]
fn selecting_first_and_last_physical_cells_leaves_an_unselected_rowspan_cell_intact() {
    let editor = build(&[&[s("A"), CellSpec("B", 1.0, 2.0)], &[s("C")]]);
    select(&editor, "A", "C");
    delete(&editor);
    assert_eq!(editor.read(texts).unwrap(), strings(&[&["", "B"], &[""]]));
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::a full outer selection still removes the table when its last cell contains a nested table
#[test]
fn a_full_outer_selection_still_removes_the_table_when_its_last_cell_contains_a_nested_table() {
    let editor = build(&[&[s("A"), s("B")], &[s("C"), s("D")]]);
    editor
        .update(
            || {
                let last = cell("D");
                last.append(&[inner_table()])?;
                set_selection(Some(create_table_selection_from(
                    &table(),
                    &cell("A"),
                    &last,
                )?));
                Ok(())
            },
            discrete(),
        )
        .unwrap();
    delete(&editor);
    assert!(!editor.read(has_table).unwrap());
    editor.dispose();
}

fn copying_a_table_with_a_row_covered_by_row_spans_pastes_it_in_place(mime: &str) {
    let source = build(&[
        &[CellSpec("A", 1.0, 2.0), CellSpec("B", 1.0, 2.0)],
        &[],
        &[s("E"), s("F")],
    ]);
    let target = build(&[
        &[s("T0"), s("T1")],
        &[s("T2"), s("T3")],
        &[s("T4"), s("T5")],
    ]);
    paste(&source, &target, "A", "F", "T0", None, mime);
    assert_eq!(
        target.read(texts).unwrap(),
        strings(&[&["A", "B"], &[], &["E", "F"]])
    );
    source.dispose();
    target.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::copying a table with a row covered by row spans pastes it in place (application/x-lexical-editor)
#[test]
fn copying_a_table_with_a_row_covered_by_row_spans_pastes_it_in_place_lexical() {
    copying_a_table_with_a_row_covered_by_row_spans_pastes_it_in_place(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::copying a table with a row covered by row spans pastes it in place (text/html)
#[test]
fn copying_a_table_with_a_row_covered_by_row_spans_pastes_it_in_place_html() {
    copying_a_table_with_a_row_covered_by_row_spans_pastes_it_in_place(HTML);
}
