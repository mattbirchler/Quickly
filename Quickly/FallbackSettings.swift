import QuicklyKit
import SwiftUI

/// The places a query can go when nothing on this Mac matches it, in the
/// order they appear in the launcher.
struct FallbackSettings: View {
    @Bindable private var store = FallbackStore.shared
    @State private var editing: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Web searches and quicklinks").font(.instrument(size: 13, weight: .semibold)).padding(.leading, 2)
            VStack(alignment: .leading, spacing: 11) {
                ForEach($store.list) { $fallback in
                    row($fallback)
                    Divider()
                }
                HStack {
                    Button("Add Web Search") {
                        let new = Fallback(title: "New search", template: "https://example.com/search?q={query}")
                        store.list.append(new)
                        editing = new.id
                    }
                    Button("Add Quicklink") {
                        let new = Fallback(title: "New link", template: "https://")
                        store.list.append(new)
                        editing = new.id
                    }
                    Button("Restore Defaults") { store.reset(); editing = nil }
                    Spacer()
                }
                Text("Searches appear in this order when no app, skill or file matches, followed by Ask Claude. Type a keyword first to go straight there: “g mechanical keyboards”. A quicklink has no {query} in its address. It can be a page, a folder or an app’s own link, and you find it by its name or keyword like an app.")
                    .font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
                    .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }.groupPanel()
        }
    }

    @ViewBuilder private func row(_ fallback: Binding<Fallback>) -> some View {
        let item = fallback.wrappedValue
        let index = store.list.firstIndex { $0.id == item.id } ?? 0
        HStack(spacing: 9) {
            Image(systemName: item.kind == .spotlight ? "magnifyingglass" : item.isQuicklink ? "link" : "globe").frame(width: 18)
            Text(item.title).lineLimit(1)
            if !item.keyword.isEmpty {
                Text(item.keyword).font(.system(size: 11, weight: .medium, design: .monospaced)).padding(.horizontal, 6).padding(.vertical, 2).plate(radius: 5)
            }
            Spacer(minLength: 2)
            Button { store.list.swapAt(index, index - 1) } label: { Image(systemName: "chevron.up") }
                .buttonStyle(ActionStyle(kind: .quiet)).disabled(index == 0).accessibilityLabel("Move \(item.title) up")
            Button { store.list.swapAt(index, index + 1) } label: { Image(systemName: "chevron.down") }
                .buttonStyle(ActionStyle(kind: .quiet)).disabled(index >= store.list.count - 1).accessibilityLabel("Move \(item.title) down")
            if item.kind == .web {
                Button(editing == item.id ? "Done" : "Edit") { editing = editing == item.id ? nil : item.id }
            }
            Toggle(isOn: fallback.enabled) { EmptyView() }.accessibilityLabel("Show \(item.title)")
        }
        .accessibilityElement(children: .contain)
        if editing == item.id, item.kind == .web {
            VStack(alignment: .leading, spacing: 7) {
                TextField("Name", text: fallback.title).inputStyle()
                TextField("Address", text: fallback.template, prompt: Text(item.isQuicklink ? "https://example.com, ~/Projects or things:///add" : "https://example.com/search?q={query}")).inputStyle()
                    .font(.system(size: 12, design: .monospaced))
                HStack {
                    TextField("Keyword", text: fallback.keyword, prompt: Text("Keyword (optional)")).inputStyle().frame(width: 170)
                    Spacer()
                    Button("Remove") { store.list.removeAll { $0.id == item.id }; editing = nil }
                }
                if let problem = item.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").font(.instrument(size: 12, weight: .medium))
                }
            }.padding(.leading, 27)
        }
    }
}
