import QuicklyKit
import SwiftUI

struct ThemeSettings: View {
    @Bindable var editor: ThemeEditor
    @State private var editing = false
    @State private var confirmingRemoval = false
    @State private var dark = false
    @Environment(\.colorScheme) private var scheme

    private var library: ThemeLibrary { editor.store.library }
    private var changed: Bool { editor.draft != library.active }
    private var palette: Binding<ThemePalette> { dark ? $editor.draft.dark : $editor.draft.light }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                TextField("Try “a misty forest with rounded type”", text: $editor.prompt)
                    .accessibilityLabel("Describe your theme")
                    .inputStyle()
                    .onSubmit { editor.design() }
                    .disabled(editor.designing)
                if editor.designing {
                    ProgressView().controlSize(.small)
                    Button("Dismiss") { editor.cancel() }.help("Ignore the design when Claude finishes")
                } else {
                    let local = library.named(editor.prompt.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
                    Button(local ? "Preview" : "Design with Claude") { editor.design() }
                        .disabled(editor.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if let failure = editor.failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.instrument(size: 12, weight: .medium)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                ThemeSample(theme: editor.draft, dark: false)
                ThemeSample(theme: editor.draft, dark: true)
            }
            HStack(spacing: 6) {
                picker
                if changed {
                    Text("Preview").font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary)
                }
                Spacer(minLength: 2)
                if changed {
                    Button("Discard") { editor.choose(library.active) }
                    Button("Apply") { editor.apply() }
                        .buttonStyle(ActionStyle(kind: .primary))
                        .disabled(!editor.draft.validName || editor.designing)
                } else {
                    if let previous = library.previous {
                        Button("Undo") { editor.choose(previous); editor.apply() }
                            .help("Switch back to " + previous.name)
                    }
                    if library.active != .silver {
                        Button("Reset") { editor.choose(.silver); editor.apply() }
                            .help("Restore Silver")
                    }
                }
            }
            Divider()
            Button {
                editing.toggle()
            } label: {
                HStack {
                    Image(systemName: "slider.horizontal.3")
                    Text("Customize colors and launcher").fontWeight(.medium)
                    Spacer()
                    Image(systemName: editing ? "chevron.up" : "chevron.down").font(.instrument(size: 11))
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if editing { controls.disabled(editor.designing) }
            Text("In Quickly, type “theme” followed by a description. Claude receives the description and draft theme. Presets and manual edits work offline.")
                .font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { dark = scheme == .dark }
    }

    private var picker: some View {
        Menu {
            Section("Built-in themes") {
                ForEach(QuicklyTheme.presets, id: \.name) { theme in option(theme) }
            }
            if !library.saved.isEmpty {
                Section("Saved themes") {
                    ForEach(library.saved, id: \.name) { theme in option(theme) }
                }
            }
        } label: {
            HStack {
                Text(editor.draft.name.isEmpty ? "Untitled" : editor.draft.name).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.instrument(size: 11)).accessibilityHidden(true)
            }
        }
        .menuStyle(.button).menuIndicator(.hidden)
        .accessibilityLabel("Choose theme")
        .accessibilityValue(editor.draft.name)
    }

    private func option(_ theme: QuicklyTheme) -> some View {
        Button { editor.choose(theme) } label: {
            if library.active == theme { Label(theme.name, systemImage: "checkmark") }
            else { Text(theme.name) }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingRow("Theme name") {
                TextField("Theme name", text: $editor.draft.name)
                    .inputStyle().frame(maxWidth: 220)
            }
            if !editor.draft.validName {
                Text("Use a name between 1 and 40 characters.").font(.instrument(size: 11))
            }
            SettingRow("Colors") {
                ChoiceBar(selection: $dark, items: [("Light", false), ("Dark", true)])
            }
            HStack {
                swatch("Background", palette.background)
                Spacer()
                swatch("Text", palette.text)
                Spacer()
                swatch("Accent", palette.accent)
            }
            let colors = palette.wrappedValue
            let rendered = colors.resolved(dark: dark)
            if rendered.background != colors.background || rendered.text != colors.text || rendered.accent != colors.accent {
                Label("Quickly adjusted the preview for contrast. Apply uses the same colors.", systemImage: "eye")
                    .font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary)
            }
            Divider()
            SettingRow("Launcher type") {
                ChoiceBar(selection: $editor.draft.font, items: QuicklyTheme.Typeface.allCases.map { ($0 == .instrument ? "Instrument Sans" : $0.rawValue.capitalized, $0) })
            }
            SettingRow("Corners") {
                ChoiceBar(selection: $editor.draft.corners, items: QuicklyTheme.Corners.allCases.map { ($0.rawValue.capitalized, $0) })
            }
            if changed, library.saved.contains(editor.draft) {
                Button("Delete Saved Theme…", role: .destructive) { confirmingRemoval = true }
                    .confirmationDialog("Delete “\(editor.draft.name)”?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
                        Button("Delete Theme", role: .destructive) {
                            editor.store.remove(editor.draft)
                            editor.choose(library.active)
                        }
                    }
            }
        }.groupPanel()
    }

