CFLAGS := -arch arm64 -mmacosx-version-min=14.0 -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter -Itweaks
# Local *.dev.m / *.dev.swift probes only go into the dylib with `make DEV=1`, never into an installed build.
DEV ?=
DEV_SOURCES := $(if $(DEV),$(shell find src/dylib -name '*.dev.m' -o -name '*.dev.swift' | sort))
DYLIB_M := $(filter-out %.dev.m,$(shell find src/dylib -name '*.m')) $(filter %.m,$(DEV_SOURCES))
DYLIB_OBJS := $(patsubst src/dylib/%.m,build/obj/%.o,$(DYLIB_M))
DYLIB_SWIFT := $(filter-out %.dev.swift,$(shell find src/dylib -name '*.swift')) $(filter %.swift,$(DEV_SOURCES))
SDK := $(shell xcrun --show-sdk-path)
SWIFT_LIB := $(SDK)/usr/lib/swift
# FoundationModels is macOS 26+ only: weak-link it, stop Swift auto-linking it, and skip it when the SDK lacks it.
FOUNDATION_MODELS := $(if $(wildcard $(SDK)/System/Library/Frameworks/FoundationModels.framework),-weak_framework FoundationModels)
SWIFTFLAGS := -target arm64-apple-macos14.0 -O -parse-as-library -wmo -module-name DiaPatchesSwift \
	-Xfrontend -disable-autolink-framework -Xfrontend FoundationModels
PASSKEYS := src/dylib/Patches/Passkeys/extension
ICP_PRELUDE := src/dylib/Patches/ICloudPasswords/prelude.js
EXTENSION := $(foreach file,manifest.json page.js bridge.js worker.js,-Wl,-sectcreate,__TEXT,__pk_$(basename $(file)),$(PASSKEYS)/$(file)) -Wl,-sectcreate,__TEXT,__icp_prelude,$(ICP_PRELUDE)

DYLIB_HEADERS := $(shell find src/dylib -name '*.h')
HEADERS_BIN := build/dp_headers.bin
LOCAL_CORE := src/dylib/Local/Local.m src/dylib/Local/Catalog.m src/dylib/Local/Build.m src/dylib/Local/Extract.m src/dylib/Local/State.m

COMMIT := $(shell git rev-parse HEAD 2>/dev/null)

TWEAK_FILES := $(shell find tweaks -type f ! -name index.json ! -name README.md ! -name '.*' 2>/dev/null)

all: build/diapatch build/DiaPatches.dylib build/patches.json build/tweaks.stamp

build/tweaks.stamp: build/diapatch build/DiaPatches.dylib $(HEADERS_BIN) scripts/build-tweaks $(TWEAK_FILES) | build
	scripts/build-tweaks
	@touch $@

# The public keys DiaTweaks releases must be signed with, in ssh-keygen's allowed_signers format.
RELEASE_SIGNERS ?= release-signers
CDHASH = $$(codesign -dvvv $(1) 2>&1 | sed -n 's/^CDHash=//p')

build/commit: FORCE | build
	@echo '$(COMMIT)' | cmp -s - $@ || echo '$(COMMIT)' > $@

FORCE:

build/dev-sources: FORCE | build
	@echo '$(DEV_SOURCES)' | cmp -s - $@ || echo '$(DEV_SOURCES)' > $@

build/diapatch: $(wildcard src/diapatch/*.[hm]) build/commit $(RELEASE_SIGNERS) | build
	clang $(CFLAGS) -DDIATWEAKS_COMMIT='"$(COMMIT)"' -framework AppKit -framework CoreGraphics -framework Security -Wl,-sectcreate,__TEXT,__signers,$(RELEASE_SIGNERS) -o $@ $(filter %.m,$^)

build/DiaPatchesSwift.o: $(DYLIB_SWIFT) build/dev-sources | build
	xcrun swiftc $(SWIFTFLAGS) -emit-object -o $@ $(filter %.swift,$^)

$(HEADERS_BIN): $(DYLIB_HEADERS) scripts/pack-headers | build
	scripts/pack-headers src/dylib $@

build/obj/%.o: src/dylib/%.m
	@mkdir -p $(dir $@)
	clang $(CFLAGS) -MMD -MP -Isrc/dylib -c -o $@ $<

# Shared sources compile once per flavour (plain in build/obj, ASan+UBSan in build/objsan) instead of once per test binary.
SANITIZE := -fsanitize=address,undefined -fno-sanitize-recover=all
OBJ = $(patsubst tweaks/%.m,build/obj-tweaks/%.o,$(patsubst src/dylib/%.m,build/obj/%.o,$(1)))
OBJSAN = $(patsubst tweaks/%.m,build/objsan-tweaks/%.o,$(patsubst src/dylib/%.m,build/objsan/%.o,$(1)))
O_HOOK := $(call OBJ,src/dylib/StdPatch/Hook.m)
O_VIEWS := $(call OBJ,src/dylib/StdPatch/Views.m)
O_APP := $(call OBJ,src/dylib/StdPatch/App.m)
O_MESSAGES := $(call OBJ,src/dylib/Commands/GroupTabs/Messages.m)
O_BARTABS := $(call OBJ,src/dylib/Patches/CommandBar/Tabs.m)
O_CONFIG := $(call OBJ,src/dylib/Settings/Config.m)
S_HOOK := $(call OBJSAN,src/dylib/StdPatch/Hook.m)
S_VIEWS := $(call OBJSAN,src/dylib/StdPatch/Views.m)
S_APP := $(call OBJSAN,src/dylib/StdPatch/App.m)
S_MESSAGES := $(call OBJSAN,src/dylib/Commands/GroupTabs/Messages.m)
S_BARTABS := $(call OBJSAN,src/dylib/Patches/CommandBar/Tabs.m)
S_BARMOTION := $(call OBJSAN,src/dylib/Patches/CommandBar/BarMotion.m)
CLEAN_PLIST = $(2) & pid=$$!; trap 's=$$?; for d in $(1); do case "$$d" in *%s*) d=$$(printf "$$d" "$$pid");; esac; defaults delete "$$d" 2>/dev/null; rm -f "$$HOME/Library/Preferences/$$d.plist"; done; exit $$s' EXIT; wait $$pid

# The dylib only runs the diapatch it was built with.
build/obj/Updates/Updates.o: src/dylib/Updates/Updates.m build/diapatch
	@mkdir -p $(dir $@)
	clang $(CFLAGS) -MMD -MP -Isrc/dylib -DDP_DIAPATCH_CDHASH="\"$(call CDHASH,build/diapatch)\"" -c -o $@ $<

build/obj-tweaks/%.o: tweaks/%.m
	@mkdir -p $(dir $@)
	clang $(CFLAGS) -MMD -MP -Isrc/dylib -c -o $@ $<

build/objsan/%.o: src/dylib/%.m
	@mkdir -p $(dir $@)
	clang $(CFLAGS) $(SANITIZE) -MMD -MP -Isrc/dylib -c -o $@ $<

build/objsan-tweaks/%.o: tweaks/%.m
	@mkdir -p $(dir $@)
	clang $(CFLAGS) $(SANITIZE) -MMD -MP -Isrc/dylib -c -o $@ $<

-include $(DYLIB_OBJS:.o=.d) $(wildcard build/*.d build/objsan/*.d build/objsan/*/*.d build/objsan/*/*/*.d build/obj-tweaks/*/*.d build/objsan-tweaks/*/*.d)

