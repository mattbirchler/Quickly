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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingRow("When Quickly opens") {
                ChoiceBar(selection: $home.layout.enabled, items: [("Search only", false), ("Show sections", true)])
            }
            if home.layout.enabled {
                VStack(spacing: 0) {
                    ForEach(home.layout.sections) { section in
                        if section.id != home.layout.sections.first?.id { Divider().opacity(0.6) }
                        sectionRow(section)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 2).plate(radius: 12)
                SettingRow("App history") {
                    ChoiceBar(selection: $home.useMacHistory, items: [("Quickly", false), ("This Mac", true)])
                }
                Text(home.useMacHistory
                     ? "Counts launches on this Mac while Quickly runs, starting with open apps. Switching back clears these local counts."
                     : "Recent and most used come from Quickly. Choose This Mac to count launches from other places too. Earlier sections get first pick of each app.")
                    .font(.caption).foregroundStyle(QuicklyStyle.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Your sections and pins are saved. Pending reviews and running skills still appear when needed.")
                    .foregroundStyle(QuicklyStyle.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("Pinned items").fontWeight(.semibold)
                Spacer()
                Button("Add", systemImage: "plus") { filter = ""; adding = true }
                    .popover(isPresented: $adding, arrowEdge: .bottom) { picker }
            }
            if home.layout.pins.isEmpty {
                Text("Select an app or skill in Quickly and press ⌘P to pin it here.")
                    .foregroundStyle(QuicklyStyle.secondary).font(.system(size: 12))
            } else {
                let items = available
                VStack(spacing: 0) {
                    ForEach(home.layout.pins, id: \.self) { key in
                        let pin = items.first { $0.id == key } ?? Pin(id: key, title: "Unavailable · " + key, symbol: "questionmark")
                        HStack(spacing: 8) {
                            orderButtons(key, in: $home.layout.pins, title: pin.title)
                            pin
                            Spacer()
                            icon("minus.circle", "Unpin " + pin.title) { home.layout.togglePin(key) }
                        }
                        .padding(.vertical, 6)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 3).plate(radius: 12)
            }
        }
    }

    private func sectionRow(_ section: LauncherHome.Section) -> some View {
        let index = home.layout.sections.firstIndex { $0.id == section.id } ?? 0
        let title = section.id.title
        let setting = $home.layout.sections[index]
        return HStack(spacing: 8) {
            orderButtons(section, in: $home.layout.sections, title: title)
            Text(title).fontWeight(.medium)
                .help(section.id == .installed ? "Newest additions to /Applications and ~/Applications" : title)
            Spacer(minLength: 0)
            if section.enabled {
                if section.id != .pinned {
                    HStack(spacing: 1) {
                        icon("minus", "Show fewer in " + title) { setting.limit.wrappedValue -= 1 }
                            .disabled(section.limit <= 1)
                        Text("\(section.limit)").monospacedDigit().frame(width: 16)
                        icon("plus", "Show more in " + title) { setting.limit.wrappedValue += 1 }
                            .disabled(section.limit >= 6)
                    }
                    .plate(radius: 6)
                }
                HStack(spacing: 0) {
                    icon("square.grid.2x2", title + " as a grid", selected: !section.list) { setting.list.wrappedValue = false }
                    icon("list.bullet", title + " as a list", selected: section.list) { setting.list.wrappedValue = true }
                }
                .padding(2).plate(radius: 7)
            }
            Toggle(isOn: setting.enabled) { EmptyView() }
                .accessibilityLabel("Show " + title)
        }
        .frame(height: 45)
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
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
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
                                .foregroundStyle(QuicklyStyle.secondary).font(.caption).padding(.leading, 10).padding(.top, 5)
                            ForEach(options) { pin in
                                let pinned = home.layout.pins.contains(pin.id)
                                Button { home.layout.togglePin(pin.id) } label: {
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
                Text("\(home.layout.pins.count) pinned").font(.caption)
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
