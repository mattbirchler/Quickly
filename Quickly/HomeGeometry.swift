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
        let inset: CGFloat = 17
        var y: CGFloat = 10
        var start = 0
        while start < rows.count {
            let section = rows[start].home
            if let section, section.showsHeading {
                let skillPins = section.id == .pinned && rows[start...].prefix { $0.home == section }.allSatisfy { row in
                    if case .skill = row.action { return true }
                    return false
                }
                headings.append((skillPins ? "Pinned skills" : section.id.title, y + 7))
                y += 31
            }
            let columns = section?.columnCount ?? 1
            let itemHeight: CGFloat
            if let section {
                let size = CGFloat(section.size)
                let gap = CGFloat(section.gap)
                switch section.presentation {
                case .widget: itemHeight = (section.id == .widgets ? 92 : max(56, size + 16)) + gap
                case .cards: itemHeight = size + (section.showsLabels ? 57 : 30) + gap
                case .buttons: itemHeight = size + 16 + gap
                case .compact: itemHeight = size + 8 + gap
                default: itemHeight = size + (section.showsLabels ? 30 : 12) + gap
                }
            } else { itemHeight = ResultsView.rowHeight }
            let padding = section == nil ? 0 : inset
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
        height = y + 10
    }

    func vertical(from index: Int, delta: Int) -> Int {
        guard let line = lines.firstIndex(where: { $0.contains(index) }) else { return index }
        if lines.count == 1 { return (index + delta + frames.count) % frames.count }
        let target = lines[(line + delta + lines.count) % lines.count]
        return min(target.lowerBound + index - lines[line].lowerBound, target.upperBound - 1)
    }
}
