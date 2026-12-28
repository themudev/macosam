//
//  AudioEngine.swift
//  macOSAudioMixer
//
//  Created by Mauricio Alcala on 05/12/25.
//

import AVFoundation
import Accelerate
import CoreAudio
import AudioToolbox
import Foundation
import Combine

// MARK: - Errors & guarding

struct AudioEngineError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Runs AVFoundation code, converting both Swift errors and Objective-C exceptions into a thrown error,
/// so a misbehaving device can never take the whole app down.
private func guarded(_ what: String, _ body: () throws -> Void) throws {
    var swiftError: Error?
    let objcError = ObjCTry {
        do { try body() } catch { swiftError = error }
    }
    if let error = swiftError { throw error }
    if let objcError = objcError {
        throw AudioEngineError(message: "\(what): \(objcError.localizedDescription)")
    }
}

/// Same, but for cleanup paths where failure is irrelevant. Returns false if something was raised.
@discardableResult
private func attempt(_ body: () throws -> Void) -> Bool {
    (try? guarded("", body)) != nil
}

// MARK: - Level store (thread-safe, written from audio threads, drained by the UI)

final class LevelStore {
    private let lock = NSLock()
    private var peaks: [String: Float] = [:]
    private var enabled = true

    /// When false (window hidden / nothing running) audio threads skip metering work entirely.
    var isEnabled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return enabled }
        set { lock.lock(); enabled = newValue; lock.unlock() }
    }

    func report(_ key: String, peak: Float) {
        lock.lock(); defer { lock.unlock() }
        peaks[key] = max(peaks[key] ?? 0, peak)
    }

    /// Returns the peak seen per key since the last call and resets them to 0.
    func drain() -> [String: Float] {
        lock.lock(); defer { lock.unlock() }
        let snapshot = peaks
        for key in peaks.keys { peaks[key] = 0 }
        return snapshot
    }

    func remove(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        peaks.removeValue(forKey: key)
    }
}

private func peak(of buffer: AVAudioPCMBuffer) -> Float {
    guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
    var result: Float = 0
    for channel in 0..<Int(buffer.format.channelCount) {
        var m: Float = 0
        vDSP_maxmgv(data[channel], vDSP_Stride(buffer.stride), &m, vDSP_Length(buffer.frameLength))
        result = max(result, m)
    }
    return result
}

private func setCoreAudioDevice(_ deviceID: AudioObjectID, on node: AVAudioIONode) throws {
    guard let audioUnit = node.audioUnit else {
        throw AudioEngineError(message: "Audio unit unavailable for this device.")
    }
    var id = deviceID
    let status = AudioUnitSetProperty(
        audioUnit,
        kAudioOutputUnitProperty_CurrentDevice,
        kAudioUnitScope_Global,
        0,
        &id,
        UInt32(MemoryLayout<AudioObjectID>.size)
    )
    guard status == kAudioHardwareNoError else {
        throw AudioEngineError(message: "Could not select the device (Core Audio error \(status)).")
    }
}

// MARK: - Output Bus (Master or one Monitor)

/// One independent output: mixer -> echo -> peak limiter -> hardware device. Each bus owns its own
/// AVAudioEngine so devices can be changed without interrupting the other outputs.
private final class OutputBus {
    let key: String
    let engine = AVAudioEngine()
    let mixer = AVAudioMixerNode()
    let delay = AVAudioUnitDelay()
    let limiter: AVAudioUnitEffect
    private let meters: LevelStore
    private var configObserver: NSObjectProtocol?

    private(set) var device: AudioDevice?

    /// Input UIDs that must NOT be heard on this bus (used by monitors).
    var mutedSources: Set<String> = []
    /// Called on the main queue when the engine's configuration changed (device removed, rate changed…).
    var onConfigChange: (() -> Void)?

