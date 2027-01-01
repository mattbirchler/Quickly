import AppKit
import QuicklyKit
import UniformTypeIdentifiers

/// Writes Quickly's settings to one file, and reads such a file back in.
enum SettingsTransfer {
    static func export() {
        let archive = SettingsArchive(defaults: .standard, folder: AppDelegate.supportFolder)
        guard let data = try? archive.encoded() else { return fail("Couldn’t gather your settings") }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Quickly Settings." + SettingsArchive.fileExtension
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            Usage.record(.settingsExported)
            ToastCenter.shared.show(Toast(symbol: "square.and.arrow.up", title: "Settings exported", message: url.lastPathComponent, duration: 4))
        } catch {
            fail("Couldn’t save the file", error.localizedDescription)
        }
    }

    static func importAfterAsking() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: SettingsArchive.fileExtension) ?? .json, .json]
        panel.allowsMultipleSelection = false
        panel.prompt = "Import"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let archive: SettingsArchive
        do {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= SettingsArchive.largest, let data = try? Data(contentsOf: url) else { throw SettingsArchive.Problem.tooLarge }
            archive = try SettingsArchive(data: data)
        } catch {
            return fail((error as? SettingsArchive.Problem)?.message ?? "Couldn’t read that file")
        }
        guard !archive.isEmpty else { return fail("That file has no settings in it") }

        let counts = archive.counts
        func count(_ number: Int, _ one: String, _ many: String) -> String? { number == 0 ? nil : number == 1 ? "1 " + one : "\(number) " + many }
        let parts = [count(counts.snippets, "snippet", "snippets"), count(counts.links, "web search or quicklink", "web searches and quicklinks"),
                     count(counts.aliases, "alias", "aliases")].compactMap { $0 }
        let alert = NSAlert()
        alert.messageText = "Replace your settings with this file?"
        alert.informativeText = (parts.isEmpty ? "" : "It has " + parts.joined(separator: ", ") + ". ")
            + "Made " + archive.made.formatted(date: .abbreviated, time: .shortened)
            + ". What it carries replaces what you have now, and Quickly restarts. Only import a file you exported yourself."
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "Replace and Restart").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do {
            try archive.apply(to: .standard, folder: AppDelegate.supportFolder)
            Usage.record(.settingsImported)
            UsageStore.shared.flush()
            LauncherCommand.restart.perform()
        } catch {
            fail("Couldn’t import the settings", error.localizedDescription)
        }
    }

    private static func fail(_ title: String, _ message: String? = nil) {
        ToastCenter.shared.show(Toast(symbol: "exclamationmark.triangle", title: title, message: message, duration: 5))
    }
}