build/DiaPatches.dylib: $(DYLIB_OBJS) build/DiaPatchesSwift.o $(HEADERS_BIN) $(wildcard $(PASSKEYS)/*) $(ICP_PRELUDE) build/diapatch build/dev-sources | build
	clang $(CFLAGS) -Isrc/dylib -dynamiclib $(EXTENSION) -Wl,-sectcreate,__TEXT,__dp_headers,$(HEADERS_BIN) -framework Security -framework Carbon -framework AppKit -framework QuartzCore -framework Metal -framework AVFoundation -framework VideoToolbox -framework CoreMedia -framework CoreVideo -framework UniformTypeIdentifiers \
		-L$(SWIFT_LIB) -Wl,-rpath,/usr/lib/swift $(FOUNDATION_MODELS) -o $@ $(filter %.o,$^)

# With DIAPATCH_MANIFEST set, the dylib writes the patch list and exits as it loads, so diapatch never runs.
build/patches.json: build/DiaPatches.dylib build/diapatch
	DIAPATCH_MANIFEST=$@ DYLD_INSERT_LIBRARIES=$< build/diapatch

build:
	mkdir -p $@

GROUP_TABS := $(call OBJ,$(addprefix src/dylib/Commands/GroupTabs/,Plan.m Title.m Registrable.m))

SYNC_BRIDGE_JOURNAL := src/dylib/Patches/SyncBridge/Journal.m src/dylib/Patches/SyncBridge/Pending.m

build/sync-bridge-journal: tests/sync-bridge-journal.m $(SYNC_BRIDGE_JOURNAL) src/dylib/Patches/SyncBridge/SyncBridge.h | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -o $@ tests/sync-bridge-journal.m $(SYNC_BRIDGE_JOURNAL)

build/sync-bridge-pin-progress: tests/sync-bridge-pin-progress.m src/dylib/Patches/SyncBridge/PinProgress.m src/dylib/Patches/SyncBridge/PinProgress.h | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework Foundation -o $@ $(filter %.m,$^)

build/sync-bridge-snapshot: tests/sync-bridge-snapshot.m src/dylib/Patches/SyncBridge/SnapshotPipeline.m src/dylib/Patches/SyncBridge/SyncBridge.h | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -o $@ $(filter %.m,$^)

build/sync-bridge-socket: tests/sync-bridge-socket.m src/dylib/Patches/SyncBridge/Socket.m src/dylib/Patches/SyncBridge/SyncBridge.h | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework Security -o $@ tests/sync-bridge-socket.m src/dylib/Patches/SyncBridge/Socket.m

build/color-new-tab-groups: tests/color-new-tab-groups.m src/dylib/Patches/ColorNewTabGroups/ColorNewTabGroups.m $(S_HOOK) $(S_MESSAGES) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -o $@ tests/color-new-tab-groups.m $(S_HOOK) $(S_MESSAGES)

build/discard-contents: tests/discard-contents.m src/dylib/Patches/DiscardInactiveTabs/Discarder.m src/dylib/Patches/DiscardInactiveTabs/DiscardPolicy.m src/dylib/Patches/DiscardInactiveTabs/DiscardInactiveTabs.h $(S_HOOK) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -o $@ $(filter %.m %.o,$^)

build/discard-policy: tests/discard-policy.m src/dylib/Patches/DiscardInactiveTabs/DiscardPolicy.m src/dylib/Patches/DiscardInactiveTabs/DiscardInactiveTabs.h | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework Foundation -o $@ tests/discard-policy.m src/dylib/Patches/DiscardInactiveTabs/DiscardPolicy.m

build/discard-row-panes: tests/discard-row-panes.swift src/dylib/Patches/DiscardInactiveTabs/LifecycleModel.swift | build
	xcrun swiftc -target arm64-apple-macos14.0 -parse-as-library -o $@ $(filter %.swift,$^)

build/discard-tab-tracking: tests/discard-tab-tracking.m src/dylib/Patches/DiscardInactiveTabs/TabTracking.m src/dylib/Patches/DiscardInactiveTabs/DiscardInactiveTabs.h | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ $<

build/group-tabs: tests/group-tabs.m $(GROUP_TABS) $(O_MESSAGES) $(addprefix src/dylib/Patches/TidyTabs/,Action.m Run.m Run.h TidyTabs.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -o $@ tests/group-tabs.m $(GROUP_TABS) $(O_MESSAGES)

build/mouse-back-forward: tests/mouse-back-forward.m tweaks/MouseBackForward/MouseBackForward.m $(O_HOOK) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -o $@ tests/mouse-back-forward.m $(O_HOOK)

SPLIT := src/dylib/Patches/SplitClientHello

build/split-client-mode: tests/split-client-mode.m src/dylib/Patches/SplitClientHello/SplitClientHello.m src/dylib/Patches/SplitClientHello/SplitClientHello.h src/dylib/Patches/Common/RelaunchGate.h | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -o $@ tests/split-client-mode.m

build/split-client-hello: tests/split-client-hello.m $(wildcard $(SPLIT)/Split.[hm] $(SPLIT)/Write.[hm]) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework Foundation -o $@ \
		tests/split-client-hello.m $(SPLIT)/Split.m $(SPLIT)/Write.m


build/link-key: tests/link-key.m src/dylib/Patches/LittleDia/LinkKey.m src/dylib/Patches/LittleDia/LittleDia.h $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -o $@ tests/link-key.m src/dylib/Patches/LittleDia/LinkKey.m

build/safe-mode: tests/safe-mode.m src/dylib/SafeMode/SafeMode.m $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -o $@ $<

build/pause: tests/pause.m src/dylib/SafeMode/SafeMode.m src/dylib/StdPatch/Patch.m src/dylib/StdPatch/Shortcut.m $(O_VIEWS) $(O_CONFIG) src/dylib/Settings/Controls.m src/dylib/Settings/Items.m src/dylib/Settings/Overview.m src/dylib/Settings/Folder.m src/dylib/Settings/Home.m src/dylib/Settings/Page.m $(LOCAL_CORE) src/dylib/Local/UI.m | build
	clang $(CFLAGS) -MMD -MP -Isrc/dylib -framework AppKit -framework QuartzCore -framework UniformTypeIdentifiers -o $@ tests/pause.m $(O_VIEWS) $(O_CONFIG)

build/hook-table: tests/hook-table.m src/dylib/StdPatch/Hook.m $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -o $@ $<

build/updates-runtime: tests/updates-runtime.m src/dylib/Updates/Updates.m src/dylib/Updates/Updates.h src/dylib/Settings/Controls.m src/dylib/Settings/SoftwareUpdate.m src/dylib/Settings/Settings.h $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -DDP_DIAPATCH_CDHASH='"0"' -DDP_TEST_TRUSTS_ANY_CLI -framework Security -framework AppKit -framework QuartzCore -o $@ tests/updates-runtime.m $(S_VIEWS)

build/settings-preview: tests/settings-preview.m tests/runloop.h src/dylib/Settings/Preview.m src/dylib/Settings/Controls.m src/dylib/Settings/Settings.h $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -framework QuartzCore -framework AVFoundation -framework VideoToolbox -framework CoreMedia -framework CoreVideo -o $@ tests/settings-preview.m

GROUP_TABS_SAN := $(call OBJSAN,$(addprefix src/dylib/Commands/GroupTabs/,Plan.m Title.m Registrable.m))

build/runtime-guards: tests/runtime-guards.m src/dylib/StdPatch/Patch.m src/dylib/Local/Local.h src/dylib/StdPatch/TypedURL.m src/dylib/StdPatch/Hide.m src/dylib/StdPatch/HideHosts.m src/dylib/StdPatch/Hide.h src/dylib/Settings/Settings.m src/dylib/Settings/Settings.h src/dylib/Commands/GroupTabs/Order.m src/dylib/Commands/GroupTabs/Grouping.m src/dylib/Commands/GroupTabs/Menu.m src/dylib/Commands/GroupTabs/GroupTabs.h $(S_HOOK) $(S_VIEWS) $(S_APP) $(GROUP_TABS_SAN) $(S_MESSAGES) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/runtime-guards.m $(S_HOOK) $(S_VIEWS) $(S_APP) $(GROUP_TABS_SAN) $(S_MESSAGES)

S_TIDY_RUN := $(call OBJSAN,src/dylib/Patches/TidyTabs/Run.m)
TIDY := $(call OBJSAN,src/dylib/Patches/TidyTabs/Tabs.m) $(S_TIDY_RUN) $(S_BARTABS) $(S_MESSAGES)

build/tidy-tabs: tests/tidy-tabs.m tests/runloop.h $(TIDY) $(wildcard src/dylib/Patches/TidyTabs/*.[hm] src/dylib/Patches/NewTabNextToCurrent/*.m src/dylib/Patches/CommandBar/*.h src/dylib/StdPatch/*.[hm]) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/tidy-tabs.m $(TIDY)

TIDY_OFF := $(S_MESSAGES)

build/tidy-tabs-off: tests/tidy-tabs-off.m tests/runloop.h $(TIDY_OFF) $(wildcard src/dylib/Patches/TidyTabs/*.[hm] src/dylib/Commands/GroupTabs/*.h src/dylib/StdPatch/*.[hm]) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/tidy-tabs-off.m $(TIDY_OFF)

build/drag-offset: tests/drag-offset.m src/dylib/Patches/CompactTabRows/CompactTabRows.m $(O_HOOK) $(O_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/drag-offset.m $(O_HOOK) $(O_VIEWS)

build/small-tab-shape: tests/small-tab-shape.m src/dylib/Patches/CompactTabRows/CompactTabRows.m $(O_HOOK) $(O_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/small-tab-shape.m $(O_HOOK) $(O_VIEWS)

build/little-dia-stack: tests/little-dia-stack.m src/dylib/Patches/LittleDia/Stack.m $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -o $@ $<

build/little-dia-profile: tests/little-dia-profile.m src/dylib/Patches/LittleDia/Profile.m $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -o $@ $<

build/little-dia-launcher: tests/little-dia-launcher.m tests/runloop.h src/dylib/Patches/LittleDia/Launcher.m src/dylib/Patches/LittleDia/NewWindow.m src/dylib/Patches/LittleDia/LittleDia.h $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -framework Carbon -framework QuartzCore -o $@ tests/little-dia-launcher.m

build/tracking: tests/tracking.m tests/runloop.h src/dylib/Commands/GroupTabs/Tracking.m src/dylib/Patches/UndoCloseTab/UndoCloseTab.m src/dylib/Patches/KeepFoldersOpen/KeepFoldersOpen.m $(O_MESSAGES) $(O_HOOK) $(O_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -o $@ tests/tracking.m $(O_HOOK) $(O_VIEWS) $(O_MESSAGES)

build/little-dia-tab-links: tests/little-dia-tab-links.m tests/peek-classes.h src/dylib/Patches/LittleDia/TabLinks.m src/dylib/Patches/LittleDia/LinkKey.m src/dylib/Patches/LittleDia/LittleDia.h $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -o $@ tests/little-dia-tab-links.m src/dylib/Patches/LittleDia/LinkKey.m $(S_HOOK) $(S_VIEWS)

build/little-dia-over: tests/little-dia-over.m src/dylib/Patches/LittleDia/Route.m $(O_HOOK) $(O_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -o $@ tests/little-dia-over.m $(O_HOOK) $(O_VIEWS)

build/little-dia-route: tests/little-dia-route.m src/dylib/Patches/LittleDia/Route.m src/dylib/Patches/LittleDia/Stack.m src/dylib/Patches/LittleDia/Extension.m src/dylib/Patches/LittleDia/LittleDia.h $(O_MESSAGES) $(O_HOOK) $(O_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -o $@ tests/little-dia-route.m $(O_MESSAGES) $(O_HOOK) $(O_VIEWS)
build/chat-card: tests/chat-card.m src/dylib/Patches/EdgeToEdge/ChatCard.m src/dylib/Patches/EdgeToEdge/EdgeToEdge.h $(O_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/chat-card.m $(O_VIEWS)

EDGE_TO_EDGE_SAN := $(call OBJSAN,$(wildcard src/dylib/Patches/EdgeToEdge/*.m) src/dylib/Patches/WindowControlsInSidebar/CornerGap.m)

build/edge-to-edge-fullscreen: tests/edge-to-edge-fullscreen.m $(EDGE_TO_EDGE_SAN) $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/edge-to-edge-fullscreen.m $(EDGE_TO_EDGE_SAN) $(S_HOOK) $(S_VIEWS)

check-edge-to-edge-fullscreen: build/edge-to-edge-fullscreen
	build/edge-to-edge-fullscreen

check: check-edge-to-edge-fullscreen
.PHONY: check-edge-to-edge-fullscreen

build/little-dia-focus: tests/little-dia-focus.m tests/runloop.h src/dylib/Patches/LittleDia/Window.m $(S_MESSAGES) $(S_HOOK) $(S_VIEWS) | build
	clang $(CFLAGS) $(SANITIZE) -MMD -MP -Isrc/dylib -framework AppKit -o $@ tests/little-dia-focus.m $(S_MESSAGES) $(S_HOOK) $(S_VIEWS)

HIDE_TOOLBAR_DIR := src/dylib/Patches/HideToolbar
HIDE_TOOLBAR_LAYOUT := $(addprefix $(HIDE_TOOLBAR_DIR)/,HideToolbar.m Layout.m Hover.m Permission.m KeepBookmarks.m)
HIDE_TOOLBAR := $(HIDE_TOOLBAR_LAYOUT) $(addprefix $(HIDE_TOOLBAR_DIR)/,RevealOnHover.m ShowOnNewTab.m ShowWithSidebar.m ShowWithTopTabs.m)
SETTLE := $(call OBJ,src/dylib/Test/Scenarios.m src/dylib/StdPatch/Patch.m $(HIDE_TOOLBAR)) $(O_VIEWS) $(O_HOOK)

build/toolbar-permission: tests/toolbar-permission.m $(call OBJ,$(HIDE_TOOLBAR_LAYOUT)) $(O_HOOK) $(O_VIEWS) | build
	clang $(CFLAGS) -MMD -MP -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ $(filter %.m %.o,$^)

build/toolbar-performance: tests/toolbar-performance.m $(call OBJSAN,$(addprefix $(HIDE_TOOLBAR_DIR)/,Layout.m Hover.m KeepBookmarks.m)) $(S_HOOK) $(S_VIEWS) | build
	clang $(CFLAGS) $(SANITIZE) -MMD -MP -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ $(filter %.m %.o,$^)

check-toolbar-performance: build/toolbar-performance
	build/toolbar-performance

check: check-toolbar-performance
.PHONY: check-toolbar-performance

build/hide-toolbar-settle: tests/hide-toolbar-settle.m src/dylib/Test/Test.m $(call OBJ,$(LOCAL_CORE)) $(SETTLE) | build
	clang $(CFLAGS) -MMD -MP -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/hide-toolbar-settle.m tests/trusted-cli.m $(call OBJ,$(LOCAL_CORE)) $(SETTLE)

build/show-address-field: tests/show-address-field.m src/dylib/Patches/ShowAddressField/ShowAddressField.m $(S_HOOK) $(S_VIEWS) | build
	clang $(CFLAGS) $(SANITIZE) -MMD -MP -Isrc/dylib -framework AppKit -o $@ tests/show-address-field.m $(S_HOOK) $(S_VIEWS)

build/destination-toggle-engine-name: tests/destination-toggle-engine-name.m src/dylib/Patches/DestinationToggleEngineName/DestinationToggleEngineName.m src/dylib/Patches/DestinationToggleEngineName/DestinationToggleEngineName.h $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -o $@ tests/destination-toggle-engine-name.m $(S_HOOK) $(S_VIEWS)

build/extensions-shortcut: tests/extensions-shortcut.m src/dylib/Patches/ExtensionsShortcut/ExtensionsShortcut.m src/dylib/Commands/GroupTabs/GroupTabs.h $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -o $@ tests/extensions-shortcut.m $(S_HOOK) $(S_VIEWS)

build/turn-off-ai-rows: tests/turn-off-ai-rows.m src/dylib/Patches/TurnOffAI/Rows.m src/dylib/Patches/HideSetupSuggestions/HideSetupSuggestions.m $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h src/dylib/Patches/TurnOffAI/*.h src/dylib/Patches/HideSetupSuggestions/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ $(filter %.m %.o,$^)

check-turn-off-ai-rows: build/turn-off-ai-rows
	build/turn-off-ai-rows

check: check-turn-off-ai-rows
.PHONY: check-turn-off-ai-rows

build/hide-chat-button: tests/hide-chat-button.m src/dylib/Patches/HideChatButton/HideChatButton.m src/dylib/Patches/TurnOffAI/TurnOffAI.m src/dylib/Patches/TurnOffAI/TurnOffAI.h src/dylib/StdPatch/Hide.m src/dylib/StdPatch/HideHosts.m $(O_HOOK) $(O_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -o $@ tests/hide-chat-button.m $(O_HOOK) $(O_VIEWS)

build/class-lookup: tests/class-lookup.m $(O_HOOK) $(O_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -o $@ tests/class-lookup.m $(O_HOOK) $(O_VIEWS)

CHAT_MODEL := src/dylib/Patches/DiaChatModel
AGENT_TRANSPORT := $(addprefix src/dylib/Patches/AgentTransport/,AgentRelay.m AgentSocket.m AgentFilters.m AgentFrames.m AgentWriter.m)
CHAT_MODEL_OBJS := $(call OBJSAN,$(CHAT_MODEL)/DiaChatModel.m $(CHAT_MODEL)/Fallback.m $(CHAT_MODEL)/AgentRequest.m $(AGENT_TRANSPORT)) $(S_HOOK)

build/dia-chat-model: tests/dia-chat-model.m $(CHAT_MODEL_OBJS) $(wildcard src/dylib/StdPatch/*.h src/dylib/Patches/AgentTransport/*.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/dia-chat-model.m $(CHAT_MODEL_OBJS)

check-dia-chat-model: build/dia-chat-model
	build/dia-chat-model

check: check-dia-chat-model
.PHONY: check-dia-chat-model

check-agent-transport:
	tests/agent-transport

check: check-agent-transport
.PHONY: check-agent-transport

check-chat-models:
	tests/chat-models

check: check-chat-models
.PHONY: check-chat-models

HIDE_PEEK_URL_BAR := $(addprefix $(HIDE_TOOLBAR_DIR)/,HideToolbar.h HideToolbar.m Layout.m Hover.m Permission.m KeepBookmarks.m) $(wildcard src/dylib/Patches/PeekURLBar/*)
build/hide-peek-url-bar: tests/hide-peek-url-bar.m $(HIDE_PEEK_URL_BAR) $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/hide-peek-url-bar.m $(S_HOOK) $(S_VIEWS)

build/hide-connect-app-prompt: tests/hide-connect-app-prompt.m tests/runloop.h src/dylib/Patches/HideConnectAppPrompts/HideConnectAppPrompts.m src/dylib/Patches/HideConnectAppPrompts/HideConnectAppPrompts.h src/dylib/Patches/TurnOffAI/TurnOffAI.m src/dylib/Patches/TurnOffAI/TurnOffAI.h src/dylib/StdPatch/Hide.m src/dylib/StdPatch/HideHosts.m $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -o $@ tests/hide-connect-app-prompt.m $(S_HOOK) $(S_VIEWS)

NTP_PROMPTS := src/dylib/Patches/HideTrialButton/HideTrialButton.m \
	src/dylib/Patches/HideSetupSuggestions/HideSetupSuggestions.m \
	src/dylib/Patches/HideDefaultBrowserBanner/HideDefaultBrowserBanner.m

build/hide-ntp-prompts: tests/hide-ntp-prompts.m $(NTP_PROMPTS) src/dylib/StdPatch/Hide.m src/dylib/StdPatch/HideHosts.m $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -o $@ tests/hide-ntp-prompts.m $(S_HOOK) $(S_VIEWS)

build/hide-setup-suggestions: tests/hide-setup-suggestions.m tests/runloop.h tests/watchdog.h src/dylib/Patches/HideSetupSuggestions/HideSetupSuggestions.[hm] $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -o $@ tests/hide-setup-suggestions.m $(S_HOOK) $(S_VIEWS)

check-hide-setup-suggestions: build/hide-setup-suggestions
	build/hide-setup-suggestions

check: check-hide-setup-suggestions
.PHONY: check-hide-setup-suggestions

LAUNCH_FLAGS := tweaks/LaunchFlags/Parse.m tweaks/LaunchFlags/LaunchFlags.m tweaks/LaunchFlags/Rows.m

build/launch-flags: tests/launch-flags.m src/dylib/StdPatch/Extensions.m $(LAUNCH_FLAGS) tweaks/LaunchFlags/LaunchFlags.h src/dylib/Settings/Controls.m src/dylib/Settings/Settings.h $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/launch-flags.m $(S_HOOK) $(S_VIEWS)

build/command-bar-swap: tests/command-bar-swap.m tests/runloop.h src/dylib/Patches/CommandBar/CommandBarSwap.m src/dylib/Patches/CommandBar/HideTabButton.m src/dylib/Patches/CommandBar/HideTabRows.m src/dylib/Patches/CommandBar/HideTabLayout.m src/dylib/Patches/CommandBar/HideTabParked.m src/dylib/Patches/CommandBar/CommandBarOverlay.h src/dylib/Patches/CommandBar/HideTab.h $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -o $@ tests/command-bar-swap.m $(S_HOOK) $(S_VIEWS)

build/command-bar-spare: tests/command-bar-spare.m tests/runloop.h src/dylib/Patches/CommandBar/CommandBarSpare.m src/dylib/Patches/CommandBar/CommandBarSpareMaker.m src/dylib/Patches/CommandBar/HideTab.m src/dylib/Patches/CommandBar/HideTabButton.m $(S_BARTABS) src/dylib/Patches/CommandBar/CommandBarOverlay.h src/dylib/Patches/CommandBar/HideTab.h src/dylib/Patches/CommandBar/Tabs.h $(S_BARMOTION) $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/command-bar-spare.m $(S_BARTABS) $(S_BARMOTION) $(S_HOOK) $(S_VIEWS)

build/command-bar-motion: tests/command-bar-motion.m tests/runloop.h src/dylib/Patches/CommandBar/BarMotion.m src/dylib/Patches/CommandBar/BarMotion.h src/dylib/Patches/CommandBar/CommandBarOverlay.h $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/command-bar-motion.m $(S_VIEWS)

check-command-bar-motion: build/command-bar-motion
	build/command-bar-motion

check: check-command-bar-motion
.PHONY: check-command-bar-motion

S_BARNAV := $(call OBJSAN,src/dylib/Patches/CommandBar/Navigation.m)
build/command-bar-lifecycle: tests/command-bar-lifecycle.m src/dylib/StdPatch/Shortcut.m tests/runloop.h src/dylib/Patches/CommandBar/CommandBar.m $(S_BARTABS) $(S_BARNAV) src/dylib/Patches/CommandBar/CommandBarOverlay.h src/dylib/Patches/CommandBar/HideTab.h src/dylib/Patches/CommandBar/Tabs.h src/dylib/Patches/CommandBar/AutoPip.h src/dylib/Patches/CompactCommandBar/CompactCommandBar.h $(S_BARMOTION) $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/command-bar-lifecycle.m src/dylib/StdPatch/Shortcut.m $(S_BARTABS) $(S_BARNAV) $(S_BARMOTION) $(S_HOOK) $(S_VIEWS)

SIDEBAR_GRAIN_DIR := src/dylib/Patches/SidebarGrain
SIDEBAR_GRAIN := $(call OBJ,$(addprefix $(SIDEBAR_GRAIN_DIR)/,GrainView.m GrainAppearance.m GrainMaterial.m TextureMaterial.m TexturePatterns.m GrainSettings.m GrainControls.m GrainHosts.m GrainMenu.m) \
	src/dylib/Patches/KeepWindowsActive/KeepWindowsActive.m)
SIDEBAR_GRAIN_TESTS := $(addprefix tests/,sidebar-grain.m sidebar-grain-render.m sidebar-grain-hosts.m sidebar-grain-menu.m)

build/sidebar-grain: $(SIDEBAR_GRAIN_TESTS) tests/sidebar-grain-render.h $(SIDEBAR_GRAIN) $(O_HOOK) $(O_VIEWS) $(wildcard $(SIDEBAR_GRAIN_DIR)/*.h src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ $(SIDEBAR_GRAIN_TESTS) $(SIDEBAR_GRAIN) $(O_HOOK) $(O_VIEWS)

check-sidebar-grain: build/sidebar-grain
	build/sidebar-grain

check: check-sidebar-grain
.PHONY: check-sidebar-grain

build/tab-titles: tests/tab-titles.m src/dylib/Patches/TabTitles/Title.m src/dylib/Patches/TabTitles/Title.h | build
	clang $(CFLAGS) -Isrc/dylib -framework Foundation -o $@ tests/tab-titles.m src/dylib/Patches/TabTitles/Title.m

DIAPATCH_PARTS := $(filter-out src/diapatch/main.m,$(wildcard src/diapatch/*.m))

build/diapatch-tests: tests/diapatch.m $(wildcard src/diapatch/*.[hm]) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/diapatch -framework AppKit -framework CoreGraphics -framework Security -o $@ tests/diapatch.m $(DIAPATCH_PARTS)

build/ai-history-search: tests/ai-history-search.m src/dylib/Patches/AIHistorySearch/AIHistorySearch.m $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -o $@ tests/ai-history-search.m

build/open-sidebar-instantly: tests/open-sidebar-instantly.m tweaks/OpenSidebarInstantly/OpenSidebarInstantly.m $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -o $@ tests/open-sidebar-instantly.m

build/native-messaging: tests/native-messaging.m src/dylib/StdPatch/Hosts.m src/dylib/Patches/Passkeys/Passkeys.m src/dylib/Patches/ICloudPasswords/ICloudPasswords.m src/dylib/Patches/Bitwarden/Bitwarden.m src/dylib/Patches/ProtonPass/ProtonPass.m src/dylib/Patches/OnePassword/OnePassword.m src/diapatch/PasswordsHost.m $(wildcard src/dylib/StdPatch/*.h src/diapatch/Passwords*.h $(PASSKEYS)/*) $(ICP_PRELUDE) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -D_mh_dylib_header=_mh_execute_header -Isrc/dylib -Isrc/diapatch $(EXTENSION) -framework Security -framework AppKit -o $@ \
		tests/native-messaging.m src/dylib/StdPatch/Hosts.m src/dylib/Patches/Passkeys/Passkeys.m src/dylib/Patches/OnePassword/OnePassword.m

build/passwords-persist: tests/passwords-persist.m tests/passwords-persist-prelude.js src/dylib/StdPatch/Hosts.m src/dylib/Patches/ICloudPasswords/ICloudPasswordsPersist.m src/diapatch/PasswordsPersist.m src/diapatch/Disclaim.m $(wildcard src/dylib/StdPatch/*.h src/diapatch/Passwords*.h) $(ICP_PRELUDE) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -D_mh_dylib_header=_mh_execute_header -Isrc/dylib -Isrc/diapatch -Wl,-sectcreate,__TEXT,__icp_prelude,$(ICP_PRELUDE) -framework Security -framework AppKit -framework JavaScriptCore -o $@ \
		tests/passwords-persist.m src/dylib/StdPatch/Hosts.m src/diapatch/Disclaim.m

check-passwords-persist: build/passwords-persist
	build/passwords-persist

check: check-passwords-persist
.PHONY: check-passwords-persist

build/passwords-identity: tests/passwords-identity.m src/diapatch/PasswordsIdentity.m src/diapatch/PasswordsParts.h | build
	clang $(CFLAGS) -Isrc/diapatch -framework Security -framework Foundation -o $@ $<

check-passwords-identity: build/passwords-identity
	build/passwords-identity

check: check-passwords-identity
.PHONY: check-passwords-identity

build/diapatch-passkeys: tests/diapatch-passkeys.m src/diapatch/Disclaim.m src/diapatch/PasswordsLaunch.m src/diapatch/PasswordsHandoff.m src/diapatch/Passkeys.m $(wildcard src/diapatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/diapatch -framework Foundation -framework CoreGraphics -framework Security -o $@ tests/diapatch-passkeys.m

build/passkeys-origin: tests/passkeys-origin.m src/diapatch/Passkeys.m src/diapatch/Disclaim.m $(addprefix src/diapatch/,Passkeys.h LaunchServices.h Disclaim.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc -framework Foundation -framework CoreGraphics -framework Security -o $@ tests/passkeys-origin.m src/diapatch/Disclaim.m

build/passkeys-managers: tests/passkeys-managers.m tests/passkeys-managers.js $(PASSKEYS)/page.js | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -framework Foundation -framework JavaScriptCore -o $@ tests/passkeys-managers.m

check-passkeys-managers: build/passkeys-managers
	build/passkeys-managers

check: check-passkeys-managers
.PHONY: check-passkeys-managers

build/app-icon-tile: tests/app-icon-tile.m src/dylib/Patches/AppIcon/DockTile.m src/dylib/Patches/AppIcon/AppIcon.h $(S_HOOK) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -o $@ tests/app-icon-tile.m $(S_HOOK)

build/app-icon-signing: tests/app-icon-signing.m $(addprefix src/diapatch/,AppIcon.m IconCatalog.m TweakPrefs.m AppIcon.h IconCatalog.h TweakPrefs.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc -framework Foundation -framework CoreGraphics -framework Security -o $@ tests/app-icon-signing.m $(addprefix src/diapatch/,AppIcon.m IconCatalog.m TweakPrefs.m)

PEEK_ANIMATION := $(call OBJSAN,src/dylib/StdPatch/Hint.m src/dylib/Settings/Controls.m src/dylib/Patches/NativePeek/NativePeek.m \
	$(wildcard src/dylib/Patches/PeekAnimation/*.m)) $(S_HOOK) $(S_VIEWS)

build/peek-animation: tests/peek-animation.m tests/peek-classes.h tests/runloop.h tests/watchdog.h $(PEEK_ANIMATION) $(wildcard src/dylib/StdPatch/*.h src/dylib/Patches/NativePeek/NativePeek.h src/dylib/Patches/PeekAnimation/*.h src/dylib/Settings/Settings.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/peek-animation.m $(PEEK_ANIMATION)

check-peek-animation: build/peek-animation
	$(call CLEAN_PLIST,com.diapatches.peek-animation.%s,build/peek-animation)

check: check-peek-animation
.PHONY: check-peek-animation

PEEK_NATIVE_CHAT := $(addprefix src/dylib/Patches/NativePeek/,NativePeek.h NativePeek.m) \
	$(addprefix src/dylib/Patches/PeekAnimation/,PeekAnimation.h Host.m) $(addprefix src/dylib/Patches/PeekChat/,PeekChat.h PeekChat.m) \
	$(addprefix src/dylib/Patches/PeekPreload/,PeekPreload.h PeekPreload.m)

build/peek-native-chat: tests/peek-native-chat.m tests/peek-classes.h $(PEEK_NATIVE_CHAT) $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/peek-native-chat.m $(S_HOOK) $(S_VIEWS)

check-peek-native-chat: build/peek-native-chat
	$(call CLEAN_PLIST,com.diapatches.peek-native-chat-test,DIATWEAKS_DOMAIN=com.diapatches.peek-native-chat-test build/peek-native-chat)

check: check-peek-native-chat
.PHONY: check-peek-native-chat

PEEK_NATIVE_PRELOAD := $(call OBJSAN,src/dylib/Patches/PeekAnimation/Host.m) $(S_HOOK) $(S_VIEWS)

build/peek-native-preload: tests/peek-native-preload.m tests/peek-classes.h tests/runloop.h $(PEEK_NATIVE_PRELOAD) $(addprefix src/dylib/Patches/,NativePeek/NativePeek.m PeekPreload/PeekPreload.m PeekPreload/PeekPreload.h) $(wildcard src/dylib/StdPatch/*.h src/dylib/Patches/NativePeek/NativePeek.h src/dylib/Patches/PeekAnimation/*.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/peek-native-preload.m $(PEEK_NATIVE_PRELOAD)

check-peek-native-preload: build/peek-native-preload
	$(call CLEAN_PLIST,com.diapatches.peek-native-preload-test,DIATWEAKS_DOMAIN=com.diapatches.peek-native-preload-test build/peek-native-preload)

check: check-peek-native-preload
.PHONY: check-peek-native-preload

build/peek-drag-links: tests/peek-drag-links.m tests/peek-classes.h tests/runloop.h src/dylib/Patches/PeekDragLinks/PeekDragLinks.m src/dylib/Patches/PeekDragLinks/PeekDragLinks.h $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h src/dylib/Patches/NativePeek/NativePeek.h src/dylib/Patches/PeekAnimation/*.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/peek-drag-links.m $(S_HOOK) $(S_VIEWS)

check-peek-drag-links: build/peek-drag-links
	build/peek-drag-links

check: check-peek-drag-links
.PHONY: check-peek-drag-links

HIDE_TOOLBAR_OFF := $(addprefix $(HIDE_TOOLBAR_DIR)/,HideToolbar.h HideToolbar.m Layout.m Hover.m Permission.m KeepBookmarks.m PlainTab.m ProgressLine.m ProgressColors.m LoadingProgress.m) src/dylib/Patches/PeekURLBar/PeekURLBar.h
build/hide-toolbar-off: tests/hide-toolbar-off.m $(HIDE_TOOLBAR_OFF) $(O_HOOK) $(O_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -framework QuartzCore -framework Metal -o $@ tests/hide-toolbar-off.m $(O_HOOK) $(O_VIEWS)

HIDE_TOOLBAR_FOCUS := $(addprefix $(HIDE_TOOLBAR_DIR)/,HideToolbar.h HideToolbar.m Layout.m Hover.m Permission.m RevealOnHover.m KeepBookmarks.m ShowWithSidebar.m ShowOnNewTab.m ShowWithTopTabs.m) src/dylib/Patches/PeekURLBar/PeekURLBar.h
build/hide-toolbar-focus-bookmarks: tests/hide-toolbar-focus-bookmarks.m $(HIDE_TOOLBAR_FOCUS) $(O_HOOK) $(O_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/hide-toolbar-focus-bookmarks.m $(O_HOOK) $(O_VIEWS)

WINDOW_PATCHES := $(call OBJSAN,src/dylib/Patches/WindowCorners/WindowCorners.m src/dylib/Patches/WindowMaterial/WindowMaterial.m tweaks/PrivateWindowTheme/PrivateWindowTheme.m src/dylib/Patches/HideTrafficLights/HideTrafficLights.m src/dylib/Patches/WindowControlsInSidebar/CornerGap.m src/dylib/Patches/WindowControlsInSidebar/WindowControlsInSidebar.m src/dylib/Patches/HideSidebarButton/HideSidebarButton.m src/dylib/Patches/CompactCommandBar/CompactCommandBar.m src/dylib/Patches/CompactCommandBar/Layout.m src/dylib/Patches/CompactCommandBar/NewTab.m src/dylib/Patches/CommandBar/HideTabParked.m src/dylib/Patches/CommandBar/HideTabLayout.m)
build/window-patches: tests/window-patches.m tests/runloop.h $(WINDOW_PATCHES) src/dylib/Patches/DragWindowFromPage/DragWindowFromPage.m $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h src/dylib/Patches/CompactCommandBar/*.h src/dylib/Patches/CommandBar/HideTab.h src/dylib/Patches/EdgeToEdge/EdgeToEdge.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/window-patches.m $(WINDOW_PATCHES) $(S_HOOK) $(S_VIEWS)

build/zoom-on-double-click: tests/zoom-on-double-click.m src/dylib/Patches/ZoomOnDoubleClick/ZoomOnDoubleClick.m $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/zoom-on-double-click.m $(S_HOOK) $(S_VIEWS)

check-zoom-on-double-click: build/zoom-on-double-click
	build/zoom-on-double-click

check: check-zoom-on-double-click

HIDE_SIDEBAR_BUTTON := $(call OBJSAN,src/dylib/Patches/HideSidebarButton/HideSidebarButton.m src/dylib/Patches/WindowControlsInSidebar/CornerGap.m) $(S_HOOK) $(S_VIEWS)

build/hide-sidebar-button: tests/hide-sidebar-button.m $(HIDE_SIDEBAR_BUTTON) $(wildcard src/dylib/StdPatch/*.h src/dylib/Patches/WindowControlsInSidebar/CornerGap.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/hide-sidebar-button.m $(HIDE_SIDEBAR_BUTTON)

check-hide-sidebar-button: build/hide-sidebar-button
	build/hide-sidebar-button

check: check-hide-sidebar-button
.PHONY: check-zoom-on-double-click check-hide-sidebar-button

build/full-screen-in-place: tests/full-screen-in-place.m src/dylib/Patches/FullScreenInPlace/FullScreenInPlace.m $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/full-screen-in-place.m $(S_HOOK) $(S_VIEWS)

check-full-screen-in-place: build/full-screen-in-place
	build/full-screen-in-place

check: check-full-screen-in-place
.PHONY: check-full-screen-in-place

build/no-drag-to-split: tests/no-drag-to-split.m src/dylib/Patches/NoDragToSplit/NoDragToSplit.m $(wildcard src/dylib/StdPatch/*.h src/dylib/Patches/Common/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -o $@ $<

check-no-drag-to-split: build/no-drag-to-split
	build/no-drag-to-split

check: check-no-drag-to-split
.PHONY: check-no-drag-to-split

build/site-search: tests/site-search.m src/dylib/Patches/CommandBar/BarMotion.m src/dylib/Patches/CommandBar/BarMotion.h $(wildcard src/dylib/Patches/SiteSearch/*.m src/dylib/Patches/SiteSearch/*.h src/dylib/StdPatch/*.h) $(S_HOOK) $(S_VIEWS) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ $< $(S_HOOK) $(S_VIEWS)

check-site-search: build/site-search
	$(call CLEAN_PLIST,com.diapatches.site-search.%s,build/site-search)

check: check-site-search
.PHONY: check-site-search

build/pinned-tab-close-button: tests/pinned-tab-close-button.m src/dylib/Patches/PinnedTabCloseButton/PinnedTabCloseButton.m src/dylib/Patches/PinnedTabCloseButton/CloseStyle.m src/dylib/Patches/PinnedTabCloseButton/PinnedTabs.h src/dylib/StdPatch/Hook.m src/dylib/StdPatch/Views.m $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -o $@ $<

build/pinned-folder-close-button: tests/pinned-folder-close-button.m src/dylib/Patches/PinnedTabCloseButton/PinnedFolderCloseButton.m src/dylib/Patches/PinnedTabCloseButton/PinnedTabs.h src/dylib/StdPatch/Hook.m src/dylib/StdPatch/MenuCapture.m src/dylib/StdPatch/Views.m $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ $<

build/sidebar-navigation: tests/sidebar-navigation.m src/dylib/Patches/SidebarNavigation/SidebarNavigation.m src/dylib/StdPatch/Hook.m src/dylib/StdPatch/Views.m tests/runloop.h $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -Itests -framework AppKit -framework QuartzCore -o $@ $<

build/instant-profile-switch: tests/instant-profile-switch.m src/dylib/Patches/InstantProfileSwitch/InstantProfileSwitch.m src/dylib/StdPatch/Hook.m src/dylib/StdPatch/Views.m $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ $<

build/pinned-tab-minus-button: tests/pinned-tab-minus-button.m src/dylib/Patches/PinnedTabCloseButton/PinnedTabMinusButton.m src/dylib/Patches/PinnedTabCloseButton/PinnedTabs.h src/dylib/StdPatch/Hook.m src/dylib/StdPatch/Views.m $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -o $@ $<

build/pinned-split-close: tests/pinned-split-close.m src/dylib/Patches/PinnedSplitClose/PinnedSplitClose.m src/dylib/Patches/PinnedTabCloseButton/PinnedTabs.h src/dylib/Patches/CommandBar/Tabs.h src/dylib/StdPatch/Hook.m src/dylib/StdPatch/Views.m $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -o $@ $<

build/pinned-cmd-click: tests/pinned-cmd-click.m src/dylib/Patches/PinnedCmdClick/PinnedCmdClick.m src/dylib/Commands/GroupTabs/GroupTabs.h $(S_HOOK) $(S_VIEWS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -o $@ tests/pinned-cmd-click.m $(S_HOOK) $(S_VIEWS)

SIDEBAR_TAB_BUGS := $(call OBJSAN,src/dylib/Patches/HideSleepingTabs/HideSleepingTabs.m src/dylib/Patches/HideTabGroupBackground/HideTabGroupBackground.m \
	src/dylib/Patches/KeepFoldersOpen/KeepFoldersOpen.m src/dylib/Patches/CollapsePinned/CollapsePinned.m \
	src/dylib/Patches/CompactTabRows/CompactTabRows.m src/dylib/Patches/UndoCloseTab/UndoCloseTab.m \
	src/dylib/Patches/SavePageAs/SavePageAs.m src/dylib/Patches/ProfileEmoji/ProfileEmoji.m \
	src/dylib/Patches/PullRequestRepo/PullRequestRepo.m src/dylib/Patches/PullRequestRepo/Subtitle.m src/dylib/Patches/PullRequestRepo/Rows.m \
	src/dylib/Patches/UnloadTab/UnloadTab.m src/dylib/Patches/UnloadTab/Pages.m src/dylib/Patches/UnloadTab/Recent.m \
	src/dylib/Patches/PinnedTabCloseButton/PinnedTabs.m src/dylib/Patches/PinnedTabCloseButton/CloseStyle.m src/dylib/Patches/CompactSidebarHeader/CompactSidebarHeader.m \
	src/dylib/Patches/TidyTabs/TidyTabs.m src/dylib/Patches/TidyTabs/Layout.m src/dylib/Patches/TidyTabs/Hover.m \
	src/dylib/Patches/TidyTabs/Row.m src/dylib/Patches/TidyTabs/Separator.m src/dylib/Patches/TidyTabs/Brush.m src/dylib/Patches/TidyTabs/Wave.m \
	src/dylib/Patches/CommandBar/HideTab.m src/dylib/Patches/CommandBar/HideTabRows.m \
	src/dylib/Patches/CommandBar/HideTabLayout.m src/dylib/Patches/CommandBar/HideTabParked.m) \
	$(S_TIDY_RUN) $(S_BARTABS) $(S_MESSAGES) $(S_HOOK) $(S_VIEWS)

build/sidebar-tab-bugs: tests/sidebar-tab-bugs.m $(SIDEBAR_TAB_BUGS) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/sidebar-tab-bugs.m $(SIDEBAR_TAB_BUGS)

UNLOAD_TAB := $(call OBJSAN,src/dylib/Patches/UnloadTab/UnloadTab.m src/dylib/Patches/UnloadTab/Pages.m src/dylib/Patches/UnloadTab/Recent.m \
	src/dylib/Patches/PinnedTabCloseButton/PinnedTabs.m src/dylib/Patches/PinnedTabCloseButton/CloseStyle.m) $(S_BARTABS) $(S_MESSAGES) $(S_HOOK) $(S_VIEWS)

build/unload-tab: tests/unload-tab.m tests/peek-classes.h tests/watchdog.h $(UNLOAD_TAB) $(wildcard src/dylib/Patches/UnloadTab/*.h src/dylib/Patches/PinnedTabCloseButton/PinnedTabs.h src/dylib/Patches/PinnedTabCloseButton/PinnedTabMinusButton.m src/dylib/Patches/CommandBar/Tabs.h src/dylib/Commands/GroupTabs/GroupTabs.h src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/unload-tab.m $(UNLOAD_TAB)

# Dia 1.60 renamed Peek's host view and controller, so each test that stands in for them is built again under the new names.
# A variant builds after the test it copies, so it rebuilds whenever that test would.
define DIA_160_TEST
build/$(1)-dia160: tests/$(1).m tests/peek-classes.h build/$(1) | build
	clang $$(CFLAGS) $$(SANITIZE) -DDP_TEST_DIA_160 -Isrc/dylib -framework AppKit -framework QuartzCore -o $$@ tests/$(1).m $(2)
endef

define DIA_160_CHECK
check-$(1)-dia160: build/$(1)-dia160
	$$(call CLEAN_PLIST,$(2),$(3) build/$(1)-dia160)

check: check-$(1)-dia160
.PHONY: check-$(1)-dia160
endef

$(eval $(call DIA_160_TEST,little-dia-tab-links,src/dylib/Patches/LittleDia/LinkKey.m $(S_HOOK) $(S_VIEWS)))
$(eval $(call DIA_160_TEST,unload-tab,$(UNLOAD_TAB)))
$(eval $(call DIA_160_TEST,peek-animation,$(PEEK_ANIMATION)))
$(eval $(call DIA_160_TEST,peek-native-chat,$(S_HOOK) $(S_VIEWS)))
$(eval $(call DIA_160_TEST,peek-native-preload,$(PEEK_NATIVE_PRELOAD)))
$(eval $(call DIA_160_TEST,peek-drag-links,$(S_HOOK) $(S_VIEWS)))
$(eval $(call DIA_160_CHECK,peek-animation,com.diapatches.peek-animation.%s,))
$(eval $(call DIA_160_CHECK,peek-native-chat,com.diapatches.peek-native-chat-test-dia160,DIATWEAKS_DOMAIN=com.diapatches.peek-native-chat-test-dia160))
$(eval $(call DIA_160_CHECK,peek-native-preload,com.diapatches.peek-native-preload-test-dia160,DIATWEAKS_DOMAIN=com.diapatches.peek-native-preload-test-dia160))
$(eval $(call DIA_160_CHECK,peek-drag-links,com.diapatches.peek-drag-links.%s,))

# Dia 1.61 made four Peek host view ivars lazy and renamed expanded to isExpanded.
define DIA_161_TEST
build/$(1)-dia161: tests/$(1).m tests/peek-classes.h build/$(1) | build
	clang $$(CFLAGS) $$(SANITIZE) -DDP_TEST_DIA_161 -Isrc/dylib -framework AppKit -framework QuartzCore -o $$@ tests/$(1).m $(2)
endef

define DIA_161_CHECK
check-$(1)-dia161: build/$(1)-dia161
	$$(call CLEAN_PLIST,$(2),$(3) build/$(1)-dia161)

check: check-$(1)-dia161
.PHONY: check-$(1)-dia161
endef

$(eval $(call DIA_161_TEST,peek-animation,$(PEEK_ANIMATION)))
$(eval $(call DIA_161_TEST,peek-native-chat,$(S_HOOK) $(S_VIEWS)))
$(eval $(call DIA_161_TEST,peek-native-preload,$(PEEK_NATIVE_PRELOAD)))
$(eval $(call DIA_161_TEST,peek-drag-links,$(S_HOOK) $(S_VIEWS)))
$(eval $(call DIA_161_CHECK,peek-animation,com.diapatches.peek-animation.%s,))
$(eval $(call DIA_161_CHECK,peek-native-chat,com.diapatches.peek-native-chat-test-dia161,DIATWEAKS_DOMAIN=com.diapatches.peek-native-chat-test-dia161))
$(eval $(call DIA_161_CHECK,peek-native-preload,com.diapatches.peek-native-preload-test-dia161,DIATWEAKS_DOMAIN=com.diapatches.peek-native-preload-test-dia161))
$(eval $(call DIA_161_CHECK,peek-drag-links,com.diapatches.peek-drag-links.%s,))

PROFILE_EMOJI := $(call OBJSAN,src/dylib/Patches/ProfileEmoji/ProfileEmoji.m) $(S_HOOK) $(S_VIEWS)

build/profile-emoji: tests/profile-emoji.m $(PROFILE_EMOJI) $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/profile-emoji.m $(PROFILE_EMOJI)

PROFILE_COLOR_PICKER := $(call OBJSAN,$(wildcard src/dylib/Patches/ProfileColorPicker/*.m)) $(S_HOOK) $(S_VIEWS)

build/profile-color-picker: tests/profile-color-picker.m $(PROFILE_COLOR_PICKER) src/dylib/Patches/ProfileColorPicker/ProfileColorPicker.h $(wildcard src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/profile-color-picker.m $(PROFILE_COLOR_PICKER)

HISTORICAL_REGRESSIONS := $(call OBJSAN,src/dylib/Patches/CompactTabRows/CompactTabRows.m src/dylib/Patches/CollapsePinned/CollapsePinned.m \
	src/dylib/Patches/PullRequestRepo/PullRequestRepo.m src/dylib/Patches/PullRequestRepo/Subtitle.m src/dylib/Patches/PullRequestRepo/Rows.m) \
	$(S_HOOK) $(S_VIEWS)

build/historical-regressions: tests/historical-regressions.m tests/watchdog.h tests/runloop.h src/dylib/Patches/PinTabShortcut/PinTabShortcut.m src/dylib/Patches/PinnedTabCloseButton/PinnedTabs.m src/dylib/Patches/PinnedTabCloseButton/CloseStyle.m src/dylib/Patches/LittleDia/Over.m src/dylib/Patches/LittleDia/Stack.m $(HISTORICAL_REGRESSIONS) $(wildcard src/dylib/StdPatch/*.h src/dylib/Patches/LittleDia/LittleDia.h src/dylib/Patches/HideToolbar/HideToolbar.h src/dylib/Patches/CompactTabRows/CompactTabRows.h src/dylib/Patches/PullRequestRepo/PullRequestRepo.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/historical-regressions.m $(HISTORICAL_REGRESSIONS)

# DiaPatches' constructor skips helper processes, so the suite runs as one and loads the patch table itself.
build/settings-cleanup: tests/settings-cleanup.m build/DiaPatches.dylib $(wildcard src/dylib/StdPatch/*.h src/dylib/Settings/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/settings-cleanup.m build/DiaPatches.dylib -Wl,-rpath,@loader_path/..

check-settings-cleanup: build/settings-cleanup
	$(call CLEAN_PLIST,com.diapatches.settings-test.%s,build/settings-cleanup --type=settings-cleanup)

check: check-settings-cleanup
.PHONY: check-settings-cleanup

build/abi-kvc-kvo-swift.o: src/dylib/Commands/GroupTabs/Selection.swift tests/abi-kvc-kvo-swift.swift | build
	xcrun swiftc $(SWIFTFLAGS) -emit-object -o $@ $^

ABI_KVC_KVO := $(S_HOOK) $(S_VIEWS) $(S_BARTABS) \
	$(call OBJSAN,src/dylib/Patches/LittleDia/Profile.m src/dylib/Patches/SkipAccount/Code.m \
	src/dylib/Patches/NativePeek/NativePeek.m \
	src/dylib/Settings/Preview.m)

build/abi-kvc-kvo: tests/abi-kvc-kvo.m tests/watchdog.h tests/runloop.h build/abi-kvc-kvo-swift.o $(ABI_KVC_KVO) src/dylib/Patches/ExtensionsShortcut/ExtensionsShortcut.m src/dylib/Patches/HideHistorySuggestions/HideHistorySuggestions.m $(wildcard src/dylib/StdPatch/*.h src/dylib/Patches/NativePeek/*.h src/dylib/Patches/LittleDia/*.h src/dylib/Patches/CommandBar/*.h src/dylib/Patches/SkipAccount/*.h src/dylib/Settings/*.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -framework AVFoundation -framework VideoToolbox -framework CoreMedia -framework CoreVideo \
		-L$(SWIFT_LIB) -Wl,-rpath,/usr/lib/swift -o $@ tests/abi-kvc-kvo.m $(ABI_KVC_KVO) build/abi-kvc-kvo-swift.o

VIEW_REUSE_LAYOUT := $(call OBJSAN,$(wildcard src/dylib/Patches/EdgeToEdge/*.m) src/dylib/Patches/WindowControlsInSidebar/CornerGap.m src/dylib/Patches/WindowCorners/WindowCorners.m \
	src/dylib/Patches/WindowMaterial/WindowMaterial.m src/dylib/Patches/PullRequestRepo/PullRequestRepo.m \
	src/dylib/Patches/PullRequestRepo/Subtitle.m src/dylib/Patches/PullRequestRepo/Rows.m \
	src/dylib/Patches/CompactTabRows/CompactTabRows.m src/dylib/Patches/CollapsePinned/CollapsePinned.m \
	src/dylib/Patches/HideTabGroupBackground/HideTabGroupBackground.m src/dylib/Patches/ProfileEmoji/ProfileEmoji.m \
	src/dylib/Patches/TidyTabs/TidyTabs.m src/dylib/Patches/TidyTabs/Layout.m src/dylib/Patches/TidyTabs/Hover.m \
	src/dylib/Patches/TidyTabs/Row.m src/dylib/Patches/TidyTabs/Separator.m src/dylib/Patches/TidyTabs/Brush.m \
	src/dylib/Patches/TidyTabs/Wave.m src/dylib/Patches/SidebarGrain/SidebarGrain.m \
	src/dylib/Patches/CompactCommandBar/CompactCommandBar.m src/dylib/Patches/CompactCommandBar/Layout.m \
	src/dylib/Patches/CompactCommandBar/NewTab.m src/dylib/Patches/LittleDia/Window.m \
	src/dylib/Patches/LittleDia/Over.m src/dylib/Patches/LittleDia/Bar.m src/dylib/Patches/LittleDia/Address.m \
	src/dylib/Patches/TurnOffAI/TurnOffAI.m src/dylib/Patches/TurnOffAI/Rows.m \
	src/dylib/Patches/HideSetupSuggestions/HideSetupSuggestions.m \
	src/dylib/Patches/HideToolbar/PlainTab.m src/dylib/Patches/HideToolbar/ProgressLine.m) \
	$(S_TIDY_RUN) $(S_HOOK) $(S_VIEWS)

build/view-reuse-layout: tests/view-reuse-layout.m tests/watchdog.h $(VIEW_REUSE_LAYOUT) $(wildcard src/dylib/StdPatch/*.h src/dylib/Patches/HideSetupSuggestions/*.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -framework Metal -o $@ tests/view-reuse-layout.m $(VIEW_REUSE_LAYOUT)

COMBINATORIAL := $(S_HOOK) $(S_VIEWS) $(S_APP) $(S_MESSAGES) $(S_BARTABS) $(S_BARNAV) \
	$(call OBJSAN,src/dylib/StdPatch/Hide.m src/dylib/StdPatch/HideHosts.m src/dylib/StdPatch/Patch.m \
	src/dylib/StdPatch/Shortcut.m src/dylib/StdPatch/Extensions.m src/dylib/StdPatch/Zoom.m \
	src/dylib/Settings/Controls.m src/dylib/Settings/Items.m src/dylib/Settings/Overview.m \
	src/dylib/Settings/Folder.m src/dylib/Settings/Home.m src/dylib/Settings/Page.m src/dylib/Settings/Config.m \
	src/dylib/Commands/GroupTabs/Tracking.m src/dylib/Commands/GroupTabs/Menu.m \
	$(HIDE_TOOLBAR) src/dylib/Patches/ShowAddressField/ShowAddressField.m \
	src/dylib/Patches/DestinationToggleEngineName/DestinationToggleEngineName.m \
	src/dylib/Patches/HideChatButton/HideChatButton.m src/dylib/Patches/HideChatsButton/HideChatsButton.m \
	src/dylib/Patches/HideUpgradeBanner/HideUpgradeBanner.m src/dylib/Patches/HidePersonalizeButton/HidePersonalizeButton.m \
	src/dylib/Patches/HideSkillsSuggestions/HideSkillsSuggestions.m src/dylib/Patches/HideConnectAppPrompts/HideConnectAppPrompts.m \
	src/dylib/Patches/HideTrialButton/HideTrialButton.m src/dylib/Patches/HideSetupSuggestions/HideSetupSuggestions.m \
	src/dylib/Patches/HideDefaultBrowserBanner/HideDefaultBrowserBanner.m \
	src/dylib/Patches/TurnOffAI/TurnOffAI.m src/dylib/Patches/TurnOffAI/Rows.m \
	src/dylib/Patches/HideTrafficLights/HideTrafficLights.m src/dylib/Patches/WindowControlsInSidebar/CornerGap.m src/dylib/Patches/WindowControlsInSidebar/WindowControlsInSidebar.m \
	src/dylib/Patches/HideSidebarButton/HideSidebarButton.m \
	src/dylib/Patches/CompactSidebarHeader/CompactSidebarHeader.m \
	src/dylib/Patches/WindowCorners/WindowCorners.m src/dylib/Patches/KeepFullScreenPreview/KeepFullScreenPreview.m \
	$(wildcard src/dylib/Patches/EdgeToEdge/*.m) \
	$(wildcard src/dylib/Patches/ProfileColorPicker/*.m) \
	tweaks/PrivateWindowTheme/PrivateWindowTheme.m \
	src/dylib/Patches/WindowMaterial/WindowMaterial.m src/dylib/Patches/TranslucentSidebar/TranslucentSidebar.m \
	src/dylib/Patches/HidePinnedTabBorder/HidePinnedTabBorder.m src/dylib/Patches/HideTabGroupBackground/HideTabGroupBackground.m \
	src/dylib/Patches/UnloadTab/UnloadTab.m src/dylib/Patches/UnloadTab/Pages.m src/dylib/Patches/UnloadTab/Recent.m \
	src/dylib/Patches/PinnedTabCloseButton/PinnedTabs.m src/dylib/Patches/PinnedTabCloseButton/CloseStyle.m \
	src/dylib/Patches/CollapsePinned/CollapsePinned.m src/dylib/Patches/CompactTabRows/CompactTabRows.m \
	src/dylib/Patches/CommandBar/CommandBar.m src/dylib/Patches/CommandBar/BarMotion.m src/dylib/Patches/CommandBar/AutoPip.m \
	src/dylib/Patches/CommandBar/HideTabLayout.m \
	src/dylib/Patches/LittleDia/LinkMenu.m src/dylib/Patches/LittleDia/Options.m src/dylib/Patches/LittleDia/Launcher.m \
	src/dylib/Patches/PinnedCmdClick/PinnedCmdClick.m \
	src/dylib/Patches/NativePeek/NativePeek.m \
	$(wildcard src/dylib/Patches/PeekAnimation/*.m) src/dylib/Patches/PeekChat/PeekChat.m \
	src/dylib/Patches/PeekPreload/PeekPreload.m \
	src/dylib/Patches/PeekURLBar/PeekURLBar.m \
	src/dylib/Patches/PeekDragLinks/PeekDragLinks.m \
	$(LAUNCH_FLAGS) src/dylib/Patches/SplitClientHello/SplitClientHello.m \
	src/dylib/Patches/SplitClientHello/Split.m src/dylib/Patches/SplitClientHello/Write.m src/dylib/Patches/SplitClientHello/Send.m \
	$(LOCAL_CORE))

build/combinatorial-stability: tests/combinatorial-stability.m tests/watchdog.h tests/runloop.h $(COMBINATORIAL) src/dylib/SafeMode/SafeMode.m $(wildcard src/dylib/StdPatch/*.h src/dylib/Local/*.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -framework UniformTypeIdentifiers -o $@ tests/combinatorial-stability.m tests/trusted-cli.m $(COMBINATORIAL)

build/local-tweaks: tests/local-tweaks.m build/DiaPatches.dylib $(wildcard src/dylib/Local/*.h) | build
	clang $(CFLAGS) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/local-tweaks.m build/DiaPatches.dylib -Wl,-rpath,@loader_path/..

check-local-tweaks: build/local-tweaks
	$(call CLEAN_PLIST,com.diapatches.local-test.%s com.diapatches.local-test.%s.other,build/local-tweaks --type=local-tweaks)

check: check-local-tweaks
.PHONY: check-local-tweaks

build/settings-sidebar-fallback: tests/settings-sidebar-fallback.m build/DiaPatches.dylib $(wildcard src/dylib/StdPatch/*.h src/dylib/Settings/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/settings-sidebar-fallback.m build/DiaPatches.dylib -Wl,-rpath,@loader_path/..

check-settings-sidebar-fallback: build/settings-sidebar-fallback
	home="$$(mktemp -d /tmp/dp-sidebar-fallback.XXXXXX)"; domain="$$home/com.diapatches"; \
	trap 's=$$?; defaults delete "$$domain" 2>/dev/null; rm -rf "$$home"; exit $$s' EXIT; \
	DIAPATCH_HOME="$$home" DIATWEAKS_DOMAIN="$$domain" build/settings-sidebar-fallback --type=renderer && DIAPATCH_HOME="$$home" DIATWEAKS_DOMAIN="$$domain" build/settings-sidebar-fallback --type=renderer --dia-1-63

check: check-settings-sidebar-fallback
.PHONY: check-settings-sidebar-fallback

build/config-portability: tests/config-portability.m build/DiaPatches.dylib $(wildcard src/dylib/StdPatch/*.h src/dylib/Settings/*.h) | build
	clang $(CFLAGS) -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/config-portability.m build/DiaPatches.dylib -Wl,-rpath,@loader_path/..

check-config-portability: build/config-portability
	build/config-portability --type=config-portability

check: check-config-portability
.PHONY: check-config-portability

DELETE_PROFILE_OBJS := $(call OBJSAN,$(wildcard tweaks/DeleteProfileMenu/*.m)) $(S_HOOK) $(S_VIEWS) $(S_APP)

build/delete-profile-menu: tests/delete-profile-menu.m $(DELETE_PROFILE_OBJS) $(wildcard tweaks/DeleteProfileMenu/*.h src/dylib/StdPatch/*.h) | build
	clang $(CFLAGS) $(SANITIZE) -Isrc/dylib -framework AppKit -framework QuartzCore -o $@ tests/delete-profile-menu.m $(DELETE_PROFILE_OBJS)

check-delete-profile-menu: build/delete-profile-menu
	build/delete-profile-menu --type=renderer

check: check-delete-profile-menu
.PHONY: check-delete-profile-menu

check: build/diapatch build/diapatch-tests build/sync-bridge-journal build/sync-bridge-pin-progress build/sync-bridge-snapshot build/sync-bridge-socket build/group-tabs build/mouse-back-forward build/split-client-hello build/split-client-mode build/discard-row-panes build/discard-tab-tracking build/discard-contents build/discard-policy build/color-new-tab-groups build/link-key build/safe-mode build/pause build/hook-table build/updates-runtime build/settings-preview build/runtime-guards build/tidy-tabs build/tidy-tabs-off build/drag-offset build/small-tab-shape build/toolbar-permission build/launch-flags build/little-dia-stack build/little-dia-profile build/little-dia-over build/little-dia-focus build/tracking build/hide-toolbar-settle build/command-bar-swap build/command-bar-spare build/tab-titles build/show-address-field build/destination-toggle-engine-name build/hide-chat-button build/hide-connect-app-prompt build/hide-peek-url-bar build/hide-ntp-prompts build/open-sidebar-instantly build/ai-history-search build/native-messaging build/diapatch-passkeys build/passkeys-origin build/app-icon-tile build/app-icon-signing build/little-dia-route build/little-dia-tab-links build/little-dia-tab-links-dia160 build/chat-card build/hide-toolbar-off build/hide-toolbar-focus-bookmarks build/little-dia-launcher build/pinned-cmd-click build/command-bar-lifecycle build/window-patches build/pinned-tab-close-button build/pinned-folder-close-button build/sidebar-navigation build/instant-profile-switch build/pinned-split-close build/sidebar-tab-bugs build/unload-tab build/unload-tab-dia160 build/profile-color-picker build/historical-regressions build/abi-kvc-kvo build/view-reuse-layout build/combinatorial-stability build/local-tweaks build/patches.json build/class-lookup build/pinned-tab-minus-button build/profile-emoji build/extensions-shortcut
	tests/tweaks-update
	build/diapatch-tests
	build/sync-bridge-journal
	build/sync-bridge-pin-progress
	build/sync-bridge-snapshot
	build/sync-bridge-socket
	build/group-tabs
	build/tidy-tabs
	build/tidy-tabs-off
	build/mouse-back-forward
	build/split-client-hello
	build/split-client-mode
	build/discard-row-panes
	build/discard-tab-tracking
	build/discard-contents
	build/discard-policy
	build/color-new-tab-groups
	build/link-key
	build/safe-mode
	build/pause
	build/hook-table
	$(call CLEAN_PLIST,com.diapatches.updates-test.%s,build/updates-runtime)
	build/settings-preview
	build/runtime-guards
	build/drag-offset
	build/small-tab-shape
	build/toolbar-permission
	build/hide-toolbar-off
	build/hide-toolbar-focus-bookmarks
	build/little-dia-launcher
	build/pinned-cmd-click
	build/launch-flags
	build/little-dia-stack
	build/little-dia-profile
	build/tracking
	build/little-dia-over
	build/little-dia-route
	build/little-dia-tab-links
	build/little-dia-tab-links-dia160
	build/little-dia-focus
	build/chat-card
	build/hide-toolbar-settle
	build/command-bar-swap
	build/command-bar-spare
	$(call CLEAN_PLIST,com.diapatches.command-bar-lifecycle.%s com.diapatches.lifecycle-domain,build/command-bar-lifecycle)
	build/tab-titles
	build/show-address-field
	build/destination-toggle-engine-name
	build/extensions-shortcut
	build/hide-chat-button
	build/class-lookup
	build/hide-connect-app-prompt
	build/hide-peek-url-bar
	build/hide-ntp-prompts
	build/open-sidebar-instantly
	build/ai-history-search
	build/native-messaging
	build/diapatch-passkeys
	build/passkeys-origin
	build/app-icon-tile
	build/app-icon-signing
	build/window-patches
	build/pinned-tab-close-button
	build/pinned-folder-close-button
	build/sidebar-navigation
	build/instant-profile-switch
	build/pinned-tab-minus-button
	build/pinned-split-close
	build/sidebar-tab-bugs
	build/unload-tab
	build/unload-tab-dia160
	$(call CLEAN_PLIST,com.diapatches.profile-color-picker.%s,build/profile-color-picker)
	$(call CLEAN_PLIST,com.diapatches.profile-emoji.%s,build/profile-emoji)
	build/historical-regressions
	build/abi-kvc-kvo
	$(call CLEAN_PLIST,com.diapatches.view-reuse-layout.%s,build/view-reuse-layout)
	build/combinatorial-stability
	build/combinatorial-stability --dia-1-60
	build/combinatorial-stability --dia-1-58
	scripts/build-tweaks --check
	scripts/check-patches

test: build/DiaPatches.dylib
	./test.sh

.PHONY: test-sync-bridge-session
test-sync-bridge-session:
	tests/sync-bridge-session-e2e

.PHONY: test-sync-bridge-open
test-sync-bridge-open:
	tests/sync-bridge-open-e2e

.PHONY: test-install-quits-dia
test-install-quits-dia:
	tests/install-quits-dia-e2e

patch:
	@scripts/new-patch "$(NAME)"

clean:
	rm -rf build cli/target

.PHONY: all check clean test patch
