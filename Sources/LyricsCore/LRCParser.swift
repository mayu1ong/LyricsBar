import Foundation

public enum LRCParser {
    /// Parses LRC text into time-sorted lines. `translation` (also LRC) is attached by timestamp.
    public static func parse(_ lrc: String, translation: String? = nil) -> [LyricLine] {
        var lines = parseRaw(lrc).map { LyricLine(time: $0.time, text: $0.text) }
        guard let translation else { return lines }
        let trans = parseRaw(translation).filter { !$0.text.isEmpty }
        guard !trans.isEmpty else { return lines }
        for i in lines.indices where !lines[i].text.isEmpty {
            if let match = nearest(in: trans, to: lines[i].time), abs(match.time - lines[i].time) <= 0.05 {
                lines[i].translation = match.text
            }
        }
        return lines
    }

    private struct RawLine { var time: TimeInterval; var text: String }

    private static let timeTag = try! NSRegularExpression(pattern: #"^\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
    private static let offsetTag = try! NSRegularExpression(pattern: #"^\[offset:\s*([+-]?\d+)\s*\]"#, options: .caseInsensitive)

    private static func parseRaw(_ lrc: String) -> [RawLine] {
        var offset: TimeInterval = 0
        var result: [RawLine] = []
        for rawLine in lrc.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            var rest = String(rawLine).trimmingCharacters(in: .whitespaces)
            if let m = offsetTag.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
               let r = Range(m.range(at: 1), in: rest), let ms = Double(rest[r]) {
                offset = ms / 1000
                continue
            }
            var times: [TimeInterval] = []
            while let m = timeTag.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)) {
                let ns = rest as NSString
                let min = Double(ns.substring(with: m.range(at: 1))) ?? 0
                let sec = Double(ns.substring(with: m.range(at: 2))) ?? 0
                var frac = 0.0
                if m.range(at: 3).location != NSNotFound {
                    let f = ns.substring(with: m.range(at: 3))
                    frac = (Double(f) ?? 0) / pow(10, Double(f.count))
                }
                times.append(min * 60 + sec + frac)
                rest = ns.substring(from: m.range.upperBound)
            }
            guard !times.isEmpty else { continue }
            let text = rest.trimmingCharacters(in: .whitespaces)
            for t in times { result.append(RawLine(time: t, text: text)) }
        }
        if offset != 0 {
            for i in result.indices { result[i].time = max(0, result[i].time - offset) }
        }
        // Stable sort keeps original order for equal timestamps.
        return result.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
    }

    private static func nearest(in lines: [RawLine], to t: TimeInterval) -> RawLine? {
        lines.min { abs($0.time - t) < abs($1.time - t) }
    }
}