    var rawVolume: Float = 0.25 { didSet { applyVolume() } }
    var muted = false { didSet { applyVolume() } }
    var boost: Float = 1.0 { didSet { applyVolume() } }
    var limiterEnabled = true { didSet { limiter.bypass = !limiterEnabled } }
    var echoEnabled = false { didSet { delay.bypass = !echoEnabled } }
    /// Requested hardware buffer size (smaller = lower latency).
    var bufferFrames: UInt32 = 256

    init(key: String, meters: LevelStore) {
        self.key = key
        self.meters = meters
        let description = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        limiter = AVAudioUnitEffect(audioComponentDescription: description)
        engine.attach(mixer)
        engine.attach(delay)
        engine.attach(limiter)
        delay.bypass = true
        // Short limiter look-ahead: the default adds ~12 ms of delay.
        attempt {
            if let unit = limiter.audioUnit as AudioUnit? {
                AudioUnitSetParameter(unit, kLimiterParam_AttackTime, kAudioUnitScope_Global, 0, 0.002, 0)
                AudioUnitSetParameter(unit, kLimiterParam_DecayTime, kAudioUnitScope_Global, 0, 0.01, 0)
            }
        }
        applyVolume()

        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in self?.onConfigChange?() }
    }

    deinit {
        if let configObserver = configObserver { NotificationCenter.default.removeObserver(configObserver) }
        attempt { limiter.removeTap(onBus: 0) }
        engine.stop()
    }

    private func applyVolume() {
        mixer.outputVolume = muted ? 0 : rawVolume * boost
    }

    /// Points this bus at a device (or nil to disable). Stops the bus engine; the caller restarts it.
    func setDevice(_ newDevice: AudioDevice?) throws {
        attempt { limiter.removeTap(onBus: 0) }
        engine.stop()
        device = nil
        meters.remove(key)

        guard let newDevice = newDevice else { return }

        try setCoreAudioDevice(newDevice.id, on: engine.outputNode)
        setBufferFrames(bufferFrames, on: newDevice.id)
        let format = engine.outputNode.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw AudioEngineError(message: "\"\(newDevice.name)\" reports no valid output format.")
        }

        let key = self.key
        let meters = self.meters
        try guarded("Cannot connect \"\(newDevice.name)\"") {
            engine.connect(mixer, to: delay, format: format)
            engine.connect(delay, to: limiter, format: format)
            engine.connect(limiter, to: engine.outputNode, format: format)
            limiter.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
                guard meters.isEnabled else { return }
                meters.report(key, peak: peak(of: buffer))
            }
        }
        device = newDevice
    }

    func startEngine() throws {
        guard device != nil, !engine.isRunning else { return }
        try guarded("Cannot start \"\(device?.name ?? "output")\"") {
            engine.prepare()
            try engine.start()
        }
    }

    func stopEngine() {
        if engine.isRunning { engine.stop() }
    }
}

// MARK: - Core Audio helpers

private func globalAddress(_ selector: AudioObjectPropertySelector,
                           scope: AudioObjectPropertyScope = kAudioObjectScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

/// Asks the device for a smaller hardware buffer (lower latency). Best effort: clamped to what the device supports.
private func setBufferFrames(_ frames: UInt32, on deviceID: AudioObjectID) {
    var rangeAddress = globalAddress(kAudioDevicePropertyBufferFrameSizeRange)
    var range = AudioValueRange()
    var size = UInt32(MemoryLayout<AudioValueRange>.size)
    var target = frames
    if AudioObjectGetPropertyData(deviceID, &rangeAddress, 0, nil, &size, &range) == noErr {
        target = min(max(frames, UInt32(range.mMinimum)), UInt32(range.mMaximum))
    }
    var address = globalAddress(kAudioDevicePropertyBufferFrameSize)
    AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &target)
}

private func nominalSampleRate(of deviceID: AudioObjectID) -> Double {
    var address = globalAddress(kAudioDevicePropertyNominalSampleRate)
    var rate: Float64 = 0
    var size = UInt32(MemoryLayout<Float64>.size)
    guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate) == noErr else { return 0 }
    return rate
}

