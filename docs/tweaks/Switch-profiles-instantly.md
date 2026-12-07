# Switch profiles instantly

Switching profiles with ⌃1–9 (or ⌘1–9 when **Switch Profiles with ⌘1–9** is on) normally runs through the Window menu—populating other menus, flashing and throttling the menu bar—and plays the sidebar's horizontal paging animation.

This tweak dispatches the profile menu item's action directly, asks Dia to skip the sidebar slide animation during the switch, and keeps visited profile sidebars warm in memory instead of tearing down and rebuilding each profile's tab list on every switch.

Trackpad swipes between spaces and clicking profiles in the menu keep their normal animation.

Turn it on in **Settings → Patches**, or with `diatweaks enable instantProfileSwitch`.
