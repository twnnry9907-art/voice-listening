import AVFoundation
import Combine

@MainActor
final class LiveListener: ObservableObject {
    enum State { case stopped, starting, listening }

    @Published private(set) var state: State = .stopped
    @Published private(set) var inputName = "–"
    @Published private(set) var outputName = "–"
    @Published private(set) var level: Float = 0
    @Published private(set) var latencyMs: Int?
    @Published private(set) var microphones: [String] = []
    @Published private(set) var isDirectional = false
    @Published private(set) var isolationMissing = false
    @Published var message: String?

    @Published var gain: Float = 0 { didSet { pipeline?.setGain(decibels: gain) } }
    @Published var noiseReduction: Float = 0.8 { didSet { pipeline?.setNoiseReduction(noiseReduction) } }
    @Published var enhanceVoice = true { didSet { pipeline?.setVoiceEnhancement(enhanceVoice) } }
    @Published var isolateVoice = true { didSet { if oldValue != isolateVoice { restart() } } }
    /// nil lets iOS choose the microphone.
    @Published var selectedMicrophone: String? { didSet { if oldValue != selectedMicrophone { restart() } } }

    private let session = AVAudioSession.sharedInstance()
    private var pipeline: AudioPipeline?
    private var startTask: Task<Void, Never>?
    private var resumeAfterInterruption = false

    /// Only these outputs are safe: the phone's own speaker next to its mic would howl.
    private static let safeOutputs: Set<AVAudioSession.Port> = [
        .bluetoothA2DP, .bluetoothLE, .headphones, .usbAudio
    ]

    init() {
        observe(AVAudioSession.routeChangeNotification) { $0.routeChanged() }
        observe(.AVAudioEngineConfigurationChange) { $0.engineConfigurationChanged() }
        observe(AVAudioSession.mediaServicesWereResetNotification) { $0.restart() }
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            MainActor.assumeIsolated { self?.interrupted(type: type, options: options) }
        }
    }

    // MARK: - Controls

    func toggle() {
        resumeAfterInterruption = false
        if state == .stopped { start() } else { stop() }
    }

    func start() {
        guard state == .stopped else { return }
        state = .starting
        message = nil
        startTask = Task { await run() }
    }

    func stop() {
        startTask?.cancel()
        startTask = nil
        tearDownPipeline()
        state = .stopped
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func restart() {
        guard state != .stopped else { return }
        startTask?.cancel()
        tearDownPipeline()
        state = .stopped
        start()
    }

    // MARK: - Start sequence

    private func run() async {
        let allowed = await AVAudioApplication.requestRecordPermission()
        guard !Task.isCancelled else { return }
        guard allowed else {
            return fail("Microphone access is off. Turn it on in Settings > Apps > Live Listen.")
        }
        do {
            // Deliberately no .allowBluetoothHFP: that would switch to the earbuds' own mic
            // and drop their sound to call quality.
            try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothA2DP])
            try? session.setPreferredSampleRate(48_000)
            try? session.setPreferredIOBufferDuration(0.005)
            try session.setActive(true)
            selectBuiltInMicrophone()

            // Bluetooth can take a moment to become the active route.
            for _ in 0..<15 where !hasSafeOutput {
                try await Task.sleep(for: .milliseconds(100))
            }
            guard !Task.isCancelled else { return }
            guard hasSafeOutput else {
                return fail("Connect your Airdopes in Settings > Bluetooth, then try again.")
            }

            let pipeline = AudioPipeline(isolateVoice: isolateVoice)
            self.pipeline = pipeline
            try pipeline.start(onLevel: Self.levelHandler(for: self))
            pipeline.setGain(decibels: gain)
            pipeline.setNoiseReduction(noiseReduction)
            pipeline.setVoiceEnhancement(enhanceVoice)
            isolationMissing = isolateVoice && !pipeline.hasVoiceIsolation

            state = .listening
            refreshRoute()
        } catch is CancellationError {
            return
        } catch {
            fail("Could not start listening: \(error.localizedDescription)")
        }
    }

    private func fail(_ text: String) {
        stop()
        message = text
    }

    private func tearDownPipeline() {
        pipeline?.stop()
        pipeline = nil
        level = 0
        latencyMs = nil
    }

    private func selectBuiltInMicrophone() {
        guard let mic = session.availableInputs?.first(where: { $0.portType == .builtInMic }) else { return }
        try? session.setPreferredInput(mic)

        let sources = mic.dataSources ?? []
        microphones = sources.map(\.dataSourceName)
        isDirectional = false
        guard let source = sources.first(where: { $0.dataSourceName == selectedMicrophone }) else {
            try? mic.setPreferredDataSource(nil)
            return
        }
        // A cardioid pattern hears best in the direction the chosen mic faces.
        if source.supportedPolarPatterns?.contains(.cardioid) == true {
            isDirectional = (try? source.setPreferredPolarPattern(.cardioid)) != nil
        }
        try? mic.setPreferredDataSource(source)
    }

    // MARK: - System events

    private var hasSafeOutput: Bool {
        let outputs = session.currentRoute.outputs
        return !outputs.isEmpty && outputs.allSatisfy { Self.safeOutputs.contains($0.portType) }
    }

    private func routeChanged() {
        refreshRoute()
        if state == .listening, !hasSafeOutput {
            fail("Earbuds disconnected, so listening stopped.")
        }
    }

    private func engineConfigurationChanged() {
        guard state == .listening, let pipeline, !pipeline.engine.isRunning else { return }
        restart()
    }

    private func interrupted(type: UInt?, options: UInt) {
        switch type.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) {
        case .began where state != .stopped:
            stop()
            resumeAfterInterruption = true
            message = "Paused by a call or another app."
        case .ended where resumeAfterInterruption:
            resumeAfterInterruption = false
            if AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) { start() }
        default:
            break
        }
    }

    private func refreshRoute() {
        let route = session.currentRoute
        let input = route.inputs.first
        inputName = [input?.portName, input?.selectedDataSource?.dataSourceName]
            .compactMap { $0 }.joined(separator: " – ")
        if inputName.isEmpty { inputName = "–" }
        outputName = route.outputs.first?.portName ?? "–"

        if let pipeline {
            let seconds = session.inputLatency + session.outputLatency
                + 2 * session.ioBufferDuration + pipeline.processingLatency
            latencyMs = Int((seconds * 1000).rounded())
        }
    }

    // MARK: - Helpers

    private func observe(_ name: Notification.Name, _ action: @escaping @MainActor (LiveListener) -> Void) {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                action(self)
            }
        }
    }

    /// Built outside the main actor because the audio thread calls it.
    private nonisolated static func levelHandler(for listener: LiveListener) -> (Float) -> Void {
        { [weak listener] value in
            DispatchQueue.main.async {
                guard let listener, listener.state == .listening else { return }
                listener.level = value
            }
        }
    }
}