private func inputChannelCount(of deviceID: AudioObjectID) -> Int {
    var address = globalAddress(kAudioDevicePropertyStreamConfiguration, scope: kAudioDevicePropertyScopeInput)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
    let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
    defer { raw.deallocate() }
    guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, raw) == noErr else { return 0 }
    let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
    return list.reduce(0) { $0 + Int($1.mNumberChannels) }
}

// MARK: - Sink (one input -> one output bus)

/// An AVAudioSourceNode on a bus' engine that pulls audio from a lock-free ring fed directly by the
/// input device's IO callback. No tap, no player queue: this is what keeps latency low.
private final class Sink {
    let bus: OutputBus
    let node: AVAudioSourceNode
    let slot: Int32
    private let ring: OpaquePointer
    private let fanout: OpaquePointer

    private init(bus: OutputBus, node: AVAudioSourceNode, ring: OpaquePointer, fanout: OpaquePointer, slot: Int32) {
        self.bus = bus
        self.node = node
        self.ring = ring
        self.fanout = fanout
        self.slot = slot
    }

    static func make(bus: OutputBus, format: AVAudioFormat, fanout: OpaquePointer, silenced: Bool) -> Sink? {
        guard let ring = AudioRingCreate(format.channelCount, 8192) else { return nil }
        let node = AVAudioSourceNode(format: format) { isSilence, _, frameCount, bufferList -> OSStatus in
            if AudioRingRender(ring, bufferList, frameCount) == 0 { isSilence.pointee = true }
            return noErr
        }
        let slot = AudioFanoutAdd(fanout, ring)
        guard slot >= 0 else { AudioRingDestroy(ring); return nil }
        AudioFanoutSetSilenced(fanout, slot, silenced)
        return Sink(bus: bus, node: node, ring: ring, fanout: fanout, slot: slot)
    }

    func setSilenced(_ silenced: Bool) {
        AudioFanoutSetSilenced(fanout, slot, silenced)
    }

    /// Stops feeding the ring and removes the node. The ring itself is freed a moment later, after the
    /// bus' render thread can no longer be reading it.
    func teardown() {
        AudioFanoutRemove(fanout, slot)
        attempt { bus.engine.detach(node) }
        let ring = self.ring
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.0) { AudioRingDestroy(ring) }
    }
}

// MARK: - Input Channel

/// Captures one input device straight from Core Audio (IO callback) and fans the audio out to every bus.
private final class InputChannel {
    let device: AudioDevice
    let key: String
    private let meters: LevelStore
    private let bufferFrames: UInt32

    /// Called (on the main queue) if the channel hits an unrecoverable error.
    var onFailure: ((String) -> Void)?
    /// Called on the main queue when the device's sample rate changed under us.
    var onConfigChange: (() -> Void)?

    private var fanout: OpaquePointer?
    private var procID: AudioDeviceIOProcID?
    private var format: AVAudioFormat?
    private(set) var sampleRate: Double = 0
    private var sinks: [ObjectIdentifier: Sink] = [:]
    private var volume: Float = 1
    private var pan: Float = 0
    private var started = false
    private var rateListener: AudioObjectPropertyListenerBlock?

    // Shared with the real-time IO callback (single aligned values; benign races).
    private let volumeBox = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    private let timeBox = UnsafeMutablePointer<UInt64>.allocate(capacity: 1)

