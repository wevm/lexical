//! Ports of `packages/lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts`.

use super::support_a::{cell_texts, first_table, text_paragraph};
use super::support_d::{discrete, discrete_skip_transforms};
use crate::clipboard::{get_clipboard_data_from_selection, insert_data_transfer_for_rich_text};
use crate::dom::parse_from_string;
use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::table::{
    TableCellHeaderStates, TableConfigOverrides, create_table_cell_node, create_table_node,
    create_table_row_node, create_table_selection_from, is_table_cell_node, is_table_node,
    table_extension,
};
use crate::upstream_tests::support::set_test_root_element;
use crate::{
    CUT_COMMAND, ClipboardEvent, ClipboardOrKeyboardEvent, DataTransfer, Editor, LexicalExtension,
    NodeRef, config_extension, create_paragraph_node, define_extension, get_editor, get_root,
    get_selection, set_selection,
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
        namespace: Some("ragged-table-selection-covered-rows".to_owned()),
        theme: Some(
            crate::json::parse(
                r#"{"tableCellSelected":"selected","tableScrollableWrapper":"table-scrollable-wrapper"}"#,
            )
            .unwrap()
            .as_object()
            .unwrap()
            .clone(),
        ),
        ..LexicalExtension::<(), (), ()>::new("[ragged-table-selection-covered-rows]", ())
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

/// The value of `mime` in the clipboard data.
fn data_of(data: &[(String, String)], mime: &str) -> String {
    let (_, value) = data
        .iter()
        .find(|(k, _)| k == mime)
        .unwrap_or_else(|| panic!("no {mime} data"));
    value.clone()
}

/// `paste(source, target, a, f, targetA, undefined, mime)`.
fn paste(
    source: &Editor,
    target: &Editor,
    a: &'static str,
    f: &'static str,
    target_a: &'static str,
    mime: &str,
) {
    select(source, a, f);
    let copied = source
        .read(|| get_clipboard_data_from_selection(get_selection().as_ref()))
        .unwrap()
        .unwrap();
    let data = DataTransfer::new();
    data.set_data(mime, &data_of(&copied, mime));
    target
        .update(
            move || {
                let selection = cell(target_a).select_start()?;
                set_selection(Some(selection.clone()));
                insert_data_transfer_for_rich_text(&data, &selection, &get_editor())
            },
            discrete(),
        )
        .unwrap();
}

/// `editor.dispatchCommand(CUT_COMMAND, new ClipboardEvent('cut',
/// {clipboardData: data}))` in a discrete update.
fn cut(editor: &Editor, data: &Rc<DataTransfer>) {
    let d = data.clone();
    editor
        .update(
            move || {
                get_editor()
                    .dispatch_command(
                        &CUT_COMMAND,
                        Some(ClipboardOrKeyboardEvent::Clipboard(Rc::new(
                            ClipboardEvent::new("cut", Some(d)),
                        ))),
                    )
                    .map(drop)
            },
            discrete(),
        )
        .unwrap();
}

/// Valid source spans end at row 1, within the four physical rows.
/// Column 1: B, B, hole, E. The copy must keep all four positions.
const OMITTED_COVERED_ROW: &[&[CellSpec]] = &[
    &[s("A"), CellSpec("B", 1.0, 2.0)],
    &[],
    &[s("C")],
    &[s("D"), s("E")],
];

const LEXICAL: &str = "application/x-lexical-editor";
const HTML: &str = "text/html";

fn copying_a_covered_row_before_a_hole_retains_all_physical_rows(mime: &'static str) {
    let source = build(OMITTED_COVERED_ROW);
    select(&source, "B", "E");
    source
        .read(move || {
            let cells: Vec<String> = get_selection()
                .unwrap()
                .get_nodes()
                .unwrap()
                .iter()
                .filter(|node| is_table_cell_node(node))
                .map(NodeRef::get_text_content)
                .collect();
            assert_eq!(cells, ["B", "E"]);
            let data = get_clipboard_data_from_selection(get_selection().as_ref()).unwrap();
            let value = data_of(&data, mime);
            let counts: Vec<usize> = if mime == LEXICAL {
                let json = crate::json::parse(&value).unwrap();
                let nodes = json.get("nodes").unwrap().as_array().unwrap();
                let rows = nodes[0].get("children").unwrap().as_array().unwrap();
                rows.iter()
                    .map(|row| row.get("children").unwrap().as_array().unwrap().len())
                    .collect()
            } else {
                let doc = parse_from_string(&value);
                doc.query_selector_all("tr")
                    .unwrap()
                    .iter()
                    .map(|r| r.query_selector_all("td,th").unwrap().len())
                    .collect()
            };
            assert_eq!(counts, [1, 0, 0, 1]);
        })
        .unwrap();
    source.dispose();
}

fn paste_keeps_e_below_the_hole_and_preserves_keep(mime: &'static str, header: bool) {
    let source = build(OMITTED_COVERED_ROW);
    if header {
        source
            .update(
                || {
                    let both = TableCellHeaderStates::BOTH;
                    cell("B").set_header_styles(both, both);
                    cell("E").set_header_styles(both, both);
                    Ok(())
                },
                discrete_skip_transforms(),
            )
            .unwrap();
    }
    let target = build(&[&[s("T0")], &[s("T1")], &[s("KEEP")], &[s("T3")]]);
    paste(&source, &target, "B", "E", "T0", mime);
    assert_eq!(
        target.read(texts).unwrap(),
        strings(&[&["B"], &[], &["KEEP"], &["E"]])
    );
    source.dispose();
    target.dispose();
}

fn cut_followed_by_paste_does_not_overwrite_text_at_the_hole(mime: &'static str) {
    let source = build(OMITTED_COVERED_ROW);
    select(&source, "B", "E");
    let data = Rc::new(DataTransfer::new());
    cut(&source, &data);
    assert_eq!(
        source.read(texts).unwrap(),
        strings(&[&["A", ""], &[], &["C"], &["D", ""]])
    );
    let only_mime = DataTransfer::new();
    only_mime.set_data(mime, &data.get_data(mime));
    let target = build(&[&[s("T0")], &[s("T1")], &[s("KEEP")], &[s("T3")]]);
    target
        .update(
            move || {
                let selection = cell("T0").select_start()?;
                insert_data_transfer_for_rich_text(&only_mime, &selection, &get_editor())
            },
            discrete(),
        )
        .unwrap();
    assert_eq!(
        target.read(texts).unwrap(),
        strings(&[&["B"], &[], &["KEEP"], &["E"]])
    );
    source.dispose();
    target.dispose();
}

fn cutting_the_whole_ragged_table_and_pasting_into_a_table_selection_keeps_d(mime: &'static str) {
    let source = build(&[
        &[CellSpec("A", 1.0, 3.0), CellSpec("B", 1.0, 2.0)],
        &[],
        &[],
        &[s("C"), s("D")],
    ]);
    select(&source, "A", "D");
    let data = Rc::new(DataTransfer::new());
    cut(&source, &data);
    let has_table = source
        .read(|| get_root().get_children().iter().any(is_table_node))
        .unwrap();
    assert!(!has_table);
    let target = build(&[
        &[s("T00"), s("T01")],
        &[s("T10"), s("T11")],
        &[s("KEEP0"), s("KEEP1")],
        &[s("T30"), s("T31")],
    ]);
    let only_mime = DataTransfer::new();
    only_mime.set_data(mime, &data.get_data(mime));
    target
        .update(
            move || {
                let selection = create_table_selection_from(&table(), &cell("T00"), &cell("T31"))?;
                set_selection(Some(selection.clone()));
                insert_data_transfer_for_rich_text(&only_mime, &selection, &get_editor())
            },
            discrete(),
        )
        .unwrap();
    assert_eq!(
        target.read(texts).unwrap(),
        strings(&[&["A", "B"], &[], &["KEEP1"], &["C", "D"]])
    );
    source.dispose();
    target.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::copying a covered row before a hole retains all physical rows (application/x-lexical-editor)
#[test]
fn copying_a_covered_row_before_a_hole_retains_all_physical_rows_lexical() {
    copying_a_covered_row_before_a_hole_retains_all_physical_rows(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::copying a covered row before a hole retains all physical rows (text/html)
#[test]
fn copying_a_covered_row_before_a_hole_retains_all_physical_rows_html() {
    copying_a_covered_row_before_a_hole_retains_all_physical_rows(HTML);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::paste keeps E below the hole and preserves KEEP (application/x-lexical-editor, header=false)
#[test]
fn paste_keeps_e_below_the_hole_and_preserves_keep_lexical() {
    paste_keeps_e_below_the_hole_and_preserves_keep(LEXICAL, false);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::paste keeps E below the hole and preserves KEEP (application/x-lexical-editor, header=true)
#[test]
fn paste_keeps_e_below_the_hole_and_preserves_keep_lexical_header() {
    paste_keeps_e_below_the_hole_and_preserves_keep(LEXICAL, true);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::paste keeps E below the hole and preserves KEEP (text/html, header=false)
#[test]
fn paste_keeps_e_below_the_hole_and_preserves_keep_html() {
    paste_keeps_e_below_the_hole_and_preserves_keep(HTML, false);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::paste keeps E below the hole and preserves KEEP (text/html, header=true)
#[test]
fn paste_keeps_e_below_the_hole_and_preserves_keep_html_header() {
    paste_keeps_e_below_the_hole_and_preserves_keep(HTML, true);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::cut followed by paste does not overwrite text at the hole (application/x-lexical-editor)
#[test]
fn cut_followed_by_paste_does_not_overwrite_text_at_the_hole_lexical() {
    cut_followed_by_paste_does_not_overwrite_text_at_the_hole(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::cut followed by paste does not overwrite text at the hole (text/html)
#[test]
fn cut_followed_by_paste_does_not_overwrite_text_at_the_hole_html() {
    cut_followed_by_paste_does_not_overwrite_text_at_the_hole(HTML);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::cutting the whole ragged table and pasting into a table selection keeps D (application/x-lexical-editor)
#[test]
fn cutting_the_whole_ragged_table_and_pasting_into_a_table_selection_keeps_d_lexical() {
    cutting_the_whole_ragged_table_and_pasting_into_a_table_selection_keeps_d(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::cutting the whole ragged table and pasting into a table selection keeps D (text/html)
#[test]
fn cutting_the_whole_ragged_table_and_pasting_into_a_table_selection_keeps_d_html() {
    cutting_the_whole_ragged_table_and_pasting_into_a_table_selection_keeps_d(HTML);
}
