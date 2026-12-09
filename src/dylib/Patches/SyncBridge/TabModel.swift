import AppKit

private func unwrap(_ value: Any) -> Any? {
    let mirror = Mirror(reflecting: value)
    guard mirror.displayStyle == .optional else { return value }
    return mirror.children.first.flatMap { unwrap($0.value) }
}

private func field(_ value: Any?, _ path: String) -> Any? {
    var value = value
    for label in path.split(separator: ".") {
        guard let object = value.flatMap(unwrap) else { return nil }
        var mirror: Mirror? = Mirror(reflecting: object)
        value = nil
        while let level = mirror, value == nil {
            value = level.children.first { $0.label == String(label) }?.value
            mirror = level.superclassMirror
        }
    }
    return value.flatMap(unwrap)
}

private func elements(_ value: Any?) -> [Any] {
    guard let value else { return [] }
    let mirror = Mirror(reflecting: value)
    if mirror.displayStyle == .collection || mirror.displayStyle == .set || mirror.displayStyle == .dictionary {
        return mirror.children.map(\.value)
    }
    return elements(field(value, "_elements") ?? field(value, "sequencedContents") ?? field(value, "_dictionary._values"))
}

private func pairs(_ dictionary: Any?) -> [(Any, Any)] {
    elements(dictionary).compactMap { pair in
        guard let key = field(pair, "key"), let value = field(pair, "value") else { return nil }
        return (key, value)
    }
}

private func identifier(_ value: Any?) -> String? {
    if let string = value as? String { return string }
    if let uuid = value as? UUID { return uuid.uuidString }
    for key in ["rawValue", "value"] {
        if let string = field(value, key) as? String { return string }
        if let uuid = field(value, key) as? UUID { return uuid.uuidString }
    }
    return nil
}

private func payload(_ value: Any?) -> Mirror.Child? {
    value.flatMap { Mirror(reflecting: $0).children.first }
}

private func isIncognito(_ kind: Any?) -> Bool? {
    guard let kind, Mirror(reflecting: kind).displayStyle == .enum else { return nil }
    switch payload(kind)?.label ?? String(describing: kind) {
    case "incognito": return true
    case "normal", "regular": return false
    default: return nil
    }
}

private func contextIsIncognito(_ context: Any?) -> Bool? {
    if field(context, "isIncognito") as? Bool == true || field(context, "isOffTheRecord") as? Bool == true { return true }
    return isIncognito(field(context, "type") ?? field(context, "contextType"))
}

@_cdecl("DPBridgeIsPrivateContext")
public func DPBridgeIsPrivateContext(_ context: AnyObject) -> ObjCBool {
    ObjCBool(contextIsIncognito(context) == true || contextIsIncognito(field(context, "id")) == true)
}

@_cdecl("DPBridgeNativeWindowIsPrivate")
public func DPBridgeNativeWindowIsPrivate(_ window: NSWindow) -> ObjCBool {
    let controller = field(window.windowController, "viewModel.delegate")
    return ObjCBool(isIncognito(field(controller, "browserContextType")) == true
        || contextIsIncognito(field(controller, "committedFocusedBrowserContextID")) == true)
}

private var userDataController: Any? {
    field(NSApp.delegate, "controller.userDataController")
}

@_cdecl("DPBridgeHasRegularUserDataProfile")
public func DPBridgeHasRegularUserDataProfile(_ directory: NSString) -> ObjCBool {
    ObjCBool(pairs(field(userDataController, "browserContextDataControllers")).contains { context, _ in
        contextIsIncognito(context) == false && profileID(context) == directory as String
    })
}

private func profileID(_ context: Any?) -> String? {
    guard contextIsIncognito(context) == false else { return nil }
    return field(context, "profileID.directoryBasename") as? String
}

private struct Position {
    let space: String
    let window: String?
    var isPinned: Bool { window == nil }
}

private func position(_ container: Any) -> Position? {
    guard let kind = payload(container) else { return nil }
    switch kind.label {
    case "window":
        let tuple = Mirror(reflecting: kind.value).children.map(\.value)
        guard tuple.count == 2, let space = identifier(tuple[0]), let window = identifier(tuple[1]) else { return nil }
        return Position(space: space, window: window)
    case "pinned", "favorites":
        guard let space = identifier(kind.value) else { return nil }
        return Position(space: space, window: nil)
    default:
        return nil
    }
}

private func model(_ controller: Any) -> Any? {
    guard let storage = field(controller, "modelChannel._value"),
          let lockField = Mirror(reflecting: storage).children.dropFirst().first,
          lockField.label == "lock", let lock = lockField.value as? NSRecursiveLock else { return nil }
    lock.lock()
    defer { lock.unlock() }
    return field(storage, "_value")
}

