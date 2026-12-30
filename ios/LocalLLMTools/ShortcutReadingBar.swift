import SwiftUI

/// ショートカットから始めた読み上げを、今のタブの上に出す帯。何を読んでいるかが見え、ここで巻き戻し、一時停止、停止ができる。
private struct ShortcutReadingBar: ViewModifier {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var speaker: SpeakModel

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .top, spacing: 0) {
            if let reading = state.shortcutReading, speaker.isReading(reading.token) {
                HStack(spacing: 16) {
                    Image(systemName: "speaker.wave.2")
                        .foregroundStyle(.secondary)
                    Text(reading.text)
                        .font(.footnote)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("\(SpeakModel.rewindSeconds) 秒戻る", systemImage: "gobackward.10") { speaker.rewind() }
                        .disabled(speaker.phase == .loading)
                    Button(speaker.paused ? "再開" : "一時停止",
                           systemImage: speaker.paused ? "play.fill" : "pause.fill") { speaker.togglePause() }
                        .disabled(speaker.phase == .loading)
                    Button("読み上げを止める", systemImage: "stop.fill") { speaker.stop() }
                }
                .labelStyle(.iconOnly)
                .padding(.horizontal)
                .padding(.vertical, 10)
                .background(.bar)
            }
        }
    }
}

extension View {
    func shortcutReadingBar() -> some View { modifier(ShortcutReadingBar()) }
}
