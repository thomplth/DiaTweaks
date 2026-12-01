# Discard inactive tabs

Dia keeps a tab's page in memory long after you've stopped using it. This tweak discards any tab you haven't looked at for
a set time, which frees its memory and usually lets its renderer process exit. Click the tab and the page loads again.

Pick the time in **Settings → Patches → Discard Inactive Tabs**: 15 minutes to 1 day, 2 hours by default.

It leaves a tab alone while it:

- is on screen, including the current tab of a window in the background
- is playing audio, in Picture in Picture or sharing its screen
- is loading, or you've typed in a form on the page since it loaded
- is a site on Dia's keep-alive list, such as Slack, Gmail, Notion, Linear, Figma and Google Docs

Being loading or having been typed on only holds a tab for a day, or twice the time you picked if that's longer. A page
that never finishes loading, or one you once typed a search into, would otherwise stay loaded for as long as Dia is open.
Unsent text in a field keeps the tab for good.

To see why an old hidden tab is still loaded, run `log stream --predicate 'eventMessage CONTAINS "DiaPatches: keeping"'`
in Terminal. Each tab the tweak keeps past its time is logged once, with the reason.

## How tabs look

Tabs that aren't loaded are dimmed: discarded tabs, tabs not loaded since Dia opened, and closed pinned tabs in the top row
or the pinned list.

A discarded tab loses what only lived in the page, such as its scroll position on some sites.

The time restarts when Dia opens, and when a tab stops playing audio, leaves Picture in Picture or stops sharing its screen.
Time your Mac spends asleep counts, so tabs you left overnight are discarded soon after it wakes.

Turn it on in **Settings → Patches**, or with `diatweaks enable discardInactiveTabs`.
