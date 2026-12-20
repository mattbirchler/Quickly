import AppKit
import AVFoundation
import FluidAudio
import Observation
import os

/// Shared by Settings and the launcher. The download can finish after the
/// launcher closes, but preparing the model never opens the microphone.
@Observable
final class SpeechModel {
    static let shared = SpeechModel()
    private var manager: AsrManager?
    private var decode: Task<String, Error>?
    private var loading: Task<AsrManager, Error>?
    private(set) var progress: String?
    private(set) var failure: String?
    private(set) var installed = AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: .ultra), version: .ultra)

    func prepare() async throws {
        if manager != nil { return }
        if let loading {
            manager = try await loading.value
            return
        }
        failure = nil
        progress = installed ? "Loading…" : "Downloading…"
        let task = Task {
            let models = try await AsrModels.downloadAndLoad(version: .ultra) { update in
                let fraction = update.fractionCompleted
                Task { @MainActor in
                    guard self.loading != nil else { return }
                    self.progress = self.installed || fraction >= 1 ? "Loading…" : "Downloading \(Int(fraction * 100))%"
                }
            }
            let manager = AsrManager(config: .default)
            try await manager.loadModels(models)
            return manager
        }
        loading = task
        defer { loading = nil; progress = nil }
        do {
            manager = try await task.value
            installed = true
        } catch {
            failure = error.localizedDescription
            throw error
        }
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        guard let manager, samples.count >= 1_600, samples.contains(where: { abs($0) > 0.001 }) else { return "" }
        // AsrManager is reentrant. A final pass, a preview and a new
        // recording must never use the same decoder concurrently.
        let previous = decode
        let next = Task {
            _ = await previous?.result
            try Task.checkCancellation()
            var state = try TdtDecoderState(decoderLayers: await manager.decoderLayerCount)
            let pad = [Float](repeating: 0, count: 3_200)
            let result = try await manager.transcribe(pad + samples + pad, decoderState: &state)
            return result.text
        }
        decode = next
        return try await withTaskCancellationHandler { try await next.value } onCancel: { next.cancel() }
    }
}

/// One engine per utterance. Opening a Bluetooth input can block, so both
/// opening and closing happen off the main actor, in order.
private actor Microphone {
    private var engine: AVAudioEngine?
    private let samples = OSAllocatedUnfairLock(initialState: [Float]())

    func start() throws {
        try Task.checkCancellation()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw CocoaError(.featureUnsupported) }
        let converter = AudioConverter()
        input.installTap(onBus: 0, bufferSize: 2048, format: nil) { @Sendable [samples] buffer, _ in
            guard let audio = try? converter.resampleBuffer(buffer) else { return }
            samples.withLock { $0.append(contentsOf: audio) }
        }
        self.engine = engine
        try engine.start()
    }

    /// Only read the last 50 ms. The audio tap has no drawing work.
    func recentLevel() -> Float {
        samples.withLock { audio in
            let peak = audio.suffix(800).reduce(Float(0)) { max($0, abs($1)) }
            return min(1, sqrt(peak * 2))
        }
    }

    func snapshot() -> [Float] {
        samples.withLock { $0 }
    }

    func stop() -> [Float] {
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        return samples.withLock { audio in
            defer { audio = [] }
            return audio
        }
    }
}

final class Dictation {
    enum Phase: Equatable { case idle, authorizing, preparing, listening, decoding }
    private(set) var phase = Phase.idle { didSet { onChange?() } }
    var onChange: (() -> Void)?
    var onLevel: ((Float) -> Void)?
    private var meter: Task<Void, Never>?
    var onPreview: ((String) -> Void)?
    var onText: ((String) -> Void)?
    private var mic: Microphone?
    private var task: Task<Void, Never>?
    private var preview: Task<Void, Never>?
    var active: Bool { phase != .idle }

    #if DEBUG
    /// Exercises the shortcut, model and field editor without accessing a mic.
    static var testAudio: URL?
    #endif