    private func swatch(_ title: String, _ value: Binding<ThemeColor>) -> some View {
        ColorPicker(title, selection: Binding(get: { value.wrappedValue.color }, set: { color in
            if let rgb = ThemeColor(color) { value.wrappedValue = rgb }
        }), supportsOpacity: false)
        .help(value.wrappedValue.hex)
    }
}

private struct ThemeSample: View {
    let theme: QuicklyTheme
    let dark: Bool

    var body: some View {
        let colors = dark ? theme.dark : theme.light
        let palette = colors.resolved(dark: dark)
        let finish = LauncherFinish(colors, dark: dark)
        let accent = palette.accent.color
        let edge = accent.opacity(finish == nil ? 0 : 0.24)
        let radius = theme.corners.radius * 0.7
        VStack(alignment: .leading, spacing: 7) {
            Text(dark ? "Dark" : "Light").font(.instrument(size: 12, weight: .medium))
                .foregroundStyle(QuicklyStyle.secondary)
            VStack(spacing: 0) {
                HStack {
                    Text("tea timer").font(Font(theme.font.face(size: 16)))
                    Spacer()
                    Image(systemName: "mic.fill").foregroundStyle(palette.accent.color)
                        .padding(6).background(palette.accent.color.opacity(0.085), in: RoundedRectangle(cornerRadius: 6))
                }
                .padding(.horizontal, 11).frame(height: 42)
                Rectangle().fill(palette.text.color.opacity(0.12)).frame(height: 1)
                HStack {
                    Image(systemName: "timer")
                    Text("Tea timer").font(Font(theme.font.face(size: 13, weight: .medium)))
                    Spacer()
                    if let finish {
                        Image(systemName: "return")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(finish.ice ? palette.background.color : accent)
                            .frame(width: 22, height: 18)
                            .background(accent.opacity(finish.ice ? 1 : 0.12), in: RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(edge))
                    } else {
                        Image(systemName: "return").foregroundStyle(accent)
                    }
                }
                .padding(8)
                .background(palette.selection.color, in: RoundedRectangle(cornerRadius: radius * 0.5))
                .overlay(RoundedRectangle(cornerRadius: radius * 0.5).strokeBorder(edge))
                .padding(5)
                HStack {
                    Image(systemName: "sparkles")
                    Text("Ask Claude").font(Font(theme.font.face(size: 12)))
                    Spacer()
                    Text("⌘↩").font(.instrument(size: 11))
                }.foregroundStyle(palette.muted.color).padding(.horizontal, 13).padding(.bottom, 11)
            }
            .foregroundStyle(palette.text.color)
            .background(palette.background.color, in: RoundedRectangle(cornerRadius: radius))
            .overlay {
                let outline = RoundedRectangle(cornerRadius: radius)
                if finish != nil {
                    outline.strokeBorder(LinearGradient(colors: [accent, edge, edge], startPoint: .topLeading, endPoint: .bottomTrailing))
                } else {
                    outline.strokeBorder(QuicklyStyle.line)
                }
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}
