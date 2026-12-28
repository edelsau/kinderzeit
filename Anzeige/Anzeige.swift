import ActivityKit
import SwiftUI
import WidgetKit

@main
struct AnzeigeBuendel: WidgetBundle {
    var body: some Widget { RestzeitAnzeige() }
}

/// Restzeit auf dem Sperrbildschirm und (iPhone) in der Dynamic Island.
struct RestzeitAnzeige: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AnzeigeDaten.self) { k in
            HStack(spacing: 14) {
                Image(systemName: "hourglass").font(.title).foregroundStyle(farbe(k.state))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Noch frei").font(.headline)
                    Text(k.state.schlussText ?? "Bildschirmzeit heute").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Restzeit(stand: k.state).font(.system(size: 32, weight: .semibold, design: .rounded))
                    .frame(maxWidth: 170, alignment: .trailing)
            }
            .padding()
        } dynamicIsland: { k in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Noch frei", systemImage: "hourglass").font(.headline).foregroundStyle(farbe(k.state))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Restzeit(stand: k.state).font(.title2.weight(.semibold)).frame(maxWidth: 120, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(k.state.schlussText ?? "Bildschirmzeit heute").font(.subheadline).foregroundStyle(.secondary)
                }
            } compactLeading: {
                Image(systemName: "hourglass").foregroundStyle(farbe(k.state))
            } compactTrailing: {
                Restzeit(stand: k.state).font(.caption.weight(.semibold)).frame(maxWidth: 58, alignment: .trailing)
            } minimal: {
                Image(systemName: "hourglass").foregroundStyle(farbe(k.state))
            }
        }
    }

    private func farbe(_ s: AnzeigeDaten.ContentState) -> Color {
        if !s.uhr { return s.rest <= 10 ? .orange : .green }
        return (s.ende ?? .distantFuture).timeIntervalSinceNow < 15 * 60 ? .orange : .green
    }
}

struct Restzeit: View {
    let stand: AnzeigeDaten.ContentState
    var body: some View {
        Group {
            if stand.uhr, let e = stand.ende {
                let jetzt = Date()
                Text(timerInterval: jetzt...max(e, jetzt), countsDown: true)
            } else {
                Text("~" + stand.restText)
            }
        }
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}
