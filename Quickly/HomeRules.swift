import AppKit
import QuicklyKit
import SwiftUI
import UniformTypeIdentifiers

struct HomeRules: View {
    @Bindable var home: HomeStore
    @State private var deleting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let index = home.profiles.firstIndex(where: { $0.id == home.editingID }) {
                let profile = home.profiles[index]
                let binding = Binding<HomeProfile>(get: {
                    home.profiles.first { $0.id == profile.id } ?? profile
                }, set: { value in
                    if let position = home.profiles.firstIndex(where: { $0.id == profile.id }) {
                        home.profiles[position] = value
                    }
                })
                HStack {
                    TextField("Layout name", text: binding.name).inputStyle()
                    Toggle("Enabled", isOn: binding.enabled)
                }
                VStack(alignment: .leading, spacing: 11) {
                    Text("Use when all conditions match").fontWeight(.semibold)
                    SettingRow("Active app") {
                        if let app = profile.application {
                            Text(home.apps.first { $0.bundleID == app }?.title ?? app).lineLimit(1)
                            Button("Clear") { binding.application.wrappedValue = nil }
                        }
                        Button("Choose…") {
                            let panel = NSOpenPanel()
                            panel.allowedContentTypes = [.applicationBundle]
                            panel.directoryURL = URL(fileURLWithPath: "/Applications")
                            guard panel.runModal() == .OK, let url = panel.url,
                                  let id = Bundle(url: url)?.bundleIdentifier else { return }
                            binding.application.wrappedValue = id
                        }
                    }
                    Divider()
                    SettingRow("Connected display") {
                        let screens = HomeStore.displays
                        let label = profile.display.map { id in
                            id == "external" ? "Any external display" : screens.first { $0.id == id }?.title ?? "Disconnected display"
                        } ?? "Any setup"
                        Menu(label) {
                            Button("Any setup") { binding.display.wrappedValue = nil }
                            Button("Any external display") { binding.display.wrappedValue = "external" }
                            ForEach(screens.filter { $0.id != "external" }, id: \.id) { screen in
                                Button(screen.title) { binding.display.wrappedValue = screen.id }
                            }
                        }.fixedSize()
                    }
                    Divider()
                    SettingRow("Time of day") {
                        if profile.hours != nil {
                            DatePicker("From", selection: time(binding.hours, \.start), displayedComponents: .hourAndMinute).labelsHidden()
                            Text("to")
                            DatePicker("Until", selection: time(binding.hours, \.end), displayedComponents: .hourAndMinute).labelsHidden()
                            Button("Clear") { binding.hours.wrappedValue = nil }
                        } else {
                            Button("Set hours") { binding.hours.wrappedValue = .init() }
                        }
                    }
                }.groupPanel()
                Text("For a Focus, choose this layout in System Settings → Focus → Focus Filters → Quickly. A Focus filter takes priority. With no conditions, only a Focus can activate this layout.")
                    .font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Delete layout…", role: .destructive) { deleting = true }
                    .alert("Delete this layout?", isPresented: $deleting) {
                        Button("Cancel", role: .cancel) {}
                        Button("Delete", role: .destructive) { home.profiles.removeAll { $0.id == profile.id } }
                    }
            }
            Text("Layout priority").fontWeight(.semibold)
            Text("Quickly checks layouts in order when it opens. Default applies when none match.")
                .font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(home.profiles) { profile in
                let index = home.profiles.firstIndex { $0.id == profile.id } ?? 0
                HStack {
                    Button(profile.name.isEmpty ? "Untitled" : profile.name) { home.editingID = profile.id }
                    if !profile.enabled { Text("Off").font(.instrument(size: 11)) }
                    Spacer()
                    Button("Move up", systemImage: "chevron.up") { home.profiles.swapAt(index, index - 1) }
                        .labelStyle(.iconOnly).disabled(index == 0)
                    Button("Move down", systemImage: "chevron.down") { home.profiles.swapAt(index, index + 1) }
                        .labelStyle(.iconOnly).disabled(index + 1 == home.profiles.count)
                }
            }
            if home.profiles.isEmpty { Button("Create a layout", systemImage: "plus") { home.addProfile() } }
        }
    }

    private func time(_ hours: Binding<HomeProfile.Hours?>, _ key: WritableKeyPath<HomeProfile.Hours, Int>) -> Binding<Date> {
        Binding {
            let minutes = hours.wrappedValue?[keyPath: key] ?? 0
            return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        } set: { value in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: value)
            hours.wrappedValue?[keyPath: key] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}