private func isNewTabPage(_ pane: Any) -> Bool {
    guard let variant = field(pane, "variant") else { return false }
    let mirror = Mirror(reflecting: variant)
    return mirror.displayStyle == .enum && mirror.children.isEmpty && String(describing: variant) == "newTabPage"
}

private func groupColor(_ group: Any) -> Int {
    let colors = ["neutral", "blue", "red", "yellow", "green", "pink", "purple", "cyan", "orange"]
    return colors.firstIndex(of: String(describing: field(group, "theme") ?? "")) ?? 0
}

private func tabMetadata(_ model: Any) -> NSDictionary {
    var positions: [String: Position] = [:]
    var parents: [String: String] = [:]
    for (item, parent) in pairs(field(model, "itemParentMap")) {
        guard let itemID = identifier(payload(item)?.value)?.lowercased(), let parent = payload(parent) else { continue }
        if parent.label == "container" { positions[itemID] = position(parent.value) }
        if parent.label == "group" { parents[itemID] = identifier(parent.value)?.lowercased() }
    }
    func positionOf(_ item: String) -> Position? {
        var item = item
        var visited: Set<String> = []
        while visited.insert(item).inserted {
            if let position = positions[item] { return position }
            guard let parent = parents[item] else { return nil }
            item = parent
        }
        return nil
    }
    var pinned: [String] = []
    var unpinned: [String] = []
    var newTabPages: [String] = []
    var sessions: [String: [Int64]] = [:]
    for (key, tab) in pairs(field(model, "tabs")) {
        guard let tabID = identifier(key)?.lowercased() else { continue }
        if let position = positionOf(tabID) {
            if position.isPinned { pinned.append(tabID) }
            else { unpinned.append(tabID) }
        }
        let panes = elements(field(tab, "contents"))
        if panes.count == 1, isNewTabPage(panes[0]) { newTabPages.append(tabID) }
        let ids = panes.compactMap { field($0, "tabSessionID.value") as? Int }.filter { $0 > 0 }.map(Int64.init)
        if !ids.isEmpty { sessions[tabID] = ids }
    }
    var groups: [String: NSDictionary] = [:]
    for (key, group) in pairs(field(model, "groups")) {
        guard let groupID = identifier(key), let position = positionOf(groupID.lowercased()) else { continue }
        let children = elements(field(group, "childIDs")).compactMap { identifier(payload($0)?.value) }
        groups[groupID.lowercased()] = [
            "groupId": groupID, "space": position.space, "window": position.window ?? "",
            "title": field(group, "titleData.text") as? String ?? "", "colorIndex": groupColor(group),
            "isPinned": position.isPinned, "children": children
        ]
    }
    return ["pinned": pinned, "unpinned": unpinned, "newTabPages": newTabPages,
            "sessions": sessions, "groups": groups, "parents": parents]
}

@_cdecl("DPBridgeModel")
public func DPBridgeModel() -> NSDictionary {
    let userData = userDataController
    var spaces: [String: String] = [:]
    for (context, spaceIDs) in pairs(field(userData, "spacesController.spaceIDsByContext")) {
        guard let profile = profileID(context) else { continue }
        for id in elements(spaceIDs).compactMap(identifier) { spaces[id] = profile }
    }
    var profiles: [String: NSDictionary] = [:]
    for (context, state) in pairs(field(userData, "tabStoreManager.tabStoreStates")) {
        guard let profile = profileID(context), let controller = payload(state)?.value, let model = model(controller) else { continue }
        profiles[profile] = tabMetadata(model)
    }
    return ["spaces": spaces, "profiles": profiles]
}

@_cdecl("DPBridgeSpace")
public func DPBridgeSpace(_ profile: AnyObject) -> NSString? {
    identifier(field(profile, "spaceID")) as NSString?
}

@_cdecl("DPBridgeExpandedGroups")
public func DPBridgeExpandedGroups(_ window: NSWindow) -> NSSet {
    let states = field(window.windowController, "viewModel.delegate._tabGroupExpansionStates.channel.value")
    let expanded = pairs(states).compactMap { group, state -> String? in
        guard payload(state)?.label == "expanded" else { return nil }
        return identifier(group)?.lowercased()
    }
    return NSSet(array: expanded)
}

@_cdecl("DPBridgeGroupViewID")
public func DPBridgeGroupViewID(_ view: NSView) -> NSString? {
    let model = field(view, "viewModel")
    for key in ["groupID", "tabGroupID", "id", "stateSubject.currentValue.groupID"] {
        if let id = identifier(field(model, key)) { return id.lowercased() as NSString }
    }
    return nil
}
