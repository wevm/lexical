---
'lexical-ui': patch
---

Fixed table selections on ragged tables and on rows a cell's row span covers, as upstream Lexical 0.54 does: `TableSelection`'s `get_nodes`, `get_text_content` and `insert_raw_text` (which now starts a pasted grid where the selection started), the selection's rectangle around row spans, including spans past the last row, `insert_table_into_grid` with a ragged paste, `delete_table_row_at_selection` with a cell merged in the same update, and the observer's whole-table delete, `FORMAT_ELEMENT_COMMAND` and cell style import. `merge_cells` now returns an error where upstream throws, for a row span past the last row, instead of skipping the cell.
