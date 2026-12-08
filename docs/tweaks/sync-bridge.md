# Sync Bridge

Sync Bridge lets DiaSearch read Dia’s open windows, profiles, tabs, and tab groups. DiaSearch can also open a URL in a specific profile or close or focus an existing tab.

The bridge is on by default. Turn it off in **Settings → Patches → Tabs** or run `diatweaks disable syncBridge`.

While Dia is running, the bridge accepts newline-delimited JSON on `~/Library/Application Support/DiaPatches/sync.sock`. The socket is accessible only to the macOS user running Dia. It replies to `ping`, `snapshot`, `openInProfile`, `closeTab`, and `focusTab` requests and sends a `changed` event when a snapshot changes. Each request has an `id`, a `method`, and an optional `params` object with string values.

`openInProfile` takes a `url` and selects a profile in an open window by `profileId` or `profileName`. Set `focus` to `"0"` to open in the background. Set it to `"1"` or omit it to focus the new tab. `closeTab` and `focusTab` take the `windowId` and `tabId` from a snapshot.
