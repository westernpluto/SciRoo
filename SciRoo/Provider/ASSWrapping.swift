import Foundation

/// How an ASS line wraps (the script's `WrapStyle`, or `\q`): its chunks (the stretches
/// between places it may break, each with its width and the spaces at its end) into rows.
nonisolated enum ASSWrapping {
    /// Chunks (each its width, and how much of that is spaces at its end) → rows, as ranges of
    /// chunks. 0: as few rows as at the end of the line, evened out, the top ones wider; 1: at
    /// the end of the line; 2: no wrapping; 3: like 0, the bottom ones wider.
    static func rows(_ chunks: [(width: Double, trailing: Double)], width: Double, style: Int) -> [Range<Int>] {
        guard !chunks.isEmpty else { return [] }
        guard style != 2, width > 0 else { return [0..<chunks.count] }
        let rows = greedy(chunks, width: width)
        guard style != 1, rows.count > 1 else { return rows }
        // the narrowest width that still needs no more rows
        var low = chunks.map { $0.width - $0.trailing }.max() ?? 0, high = width
        for _ in 0..<24 where high - low > 0.25 {
            let middle = (low + high) / 2
            if greedy(chunks, width: middle).count <= rows.count { high = middle } else { low = middle }
        }
        return style == 3 ? greedyFromEnd(chunks, width: high) : greedy(chunks, width: high)
    }

    static func greedy(_ chunks: [(width: Double, trailing: Double)], width: Double) -> [Range<Int>] {
        var rows: [Range<Int>] = []
        var start = 0
        var used: Double = 0
        for (index, chunk) in chunks.enumerated() {
            if index > start, used + chunk.width - chunk.trailing > width + 0.01 {
                rows.append(start..<index)
                start = index
                used = 0
            }
            used += chunk.width
        }
        rows.append(start..<chunks.count)
        return rows
    }

    static func greedyFromEnd(_ chunks: [(width: Double, trailing: Double)], width: Double) -> [Range<Int>] {
        var rows: [Range<Int>] = []
        var end = chunks.count
        var used: Double = 0
        for index in stride(from: chunks.count - 1, through: 0, by: -1) {
            let chunk = chunks[index]
            let adding = index == end - 1 ? chunk.width - chunk.trailing : chunk.width
            if index < end - 1, used + adding > width + 0.01 {
                rows.insert((index + 1)..<end, at: 0)
                end = index + 1
                used = chunk.width - chunk.trailing
                continue
            }
            used += adding
        }
        rows.insert(0..<end, at: 0)
        return rows
    }
}