    init(device: AudioDevice, meters: LevelStore, bufferFrames: UInt32) {
        self.device = device
        self.key = "in:\(device.uid)"
        self.meters = meters
        self.bufferFrames = bufferFrames
        volumeBox.initialize(to: 1)
        timeBox.initialize(to: clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
    }

    deinit {
        volumeBox.deallocate()
        timeBox.deallocate()
    }

    /// Current nominal rate of the hardware (compare with `sampleRate` to detect a rate change).
    var currentDeviceRate: Double { nominalSampleRate(of: device.id) }

    func secondsSinceLastBuffer() -> Double {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let last = timeBox.pointee
        return now > last ? Double(now - last) / 1_000_000_000 : 0
    }

    func touch() { timeBox.pointee = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

    func configure() throws {
        let channelCount = inputChannelCount(of: device.id)
        guard channelCount > 0 else {
            throw AudioEngineError(message: "\"\(device.name)\" has no input channels.")
        }
        let rate = nominalSampleRate(of: device.id)
        guard rate > 0 else {
            throw AudioEngineError(message: "\"\(device.name)\" reports no valid sample rate.")
        }
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                      sampleRate: rate,
                                      channels: AVAudioChannelCount(min(channelCount, 2)),
                                      interleaved: false),
              let fan = AudioFanoutCreate(fmt.channelCount) else {
            throw AudioEngineError(message: "Unsupported format on \"\(device.name)\".")
        }
        format = fmt
        sampleRate = rate
        fanout = fan
    }

    func start() throws {
        guard let fan = fanout, !started else { return }
        setBufferFrames(bufferFrames, on: device.id)
        touch()

        let meters = self.meters
        let key = self.key
        let volume = volumeBox
        let timeBox = self.timeBox
        var proc: AudioDeviceIOProcID?
        let created = AudioDeviceCreateIOProcIDWithBlock(&proc, device.id, nil) { _, inInputData, _, _, _ in
            timeBox.pointee = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            let peak = AudioFanoutPush(fan, inInputData)
            if meters.isEnabled { meters.report(key, peak: peak * volume.pointee) }
        }
        guard created == noErr, let proc = proc else {
            throw AudioEngineError(message: "Cannot open \"\(device.name)\" (Core Audio error \(created)). Is microphone access allowed?")
        }
        let status = AudioDeviceStart(device.id, proc)
        guard status == noErr else {
            AudioDeviceDestroyIOProcID(device.id, proc)
            throw AudioEngineError(message: "Cannot start \"\(device.name)\" (Core Audio error \(status)).")
        }
        procID = proc
        started = true

        // Detect the device changing sample rate while we run.
        var address = globalAddress(kAudioDevicePropertyNominalSampleRate)
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.onConfigChange?() }
        if AudioObjectAddPropertyListenerBlock(device.id, &address, DispatchQueue.main, listener) == noErr {
            rateListener = listener
        }
    }

    func stop() {
        if let listener = rateListener {
            var address = globalAddress(kAudioDevicePropertyNominalSampleRate)
            AudioObjectRemovePropertyListenerBlock(device.id, &address, DispatchQueue.main, listener)
            rateListener = nil
        }
        if started, let proc = procID { AudioDeviceStop(device.id, proc) }
        started = false
        if let proc = procID {
            AudioDeviceDestroyIOProcID(device.id, proc)   // after this the IO callback can no longer run
            procID = nil
        }
        for sink in sinks.values { sink.teardown() }
        sinks.removeAll()
        if let fan = fanout {
            AudioFanoutDestroy(fan)
            fanout = nil
        }
        meters.remove(key)
    }

    // MARK: Sinks

    func addSink(for bus: OutputBus) {
        guard let format = format, let fan = fanout else { return }
        // Never feed a device back into itself (e.g. VB-Cable input -> VB-Cable output): that is a feedback loop.
        if bus.device?.uid == device.uid { return }
        let id = ObjectIdentifier(bus)
        if sinks[id] != nil { return }

        guard let sink = Sink.make(bus: bus, format: format, fanout: fan,
                                   silenced: bus.mutedSources.contains(device.uid)) else { return }
        let ok = attempt {
            bus.engine.attach(sink.node)
            bus.engine.connect(sink.node, to: bus.mixer, format: format)
        }
        guard ok else {
            sink.teardown()
            return
        }
        sink.node.volume = volume
        sink.node.pan = pan
        sinks[id] = sink
    }

    func removeSink(for bus: OutputBus) {
        if let sink = sinks.removeValue(forKey: ObjectIdentifier(bus)) { sink.teardown() }
    }

