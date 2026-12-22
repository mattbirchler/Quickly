import AppKit
import QuicklyKit
import SwiftUI

struct HomeSettings: View {
    @Bindable private var home = HomeStore.shared
    @State private var adding = false
    @State private var filter = ""

    private var available: [Pin] {
        SkillsBrowserController.shared.savedSkills.map { Pin(id: "skill:" + $0.id, title: $0.manifest.title, symbol: $0.manifest.isPanel ? "macwindow" : "bolt.fill") }
        + home.apps.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }.map {
            Pin(id: $0.id, title: $0.title, symbol: "app", icon: $0.iconPath)
        }
    }

    private enum Tab: String, Hashable { case sections, pins, rules, hidden }
    @State private var tab = Tab.sections
    @State private var editing: LauncherHome.Source?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                let profile = home.profiles.first { $0.id == home.editingID }
                Menu {
                    Button("Default") { home.editingID = nil }
                    ForEach(home.profiles) { entry in
                        Button(entry.name.isEmpty ? "Untitled" : entry.name) { home.editingID = entry.id }
                    }
                } label: {
                    HStack {
                        Image(systemName: "rectangle.stack")
                        Text(profile.map { $0.name.isEmpty ? "Untitled" : $0.name } ?? "Default").lineLimit(1)
                        Image(systemName: "chevron.down").font(.instrument(size: 11))
                    }
                }.menuStyle(.button).menuIndicator(.hidden).accessibilityLabel("Edit layout")
                Button("New layout", systemImage: "plus") { home.addProfile(); tab = .rules }
                    .help("Start with a copy of this layout")
                Spacer()
                Toggle("Show sections", isOn: $home.editorLayout.enabled)
            }
            ChoiceBar(selection: $tab, items: [("Sections", .sections), ("Pins", .pins), ("Rules", .rules), ("Hidden", .hidden)])
            switch tab {
            case .sections: sections
            case .pins: pins
            case .rules: HomeRules(home: home)
            case .hidden: exclusions
            }
        }
        .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            if let id = editing, let index = home.editorLayout.sections.firstIndex(where: { $0.id == id }) {
                HomeSectionEditor(section: $home.editorLayout.sections[index], close: { editing = nil })
            }
        }
    }

    @ViewBuilder private var sections: some View {
        if home.editorLayout.enabled {
            let enabled = home.editorLayout.sections.filter(\.enabled)
            let disabled = home.editorLayout.sections.filter { !$0.enabled }
            if !enabled.isEmpty {
                VStack(spacing: 0) {
                    ForEach(enabled) { section in
                        if section.id != enabled.first?.id { Divider().opacity(0.6) }
                        sectionRow(section, enabled: enabled)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 2).plate(radius: 12)
            }
            HStack {
                Menu {
                    ForEach(disabled) { entry in
                        Button(entry.id.title) {
                            if let i = home.editorLayout.sections.firstIndex(where: { $0.id == entry.id }) {
                                var entries = home.editorLayout.sections
                                var new = entries.remove(at: i)
                                new.enabled = true
                                entries.append(new)
                                home.editorLayout.sections = entries
                                if new.isFeed { editing = new.id }
                            }
                        }
                    }
                } label: { Label("Add section", systemImage: "plus") }
                .menuStyle(.button).menuIndicator(.hidden).fixedSize().disabled(disabled.isEmpty)
                Spacer()
                Text("Pins take priority. Each item appears once.").font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary)
            }
            Divider()
            SettingRow("App history") {
                ChoiceBar(selection: $home.useMacHistory, items: [("Quickly", false), ("This Mac", true)])
            }
            Text(home.useMacHistory
                 ? "Counts launches on this Mac while Quickly runs, starting with open apps. Switching back clears these local counts."
                 : "Recent and most used come from Quickly. Choose This Mac to count launches from other places too.")
                .font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Search only. Your sections and pins are saved. Pending reviews and running skills still appear when needed.")
                .foregroundStyle(QuicklyStyle.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var pins: some View {
        HStack {
            Text("Pinned widgets").fontWeight(.semibold)
            Spacer()
            Menu("Add Widget", systemImage: "plus") {
                ForEach(SkillsBrowserController.shared.savedSkills.filter(\.supportsWidget), id: \.id) { skill in
                    Button(skill.manifest.title) { SkillWidgets.shared.add(skill, layoutID: home.editingID) }
                }
                Divider()
                Button("New Metric…") { PanelEditor.show(request: "metric") }
            }.fixedSize()
        }
        if let ids = home.editorLayout.widgetIDs, !ids.isEmpty {
            let list = Binding(get: { home.editorLayout.widgetIDs ?? [] }, set: { home.editorLayout.widgetIDs = $0 })
            VStack(spacing: 0) {
                ForEach(ids, id: \.self) { id in
                    let title = SkillWidgets.shared.pins.first { $0.id == id }?.title ?? "Unavailable"
                    HStack(spacing: 8) {
                        orderButtons(id, in: list, title: title)
                        Label(title, systemImage: "chart.xyaxis.line")
                        Spacer()
                        Button("Edit…") { SkillWidgets.shared.open(id, editing: true) }
                            .accessibilityLabel("Edit widget " + title)
                        icon("minus.circle", "Unpin " + title) { SkillWidgets.shared.unpin(id, editing: true) }
                    }.padding(.vertical, 6)
                }
            }.padding(.horizontal, 10).padding(.vertical, 3).plate(radius: 12)
        } else {
            Text("Choose a panel that publishes a summary. You can check the view before pinning it.")
                .foregroundStyle(QuicklyStyle.secondary).font(.instrument(size: 12))
        }
        HStack {
            Text("Pinned items").fontWeight(.semibold)
            Spacer()
            Button("Add", systemImage: "plus") { filter = ""; adding = true }
                .popover(isPresented: $adding, arrowEdge: .bottom) { picker }
        }
        if home.editorLayout.pins.isEmpty {
            Text("Select an app or skill in Quickly and press ⌘P to pin it here.")
                .foregroundStyle(QuicklyStyle.secondary).font(.instrument(size: 12))
        } else {
            let items = available
            VStack(spacing: 0) {
                ForEach(home.editorLayout.pins, id: \.self) { key in
                    let pin = items.first { $0.id == key } ?? Pin(id: key, title: "Unavailable · " + key, symbol: "questionmark")
                    HStack(spacing: 8) {
                        orderButtons(key, in: $home.editorLayout.pins, title: pin.title)
                        pin
                        Spacer()
                        if home.hidden.contains(key) { Text("Hidden").font(.instrument(size: 11)) }
                        icon("minus.circle", "Unpin " + pin.title) { home.editorLayout.togglePin(key) }
                    }.padding(.vertical, 6)
                }
            }.padding(.horizontal, 10).padding(.vertical, 3).plate(radius: 12)
        }
    }

    private func sectionRow(_ section: LauncherHome.Section, enabled: [LauncherHome.Section]) -> some View {
        let index = enabled.firstIndex(of: section) ?? 0
        let title = section.id.title
        return HStack(spacing: 6) {
            icon("chevron.up", "Move " + title + " up") { move(section, next: enabled[index - 1]) }.disabled(index == 0)
            icon("chevron.down", "Move " + title + " down") { move(section, next: enabled[index + 1]) }.disabled(index + 1 >= enabled.count)
            Button { editing = section.id } label: {
                HStack(spacing: 8) {
                    Text(title).fontWeight(.medium)
                    Spacer()
                    if let warning = warning(section) {
                        Image(systemName: "exclamationmark.circle").help(warning)
                    }
                    Image(systemName: section.presentation.symbol)
                    Text(section.presentation.rawValue).frame(width: 78, alignment: .leading)
                    Image(systemName: "slider.horizontal.3")
                }.contentShape(Rectangle())
            }.buttonStyle(ActionStyle(kind: .row)).help("Customize " + title)
            icon("minus.circle", "Remove " + title) {
                if let i = home.editorLayout.sections.firstIndex(of: section) {
                    home.editorLayout.sections[i].enabled = false
                }
            }
        }.frame(height: 43)
    }

    private func warning(_ section: LauncherHome.Section) -> String? {
        if section.id == .sites && section.browserFile == nil { return "Choose a browser history file" }
        if section.id == .files && section.folder == nil { return "Choose a folder" }
        return home.editingID == home.activeID ? home.failures[section.id] : nil
    }

    private func move(_ entry: LauncherHome.Section, next: LauncherHome.Section) {
        guard let i = home.editorLayout.sections.firstIndex(of: entry),
              let j = home.editorLayout.sections.firstIndex(of: next) else { return }
        home.editorLayout.sections.swapAt(i, j)
    }

    @ViewBuilder private var exclusions: some View {
        Text("Hidden across all layouts. You can still find these items by typing. Right-click any app, skill or file to hide it from Home.")
            .foregroundStyle(QuicklyStyle.secondary).fixedSize(horizontal: false, vertical: true)
        Button("Hide app or file…", systemImage: "eye.slash") {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = true
            if panel.runModal() == .OK {
                for url in panel.urls {
                    if url.pathExtension == "app" {
                        // Xcode and Xcode-beta share a bundle ID, so look for the file first.
                        let known = home.apps.first { $0.url.path == url.path }?.id
                        home.hidden.insert(known ?? "app:" + (Bundle(url: url)?.bundleIdentifier ?? url.path))
                    } else { home.hidden.insert("file:" + url.path) }
                }
            }
        }
        let items = available
        ForEach(home.hidden.sorted(), id: \.self) { key in
            HStack {
                if let item = items.first(where: { $0.id == key }) { item }
                else { Text(String(key.dropFirst(5))).lineLimit(1).truncationMode(.middle) }
                Spacer()
                Button("Show") { home.hidden.remove(key) }
            }
        }
    }

    private func orderButtons<T: Equatable>(_ item: T, in binding: Binding<[T]>, title: String) -> some View {
        let items = binding.wrappedValue
        let index = items.firstIndex(of: item) ?? 0
        return HStack(spacing: 0) {
            icon("chevron.up", "Move " + title + " up") { binding.wrappedValue.swapAt(index, index - 1) }
                .disabled(index == 0)
            icon("chevron.down", "Move " + title + " down") { binding.wrappedValue.swapAt(index, index + 1) }
                .disabled(index + 1 >= items.count)
        }
    }

    private func icon(_ symbol: String, _ title: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.instrument(size: 11, weight: .semibold))
                .frame(width: 24, height: 23)
                .foregroundStyle(selected ? QuicklyStyle.canvas : QuicklyStyle.secondary)
                .background(selected ? QuicklyStyle.accent : .clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var picker: some View {
        let matches = available.filter { filter.isEmpty || $0.title.localizedCaseInsensitiveContains(filter) }
        return VStack(alignment: .leading, spacing: 9) {
            TextField("Find a skill or app", text: $filter).inputStyle()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(["skill:", "app:"], id: \.self) { prefix in
                        let options = matches.filter { $0.id.hasPrefix(prefix) }
                        if !options.isEmpty {
                            Text(prefix == "skill:" ? "Skills" : "Apps")
                                .foregroundStyle(QuicklyStyle.secondary).font(.instrument(size: 11)).padding(.leading, 10).padding(.top, 5)
                            ForEach(options) { pin in
                                let pinned = home.editorLayout.pins.contains(pin.id)
                                Button { home.hidden.remove(pin.id); home.editorLayout.togglePin(pin.id) } label: {
                                    HStack {
                                        pin
                                        Spacer()
                                        Image(systemName: pinned ? "checkmark" : "plus")
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(ActionStyle(kind: .row))
                                .accessibilityValue(pinned ? "Pinned" : "Unpinned")
                            }
                        }
                    }
                    if matches.isEmpty { Text("No matching apps or skills").padding() }
                }
            }
            HStack {
                Text("\(home.editorLayout.pins.count) pinned").font(.instrument(size: 11))
                Spacer()
                Button("Done") { adding = false }.buttonStyle(ActionStyle(kind: .primary))
            }
        }
        .padding(14).frame(width: 320, height: 370).quicklyWindow()
    }

    private struct Pin: View, Identifiable {
        let id: String
        let title: String
        let symbol: String
        var icon: String?
        var body: some View {
            HStack(spacing: 8) {
                if let icon, let image = IconCache.shared.image(for: icon) {
                    Image(decorative: image, scale: 2).resizable().frame(width: 21, height: 21)
                } else {
                    Image(systemName: symbol).frame(width: 21, height: 21)
                }
                Text(title).lineLimit(1)
            }
        }
    }
}
