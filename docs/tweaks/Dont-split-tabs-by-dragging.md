# Don't split tabs by dragging

When you drag a tab in the sidebar and pause for a moment, Dia offers to merge it with a nearby tab ("Drop to add") and letting go opens both in a Split View. It's easy to hit while you're only moving a tab, and the tab it picks can be a different one from the tab under the pointer, because the rows shift to make room while you drag. With this tweak, dragging a tab only moves it.

- Existing Split Views stay as they are, and you can still make one from a tab's menu or the toolbar.
- It works by turning off Dia's own `drag-to-combine-tabs-into-split-enabled` flag for that launch, so relaunch Dia after changing it.

Turn it on in **Settings → Patches → Sidebar & Tab Bar**, or with `diatweaks on noDragToSplit`.
