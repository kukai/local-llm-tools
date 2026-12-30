import AVFoundation

/// 音声セッションの使い道を、アプリ全体で 1 つにそろえる。
/// 別の使い道が始まるときは、前の使い道を止めてから切り替える（読み上げ中にマイクを始めると、読み上げは止まる）。
/// 電話などの割り込みと、イヤホンが外れたときの一時停止もここで受ける。
@MainActor
final class AudioCoordinator {
    enum Use { case playback, listening, recordingReference }

    struct Handlers {
        var stop: () -> Void
        /// 一時停止したら true（もう止まっていたら false）
        var pause: () -> Bool
        var resume: () -> Void
    }

    private(set) var current: Use?
    private var handlers: [Use: Handlers] = [:]
    private var pausedByInterruption = false

    init() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let info = note.userInfo ?? [:]
            let type = (info[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated {
                self?.interrupted(type, shouldResume: options.contains(.shouldResume))
            }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init)
            // イヤホンが外れたら、スピーカーから急に鳴らさないよう一時停止する
            guard reason == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated {
                guard let self, let current = self.current else { return }
                _ = self.handlers[current]?.pause()
            }
        }
    }

    func register(_ use: Use, _ handlers: Handlers) {
        self.handlers[use] = handlers
    }

    /// 使い道を切り替えて、セッションを有効にする。
    func begin(_ use: Use) throws {
        if let current, current != use { handlers[current]?.stop() }
        let session = AVAudioSession.sharedInstance()
        switch use {
        case .playback:
            try session.setCategory(.playback, mode: .spokenAudio)
        case .listening:
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
        case .recordingReference:
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        }
        try session.setActive(true)
        current = use
        pausedByInterruption = false
    }

    /// 使い終わったらセッションを手放し、ほかのアプリの音を戻す。別の使い道に替わったあとなら何もしない。
    func end(_ use: Use) {
        guard current == use else { return }
        current = nil
        pausedByInterruption = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func interrupted(_ type: AVAudioSession.InterruptionType?, shouldResume: Bool) {
        guard let current, let handlers = handlers[current] else { return }
        switch type {
        case .began:
            // 本人が先に一時停止していたら、割り込みが終わっても再開しない
            if handlers.pause() { pausedByInterruption = true }
        case .ended:
            guard pausedByInterruption else { return }
            pausedByInterruption = false
            if shouldResume, (try? AVAudioSession.sharedInstance().setActive(true)) != nil {
                handlers.resume()
            }
        default:
            break
        }
    }
}