    /// Hear / don't hear this input on the given bus.
    func setSinkSilenced(for bus: OutputBus, _ silenced: Bool) {
        sinks[ObjectIdentifier(bus)]?.setSilenced(silenced)
    }

    func setLevel(volume: Float, pan: Float) {
        self.volume = volume
        self.pan = pan
        volumeBox.pointee = volume
        for sink in sinks.values {
            sink.node.volume = volume
            sink.node.pan = pan
        }
    }
}

// MARK: - Audio Engine

/**
 * Component 3: Audio Engine
 * N inputs -> (Master bus + up to N Monitor buses). Every bus has its own AVAudioEngine, mixer,
 * echo and peak limiter, so changing/removing one output never interrupts the others.
 *
 * Fault isolation: every AVFoundation call is guarded, hung inputs are detected by a watchdog, and a
 * device that fails is marked *offline* (see `offline`) while everything else keeps running.
 */
final class AudioEngine: ObservableObject {

    /// True while at least one input is feeding at least one running output.
    @Published private(set) var isRunning: Bool = false

    /// Devices that failed: key is the input UID, "master" or "mon:<uuid>"; value is the reason.
    @Published private(set) var offline: [String: String] = [:]

    /// Called (main thread) with a human readable message whenever a device goes offline.
    var onError: ((String) -> Void)?

    /// Peak levels, drained by the UI on a timer.
    let meters = LevelStore()

    var masterBoost: Float = 1.0 { didSet { master.boost = masterBoost } }
    var monitorBoost: Float = 15.0 { didSet { monitors.values.forEach { $0.boost = monitorBoost } } }
    var limiterEnabled: Bool = true {
        didSet { allBuses.forEach { $0.limiterEnabled = limiterEnabled } }
    }

    /// Hardware buffer size requested from devices (applied when a device is (re)opened).
    var bufferFrames: UInt32 = 256 {
        didSet { allBuses.forEach { $0.bufferFrames = bufferFrames } }
    }

    /// Closes every input and output so the next reconcile reopens them (used when latency settings change).
    func releaseAll() {
        for uid in Array(inputs.keys) { removeInput(uid: uid) }
        for bus in allBuses {
            for channel in inputs.values { channel.removeSink(for: bus) }
            attempt { try bus.setDevice(nil) }
        }
        clearOffline()
        refreshRunning()
    }

    /// Echo parameters shared by every output that has echo enabled.
    func setEchoParameters(time: Double, feedback: Double, mix: Double) {
        echoParams = (time, feedback, mix)
        allBuses.forEach { applyEcho(to: $0) }
    }
    private var echoParams: (time: Double, feedback: Double, mix: Double) = (0.3, 35, 30)
    private func applyEcho(to bus: OutputBus) {
        bus.delay.delayTime = echoParams.time
        bus.delay.feedback = Float(echoParams.feedback)
        bus.delay.wetDryMix = Float(echoParams.mix)
    }

    private let master: OutputBus
    private var monitors: [UUID: OutputBus] = [:]
    private var inputs: [String: InputChannel] = [:]

    private var watchdog: Timer?
    private var lastWatchdogTick = Date()
    private var recoveries: [String: [Date]] = [:]

    init() {
        master = OutputBus(key: "master", meters: meters)
        applyEcho(to: master)
        wire(master)
    }

    private var allBuses: [OutputBus] { [master] + Array(monitors.values) }

    var activeInputUIDs: Set<String> { Set(inputs.keys) }
    var monitorIDs: Set<UUID> { Set(monitors.keys) }
    func isInputActive(uid: String) -> Bool { inputs[uid] != nil }
    func isOffline(_ key: String) -> Bool { offline[key] != nil }

    // MARK: Offline handling

    func markOffline(_ key: String, reason: String) {
        offline[key] = reason
    }

    /// Clears the offline flag for one key (or all) so the next reconcile retries it.
    func clearOffline(_ key: String? = nil) {
        if let key = key {
            if offline[key] != nil { offline.removeValue(forKey: key) }
            recoveries.removeValue(forKey: key)
        } else if !offline.isEmpty {
            offline.removeAll()
            recoveries.removeAll()
        }
    }

