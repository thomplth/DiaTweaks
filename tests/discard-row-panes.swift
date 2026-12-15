import AppKit

private struct ContentPaneID { let rawValue: String }
private struct TabContentPaneModel { let id: ContentPaneID }
private struct TabModel { let contents: [TabContentPaneModel] }
private struct RowState { let contentIDs: [ContentPaneID] }
private final class StateSubject { let currentValue: RowState; init(_ value: RowState) { currentValue = value } }
private final class CoalescedTabContentController { let tab: TabModel; init(_ tab: TabModel) { self.tab = tab } }
private final class TabController {
    let coalescedContentController: CoalescedTabContentController?
    init(_ coalesced: CoalescedTabContentController?) { coalescedContentController = coalesced }
}
private final class TabViewModel {
    let stateSubject: StateSubject
    weak var delegate: TabController?
    init(_ state: RowState, _ delegate: TabController?) { stateSubject = StateSubject(state); self.delegate = delegate }
}
private final class TabView: NSView {
    var viewModel: TabViewModel?
}

private func row(shown: [String], coalesced: [String]?, keeping controllers: inout [TabController]) -> TabView {
    let controller = TabController(coalesced.map { CoalescedTabContentController(TabModel(contents: $0.map { TabContentPaneModel(id: ContentPaneID(rawValue: $0)) })) })
    controllers.append(controller)
    let view = TabView()
    view.viewModel = TabViewModel(RowState(contentIDs: shown.map(ContentPaneID.init)), controller)
    return view
}

@main
struct DiscardRowPanes {
    static func main() {
        var controllers: [TabController] = []
        let split = row(shown: ["A", "B"], coalesced: ["A", "B"], keeping: &controllers)
        precondition(DPPanesOfRow(split) as! [String] == ["A", "B"], "a row listing its panes in contentIDs reports those panes")

        let coalesced = row(shown: [], coalesced: ["C"], keeping: &controllers)
        precondition(DPPanesOfRow(coalesced) as! [String] == ["C"], "a Dia 1.62 row with empty contentIDs reports the panes of its coalesced tab")

        let unread = row(shown: [], coalesced: nil, keeping: &controllers)
        precondition((DPPanesOfRow(unread) as! [String]).isEmpty, "a row with no readable panes reports none")
        print("discard-row-panes: ok")
    }
}
