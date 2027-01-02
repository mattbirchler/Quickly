import AppKit
import EventKit
import QuicklyKit
import SwiftUI

struct HomeSectionEditor: View {
    @Binding var section: LauncherHome.Section
    let close: () -> Void
    @State private var access = EKEventStore.authorizationStatus(for: .event)
    @State private var problem: String?
    @State private var check: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(section.id.title).font(.instrument(size: 16, weight: .semibold))
                Spacer()
                Button("Done", action: close).buttonStyle(ActionStyle(kind: .primary))
            }
            HomeSample(section: section)
            source
            if let problem {
                Text(problem).font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary).fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 4), spacing: 6) {
                ForEach(LauncherHome.Style.allCases, id: \.self) { style in
                    let selected = section.presentation == style
                    Button { section.choose(style) } label: {
                        VStack(spacing: 6) {
                            Image(systemName: style.symbol).font(.instrument(size: 16, weight: .medium)).frame(height: 19)
                            Text(style.rawValue).font(.instrument(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                        }
                        .foregroundStyle(selected ? QuicklyStyle.canvas : QuicklyStyle.ink)
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                        .background(selected ? QuicklyStyle.accent : QuicklyStyle.subtle, in: .rect(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            if section.id != .pinned {
                control("Items", value: section.limit, range: 1...24) { section.limit = $0 }
            }
            if section.presentation.maxColumns > 1 {
                control("Columns", value: section.columnCount, range: 1...section.presentation.maxColumns) { section.columns = $0 }
            }
            control("Icon size", value: section.size, range: 18...52) { section.iconSize = $0 }
            control("Spacing", value: section.gap, range: 0...10) { section.spacing = $0 }
            Divider()
            HStack {
                Toggle("Labels", isOn: Binding(get: { section.showsLabels }, set: { section.labels = $0 }))
                Spacer()
                Toggle("Heading", isOn: Binding(get: { section.showsHeading }, set: { section.heading = $0 }))
            }
        }
        .padding(18).frame(width: 354).quicklyWindow()
        .onAppear { validateSource() }
        .onChange(of: section.folder) { validateSource() }
        .onChange(of: section.browserFile) { validateSource() }
        .onDisappear { check?.cancel() }
    }

    private func control(_ name: String, value: Int, range: ClosedRange<Int>, set: @escaping (Int) -> Void) -> some View {
        HStack {
            Text(name).frame(width: 68, alignment: .leading)
            Slider(value: Binding(get: { Double(value) }, set: { set(Int($0.rounded())) }),
                   in: Double(range.lowerBound)...Double(range.upperBound))
                .accessibilityLabel(name)
            Text("\(value)").monospacedDigit().frame(width: 23)
        }
    }

    @ViewBuilder private var source: some View {
        switch section.id {
        case .files:
            location(section.folder, label: "Choose folder", directory: true)
            TextField("File types, e.g. pdf, md, txt", text: Binding(get: { section.extensions ?? "" }, set: { section.extensions = $0 }))
                .inputStyle().accessibilityLabel("File extensions, blank for all")
            window
        case .installed:
            window
        case .events:
            if access == .fullAccess {
                window
            } else {
                Text("Show upcoming events from Calendar. Quickly only reads events.").font(.instrument(size: 11))
                    .fixedSize(horizontal: false, vertical: true)
                Button(access == .notDetermined ? "Allow Calendar access…" : "Calendar privacy settings…") {
                    if access == .notDetermined {
                        Task {
                            _ = try? await HomeStore.shared.feeds.requestAccess()
                            access = EKEventStore.authorizationStatus(for: .event)
                            HomeStore.shared.refreshFeeds()
                        }
                    } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        case .sites:
            Text("Choose History.db (Safari), History (Chromium) or places.sqlite (Firefox). Only the latest page per site appears.").font(.instrument(size: 11))
                .fixedSize(horizontal: false, vertical: true)
            location(section.browserFile, label: "Choose history file", directory: false)
        case .widgets:
            Text("Pin a live widget from a skill panel with ⌘K. The Widget style shows its value and trend.").font(.instrument(size: 11))
        case .skills:
            Text("Ranked by runs recorded locally. Private runs don’t count.").font(.instrument(size: 11))
        default: EmptyView()
        }
    }

    private var window: some View {
        SettingRow(section.id == .events ? "Look ahead" : section.id == .files ? "Modified within" : "Added within") {
            Menu(section.windowDays == 0 ? "Any time" : "\(section.windowDays) day" + (section.windowDays == 1 ? "" : "s")) {
                ForEach(section.id == .events ? [1, 3, 7, 14] : [0, 1, 7, 14, 30], id: \.self) { days in
                    Button(days == 0 ? "Any time" : "\(days) day" + (days == 1 ? "" : "s")) { section.days = days }
                }
            }.fixedSize()
        }
    }

    private func location(_ path: String?, label: String, directory: Bool) -> some View {
        HStack {
            Button(path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? label,
                   systemImage: directory ? "folder" : "globe") {
                let panel = NSOpenPanel()
                panel.canChooseFiles = !directory
                panel.canChooseDirectories = directory
                if !directory {
                    panel.directoryURL = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
                    panel.message = "Select your browser’s history database. Quickly reads it locally when this layout opens."
                }
                if panel.runModal() == .OK, let url = panel.url {
                    if directory { section.folder = url.path } else { section.browserFile = url.path }
                }
            }.lineLimit(1).help(path ?? label)
            if path != nil {
                Button("Clear") {
                    if directory { section.folder = nil } else { section.browserFile = nil }
                }.buttonStyle(ActionStyle(kind: .quiet))
            }
        }
    }

    private func validateSource() {
        check?.cancel()
        problem = nil
        let snapshot = section
        guard snapshot.id == .files || snapshot.id == .sites else { return }
        check = Task {
            do { _ = try await HomeStore.shared.feeds.load(snapshot) }
            catch {
                if !Task.isCancelled { problem = "Couldn’t read this source. Check the location and permissions." }
            }
        }
    }
}

extension LauncherHome.Style {
    var symbol: String {
        switch self {
        case .strip: "ellipsis.rectangle"
        case .grid: "square.grid.3x2"
        case .compact: "list.bullet"
        case .buttons: "rectangle.grid.1x2"
        case .tiles: "square.grid.2x2"
        case .widget: "rectangle.split.2x1"
        case .cards: "rectangle.on.rectangle.angled"
        }
    }
}

/// Use the launcher's own renderer so the sample stays true to the layout.
private struct HomeSample: View {
    let section: LauncherHome.Section

    var body: some View {
        let rows = (0..<min(section.columnCount, section.limit)).map { i in
            let examples: [(String, String, String)]
            switch section.id {
            case .files: examples = [("Design notes.md", "doc.text", "5 minutes ago"), ("Cover.png", "photo", "Yesterday")]
            case .skills, .pinned: examples = [("Tea timer", "timer", "5 runs"), ("Dark mode", "moon", "3 runs")]
            case .widgets: examples = [("Open items", "chart.xyaxis.line", "24"), ("Visitors", "chart.xyaxis.line", "1,280")]
            case .events: examples = [("Design review", "calendar", "10:00 AM"), ("Coffee", "calendar", "1:00 PM")]
            case .sites: examples = [("Developer", "globe", "developer.apple.com"), ("Swift", "globe", "swift.org")]
            default: examples = [("Notes", "note.text", "Running"), ("Music", "music.note", "Running"), ("Photos", "photo", "Running"), ("Mail", "envelope", "Running"), ("Calendar", "calendar", "Running")]
            }
            let example = examples[i % examples.count]
            return LauncherRow(icon: .symbol(example.1), title: example.0, detail: example.2, action: [.skills, .pinned].contains(section.id) ? .skill("sample-\(i)") : .note, home: section)
        }
        let height = HomeGeometry(rows: rows, width: LauncherController.width).height
        SampleView(rows: rows)
            .frame(width: LauncherController.width, height: height)
            .scaleEffect(0.45)
            .frame(width: 306, height: height * 0.45)
            .padding(6).plate()
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    private struct SampleView: NSViewRepresentable {
        let rows: [LauncherRow]
        func makeNSView(context: Context) -> ResultsView { ResultsView() }
        func updateNSView(_ view: ResultsView, context: Context) { view.show(rows, announce: false) }
    }
}