    private func failInput(uid: String, name: String, reason: String) {
        if let channel = inputs.removeValue(forKey: uid) {
            channel.onFailure = nil
            channel.onConfigChange = nil
            channel.stop()
        }
        offline[uid] = reason
        syncBuses()
        updateWatchdog()
        onError?("\"\(name)\" went offline: \(reason)")
    }

    private func failBus(_ bus: OutputBus, reason: String) {
        let name = bus.device?.name ?? "Output"
        for channel in inputs.values { channel.removeSink(for: bus) }
        try? bus.setDevice(nil)
        offline[bus.key] = reason
        syncBuses()
        onError?("\"\(name)\" went offline: \(reason)")
    }

    /// Allows up to 3 automatic recoveries per 10 seconds for a key; beyond that the device is marked offline.
    private func recoveryAllowed(_ key: String) -> Bool {
        let now = Date()
        var list = (recoveries[key] ?? []).filter { now.timeIntervalSince($0) < 10 }
        guard list.count < 3 else { recoveries[key] = list; return false }
        list.append(now)
        recoveries[key] = list
        return true
    }

    // MARK: Outputs

    private func wire(_ bus: OutputBus) {
        bus.onConfigChange = { [weak self, weak bus] in
            guard let self = self, let bus = bus else { return }
            self.handleBusConfigChange(bus)
        }
    }

    private func handleBusConfigChange(_ bus: OutputBus) {
        // If the engine is still running nothing broke (it was just a format/notification blip).
        guard let device = bus.device, !bus.engine.isRunning, !inputs.isEmpty else { return }
        guard recoveryAllowed(bus.key) else {
            failBus(bus, reason: "device keeps changing configuration")
            return
        }
        do {
            for channel in inputs.values { channel.removeSink(for: bus) }
            try bus.setDevice(device)
            if bus.device != nil { for channel in inputs.values { channel.addSink(for: bus) } }
            syncBuses()
        } catch {
            failBus(bus, reason: error.localizedDescription)
        }
    }

    func setMasterDevice(_ device: AudioDevice?) throws {
        try assign(device, to: master)
    }

    func setMonitorDevice(id: UUID, device: AudioDevice?) throws {
        try assign(device, to: monitorBus(id))
    }

    func removeMonitor(id: UUID) {
        guard let bus = monitors.removeValue(forKey: id) else { return }
        for channel in inputs.values { channel.removeSink(for: bus) }
        bus.onConfigChange = nil
        try? bus.setDevice(nil)
        offline.removeValue(forKey: bus.key)
        refreshRunning()
    }

    private func monitorBus(_ id: UUID) -> OutputBus {
        if let existing = monitors[id] { return existing }
        let bus = OutputBus(key: "mon:\(id.uuidString)", meters: meters)
        bus.boost = monitorBoost
        bus.limiterEnabled = limiterEnabled
        bus.bufferFrames = bufferFrames
        applyEcho(to: bus)
        wire(bus)
        monitors[id] = bus
        return bus
    }

    private func assign(_ device: AudioDevice?, to bus: OutputBus) throws {
        if bus.device == device && (device == nil || bus.engine.isRunning || inputs.isEmpty) { return }

        for channel in inputs.values { channel.removeSink(for: bus) }
        do {
            try bus.setDevice(device)
        } catch {
            refreshRunning()
            throw error
        }
        if bus.device != nil {
            for channel in inputs.values { channel.addSink(for: bus) }
        }
        syncBuses()
    }

    func setMasterLevel(volume: Float, muted: Bool, echo: Bool) {
        master.rawVolume = volume
        master.muted = muted
        master.echoEnabled = echo
    }

    func setMonitorLevel(id: UUID, volume: Float, muted: Bool, echo: Bool) {
        let bus = monitorBus(id)
        bus.rawVolume = volume
        bus.muted = muted
        bus.echoEnabled = echo
    }

