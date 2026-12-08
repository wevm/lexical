---
'lexical-swift': patch
---

Added GFM task items to bullet and number lists: `setTaskListItemChecked` makes an item a task, checked or not, next to plain items, and `getTaskListItemChecked` reads it. A task item gets a checkbox's attributes and theme classes, Enter after one adds an unchecked task, a list command makes the whole list one kind again, and a task item keeps its tick in a check list.

Changed a list item's `createDOM` to write `value` only where the item's number differs from the one the list's own count gives it, as upstream v0.54.0 does; `exportDOM` still writes it on every item.

Fixed a list item outside a check list keeping a `checked` value an update without transforms left on it, which showed again once its list became a check list.
