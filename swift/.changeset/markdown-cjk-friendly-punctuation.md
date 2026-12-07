---
'lexical-swift': minor
---

Added the CJK-friendly punctuation mode of `@lexical/markdown` 0.54: `PunctuationMode` (`.cjkFriendly`, `.strictCommonMark`) and the `MarkdownImportOptions` and `MarkdownExportOptions` structs, which `convertFromMarkdownString`, `generateNodesFromMarkdownString`, `convertToMarkdownString` and `convertSelectionToMarkdownString` take in place of `shouldPreserveNewLines` (the `Bool` forms still work). Changed Markdown import to read emphasis CJK-friendly by default, so `**你好。**世界` now imports as bold; export still writes for strict CommonMark readers (`**你好。**&#19990;界`). To keep reading stored Markdown as before, pass `MarkdownImportOptions(punctuation: .strictCommonMark)`. Element transformers can now take a `traverseBlocks` export argument (`ElementExportWithBlocks`, `exportWithBlocks`), and `QUOTE` exports a `QuoteNode` with the `shadowRoot` state block by block.
