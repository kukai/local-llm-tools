import Foundation

/// 画面と App Intents で同じインスタンスを使うための置き場。
@MainActor
enum Shared {
    static let audio = AudioCoordinator()
    static let state = AppState()
    static let speaker = SpeakModel()
    static let listener = ListenModel()
    static let conversation = ConversationModel()
    static let translator = TranslateModel()
}