    /// Inputs (by UID) that this monitor must not play, e.g. your own microphone.
    func setMonitorMutedSources(id: UUID, _ uids: Set<String>) {
        let bus = monitorBus(id)
        guard bus.mutedSources != uids else { return }
        bus.mutedSources = uids
        for channel in inputs.values {
            channel.setSinkSilenced(for: bus, uids.contains(channel.device.uid))
        }
    }

    // MARK: Inputs

    func addInput(device: AudioDevice) throws {
        guard inputs[device.uid] == nil else { return }

        let channel = InputChannel(device: device, meters: meters, bufferFrames: bufferFrames)
        do {
            try channel.configure()
            for bus in allBuses where bus.device != nil { channel.addSink(for: bus) }
            try channel.start()
        } catch {
            channel.stop()
            throw error
        }

        let uid = device.uid
        channel.onFailure = { [weak self] reason in
            self?.failInput(uid: uid, name: device.name, reason: reason)
        }
        channel.onConfigChange = { [weak self] in
            self?.handleInputConfigChange(uid: uid)
        }
        inputs[uid] = channel
        updateWatchdog()
        syncBuses()
    }

    func removeInput(uid: String) {
        guard let channel = inputs.removeValue(forKey: uid) else { return }
        channel.onFailure = nil
        channel.onConfigChange = nil
        channel.stop()
        syncBuses()
        updateWatchdog()
    }

    private func handleInputConfigChange(uid: String) {
        // Only act if the hardware sample rate really changed; other notifications are ignored.
        guard let channel = inputs[uid], abs(channel.currentDeviceRate - channel.sampleRate) > 1 else { return }
        let device = channel.device
        guard recoveryAllowed(uid) else {
            failInput(uid: uid, name: device.name, reason: "device keeps changing configuration")
            return
        }
        // Rebuild the capture path once.
        removeInput(uid: uid)
        do {
            try addInput(device: device)
        } catch {
            failInput(uid: uid, name: device.name, reason: error.localizedDescription)
        }
    }

    /// Effective volume (0...1, already accounting for mute/solo) and pan (-1...1).
    func setInput(uid: String, volume: Float, pan: Float) {
        inputs[uid]?.setLevel(volume: volume, pan: pan)
    }

    // MARK: Watchdog (detects inputs that silently stop delivering audio)

    private func updateWatchdog() {
        if inputs.isEmpty {
            watchdog?.invalidate()
            watchdog = nil
        } else if watchdog == nil {
            lastWatchdogTick = Date()
            let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in self?.watchdogTick() }
            timer.tolerance = 1.0
            RunLoop.main.add(timer, forMode: .common)
            watchdog = timer
        }
    }

    private func watchdogTick() {
        let now = Date()
        let gap = now.timeIntervalSince(lastWatchdogTick)
        lastWatchdogTick = now
        if gap > 6 {
            // The Mac was asleep / the app was suspended: give every input a fresh grace period.
            inputs.values.forEach { $0.touch() }
            return
        }
        let stalled = inputs.filter { $0.value.secondsSinceLastBuffer() > 5 }
        for (uid, channel) in stalled {
            failInput(uid: uid, name: channel.device.name, reason: "stopped responding")
        }
    }

    // MARK: Engine lifecycle

    /// Starts bus engines that have a device and at least one input; stops the rest.
    /// A bus that fails to start is taken offline on its own; everything else keeps running.
    private func syncBuses() {
        let hasInputs = !inputs.isEmpty
        var failures: [(OutputBus, Error)] = []
        for bus in allBuses {
            if bus.device != nil && hasInputs {
                do { try bus.startEngine() } catch { failures.append((bus, error)) }
            } else {
                bus.stopEngine()
            }
        }
        refreshRunning()
        for (bus, error) in failures { failBus(bus, reason: error.localizedDescription) }
    }
    
    private func refreshRunning() {
        let running = !inputs.isEmpty && allBuses.contains { $0.engine.isRunning }
        if running != isRunning { isRunning = running }
    }
}
