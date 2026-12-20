import AppKit
import QuicklyKit

/// The search field stays put while sections below it scroll. These frames are
/// shared by drawing, pointer hits, accessibility and keyboard navigation.
struct HomeGeometry {
    var frames: [NSRect] = []
    var headings: [(text: String, y: CGFloat)] = []
    var height: CGFloat = 0
    private var lines: [Range<Int>] = []

    init(rows: [LauncherRow], width: CGFloat) {
        let inset: CGFloat = 12
        var y: CGFloat = 6
        var start = 0
        while start < rows.count {
            let section = rows[start].home
            if let section {
                headings.append((section.id.title, y + 6))
                y += 26
            }
            let columns = section.map { $0.list ? 1 : $0.id == .pinned ? 2 : 6 } ?? 1
            let itemHeight: CGFloat = columns == 6 ? 68 : columns == 2 ? 44 : ResultsView.rowHeight
            let padding = columns == 1 ? 0 : inset
            let cellWidth = (width - 2 * padding) / CGFloat(columns)
            while start < rows.count && rows[start].home == section {
                let first = start
                for column in 0..<columns {
                    guard start < rows.count, rows[start].home == section else { break }
                    let x = (padding + cellWidth * CGFloat(column)).rounded()
                    let end = (padding + cellWidth * CGFloat(column + 1)).rounded()
                    frames.append(NSRect(x: x, y: y, width: end - x, height: itemHeight))
                    start += 1
                }
                lines.append(first..<start)
                y += itemHeight
            }
            y += 6
        }
        height = y + 4
    }

    func vertical(from index: Int, delta: Int) -> Int {
        guard let line = lines.firstIndex(where: { $0.contains(index) }) else { return index }
        if lines.count == 1 { return (index + delta + frames.count) % frames.count }
        let target = lines[(line + delta + lines.count) % lines.count]
        return min(target.lowerBound + index - lines[line].lowerBound, target.upperBound - 1)
    }
}
