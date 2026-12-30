import Foundation

/// 改行で終わる行に句読点がなければ「。」を足す。groupChunks が文をそのままつなぐので、足さないと
/// 見出しや箇条書きが次の行とくっつく（「Mac」「Xcode」が「MacXcode」になる）。記号だけの行には足さない。
/// 行の終わりの Markdown の印（**見出し：** など）は、読む前に外すので、その手前の字で決める。
func endLine(_ line: String) -> String {
    let line = line.trimmingCharacters(in: .whitespaces)
    guard let last = line.last(where: { !"*_`".contains($0) }), !"。．！？!?…、，,：:；;".contains(last),
          line.contains(where: { $0.isLetter || $0.isNumber }) else { return line }
    return (line.last == "." ? String(line.dropLast()) : line) + "。"
}

/// 文末の記号（全角・半角）と改行で区切る。記号は前の文に残す。
func splitSentences(_ text: String) -> [String] {
    var sentences: [String] = []
    var current = ""
    for ch in text {
        if ch.isNewline {
            sentences.append(endLine(current))
            current = ""
            continue
        }
        current.append(ch)
        if "。．！？!?".contains(ch) {
            sentences.append(current)
            current = ""
        }
    }
    sentences.append(current)
    return sentences.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

/// 短い文を minChars 以上のまとまりに束ねる。最後の短い残りは 1 つ前に入れる。
func groupChunks(_ sentences: [String], minChars: Int = 40, maxChars: Int = 200) -> [String] {
    var chunks: [String] = []
    var current = ""
    for sentence in sentences {
        if !current.isEmpty, current.count + sentence.count > maxChars {
            chunks.append(current)
            current = ""
        }
        current += sentence
        if current.count >= minChars {
            chunks.append(current)
            current = ""
        }
    }
    if !current.isEmpty {
        if let last = chunks.last, last.count + current.count <= maxChars {
            chunks[chunks.count - 1] = last + current
        } else {
            chunks.append(current)
        }
    }
    return chunks
}

/// 少しずつ伸びる文章（LLM の答え）から、文末の区切りまで届いた文だけを取り出す。
struct SentenceFeeder {
    private var consumed = 0

    /// まだ渡していない文を返す。final なら、区切りのない残りも返す。
    mutating func take(from text: String, final: Bool) -> [String] {
        let rest = text.dropFirst(consumed)
        let complete: Substring
        if final {
            complete = rest
        } else if let end = rest.lastIndex(where: { "。．！？!?".contains($0) || $0.isNewline }) {
            complete = rest[...end]
        } else {
            return []
        }
        consumed += complete.count
        return splitSentences(String(complete))
    }
}

/// 読み上げに向かない記号（Markdown の強調・見出し・箇条書きの印など）を外す。
func speakableText(_ sentence: String) -> String {
    var text = sentence
    for mark in ["**", "__", "`"] { text = text.replacingOccurrences(of: mark, with: "") }
    text = text.replacingOccurrences(of: #"^\s*(#{1,6}|[-*+>・])\s+"#, with: "", options: .regularExpression)
    text = text.replacingOccurrences(of: "*", with: "")
    return text.trimmingCharacters(in: .whitespaces)
}
