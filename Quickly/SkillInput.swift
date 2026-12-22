import AppKit
import ImageIO
import QuicklyKit
import SwiftUI
import UniformTypeIdentifiers

/// A source is read only from a user's button press on the review card. The
/// one exception is selected text, which the launcher reads as it opens (see
/// TextSelection) and which is shown on the card before a skill gets it.
/// Never copy a selection using simulated keystrokes or replace the clipboard.
enum MacInput {
    struct Failure: LocalizedError {
        var reason: String
        var errorDescription: String? { reason }
        init(_ reason: String) { self.reason = reason }
    }

    static func read(_ source: SkillContext, for field: SkillParameter, app: NSRunningApplication?) throws -> String {
        switch source {
        case .clipboard:
            guard let text = NSPasteboard.general.string(forType: .string) else { throw Failure("Copy some text first.") }
            return text
        case .frontApp:
            guard let id = app?.bundleIdentifier, app?.isTerminated == false else { throw Failure("Open Quickly over the app you want to use.") }
            return id
        case .selection:
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            guard AXIsProcessTrustedWithOptions(options) else { throw Failure("Allow Quickly in System Settings → Privacy & Security → Accessibility, then try again.") }
            guard let app, !app.isTerminated else { throw Failure("Open Quickly over the selected text.") }
            let target = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(target, 1.5)
            var focus: CFTypeRef?
            var selection: CFTypeRef?
            guard AXUIElementCopyAttributeValue(target, kAXFocusedUIElementAttribute as CFString, &focus) == .success,
                  let focus, CFGetTypeID(focus) == AXUIElementGetTypeID(),
                  AXUIElementCopyAttributeValue(focus as! AXUIElement, kAXSelectedTextAttribute as CFString, &selection) == .success,
                  let text = selection as? String, !text.isEmpty else {
                throw Failure("No readable selection in this app. Try copying the text and using Clipboard text.")
            }
            return text
        case .finder:
            let result = try appleEvent("""
                tell application "Finder"
                    set paths to {}
                    set chosen to selection as alias list
                    if (count of chosen) > 100 then return {}
                    repeat with itemRef in chosen
                        set end of paths to POSIX path of (itemRef as alias)
                    end repeat
                    return paths
                end tell
                """)
            guard (1...100).contains(result.numberOfItems) else { throw Failure("Select between 1 and 100 items in Finder.") }
            let paths = (1...result.numberOfItems).compactMap { result.atIndex($0)?.stringValue }
            guard paths.count == result.numberOfItems else { throw Failure("Finder couldn’t read every selected path.") }
            if field.control == .files { return SkillParameter.encodeList(paths) }
            guard paths.count == 1 else { throw Failure("Choose just one item in Finder.") }
            return paths[0]
        case .browserURL:
            guard let id = app?.bundleIdentifier, app?.isTerminated == false else { throw Failure("Open Quickly over a browser window.") }
            let expression: String
            switch id {
            case "com.apple.Safari", "com.apple.SafariTechnologyPreview": expression = "URL of front document"
            case "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser", "com.vivaldi.Vivaldi":
                expression = "URL of active tab of front window"
            default: throw Failure("Open Quickly over Safari or a supported Chromium browser, or paste the URL.")
            }
            let result = try appleEvent("tell application id \"\(id)\" to return \(expression)")
            guard let value = result.stringValue, let url = URL(string: value), ["http", "https"].contains(url.scheme) else {
                throw Failure("Open a webpage first.")
            }
            return value
        }
    }

    private static func appleEvent(_ source: String) throws -> NSAppleEventDescriptor {
        var error: NSDictionary?
        let script = NSAppleScript(source: "with timeout of 5 seconds\n" + source + "\nend timeout")
        guard let result = script?.executeAndReturnError(&error), error == nil else {
            throw Failure("Couldn’t read the selection or tab. Check Automation access in System Settings and try again.")
        }
        return result
    }
}

struct SkillInput: View {
    let field: SkillParameter
    @Bindable var model: ReviewModel
    let focus: FocusState<String?>.Binding
    @Binding var text: String
    @State private var issue: String?
    @State private var expanded = false

