import GroveCore
import SwiftUI

/// The next deadlines, on the desktop. Every time shown is a deadline.
struct WidgetView: View {
    @EnvironmentObject var model: AppModel
    static let width: CGFloat = 304

    var body: some View {
        let g = model.glance, large = model.settings.widgetLarge
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { model.path = g.rows.isEmpty ? [] : [.all]; model.openPanel() } label: {
                    Text(g.heading).type(15, .semibold).foregroundStyle(Color.ink).frame(minHeight: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("\(g.heading). Open the full list")
                Spacer(minLength: 0)
                if let w = model.sync.word { Text(w).type(11).foregroundStyle(Color.inkMuted) }
                MicButton(size: 26) { model.beginVoice() }
            }
            .padding(.bottom, large ? 6 : 4)
            if g.rows.isEmpty {
                Text("No deadlines").type(13).foregroundStyle(Color.inkMuted).frame(minHeight: 28)
            }
            ForEach(g.rows) { i in WidgetRow(item: i, height: large ? 34 : 27) }
        }
        .padding(.leading, 18).padding(.trailing, 16).padding(.top, 13).padding(.bottom, 14)
        .frame(width: WidgetView.width * max(1, model.settings.textScale * 0.9), alignment: .leading)
        .background(WindowDrag())
        .environment(\.textScale, model.settings.textScale)
        .contextMenu {
            Button("Open Grove") { model.path = []; model.openPanel() }
            Button(large ? "Compact size" : "Large size") { model.settings.widgetLarge.toggle() }
            Button("Hide widget") { model.settings.widgetShown = false }
        }
    }
}

private struct WidgetRow: View {
    @EnvironmentObject var model: AppModel
    var item: Item
    var height: CGFloat
    var body: some View {
        let late = Agenda.passed(item.deadline, model.now)
        let time = model.words.deadline(item.deadline!, now: model.now)
        HStack(spacing: 10) {
            Tick(done: false, title: item.title, size: 15, hit: height) { model.toggle(item.id) }
            Button { model.path = [.details(item.id)]; model.openPanel() } label: {
                HStack(spacing: 10) {
                    Text(item.title).type(13).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    HStack(spacing: 4) {
                        if late { Image(systemName: "clock").type(10, .semibold) }
                        Text(time).type(13, digits: true)
                    }
                    .foregroundStyle(late ? Color.attentionInk : Color.inkMuted).lineLimit(1).fixedSize()
                }
                .frame(minHeight: height).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("\(item.title), \(late ? "overdue, " : "")due \(time)").accessibilityHint("Opens details")
        }
    }
}
