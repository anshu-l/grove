import GroveCore
import SwiftUI

struct PanelView: View {
    @EnvironmentObject var model: AppModel
    static let width: CGFloat = 372
    /// Told how much taller (or shorter) the page would like to be.
    var fit: (CGFloat) -> Void = { _ in }

    var body: some View {
        let route = model.stage == .panel ? model.route : .today
        VStack(alignment: .leading, spacing: 0) { Page(route: route) }
            .id(route)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .bottom) { Toast().padding(.horizontal, 14).padding(.bottom, route == .today ? 66 : 16) }
            .environment(\.textScale, model.settings.textScale)
            .tint(.accentInk)
            .onPreferenceChange(Room.self) { r in MainActor.assumeIsolated { if r.view > 0, r.content > 0 { fit(r.content - r.view) } } }
    }
}

/// Every page, for the panel and for the widget.
struct Page: View {
    @EnvironmentObject var model: AppModel
    var route: Route
    var body: some View {
        switch route {
        case .today: TodayView()
        case .more: MoreView()
        case .search: SearchView()
        case .upcoming: UpcomingView()
        case .all: AllView()
        case .done: DoneView()
        case .reorder: ReorderView()
        case .lists: ListsView()
        case .list(let id): ListView(id: id)
        case .settings: SettingsView()
        case .pair: PairView()
        case .details(let id): DetailsView(id: id)
        case .focus(let id): FocusView(id: id)
        case .voice: if let v = model.voice { VoiceView(voice: v) } else { TodayView() }
        }
    }
}

/// Undo and problems share one place.
struct Toast: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if model.undo != nil || model.message != nil {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(model.message ?? model.undo?.text ?? "").type(13).foregroundStyle(Color(nsColor: Ink.dynamic(0xFFFFFF, 0x0E1A15))).fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, model.message == nil ? 0 : 10)
                    Spacer(minLength: 4)
                    if model.message != nil {
                        Button("OK") { model.message = nil }.buttonStyle(ToastButton())
                    } else {
                        Button("Undo") { model.undoLast() }.buttonStyle(ToastButton()).help("Command Z")
                    }
                }
                .frame(minHeight: 38)
                if model.message == nil, model.undo?.future != nil {
                    Button("Apply to future ones too") { model.applyToFuture() }.buttonStyle(ToastButton()).padding(.leading, -10).padding(.bottom, 6)
                }
            }
            .padding(.leading, 14).padding(.trailing, 6)
            .background(Color(nsColor: Ink.dynamic(0x22302A, 0xDCE6E0)), in: .soft(12))
            .accessibilityElement(children: .contain)
        }
    }
}
struct ToastButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.type(13, .semibold).foregroundStyle(Color(nsColor: Ink.dynamic(0x8FD9BA, 0x14533F)))
            .padding(.horizontal, 10).frame(minHeight: 28).contentShape(Rectangle()).opacity(configuration.isPressed ? 0.7 : 1)
    }
}
