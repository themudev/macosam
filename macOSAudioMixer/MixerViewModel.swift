//
//  MixerViewModel.swift
//  macOSAudioMixer
//
//  Created by Mauricio Alcala on 05/12/25.
//

import Foundation
import Combine
import CoreAudio
import AppKit

private let stateKey = "mixerState.v2"

/// Meter values live in their own object so 20 Hz updates only redraw the meter bars.
final class LevelModel: ObservableObject {
    /// Smoothed 0...1 values keyed by "in:<uid>", "master", "mon:<uuid>".
    @Published var levels: [String: Float] = [:]
}

/// Owns all user-facing state. The UI edits `state`; `reconcile()` then makes the audio engine
/// match it (adding/removing inputs, switching outputs, applying levels). Because devices are
/// referenced by UID, unplugging a device pauses it and re-plugging resumes it automatically.
class MixerViewModel: ObservableObject {
    
    let deviceManager = DeviceManager()
    let audioEngine = AudioEngine()
    let settings = AppSettings.shared
    
    @Published private(set) var state: MixerState {
        didSet {
            guard state != oldValue else { return }
            saveDebounced()
            if !isReconciling { reconcile() }
        }
    }
    
    let levelModel = LevelModel()
    
    /// Last error to show to the user (dismissible).
    @Published var errorMessage: String?
    
    private var cancellables = Set<AnyCancellable>()
    private var saveWorkItem: DispatchWorkItem?
    private var isReconciling = false
    private var meterTimer: AnyCancellable?
    private var engineRunning = false
    private var appVisible = true
    
    init() {
        if let data = UserDefaults.standard.data(forKey: stateKey),
           let saved = try? JSONDecoder().decode(MixerState.self, from: data) {
            state = saved
        } else {
            state = MixerState()
        }
        
        // Forward nested ObservableObject changes so views using them refresh.
        audioEngine.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        deviceManager.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        
        // Engine settings
        audioEngine.masterBoost = Float(settings.masterGain)
        audioEngine.monitorBoost = Float(settings.monitorGain)
        audioEngine.limiterEnabled = settings.limiterEnabled
        audioEngine.bufferFrames = UInt32(settings.latencyFrames)
        settings.$latencyFrames.dropFirst()
            .sink { [weak self] frames in
                guard let self = self else { return }
                // New buffer size takes effect when devices are reopened.
                self.audioEngine.bufferFrames = UInt32(frames)
                self.audioEngine.releaseAll()
                self.reconcile()
            }
            .store(in: &cancellables)
        audioEngine.setEchoParameters(time: settings.echoTime, feedback: settings.echoFeedback, mix: settings.echoMix)
        Publishers.CombineLatest3(settings.$echoTime, settings.$echoFeedback, settings.$echoMix)
            .dropFirst()
            .sink { [weak self] t, f, m in self?.audioEngine.setEchoParameters(time: t, feedback: f, mix: m) }
            .store(in: &cancellables)
        settings.$masterGain.dropFirst()
            .sink { [weak self] in self?.audioEngine.masterBoost = Float($0) }
            .store(in: &cancellables)
        settings.$monitorGain.dropFirst()
            .sink { [weak self] in self?.audioEngine.monitorBoost = Float($0) }
            .store(in: &cancellables)
        settings.$limiterEnabled.dropFirst()
            .sink { [weak self] in self?.audioEngine.limiterEnabled = $0 }
            .store(in: &cancellables)
        
        // Devices that fail go offline individually; tell the user, keep everything else running.
        audioEngine.onError = { [weak self] message in self?.report(message) }
        
        // Whenever the device list changes (launch, hot-plug, manual refresh), retry offline devices
        // and re-apply the saved state.
        deviceManager.$inputDevices
            .combineLatest(deviceManager.$outputDevices)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                self?.audioEngine.clearOffline()
                self?.reconcile()
            }
            .store(in: &cancellables)
        
