import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents

private typealias StateValue = PlaylistAttributes.ContentState
private let lavender = Color(red: 0.74,green: 0.68,blue: 1)
private struct Art: View {
    let state: StateValue
    let size: CGFloat
    var body: some View {
        Group {
            if let data = state.jpeg, let cover = UIImage(data: data) {
                Image(uiImage: cover).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note.list").resizable().scaledToFit().padding(size*0.2).foregroundStyle(.black).background(lavender.gradient)
            }
        }.frame(width: size,height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.2))
    }
}
private struct Controls: View {
    let state: StateValue
    var body: some View {
        HStack(spacing: 12) {
            Button(intent: BrowsePulsePlaylist(false)) {
                Image(systemName: "chevron.left").frame(width: 44,height: 44)
            }.accessibilityLabel("Предыдущий плейлист")
            Button(intent: PlayPulsePlaylist(state.id)) {
                Image(systemName: "play.fill").foregroundStyle(.black).frame(width: 44,height: 44).background(lavender,in: Circle())
            }.accessibilityLabel("Слушать плейлист")
            Button(intent: BrowsePulsePlaylist(true)) {
                Image(systemName: "chevron.right").frame(width: 44,height: 44)
            }.accessibilityLabel("Следующий плейлист")
        }.font(.headline).buttonStyle(.plain).foregroundStyle(.white)
    }
}
private struct Title: View {
    let state: StateValue
    var body: some View {
        VStack(alignment: .leading,spacing: 3) {
            Text("PULSE   /   " + state.position).font(.caption2.bold()).foregroundStyle(lavender)
            Text(state.name).font(.headline).foregroundStyle(.white)
            Text(state.message ?? "Треков: \(state.count)").font(.caption).foregroundStyle(.white.opacity(0.7))
        }.lineLimit(1).frame(maxWidth: .infinity,alignment: .leading)
    }
}
@main struct PulseLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PlaylistAttributes.self) { context in
            HStack(spacing: 16) {
                Art(state: context.state,size: 96)
                VStack(alignment: .leading,spacing: 6) {
                    Title(state: context.state)
                    Controls(state: context.state)
                }
            }.padding(16).activityBackgroundTint(Color(red: 0.08,green: 0.07,blue: 0.12)).activitySystemActionForegroundColor(lavender)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Art(state: context.state,size: 52) }
                DynamicIslandExpandedRegion(.trailing) { Text(context.state.position).font(.caption).foregroundStyle(lavender) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 4) {
                        Text(context.state.name).font(.headline).lineLimit(1)
                        Controls(state: context.state)
                    }
                }
            } compactLeading: { Art(state: context.state,size: 22) }
            compactTrailing: { Image(systemName: "music.note.list").foregroundStyle(lavender) }
            minimal: { Art(state: context.state,size: 21) }
            .keylineTint(lavender)
        }
    }
}
