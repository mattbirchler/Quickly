import QuicklyKit
import SwiftUI

/// Saved text, found in the launcher by name or keyword and pasted into the app in front.
struct SnippetSettings: View {
    @Bindable private var store = SnippetStore.shared
    @State private var editing: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Snippets").font(.instrument(size: 13, weight: .semibold)).padding(.leading, 2)
            VStack(alignment: .leading, spacing: 11) {
                ForEach($store.list) { $snippet in
                    row($snippet)
                    Divider()
                }
                HStack {
                    Button("Add Snippet") { editing = store.add(name: "New snippet", text: "") }
                    Spacer()
                }
                Text("Type a snippet’s name or keyword in the launcher and press Return to paste it where you were typing. "
                     + Snippet.placeholders.map { "\($0.word) becomes \($0.meaning)" }.joined(separator: ", ") + ".")
                    .font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
                    .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }.groupPanel()
        }
    }

    @ViewBuilder private func row(_ snippet: Binding<Snippet>) -> some View {
        let item = snippet.wrappedValue
        HStack(spacing: 9) {
            Image(systemName: "text.quote").frame(width: 18)
            Text(item.name).lineLimit(1)
            if !item.keyword.isEmpty {
                Text(item.keyword).font(.system(size: 11, weight: .medium, design: .monospaced)).padding(.horizontal, 6).padding(.vertical, 2).plate(radius: 5)
            }
            Text(item.summary).font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary).lineLimit(1)
            Spacer(minLength: 2)
            Button(editing == item.id ? "Done" : "Edit") { editing = editing == item.id ? nil : item.id }
        }
        .accessibilityElement(children: .contain)
        if editing == item.id {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    TextField("Name", text: snippet.name).inputStyle()
                    TextField("Keyword", text: snippet.keyword, prompt: Text("Keyword (optional)")).inputStyle().frame(width: 170)
                }
                TextEditor(text: snippet.text)
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 90, maxHeight: 180)
                    .padding(6).plate(radius: 7)
                    .accessibilityLabel("Text of \(item.name)")
                HStack {
                    if let problem = item.problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").font(.instrument(size: 12, weight: .medium))
                    }
                    Spacer()
                    Button("Remove") { store.list.removeAll { $0.id == item.id }; editing = nil }
                }
            }.padding(.leading, 27)
        }
    }
}
