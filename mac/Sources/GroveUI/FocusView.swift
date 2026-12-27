import GroveCore
import SwiftUI

extension AppModel {
    func clockText(_ f: Focus) -> String {
        let left = f.left(clock())
        let s = Int(abs(left).rounded(left > 0 ? .up : .down))
        return (left < 0 ? "+" : "") + (s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60))
    }
}

/// Ticks only while it is on screen and running.
struct FocusClock: View {
    @EnvironmentObject var model: AppModel
    var size: CGFloat = 13
    var body: some View {
        if let f = model.focus {
            TimelineView(.periodic(from: f.since ?? .now, by: f.since == nil ? 3600 : 1)) { _ in
                Text(model.clockText(f)).type(size, size > 20 ? .medium : .regular, digits: true).foregroundStyle(size > 20 ? Color.ink : Color.inkMuted)
            }
        }
    }
}

struct FocusView: View {
    @EnvironmentObject var model: AppModel
    var id: String
    var body: some View {
        PageHeader(title: "", parent: "Today") {
            Button("Details") { model.go(.details(id)) }.buttonStyle(QuietButton()).padding(.trailing, -8)
        }
        if let i = model.item(id), let f = model.focus, f.id == id {
            FittedScroll {
                VStack(alignment: .leading, spacing: 0) {
                    Text(i.title).type(20, .semibold).tracking(-0.2).foregroundStyle(Color.ink).padding(.horizontal, 8)
                    if !i.notes.isEmpty { Text(i.notes).type(13).foregroundStyle(Color.inkMuted).padding(.horizontal, 8).padding(.top, 4) }
                    VStack(spacing: 2) {
                        FocusClock(size: 46)
                        Text(f.left(model.clock()) < 0 ? "over the planned \(Words.duration(f.minutes))" : f.since == nil ? "Paused" : "left of \(Words.duration(f.minutes))")
                            .type(13, digits: true).foregroundStyle(Color.inkMuted)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 22).accessibilityElement(children: .combine)
                    HStack(spacing: 8) {
                        Button(f.since == nil ? "Resume" : "Pause") { toggle(f) }.buttonStyle(QuietButton(soft: true))
                        Button("+10 min") { model.focus?.minutes += 10 }.buttonStyle(QuietButton(soft: true))
                    }
                    .frame(maxWidth: .infinity)
                    if !model.store.steps(id).isEmpty {
                        SectionLabel(text: "Steps").padding(.horizontal, 8).padding(.top, 20).padding(.bottom, 2)
                        StepList(task: id)
                    }
                }
                .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 16)
            }
            Spacer(minLength: 0)
            Button("Finish") { model.path = []; model.toggle(id) }.buttonStyle(PrimaryButton()).padding(.horizontal, 20).padding(.bottom, 16)
        } else {
            EmptyNote(title: "No timer running", detail: "Start one from Today.")
            Spacer()
        }
    }
    private func toggle(_ f: Focus) {
        let now = model.clock()
        model.focus = f.since == nil ? Focus(id: f.id, minutes: f.minutes, used: f.used, since: now) : Focus(id: f.id, minutes: f.minutes, used: f.elapsed(now), since: nil)
    }
}
