import OpenBotCore
import SwiftUI

struct ScheduleFilters: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var navigation = state.schedule
        HStack(spacing: 0) {
            switch navigation.tab {
            case .agenda:
                filter("Task filter", selection: $navigation.agendaFilter)
            case .websites:
                filter("Monitor status", selection: $navigation.monitorFilter)
            case .history:
                OBActionMenu(width: 188) {
                    OBMenuChoice(title: "All", checked: navigation.outcome == nil) { navigation.outcome = nil }
                    ForEach(ProactiveRunRecord.Outcome.allCases, id: \.self) { outcome in
                        OBMenuChoice(title: outcome.rawValue, checked: navigation.outcome == outcome) {
                            navigation.outcome = outcome
                        }
                    }
                } label: {
                    filterIcon(active: navigation.outcome != nil)
                }
                .accessibilityLabel("Run status")
                .accessibilityValue(navigation.outcome?.rawValue ?? "All")
                .help("Run status: \(navigation.outcome?.rawValue ?? "All")")
            case .companion: EmptyView()
            }
            if navigation.tab == .agenda || navigation.tab == .websites {
                Divider().frame(height: 16)
                ScheduleDeliveryMenu()
            }
        }
        .padding(2)
        .glassEffect(.regular, in: .capsule)
        .fixedSize()
    }

    private func filterIcon(active: Bool) -> some View {
        Image(systemName: active ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
            .font(.system(size: 15, weight: .medium))
            .frame(width: 38, height: 30)
    }

    private func filter<Filter: CaseIterable & Hashable & RawRepresentable>(
        _ label: String, selection: Binding<Filter>
    ) -> some View where Filter.RawValue == String {
        OBActionMenu(width: 176) {
            ForEach(Array(Filter.allCases), id: \.self) { option in
                OBMenuChoice(title: option.rawValue, checked: option == selection.wrappedValue) {
                    selection.wrappedValue = option
                }
            }
        } label: {
            filterIcon(active: selection.wrappedValue != Filter.allCases.first)
        }
        .accessibilityLabel(label)
        .accessibilityValue(selection.wrappedValue.rawValue)
        .help("\(label): \(selection.wrappedValue.rawValue)")
    }
}
