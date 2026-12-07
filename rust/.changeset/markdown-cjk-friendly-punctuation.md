---
'lexical-ui': minor
---

Changed markdown import to read emphasis markers beside punctuation the
CJK-friendly way by default, as upstream `@lexical/markdown` 0.54 does:
`**你好。**世界` now imports `你好。` as bold, where it stayed literal text.
Text that is not Chinese, Japanese or Korean reads as before. To keep the
strict CommonMark reading of stored markdown, import with
`convert_from_markdown_string_with_options` (or
`generate_nodes_from_markdown_string_with_options`) and
`MarkdownImportOptions { punctuation: Some(PunctuationMode::StrictCommonMark), .. }`.

Added `PunctuationMode`, `MarkdownImportOptions`, `MarkdownExportOptions`
and the `_with_options` forms of `convert_from_markdown_string`,
`generate_nodes_from_markdown_string`, `convert_to_markdown_string` and
`convert_selection_to_markdown_string`. Export writes for strict CommonMark
readers by default (`**你好。**&#19990;界`); `PunctuationMode::CjkFriendly`
writes such text as typed. A conversion run inside another one, as a
transformer's does, reads and writes in the outer conversion's mode. A
vertical tab beside an emphasis marker now reads as whitespace, and a
variation selector before a marker as the character it varies.