    private var items: [String] { SkillParameter.list(text) ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                editor
                if !field.sources.isEmpty && !model.isImport { sources }
            }
            if let choices = field.suggestions, !choices.isEmpty, field.control != .color {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 5) { suggestions(choices) }.fixedSize()
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90))]) { suggestions(choices) }
                }
            }
            if let issue = issue ?? model.inputIssues[field.name] {
                Text(issue).font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if field.control == .files || field.type == .file && field.previewName != nil {
                fileList
            }
        }
        .onChange(of: text) { issue = nil; model.inputIssues[field.name] = nil }
    }

    @ViewBuilder private var editor: some View {
        switch field.control {
        case .slider:
            let low = field.min ?? 0, high = field.max ?? 100
            let binding = Binding<Double>(get: {
                guard let number = Double(text), number.isFinite else { return low }
                return min(high, max(low, number))
            }, set: {
                let value = field.type == .integer ? $0.rounded() : ($0 * 1000).rounded() / 1000
                text = SkillValue.number(min(high, max(low, value))).text
            })
            Slider(value: binding, in: low...high).accessibilityLabel(field.displayLabel)
            input.frame(width: 74).monospacedDigit()
        case .date, .time:
            let formatter = field.dateFormatter
            let date = Binding<Date>(get: { formatter.date(from: text) ?? Date() }, set: { text = formatter.string(from: $0) })
            if text.isEmpty {
                Button(field.control == .time ? "Set time…" : "Set date…") { date.wrappedValue = Date() }
            } else {
                DatePicker(field.displayLabel, selection: date, displayedComponents: field.control == .date ? .date : .hourAndMinute)
                    .labelsHidden().fixedSize()
                if field.default == nil {
                    Button("Clear") { text = "" }.buttonStyle(ActionStyle(kind: .quiet))
                } else {
                    Button("Reset") { text = field.default?.text ?? "" }.buttonStyle(ActionStyle(kind: .quiet))
                }
            }
        case .color:
            ColorPicker(field.displayLabel, selection: Binding(get: { color(text) }, set: {
                if let value = ThemeColor($0) { text = value.hex }
            }), supportsOpacity: false).labelsHidden()
            input.frame(width: 94).monospaced()
            if let choices = field.suggestions {
                HStack(spacing: 4) { suggestions(choices) }.padding(.leading, 5)
            }
        case .multiple:
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 122), alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(field.values ?? [], id: \.self) { value in
                    let selected = items.contains(value)
                    Button {
                        update(selected ? items.filter { $0 != value } : items + [value])
                    } label: {
                        Label(field.labels?[value] ?? value, systemImage: selected ? "checkmark.square.fill" : "square")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityValue(selected ? "Selected" : "Unselected")
                }
            }
        case .files:
            Button("Choose files…", systemImage: "folder", action: browse)
            if !text.isEmpty { Button("Clear") { text = "" }.buttonStyle(ActionStyle(kind: .quiet)) }
        case nil:
            switch field.type {
            case .integer, .number: input.frame(width: 90).monospacedDigit()
            case .file, .folder, .app:
                input
                Button("Choose…", action: browse)
            default: input
            }
        }
    }

    private var input: some View {
        TextField(field.default.map(field.describe) ?? (field.type == .duration ? "40 minutes" : ""), text: $text, axis: .vertical)
            .lineLimit(1...5).inputStyle().focused(focus, equals: field.name).accessibilityLabel(field.displayLabel)
    }

    private func color(_ hex: String) -> Color {
        guard hex.hasPrefix("#"), let rgb = UInt32(hex.dropFirst(), radix: 16) else { return QuicklyStyle.accent }
        return ThemeColor(rgb).color
    }

    private func suggestions(_ choices: [SkillValue]) -> some View {
        ForEach(choices, id: \.text) { choice in
            let title = field.describe((try? field.check(choice).get()) ?? choice)
            if field.control == .color {
                Button { text = title } label: {
                    Circle().fill(color(title)).frame(width: 22, height: 22)
                        .overlay(Circle().strokeBorder(QuicklyStyle.line))
                        .padding(2).overlay(Circle().stroke(text == title ? QuicklyStyle.ink : Color.clear, lineWidth: 1.5))
                }.buttonStyle(.plain).accessibilityLabel(title).help(title)
            } else {
                Button(title) { text = title }
            }
        }
    }

    @ViewBuilder private var sources: some View {
        if let source = field.context ?? (field.sources.count == 1 ? field.sources.first : nil) {
            Button(source.title, systemImage: "arrow.down.left") { load(source) }
                .fixedSize().help("Fill from " + source.title)
        } else {
            Menu {
                ForEach(field.sources, id: \.rawValue) { source in
                    Button(source.title) { load(source) }
                }
            } label: { Image(systemName: "text.badge.plus") }
            .menuStyle(.button).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Insert from Mac").help("Insert from Mac")
        }
    }

    private func load(_ source: SkillContext) {
        do {
            let value = try MacInput.read(source, for: field, app: model.sourceApp)
            try accept(value)
        } catch { issue = error.localizedDescription }
    }

    private func accept(_ value: String) throws {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw MacInput.Failure("No value found.") }
        switch field.check(.string(value)) {
        case .failure(let problem): throw MacInput.Failure(field.displayLabel + " " + problem.message + ".")
        case .success(let checked):
            model.privateInputs.insert(field.name)
            text = checked.text
            issue = nil
        }
    }

    private func browse() {
        let panel = NSOpenPanel()
        panel.level = .floating
        panel.canChooseDirectories = field.type == .folder
        panel.canChooseFiles = !panel.canChooseDirectories
        panel.allowsMultipleSelection = field.control == .files
        if field.type == .app {
            panel.allowedContentTypes = [.applicationBundle]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if field.type == .app {
                guard let id = Bundle(url: url)?.bundleIdentifier else { throw MacInput.Failure("Choose an application with a bundle identifier.") }
                try accept(id)
            } else {
                try accept(field.control == .files ? SkillParameter.encodeList(panel.urls.map(\.path)) : url.path)
            }
        } catch { issue = error.localizedDescription }
    }

    private func update(_ values: [String]) { text = values.isEmpty ? "" : SkillParameter.encodeList(values) }

    @ViewBuilder private var fileList: some View {
        let paths = field.control == .files ? items : text.isEmpty ? [] : [text]
        ForEach(Array(paths.prefix(expanded ? 100 : 4).enumerated()), id: \.offset) { index, path in
            let url = URL(fileURLWithPath: path)
            HStack(spacing: 7) {
                if model.privateInputs.contains(field.name) { SelectedFileIcon(url: url) }
                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle).help(path)
                if let preview = field.preview(for: url, index: index, fields: model.visibleTexts) {
                    Image(systemName: "arrow.right").foregroundStyle(QuicklyStyle.secondary)
                    Text(preview).lineLimit(1).truncationMode(.middle).help(preview)
                }
                Spacer(minLength: 0)
                if field.control == .files {
                    Button { update(paths.filter { $0 != path }) } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.plain).accessibilityLabel("Remove " + url.lastPathComponent)
                }
            }.font(.instrument(size: 11))
        }
        if paths.count > 4 {
            Button(expanded ? "Show fewer" : "Show all \(paths.count) files") { expanded.toggle() }
                .buttonStyle(ActionStyle(kind: .quiet))
        }
    }
}

private struct SelectedFileIcon: View {
    let url: URL
    @State private var thumbnail: CGImage?
    @State private var size = ""

    var body: some View {
        HStack(spacing: 5) {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 2).resizable().scaledToFit().frame(width: 30, height: 30).clipShape(.rect(cornerRadius: 4))
                Text(size).foregroundStyle(QuicklyStyle.secondary).monospacedDigit()
            } else { Image(systemName: "doc") }
        }
        .task(id: url) {
            thumbnail = nil
            let result = await Self.load(url)
            guard !Task.isCancelled else { return }
            thumbnail = result?.0
            size = result?.1 ?? ""
        }
    }

    @concurrent private static func load(_ url: URL) async -> (CGImage, String)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 60,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { return nil }
        return (thumb, "\(width) × \(height)")
    }
}
