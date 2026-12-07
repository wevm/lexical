//! Ports of `packages/lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts`.

use super::support_a::{first_table, text_paragraph};
use super::support_c::table_with_dimensions;
use super::support_d::{discrete, discrete_skip_transforms};
use crate::clipboard::{get_clipboard_data_from_selection, insert_data_transfer_for_rich_text};
use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::table::{
    create_table_cell_node, create_table_node, create_table_row_node, create_table_selection_from,
    is_table_cell_node, is_table_node, table_extension,
};
use crate::upstream_tests::support::set_test_root_element;
use crate::{
    CUT_COMMAND, ClipboardEvent, ClipboardOrKeyboardEvent, DataTransfer, Editor,
    FORMAT_ELEMENT_COMMAND, KEY_BACKSPACE_COMMAND, KEY_DELETE_COMMAND, KeyboardEvent,
    LexicalCommand, LexicalExtension, NodeRef, create_paragraph_node, define_extension, get_editor,
    get_root, get_selection, set_selection,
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
        dependencies: vec![table_extension().into()],
        // Lexical clipboard data pastes into an editor of the same namespace.
        namespace: Some("ragged-table-selection-commands".to_owned()),
        theme: Some(
            crate::json::parse(r#"{"tableScrollableWrapper":"table-scrollable-wrapper"}"#)
                .unwrap()
                .as_object()
                .unwrap()
                .clone(),
        ),
        ..LexicalExtension::<(), (), ()>::new("[ragged-table-selection-commands]", ())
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

/// `$selectedCells()`.
fn selected_cells() -> Vec<String> {
    get_selection()
        .unwrap()
        .get_nodes()
        .unwrap()
        .iter()
        .filter(|node| is_table_cell_node(node))
        .map(NodeRef::get_text_content)
        .collect()
}

/// `editor.update(() => editor.dispatchCommand(command, new
/// KeyboardEvent('keydown')), {discrete: true})`.
fn dispatch_key(editor: &Editor, command: LexicalCommand<Rc<KeyboardEvent>>) {
    editor
        .update(
            move || {
                get_editor()
                    .dispatch_command(&command, Rc::new(KeyboardEvent::default()))
                    .map(drop)
            },
            discrete(),
        )
        .unwrap();
}

/// The texts of the table's text nodes.
fn all_texts() -> Vec<String> {
    table()
        .get_all_text_nodes()
        .iter()
        .map(NodeRef::get_text_content)
        .collect()
}

/// A to G holds every row's first two cells, but not KEEP.
const HOLE_ROWS: &[&[CellSpec]] = &[
    &[s("A"), s("B")],
    &[s("C")],
    &[s("D"), s("E"), s("KEEP")],
    &[s("F"), s("G")],
];

fn clears_the_selected_cells(command: LexicalCommand<Rc<KeyboardEvent>>) {
    let editor = build(HOLE_ROWS);
    select(&editor, "A", "G");
    dispatch_key(&editor, command);
    let texts = editor.read(all_texts).unwrap();
    let texts: Vec<_> = texts.into_iter().filter(|text| !text.is_empty()).collect();
    assert_eq!(texts, ["KEEP"]);
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts::commands on a table selection in a ragged table > delete clears the selected cells and keeps a cell outside the selection
#[test]
fn delete_clears_the_selected_cells_and_keeps_a_cell_outside_the_selection() {
    clears_the_selected_cells(KEY_DELETE_COMMAND);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts::commands on a table selection in a ragged table > backspace clears the selected cells and keeps a cell outside the selection
#[test]
fn backspace_clears_the_selected_cells_and_keeps_a_cell_outside_the_selection() {
    clears_the_selected_cells(KEY_BACKSPACE_COMMAND);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts::commands on a table selection in a ragged table > cut copies the selected cells and keeps a cell outside the selection
#[test]
fn cut_copies_the_selected_cells_and_keeps_a_cell_outside_the_selection() {
    let editor = build(HOLE_ROWS);
    select(&editor, "A", "G");
    let data = Rc::new(DataTransfer::new());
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
    for mime in ["text/plain", "text/html", "application/x-lexical-editor"] {
        assert!(data.get_data(mime).contains('G'), "{mime}");
        assert!(!data.get_data(mime).contains("KEEP"), "{mime}");
    }
    let text = editor.read(|| get_root().get_text_content()).unwrap();
    assert!(text.contains("KEEP"));
    editor.dispose();
}

fn has_table() -> bool {
    get_root().get_children().iter().any(is_table_node)
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts::commands on a table selection in a ragged table > delete removes the table when the selection holds every cell
#[test]
fn delete_removes_the_table_when_the_selection_holds_every_cell() {
    let editor = build(&[&[s("A"), s("B")], &[s("C")], &[s("D"), s("E")]]);
    select(&editor, "A", "E");
    dispatch_key(&editor, KEY_DELETE_COMMAND);
    assert!(!editor.read(has_table).unwrap());
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts::commands on a table selection in a ragged table > delete removes a table with a nested table when the selection holds every cell
#[test]
fn delete_removes_a_table_with_a_nested_table_when_the_selection_holds_every_cell() {
    let editor = build(&[&[s("A"), s("B")], &[s("C"), s("D")]]);
    editor
        .update(
            || cell("B").append(&[table_with_dimensions(2, 2, false)]),
            discrete(),
        )
        .unwrap();
    select(&editor, "A", "D");
    dispatch_key(&editor, KEY_DELETE_COMMAND);
    assert!(!editor.read(has_table).unwrap());
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts::commands on a table selection in a ragged table > a merged cell beyond a short first row is held whole
#[test]
fn a_merged_cell_beyond_a_short_first_row_is_held_whole() {
    let editor = build(&[
        &[s("A")],
        &[s("B"), s("C"), CellSpec("M", 2.0, 1.0)],
        &[s("D"), s("E"), s("F"), s("G")],
    ]);
    select(&editor, "C", "F");
    assert_eq!(
        editor.read(selected_cells).unwrap(),
        ["C", "M", "E", "F", "G"]
    );
    editor
        .update(
            || {
                get_editor()
                    .dispatch_command(&FORMAT_ELEMENT_COMMAND, "center".to_owned())
                    .map(drop)
            },
            discrete(),
        )
        .unwrap();
    assert_eq!(
        editor
            .read(|| cell("G").element_data().get_format_type())
            .unwrap(),
        "center"
    );
    editor.dispose();
}

/// `copyAndPaste(source, target, anchor, focus)`.
fn copy_and_paste(source: &Editor, target: &Editor, anchor: &'static str, focus: &'static str) {
    select(source, anchor, focus);
    let copied = source
        .read(|| get_clipboard_data_from_selection(get_selection().as_ref()))
        .unwrap()
        .unwrap();
    let mime = "application/x-lexical-editor";
    let data = DataTransfer::new();
    let (_, value) = copied.iter().find(|(k, _)| k == mime).expect("copied data");
    data.set_data(mime, value);
    target
        .update(
            move || {
                let selection = cell("A").select_start()?;
                insert_data_transfer_for_rich_text(&data, &selection, &get_editor())
            },
            discrete(),
        )
        .unwrap();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts::commands on a table selection in a ragged table > pasting a copied ragged selection leaves the cell at its missing position alone
#[test]
fn pasting_a_copied_ragged_selection_leaves_the_cell_at_its_missing_position_alone() {
    let source = build(&[&[s("X"), s("Y")], &[s("Z")], &[s("Q"), s("R")]]);
    let target = build(&[&[s("A"), s("B")], &[s("C"), s("D")], &[s("E"), s("F")]]);
    copy_and_paste(&source, &target, "X", "R");
    assert_eq!(
        target.read(all_texts).unwrap(),
        ["X", "Y", "Z", "D", "Q", "R"]
    );
    source.dispose();
    target.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts::commands on a table selection in a ragged table > pasting a copied selection with a short first row pastes the longer rows whole
#[test]
fn pasting_a_copied_selection_with_a_short_first_row_pastes_the_longer_rows_whole() {
    let source = build(&[&[s("X")], &[s("Y"), s("Z")]]);
    let target = build(&[&[s("A"), s("B")], &[s("C"), s("D")]]);
    copy_and_paste(&source, &target, "X", "Z");
    assert_eq!(target.read(all_texts).unwrap(), ["X", "B", "Y", "Z"]);
    source.dispose();
    target.dispose();
}
