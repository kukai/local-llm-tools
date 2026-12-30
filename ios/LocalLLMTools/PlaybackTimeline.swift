/// 再生に積んだ音の並び。いまどこを鳴らしているかと、巻き戻す先を決める。
///
/// 時刻は、プレーヤーを始めてからのフレーム数（now）で受け取る。文が足されるのを待つ間もプレーヤーの時刻は進むので、
/// 音ごとに鳴り始める時刻を持ち、「再生し終えた」の知らせと合わせて位置を決める（ずれても 1 つの音の中に収まる）。
struct PlaybackTimeline {
    struct Segment {
        let clip: Int
        let samples: ArraySlice<Float>
    }

    /// 積み直すたびに増える番号。前に積んだ分の「再生し終えた」を見分ける
    private(set) var epoch = 0
    private var clips: [[Float]] = []
    /// 音ごとの、鳴り始める時刻。途中から積み直した音は、頭から鳴らしたとしたときの時刻（負になる）
    private var starts: [Int] = []
    /// ここより前の音は再生し終えた
    private var completed = 0

    /// まだ再生し終えていない音の数
    var remaining: Int { clips.count - completed }

    /// 新しい読み上げを始める。
    mutating func reset() {
        epoch += 1
        clips = []
        starts = []
        completed = 0
    }

    /// 音を足し、その番号を返す。
    mutating func append(_ samples: [Float], now: Int) -> Int {
        let previousEnd = starts.last.map { $0 + clips[clips.count - 1].count } ?? 0
        clips.append(samples)
        starts.append(max(previousEnd, now))
        return clips.count - 1
    }

    /// 音を再生し終えた。keep フレームより前の音は、もう巻き戻さないので捨てる。
    mutating func finish(clip: Int, epoch: Int, keep: Int) {
        guard epoch == self.epoch, clip >= completed else { return }
        completed = clip + 1
        var kept = 0
        for index in clips[..<completed].indices.reversed() {
            if clips[index].isEmpty { break }
            if kept >= keep { clips[index] = [] } else { kept += clips[index].count }
        }
    }

    /// frames だけ前に戻し、積み直す音を順に返す（戻す音がなければ空）。このあとプレーヤーの時刻は 0 から始まるものとする。
    mutating func rewind(by frames: Int, now: Int) -> [Segment] {
        var clip = completed
        var offset = clip < clips.count ? min(max(now - starts[clip], 0), clips[clip].count) : 0
        var rest = frames
        while rest > offset, clip > 0, !clips[clip - 1].isEmpty {
            rest -= offset
            clip -= 1
            offset = clips[clip].count
        }
        offset = max(0, offset - rest)
        guard clip < clips.count else { return [] }

        epoch += 1
        completed = clip
        var start = -offset
        var segments: [Segment] = []
        for index in clip..<clips.count {
            starts[index] = start
            start += clips[index].count
            segments.append(Segment(clip: index, samples: index == clip ? clips[index][offset...] : clips[index][...]))
        }
        return segments
    }
}
