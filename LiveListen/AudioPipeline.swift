import AVFoundation
import AudioToolbox

/// iPhone mic -> voice isolation -> EQ -> dynamics -> limiter -> earbuds.
/// A new pipeline is created for every start, so no stale audio formats survive a route change.
final class AudioPipeline {
    let engine = AVAudioEngine()

    private let isolation: AVAudioUnitEffect?
    private let eq = AVAudioUnitEQ(numberOfBands: 3)
    private let dynamics = AudioPipeline.effect(kAudioUnitSubType_DynamicsProcessor)
    private let limiter = AudioPipeline.effect(kAudioUnitSubType_PeakLimiter)

    enum PipelineError: LocalizedError {
        case noMicrophone
        var errorDescription: String? { "The iPhone microphone is not available right now." }
    }

    var hasVoiceIsolation: Bool { isolation != nil }

    /// Extra delay added by the effects, in seconds.
    var processingLatency: TimeInterval {
        [isolation, dynamics, limiter].compactMap { $0?.auAudioUnit.latency }.reduce(0, +)
    }

    init(isolateVoice: Bool) {
        isolation = isolateVoice ? AudioPipeline.effect(kAudioUnitSubType_AUSoundIsolation) : nil
    }

    func start(onLevel: @escaping (Float) -> Void) throws {
        let input = engine.inputNode
        let hardware = input.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0 else { throw PipelineError.noMicrophone }

        let chain: [AVAudioNode] = [isolation, eq, dynamics, limiter].compactMap { $0 }
        chain.forEach(engine.attach)

        var previous: AVAudioNode = input
        for node in chain + [engine.mainMixerNode] {
            engine.connect(previous, to: node, format: hardware)
            previous = node
        }

        configureEQ()
        set(dynamics, kDynamicsProcessorParam_Threshold, -24)
        set(dynamics, kDynamicsProcessorParam_HeadRoom, 8)
        set(dynamics, kDynamicsProcessorParam_AttackTime, 0.005)
        set(dynamics, kDynamicsProcessorParam_ReleaseTime, 0.15)
        set(isolation, kAUSoundIsolationParam_SoundToIsolate, Float(kAUSoundIsolationSoundType_Voice))

        input.installTap(onBus: 0, bufferSize: 2048, format: hardware) { buffer, _ in
            onLevel(AudioPipeline.level(of: buffer))
        }

        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    /// 0 = untouched sound, 1 = strongest background reduction.
    func setNoiseReduction(_ amount: Float) {
        set(isolation, kAUSoundIsolationParam_WetDryMixPercent, amount * 100)
        // Downward expander: turns down sounds quieter than the threshold (distant voices, room hum).
        set(dynamics, kDynamicsProcessorParam_ExpansionRatio, 1 + amount * 3)
        set(dynamics, kDynamicsProcessorParam_ExpansionThreshold, -60 + amount * 15)
    }

    func setVoiceEnhancement(_ enabled: Bool) {
        eq.bypass = !enabled
    }

    /// Gain sits in front of the limiter, so boosting cannot produce unlimited peaks.
    func setGain(decibels: Float) {
        set(limiter, kLimiterParam_PreGain, decibels)
    }

    // MARK: - Helpers

    private func configureEQ() {
        let rumble = eq.bands[0]
        rumble.filterType = .highPass
        rumble.frequency = 120
        rumble.bypass = false

        let clarity = eq.bands[1]
        clarity.filterType = .parametric
        clarity.frequency = 2800
        clarity.bandwidth = 1.5
        clarity.gain = 5
        clarity.bypass = false

        let hiss = eq.bands[2]
        hiss.filterType = .lowPass
        hiss.frequency = 8000
        hiss.bypass = false
    }

    private func set<P: BinaryInteger>(_ node: AVAudioUnitEffect?, _ parameter: P, _ value: Float) {
        guard let node else { return }
        AudioUnitSetParameter(node.audioUnit, AudioUnitParameterID(parameter),
                              kAudioUnitScope_Global, 0, value, 0)
    }

    private static func effect(_ subtype: OSType) -> AVAudioUnitEffect? {
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: subtype,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0)
        guard AudioComponentFindNext(nil, &description) != nil else { return nil }
        return AVAudioUnitEffect(audioComponentDescription: description)
    }

    /// Converts RMS loudness to 0...1 for the meter.
    private static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
        let decibels = 10 * log10(max(sum / Float(buffer.frameLength), 1e-9))
        return min(max((decibels + 60) / 60, 0), 1)
    }
}
