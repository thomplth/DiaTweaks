# Sync Bridge

Sync Bridge lets DiaSearch read Dia’s open windows, profiles, tabs, and tab groups. DiaSearch can also open a URL in a specific profile, manage tabs, and change tab groups.

The bridge is on by default. Turn it off in **Settings → Patches → Tabs** or run `diatweaks disable syncBridge`.

While Dia is running, the bridge accepts newline-delimited JSON on `~/Library/Application Support/DiaPatches/sync.sock`. The socket is accessible only to the macOS user running Dia. Each request has an `id`, a `method`, and an optional `params` object with string values. The bridge replies to `ping` and `snapshot` and sends a `changed` event when a snapshot changes. Nested groups include `parentGroupId`. A profile sets `isPartial` when its capture is incomplete. A window sets `isPartial` when its metadata is incomplete or it returns no profiles. The snapshot sets `isPartial` if either flag is set.

`openInProfile` takes a `url` and selects a profile in an open window by `profileId` or `profileName`. Set `focus` to `"0"` to open in the background. Set it to `"1"` or omit it to focus the new tab. `closeTab` and `focusTab` take the `windowId` and `tabId` from a snapshot. A bridge advertising `expectedPinClose` also requires `isPinned` for `closeTab`. Send `"0"` for an unpinned tab or `"1"` for a pinned tab. Dia rejects the request if the live pin state differs.

`pinTab` and `unpinTab` also require `profileId`. Pass the expected current `url` to `pinTab` to verify the page and its saved URL, including on a retry. The `closeTabGroup`, `ungroupTabGroup`, and `toggleCollapseTabGroup` methods take `windowId`, `profileId`, and `groupId`. For `closeTabGroup`, send `isPinned` as `"0"` or `"1"` to confirm the group type. The required `expectedTabIds` parameter contains comma-separated tab IDs from the confirmation snapshot. Deletion requires an exact match with the live membership. For a pinned folder, include the tabs in all descendant folders. Send `""` to confirm an empty group.

Set `collapsed` to `"0"` to expand or `"1"` to collapse. Omit it to toggle the current state. Mutating methods accept an optional `commandId` so retries can reuse the same result. Dia keeps the 64 most recent command results in memory for its current session.

DiaSearch Sync enables remote control only for live socket snapshots whose `capabilities` list includes both `guardedDelete` and `explicitCollapse`. It publishes the capability list to CloudKit when the live bridge also advertises `expectedPinClose`. If the bridge disconnects or Dia has no available windows, the companion can show the cached library with remote editing disabled. The companion rejects expired commands before sending them to Dia. Older group-delete requests without an explicit expiration expire after five minutes.
