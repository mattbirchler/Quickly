import AppKit
import QuicklyKit
import SwiftUI

/// A short answer from Claude for a request that's a question, not
/// something to do.
final class AnswerWindowController: NSObject, NSWindowDelegate {
    static let shared = AnswerWindowController()
    private var window: NSWindow?
    private var connected: ConnectedAnswer?
    private(set) var actions: ActionList?

    private struct Reply: Decodable {
        let answer: String
    }

    func ask(_ question: String) {
        // It stays until there's an answer, which can take a while.
        let waiting = ToastCenter.shared.show(Toast(symbol: "sparkles", title: "Asking Claude", message: question.shortened(to: 60), isWaiting: true))
        Task {
            defer { ToastCenter.shared.finish(waiting) }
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

    func ask(_ question: String, using services: [APIConnection]) {
        window?.close()
        let model = ConnectedAnswer(question: question, services: services)
        connected = model
        model.onAnswer = { [weak self] text in self?.setActions(question: question, answer: text) }
        setActions(question: question, answer: nil)
        Usage.record(.apiQuestion)
        present(ConnectedAnswerView(model: model) { [weak self] in self?.window?.close() })
        model.start()
    }

    private func setActions(question: String, answer: String?) {
        var list = ActionList(title: "Answer")
        if let answer { list.add("Copy Answer", "doc.on.doc") { ActionList.copy(answer) } }
        list.add("Copy Question", "questionmark.bubble") { ActionList.copy(question) }
        list.add("Close Answer", "xmark") { [weak self] in self?.window?.close() }
        actions = list
    }

    /// What a "!" command printed.
    func show(command: String, output: String, status: Int32) {
        window?.close()
        var list = ActionList(title: "Command")
        list.add("Copy Output", "doc.on.doc") { ActionList.copy(output) }
        list.add("Copy Command", "terminal") { ActionList.copy(command) }
        list.add("Close Output", "xmark") { [weak self] in self?.window?.close() }
        actions = list
        present(CommandOutputView(command: command, output: output, status: status) { [weak self] in self?.window?.close() })
        window?.title = "Command Output"
    }

    func show(question: String, answer: String) {
        window?.close()
        setActions(question: question, answer: answer)
        present(AnswerView(question: question, answer: answer) { [weak self] in self?.window?.close() })
    }

    private func present<Content: View>(_ content: Content) {
        let host = NSHostingController(rootView: content)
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
        window.showInFront()
    }

    func windowWillClose(_ notification: Notification) {
        connected?.cancel()
        connected = nil
        window = nil
        actions = nil
    }
}

private struct AnswerView: View {
    let question: String
    let answer: String
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(question, systemImage: "sparkles")
                .font(.instrument(size: 15, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text(answer)
                .font(.instrument(size: 15))
                .lineSpacing(3)
                .textSelection(.enabled)
                .groupPanel()
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Make a Panel") {
                    close()
                    PanelEditor.show(request: question)
                }
                Button("Copy", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(answer, forType: .string)
                    close()
                }
                Button("Done", action: close)
                    .buttonStyle(ActionStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 6)
        }
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 18)
        .frame(width: 480)
        .quicklyWindow()
    }
}
