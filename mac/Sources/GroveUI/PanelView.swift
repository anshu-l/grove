import GroveCore
import SwiftUI

struct PanelView: View {
    @EnvironmentObject var model: AppModel
    static let width: CGFloat = 372
    /// Told how much taller (or shorter) the page would like to be.
    var fit: (CGFloat) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { page }
            .id(model.route)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .bottom) { toast }
            .environment(\.textScale, model.settings.textScale)
            .tint(.accentInk)
            .onPreferenceChange(Room.self) { r in MainActor.assumeIsolated { if r.view > 0, r.content > 0 { fit(r.content - r.view) } } }
    }

    @ViewBuilder private var page: some View {
        switch model.route {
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

    /// Undo and problems share one place, above the capture field.
    @ViewBuilder private var toast: some View {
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
            .padding(.horizontal, 14).padding(.bottom, model.route == .today ? 66 : 16)
            .accessibilityElement(children: .contain)
        }
    }
}
private struct ToastButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.type(13, .semibold).foregroundStyle(Color(nsColor: Ink.dynamic(0x8FD9BA, 0x14533F)))
            .padding(.horizontal, 10).frame(minHeight: 28).contentShape(Rectangle()).opacity(configuration.isPressed ? 0.7 : 1)
    }
}
