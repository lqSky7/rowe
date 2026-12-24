import RoweCore
import SwiftUI

struct CalendarSectionPicker: View {
    @Binding var showEvents: Bool

    var body: some View {
        LiquidGlassSegmentedControl(
            items: [true, false],
            selection: $showEvents,
            height: 32
        ) { $0 ? "Events" : "Tasks" }
        .frame(width: 154)
    }
}

struct MacCalendarEvents: View {
    let store: WorkspaceStore
    @Binding var showEvents: Bool
    @Environment(\.scenePhase) private var phase
    @State private var calendarIsVisible = false
    @State private var date = Calendar.current.startOfDay(for: Date())
    @State private var manager = RoweEventKitManager()

    var body: some View {
        RoweEventsView(store: store, manager: manager, date: $date)
            .safeAreaInset(edge: .top, spacing: 0) {
                RowePageHeader(title: "Calendar", isSidebarVisible: store.isLeftSidebarVisible,
                               reduceMotion: store.settings.reduceAnimations) {
                    CalendarSectionPicker(showEvents: $showEvents)
                    GlassCircleButton(systemImage: "magnifyingglass", helpText: "Global Search (⌘K)") {
                        store.isQuickOpenPresented = true
                    }
                }
                .roweStickyTopBarGlass()
            }
        .onAppear {
            calendarIsVisible = true
            if phase == .active { manager.startObserving(for: date) }
        }
        .onDisappear {
            calendarIsVisible = false
            manager.stopObserving()
        }
        .onChange(of: date) { _, day in manager.loadEvents(for: day) }
        .onChange(of: phase) { _, phase in
            if phase == .active, calendarIsVisible { manager.startObserving(for: date) }
            else { manager.stopObserving() }
        }
    }
}