    private func requestPermission() async -> Bool {
        #if DEBUG
        if Self.testAudio != nil { return true }
        #endif
        let firstTime = AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
        let allowed = await AVCaptureDevice.requestAccess(for: .audio)
        // The system prompt can take the key window away from our panel.
        if firstTime && allowed && Task.isCancelled {
            ToastCenter.shared.show(Toast(symbol: "mic", title: "Microphone ready",
                                          message: "Open Quickly and press ⌘D to dictate."))
        }
        return allowed
    }

    static func openPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    func toggle() {
        if phase == .listening { return finish() }
        if active { return cancel() }
        phase = .authorizing
        task = Task {
            let allowed = await requestPermission()
            guard !Task.isCancelled else { return }
            guard allowed else {
                phase = .idle
                ToastCenter.shared.show(Toast(symbol: "mic.slash", title: "Microphone access is off",
                    message: "Click to allow Quickly in System Settings.", duration: 8, onClick: Self.openPrivacy))
                return
            }
            phase = .preparing
            do {
                // Capture while a cached model loads so a short hold on a
                // cold launch still records the first words.
                if !SpeechModel.shared.installed { try await SpeechModel.shared.prepare() }
                try Task.checkCancellation()
                let input = Microphone()
                mic = input
                #if DEBUG
                if Self.testAudio == nil { try await input.start() }
                #else
                try await input.start()
                #endif
                try Task.checkCancellation()
                phase = .listening
                if let onLevel, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    meter = Task {
                        while !Task.isCancelled {
                            let level = await input.recentLevel()
                            guard !Task.isCancelled else { break }
                            onLevel(level)
                            try? await Task.sleep(for: .milliseconds(50))
                        }
                    }
                }
                startPreview(input)
                try await Task.sleep(for: .seconds(90))
                finish()
            } catch {
                guard !Task.isCancelled else { return }
                fail(mic == nil ? "Couldn’t load Parakeet Ultra" : "Couldn’t start the microphone", error)
            }
        }
    }

    private func startPreview(_ input: Microphone) {
        preview = Task {
            do {
                try await SpeechModel.shared.prepare()
                #if DEBUG
                let fixture = try Self.testAudio.map { try AudioConverter().resampleAudioFile($0) }
                var length = 0
                #endif
                var lastCount = 0
                while !Task.isCancelled {
                    try await Task.sleep(for: .milliseconds(600))
                    var samples = await input.snapshot()
                    #if DEBUG
                    if let fixture {
                        length += 9_600
                        samples = Array(fixture.prefix(length))
                    }
                    #endif
                    guard samples.count > lastCount else { continue }
                    lastCount = samples.count
                    // A poor first guess should never prevent a final pass.
                    if let text = try? await SpeechModel.shared.transcribe(samples), !text.isEmpty, !Task.isCancelled {
                        onPreview?(text)
                    }
                }
            } catch {
                if !Task.isCancelled { fail("Couldn’t load Parakeet Ultra", error) }
            }
        }
    }

    private func endPreview() {
        meter?.cancel()
        meter = nil
        preview?.cancel()
        preview = nil
    }

    func cancel() {
        guard active else { return }
        endPreview()
        task?.cancel()
        task = nil
        if let mic { Task { _ = await mic.stop() } }
        mic = nil
        phase = .idle
    }

    private func finish() {
        guard let input = mic else { return }
        endPreview()
        task?.cancel()
        mic = nil
        phase = .decoding
        task = Task {
            do {
                var audio = await input.stop()
                #if DEBUG
                if let file = Self.testAudio { audio = try AudioConverter().resampleAudioFile(file) }
                #endif
                try Task.checkCancellation()
                try await SpeechModel.shared.prepare()
                try Task.checkCancellation()
                let text = try await SpeechModel.shared.transcribe(audio)
                try Task.checkCancellation()
                phase = .idle
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ToastCenter.shared.show(Toast(symbol: "mic.slash", title: "No speech detected", message: "Press ⌘D to try again."))
                } else {
                    onText?(text)
                }
            } catch {
                if !Task.isCancelled { fail("Couldn’t transcribe audio", error) }
            }
        }
    }

    private func fail(_ title: String, _ error: Error) {
        cancel()
        ToastCenter.shared.show(Toast(symbol: "exclamationmark.triangle", title: title,
                                      message: error.localizedDescription.firstLine, duration: 8))
    }
}
