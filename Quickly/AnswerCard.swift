import AppKit
import QuicklyKit
import SwiftUI

/// A short answer from Claude for a request that's a question, not
/// something to do.
final class AnswerWindowController: NSObject, NSWindowDelegate {
    static let shared = AnswerWindowController()
    private var window: NSWindow?

    private struct Reply: Decodable {
        let answer: String
    }

    func ask(_ question: String) {
        ToastCenter.shared.show(Toast(symbol: "sparkles", title: "Asking Claude", message: question.shortened(to: 60)))
        Task {
            guard case .success(let path) = await ClaudeService.shared.locate() else {
                return show(question: question, answer: "Claude Code isn’t installed, so there’s nobody to ask.")
            }
            let cli = ClaudeCLI(executable: path, workingDirectory: AppDelegate.supportFolder.appendingPathComponent("claude"))
            let request = ClaudeRequest(
                prompt: question, schema: #"{"type":"object","properties":{"answer":{"type":"string"}},"required":["answer"]}"#,
                systemPrompt: "Answer the question in at most three short sentences. Plain text, no Markdown. If you aren't sure, say so.",
                model: "haiku", timeout: 45)
            switch await cli.run(request) {
            case .success(let reply):
                show(question: question, answer: (try? reply.decode(Reply.self).answer) ?? reply.text)
            case .failure(let failure):
                show(question: question, answer: failure.title + ". " + failure.message)
            }
        }
    }

    private func show(question: String, answer: String) {
        window?.close()
        let host = NSHostingController(rootView: AnswerView(question: question, answer: answer) { [weak self] in self?.window?.close() })
        host.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "Answer"
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.delegate = self
        window.layoutIfNeeded()
        window.center()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

private struct AnswerView: View {
    let question: String
    let answer: String
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(question)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(answer)
                .font(.system(size: 15))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(answer, forType: .string)
                    close()
                }
                Button("Done", action: close)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 6)
        }
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 18)
        .frame(width: 460)
    }
}