        startMeters()
    }
    
    // MARK: - Queries
    
    func device(uid: String?, in list: [AudioDevice]) -> AudioDevice? {
        guard let uid = uid else { return nil }
        return list.first { $0.uid == uid }
    }
    
    func isSelected(_ device: AudioDevice) -> Bool {
        state.selectedInputs.contains(device.uid)
    }
    
    func settings(for device: AudioDevice) -> InputSettings {
        state.inputs[device.uid] ?? InputSettings(volume: Float(settings.defaultVolume))
    }
    
    func tag(for uid: String?) -> DeviceTag {
        guard let uid = uid else { return DeviceTag() }
        return state.tags[uid] ?? DeviceTag()
    }
    
    var activeInputCount: Int {
        selectedPresentInputs.filter { !audioEngine.isOffline($0.uid) }.count
    }
    
    /// Selected inputs that are currently connected.
    var selectedPresentInputs: [AudioDevice] {
        deviceManager.inputDevices.filter { state.selectedInputs.contains($0.uid) }
    }
    
    // MARK: Offline devices
    
    func offlineReason(forInput uid: String) -> String? { audioEngine.offline[uid] }
    func offlineReason(forBus key: String) -> String? { audioEngine.offline[key] }
    
    /// Try an offline input/output again.
    func retry(_ key: String) {
        audioEngine.clearOffline(key)
        errorMessage = nil
        reconcile()
    }
    
    /// Outputs a given bus may choose: everything not already used by another bus.
    func availableOutputs(excluding busKey: String) -> [AudioDevice] {
        var used = Set<String>()
        if busKey != "master", let uid = state.master.uid { used.insert(uid) }
        for slot in state.monitors where "mon:\(slot.id.uuidString)" != busKey {
            if let uid = slot.uid { used.insert(uid) }
        }
        return deviceManager.outputDevices.filter { !used.contains($0.uid) }
    }
    
    /// True if this input is audible and its device is also an output of the mixer (feedback loop).
    func hasFeedbackRisk(_ device: AudioDevice) -> Bool {
        guard isSelected(device) else { return false }
        let s = settings(for: device)
        if s.muted || s.volume == 0 { return false }
        let outputUIDs = ([state.master.uid] + state.monitors.map { $0.uid }).compactMap { $0 }
        return outputUIDs.contains(device.uid)
    }
    
    // MARK: - Input actions
    
    func toggleInput(_ device: AudioDevice) {
        var s = state
        if let index = s.selectedInputs.firstIndex(of: device.uid) {
            s.selectedInputs.remove(at: index)
            audioEngine.clearOffline(device.uid)
        } else {
            s.selectedInputs.append(device.uid)
            if s.inputs[device.uid] == nil {
                s.inputs[device.uid] = InputSettings(volume: Float(settings.defaultVolume))
            }
        }
        state = s
    }
    
    func setInputVolume(for device: AudioDevice, volume: Float) {
        updateInput(device) { $0.volume = volume }
    }
    
    func toggleInputMute(for device: AudioDevice) {
        updateInput(device) { $0.muted.toggle() }
    }
    
    func toggleInputSolo(for device: AudioDevice) {
        updateInput(device) { $0.solo.toggle() }
    }
    
    func setInputPan(for device: AudioDevice, pan: Float) {
        updateInput(device) { $0.pan = pan }
    }
    
    private func updateInput(_ device: AudioDevice, _ change: (inout InputSettings) -> Void) {
        var s = state
        var entry = s.inputs[device.uid] ?? InputSettings(volume: Float(settings.defaultVolume))
        change(&entry)
        s.inputs[device.uid] = entry
        state = s
    }
    
    // MARK: - Output actions
    
    func setMasterDevice(uid: String?) {
        var s = state
        s.master.uid = uid
        state = s
    }
    func setMasterVolume(_ volume: Float) {
        var s = state; s.master.volume = volume; state = s
    }
    func toggleMasterMute() {
        var s = state; s.master.muted.toggle(); state = s
    }
    
    func toggleMasterEcho() {
        var s = state; s.master.echo.toggle(); state = s
    }
    func toggleMonitorEcho(id: UUID) { updateMonitor(id) { $0.echo.toggle() } }
    
    func setMonitorDevice(id: UUID, uid: String?) { updateMonitor(id) { $0.uid = uid } }
    func setMonitorVolume(id: UUID, _ volume: Float) { updateMonitor(id) { $0.volume = volume } }
    func toggleMonitorMute(id: UUID) { updateMonitor(id) { $0.muted.toggle() } }
    
    private func updateMonitor(_ id: UUID, _ change: (inout MonitorSlot) -> Void) {
        var s = state
        guard let index = s.monitors.firstIndex(where: { $0.id == id }) else { return }
        change(&s.monitors[index])
        state = s
    }
    
    // MARK: - Monitor source muting
    
    func isSourceMuted(monitor id: UUID, uid: String) -> Bool {
        state.monitors.first { $0.id == id }?.mutedSources.contains(uid) ?? false
    }
    
    func mutedSourceCount(monitor id: UUID) -> Int {
        let present = Set(selectedPresentInputs.map { $0.uid })
        return state.monitors.first { $0.id == id }?.mutedSources.filter { present.contains($0) }.count ?? 0
    }
    
    func setSourceHeard(monitor id: UUID, uid: String, heard: Bool) {
        updateMonitor(id) { slot in
            slot.mutedSources.removeAll { $0 == uid }
            if !heard { slot.mutedSources.append(uid) }
        }
    }
    
    var canAddMonitor: Bool { state.monitors.count < MixerLimits.maxMonitors }
    
    func addMonitor() {
        guard canAddMonitor else { return }
        var s = state
        s.monitors.append(MonitorSlot())
        state = s
    }
    
    func removeMonitor(id: UUID) {
        var s = state
        s.monitors.removeAll { $0.id == id }
        state = s
    }
    
    // MARK: - Tags
    
    func setTag(uid: String, _ tag: DeviceTag) {
        var s = state
        var clean = tag
        clean.text = String(tag.text.prefix(MixerLimits.maxTagLength))
        if clean.isEmpty { s.tags.removeValue(forKey: uid) } else { s.tags[uid] = clean }
        state = s
    }
    
    // MARK: - Reset
    
    /// Deselects every input and output, removes extra monitors and resets all levels.
    /// Tags are kept (they are labels, not mix settings).
    func resetAll() {
        var s = MixerState()
        s.tags = state.tags
        state = s
    }
    
    // MARK: - Reconcile (state -> engine)
    
    private func reconcile() {
        isReconciling = true
        defer { isReconciling = false }
        
        let inputList = deviceManager.inputDevices
        let outputList = deviceManager.outputDevices
        
        // --- Inputs ---
        let presentInputs = Dictionary(inputList.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        let wanted = Set(state.selectedInputs.filter { presentInputs[$0] != nil })
        
        for uid in audioEngine.activeInputUIDs where !wanted.contains(uid) {
            audioEngine.removeInput(uid: uid)
        }
        for uid in state.selectedInputs
        where wanted.contains(uid) && !audioEngine.isInputActive(uid: uid) && !audioEngine.isOffline(uid) {
            guard let device = presentInputs[uid] else { continue }
            do {
                try audioEngine.addInput(device: device)
            } catch {
                // Only this device goes offline; the rest of the mixer keeps running.
                audioEngine.markOffline(uid, reason: error.localizedDescription)
                report("\"\(device.name)\" went offline: \(error.localizedDescription)")
            }
        }
        
        // Levels (volume / mute / solo / pan)
        let active = state.selectedInputs.filter { audioEngine.isInputActive(uid: $0) }
        let anySolo = active.contains { state.inputs[$0]?.solo == true }
        for uid in active {
            let s = state.inputs[uid] ?? InputSettings(volume: Float(settings.defaultVolume))
            let silenced = s.muted || (anySolo && !s.solo)
            audioEngine.setInput(uid: uid, volume: silenced ? 0 : s.volume, pan: s.pan)
        }
        
        // --- Outputs ---
        var usedOutputs = Set<String>()
        
        let masterDevice = audioEngine.isOffline("master") ? nil : device(uid: state.master.uid, in: outputList)
        applyOutput(masterDevice, key: "master",
                    apply: { try self.audioEngine.setMasterDevice($0) })
        if let d = masterDevice { usedOutputs.insert(d.uid) }
        audioEngine.setMasterLevel(volume: state.master.volume, muted: state.master.muted, echo: state.master.echo)
        
        let slotIDs = Set(state.monitors.map { $0.id })
        for id in audioEngine.monitorIDs where !slotIDs.contains(id) {
            audioEngine.removeMonitor(id: id)
        }
        for slot in state.monitors {
            let key = "mon:\(slot.id.uuidString)"
            var device = audioEngine.isOffline(key) ? nil : device(uid: slot.uid, in: outputList)
            if let d = device, usedOutputs.contains(d.uid) { device = nil }   // never share a device
            if let d = device { usedOutputs.insert(d.uid) }
            applyOutput(device, key: key,
                        apply: { try self.audioEngine.setMonitorDevice(id: slot.id, device: $0) })
            audioEngine.setMonitorMutedSources(id: slot.id, Set(slot.mutedSources))
            audioEngine.setMonitorLevel(id: slot.id, volume: slot.volume, muted: slot.muted, echo: slot.echo)
        }
    }
    
    private func applyOutput(_ device: AudioDevice?, key: String, apply: (AudioDevice?) throws -> Void) {
        do {
            try apply(device)
        } catch {
            // Only this output goes offline (with a Retry button); everything else keeps running.
            audioEngine.markOffline(key, reason: error.localizedDescription)
            report("\(device.map { "\"\($0.name)\"" } ?? "Output") went offline: \(error.localizedDescription)")
        }
    }
    
    private func report(_ message: String) {
        print("⚠️ \(message)")
        DispatchQueue.main.async { self.errorMessage = message }
    }
    
    // MARK: - Meters
    
    /// Meters only run while audio is flowing AND the window is actually visible,
    /// so an idle or hidden app does no per-frame work.
    private func startMeters() {
        audioEngine.$isRunning
            .sink { [weak self] running in
                self?.engineRunning = running
                self?.updateMeterTimer()
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeOcclusionStateNotification)
            .sink { [weak self] _ in
                self?.appVisible = NSApplication.shared.occlusionState.contains(.visible)
                self?.updateMeterTimer()
            }
            .store(in: &cancellables)
    }
    
    private func updateMeterTimer() {
        let shouldRun = engineRunning && appVisible
        audioEngine.meters.isEnabled = shouldRun
        if shouldRun {
            if meterTimer == nil {
                meterTimer = Timer.publish(every: 1.0 / 20.0, on: .main, in: .common)
                    .autoconnect()
                    .sink { [weak self] _ in self?.tickMeters() }
            }
        } else {
            meterTimer = nil
            _ = audioEngine.meters.drain()
            if !levelModel.levels.isEmpty { levelModel.levels = [:] }
        }
    }
    
    private func tickMeters() {
        let raw = audioEngine.meters.drain()
        var next: [String: Float] = [:]
        var changed = false
        
        for (key, peak) in raw {
            // dBFS -> 0...1 over a 60 dB range, fast attack / slow release
            let db = peak > 0.00001 ? 20 * log10(peak) : -120
            let target = max(0, min(1, (db + 60) / 60))
            let previous = levelModel.levels[key] ?? 0
            let value = target > previous ? target : max(target, previous - 0.06)
            let rounded = value < 0.01 ? 0 : value
            next[key] = rounded
            if abs(rounded - previous) > 0.004 { changed = true }
        }
        if Set(next.keys) != Set(levelModel.levels.keys) { changed = true }
        if changed { levelModel.levels = next }
    }
    
    // MARK: - Persistence
    
    private func saveDebounced() {
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, let data = try? JSONEncoder().encode(self.state) else { return }
            UserDefaults.standard.set(data, forKey: stateKey)
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }
}
