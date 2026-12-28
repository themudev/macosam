//
//  ContentView.swift
//  macOSAudioMixer
//
//  Created by Mauricio Alcala on 05/12/25.
//

import SwiftUI

struct ContentView: View {
    
    @StateObject var viewModel = MixerViewModel()
    @ObservedObject private var appSettings = AppSettings.shared
    @State private var showPermissionAlert = false
    @State private var micPermissionStatus: PermissionsManager.MicPermissionStatus = .notDetermined
    @State private var showSettings = false
    @State private var rotateRefresh = false
    
    var body: some View {
        VStack(spacing: 0) {
            headerView
            loadingIndicatorView
            errorBanner
            
            if micPermissionStatus != .granted {
                permissionRequestView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                mainControlView
            }
        }
        .background(
            VisualEffectView(material: .underWindowBackground, blendingMode: .behindWindow)
                .ignoresSafeArea()
        )
        .frame(minWidth: 900, minHeight: 620)
        .preferredColorScheme(appSettings.appearance.colorScheme)
        .onAppear { checkPermissions() }
        .sheet(isPresented: $showSettings) {
            SettingsView(viewModel: viewModel)
                .preferredColorScheme(appSettings.appearance.colorScheme)
        }
    }
    
    // MARK: Header
    
    var headerView: some View {
        let live = viewModel.audioEngine.isRunning
        return HStack(spacing: 14) {
            Image(systemName: "slider.vertical.3")
                .font(.title2)
                .foregroundStyle(
                    LinearGradient(colors: [Theme.master, Theme.monitor],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
            
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("macOS Audio Mixer")
                        .font(.system(.title3, design: .rounded).bold())
                    
                    HStack(spacing: 4) {
                        Circle()
                            .fill(live ? Theme.live : Theme.standby)
                            .frame(width: 7, height: 7)
                        Text(live ? "LIVE" : "STANDBY")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(live ? Theme.live : Theme.standby)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background((live ? Theme.live : Theme.standby).opacity(0.14), in: Capsule())
                }
                Text("Multi-device router & level controller")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            
            Spacer()
            
            Button(action: {
                rotateRefresh = true
                viewModel.deviceManager.loadDevices()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { rotateRefresh = false }
            }) {
                Image(systemName: "arrow.clockwise")
                    .font(.title3)
                    .foregroundColor(.primary)
                    .rotationEffect(.degrees(rotateRefresh ? 360 : 0))
                    .animation(.easeInOut(duration: 0.8), value: rotateRefresh)
            }
            .buttonStyle(GrowingIconButton())
            .help("Scan Audio Devices")
            
            Button(action: { showSettings = true }) {
                Image(systemName: "gearshape")
                    .font(.title3)
                    .foregroundColor(.primary)
            }
            .buttonStyle(GrowingIconButton())
            .help("Settings")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(Theme.controlFill.opacity(0.5))
    }
    
    var loadingIndicatorView: some View {
        Group {
            if viewModel.deviceManager.isLoading {
                ProgressView().progressViewStyle(.linear).frame(height: 2)
            } else {
                Color.clear.frame(height: 2)
            }
        }
    }
    
    @ViewBuilder
    var errorBanner: some View {
        if let message = viewModel.errorMessage {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                Text(message)
                    .font(.system(size: 12))
                    .lineLimit(3)
                Spacer()
                Button { viewModel.errorMessage = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .help("Dismiss")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.15))
        }
    }
    
    // MARK: Permission
    
    var permissionRequestView: some View {
        VStack(spacing: 20) {
            Image(systemName: "mic.fill.badge.plus")
                .font(.system(size: 60))
                .foregroundStyle(Theme.master.gradient)
            
            Text("Microphone Permission Required")
                .font(.title2).bold()
            
            Text("This utility routes physical and virtual audio devices.\nTo configure input routes, macOS requires audio capture authorization.")
                .font(.body)
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
                .padding(.horizontal, 40)
            
            Button("Grant Microphone Access") {
                PermissionsManager.requestPermission { granted in
                    self.micPermissionStatus = granted ? .granted : .denied
                    if !granted { self.showPermissionAlert = true }
                }
            }
            .buttonStyle(ModernProminentButtonStyle())
            .alert("Permission Required", isPresented: $showPermissionAlert) {
                Button(role: .cancel) { } label: { Text("OK") }
            } message: {
                Text("Microphone access is essential for this app. Please grant permission in System Settings > Privacy & Security > Microphone.")
            }
        }
    }
    
    // MARK: Main
    
    var mainControlView: some View {
        HStack(alignment: .top, spacing: 20) {
            
            // Left: input channels
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("INPUT CHANNELS")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(viewModel.activeInputCount) Active")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(Theme.input)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Theme.input.opacity(0.15), in: Capsule())
                }
                
                ScrollView {
                    VStack(spacing: 10) {
                        if viewModel.deviceManager.inputDevices.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: "bolt.horizontal.circle")
                                    .font(.system(size: 30))
                                    .foregroundColor(.secondary)
                                Text("No audio inputs detected.")
                                    .foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 250)
                        } else {
                            ForEach(viewModel.deviceManager.inputDevices) { device in
                                DeviceRow(device: device, viewModel: viewModel, levels: viewModel.levelModel)
                            }
                        }
                    }
                    .padding(.trailing, 4)
                    .padding(.vertical, 2)
                }
            }
            .frame(maxWidth: .infinity)
            
            // Right: output busses
            ScrollView {
                VStack(spacing: 14) {
                    OutputBusCard(
                        busKey: "master",
                        title: "MASTER OUTPUT",
                        icon: "arrow.up.forward.circle.fill",
                        color: Theme.master,
                        selectedUID: viewModel.state.master.uid,
                        devices: viewModel.availableOutputs(excluding: "master"),
                        volume: viewModel.state.master.volume,
                        isMuted: viewModel.state.master.muted,
                        echoOn: viewModel.state.master.echo,
                        viewModel: viewModel,
                        levels: viewModel.levelModel,
                        offlineReason: viewModel.offlineReason(forBus: "master"),
                        onRetry: { viewModel.retry("master") },
                        onSelect: { viewModel.setMasterDevice(uid: $0) },
                        onVolume: { viewModel.setMasterVolume($0) },
                        onToggleMute: { viewModel.toggleMasterMute() },
                        onToggleEcho: { viewModel.toggleMasterEcho() },
                        onDelete: nil
                    )
                    
                    ForEach(Array(viewModel.state.monitors.enumerated()), id: \.element.id) { index, slot in
                        let key = "mon:\(slot.id.uuidString)"
                        OutputBusCard(
                            busKey: key,
                            title: "MONITOR \(index + 1)",
                            icon: "headphones.circle.fill",
                            color: Theme.monitor,
                            selectedUID: slot.uid,
                            devices: viewModel.availableOutputs(excluding: key),
                            volume: slot.volume,
                            isMuted: slot.muted,
                            echoOn: slot.echo,
                            viewModel: viewModel,
                            levels: viewModel.levelModel,
                            nullText: "No device (disabled)",
                            offlineReason: viewModel.offlineReason(forBus: key),
                            onRetry: { viewModel.retry(key) },
                            monitorID: slot.id,
                            onSelect: { viewModel.setMonitorDevice(id: slot.id, uid: $0) },
                            onVolume: { viewModel.setMonitorVolume(id: slot.id, $0) },
                            onToggleMute: { viewModel.toggleMonitorMute(id: slot.id) },
                            onToggleEcho: { viewModel.toggleMonitorEcho(id: slot.id) },
                            onDelete: { withAnimation { viewModel.removeMonitor(id: slot.id) } }
                        )
                    }
                    
                    Button {
                        withAnimation { viewModel.addMonitor() }
                    } label: {
                        Label("Add Monitor (\(viewModel.state.monitors.count)/\(MixerLimits.maxMonitors))",
                              systemImage: "plus.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .foregroundColor(viewModel.canAddMonitor ? Theme.monitor : .secondary)
                            .background(
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                                    .foregroundColor(viewModel.canAddMonitor ? Theme.monitor.opacity(0.6) : Theme.cardStroke)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!viewModel.canAddMonitor)
                    .help(viewModel.canAddMonitor ? "Add another monitor output" : "Maximum of \(MixerLimits.maxMonitors) monitors")
                    
                    instructionsCard
                }
                .padding(.vertical, 2)
                .padding(.trailing, 2)
            }
            .frame(width: 320)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
    
    var instructionsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("SYSTEM CABLING TIP", systemImage: "info.circle.fill")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.secondary)
            
            VStack(alignment: .leading, spacing: 4) {
                Text("1. Route Mac Sound Output -> BlackHole 2ch.")
                Text("2. Check 'BlackHole 2ch' in Input Channels.")
                Text("3. Set Master Output to a *different* virtual cable for Zoom/OBS.")
                Text("4. Add a Monitor for each pair of headphones/speakers.")
            }
            .font(.system(size: 10))
            .foregroundColor(.secondary)
            .lineSpacing(2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(cornerRadius: 8)
    }
    
    func checkPermissions() {
        micPermissionStatus = PermissionsManager.getStatus()
        if micPermissionStatus == .notDetermined {
            PermissionsManager.requestPermission { granted in
                self.micPermissionStatus = granted ? .granted : .denied
            }
        }
    }
}

// MARK: - Meter

struct MeterBar: View {
    let key: String
    @ObservedObject var levels: LevelModel
    var height: CGFloat = 4
    
    var body: some View {
        let level = CGFloat(levels.levels[key] ?? 0)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.meterTrack)
                LinearGradient(
                    stops: [
                        .init(color: .green, location: 0.0),
                        .init(color: .green, location: 0.65),
                        .init(color: .yellow, location: 0.82),
                        .init(color: .red, location: 1.0)
                    ],
                    startPoint: .leading, endPoint: .trailing
                )
                .frame(width: geo.size.width)
                .mask(alignment: .leading) {
                    Rectangle().frame(width: geo.size.width * level)
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - Tags

struct TagChip: View {
    let tag: DeviceTag
    
    var body: some View {
        if !tag.text.isEmpty {
            let tint = tag.color ?? .secondary
            Text(tag.text)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .foregroundColor(tint)
                .background(tint.opacity(0.16), in: Capsule())
                .overlay(Capsule().stroke(tint.opacity(0.35), lineWidth: 0.5))
        }
    }
}

/// Popover to edit a device's text tag + color tag (and optionally pan for inputs).
struct TagEditor: View {
    let uid: String
    let deviceName: String
    @ObservedObject var viewModel: MixerViewModel
    var panFor: AudioDevice? = nil
    
    var body: some View {
        let tag = viewModel.tag(for: uid)
        VStack(alignment: .leading, spacing: 12) {
            Text(deviceName)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            
            VStack(alignment: .leading, spacing: 4) {
                Text("LABEL").font(.system(size: 9, weight: .bold)).foregroundColor(.secondary)
                TextField("e.g. Host, Guest, Game", text: Binding(
                    get: { tag.text },
                    set: { var t = tag; t.text = String($0.prefix(MixerLimits.maxTagLength)); viewModel.setTag(uid: uid, t) }
                ))
                .textFieldStyle(.roundedBorder)
            }
            
            VStack(alignment: .leading, spacing: 6) {
                Text("COLOR").font(.system(size: 9, weight: .bold)).foregroundColor(.secondary)
                HStack(spacing: 7) {
                    swatch(nil, tag: tag)
                    ForEach(TagColor.allCases) { swatch($0, tag: tag) }
                }
            }
            
            if let device = panFor {
                let pan = viewModel.settings(for: device).pan
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("PAN").font(.system(size: 9, weight: .bold)).foregroundColor(.secondary)
                        Spacer()
                        Text(panLabel(pan)).font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary)
                        Button("Center") { viewModel.setInputPan(for: device, pan: 0) }
                            .buttonStyle(.link).font(.system(size: 10))
                            .disabled(pan == 0)
                    }
                    HStack(spacing: 6) {
                        Text("L").font(.system(size: 10)).foregroundColor(.secondary)
                        Slider(value: Binding(get: { pan }, set: { viewModel.setInputPan(for: device, pan: $0) }), in: -1...1)
                        Text("R").font(.system(size: 10)).foregroundColor(.secondary)
                    }
                }
            }
            
            if !tag.isEmpty {
                Button("Clear label & color") { viewModel.setTag(uid: uid, DeviceTag()) }
                    .buttonStyle(.link).font(.system(size: 11))
            }
        }
        .padding(14)
        .frame(width: 260)
    }
    
    private func panLabel(_ pan: Float) -> String {
        if abs(pan) < 0.01 { return "C" }
        return pan < 0 ? "L\(Int(-pan * 100))" : "R\(Int(pan * 100))"
    }
    
    private func swatch(_ color: TagColor?, tag: DeviceTag) -> some View {
        let selected = tag.colorName == color?.rawValue
        return Button {
            var t = tag
            t.colorName = color?.rawValue
            viewModel.setTag(uid: uid, t)
        } label: {
            ZStack {
                Circle().fill(color?.color ?? Color.clear)
                if color == nil {
                    Circle().strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1)
                    Image(systemName: "slash.circle").font(.system(size: 9)).foregroundColor(.secondary)
                }
            }
            .frame(width: 18, height: 18)
            .overlay(Circle().stroke(Color.primary, lineWidth: selected ? 2 : 0).padding(-3))
        }
        .buttonStyle(.plain)
        .help(color?.rawValue.capitalized ?? "No color")
    }
}

// MARK: - Input row

struct DeviceRow: View {
    let device: AudioDevice
    @ObservedObject var viewModel: MixerViewModel
    @ObservedObject var levels: LevelModel
    @State private var showEditor = false
    
    var body: some View {
        let isSelected = viewModel.isSelected(device)
        let s = viewModel.settings(for: device)
        let tag = viewModel.tag(for: device.uid)
        let silenced = s.muted || s.volume == 0
        let offlineReason = viewModel.offlineReason(forInput: device.uid)
        
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button(action: { viewModel.toggleInput(device) }) {
                    HStack(spacing: 8) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 16))
                            .foregroundColor(isSelected ? Theme.input : .secondary)
                        Text(device.name)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                            .foregroundColor(isSelected ? .primary : .secondary)
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                
                TagChip(tag: tag)
                
                if viewModel.hasFeedbackRisk(device) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                        .help("This device is also one of your outputs. It is not routed to that output (that would cause an echo), but check for other loops.")
                }
                
                Spacer(minLength: 4)
                
                if isSelected && offlineReason == nil {
                    toggleButton("S", active: s.solo, tint: .yellow, help: "Solo") {
                        viewModel.toggleInputSolo(for: device)
                    }
                    iconToggle(s.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                               active: s.muted, tint: .red, help: s.muted ? "Unmute" : "Mute") {
                        viewModel.toggleInputMute(for: device)
                    }
                }
                
                Button { showEditor.toggle() } label: {
                    Image(systemName: tag.isEmpty ? "tag" : "tag.fill")
                        .font(.system(size: 11))
                        .foregroundColor(tag.color ?? .secondary)
                        .frame(width: 26, height: 22)
                        .background(Theme.controlFill, in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .help(isSelected ? "Label, color and pan" : "Label and color")
                .popover(isPresented: $showEditor, arrowEdge: .trailing) {
                    TagEditor(uid: device.uid, deviceName: device.name, viewModel: viewModel,
                              panFor: isSelected ? device : nil)
                }
            }
            
            if isSelected, let reason = offlineReason {
                offlineNotice(reason: reason, retry: { viewModel.retry(device.uid) })
            } else if isSelected {
                HStack(spacing: 10) {
                    VStack(spacing: 3) {
                        Slider(
                            value: Binding(
                                get: { s.volume },
                                set: { viewModel.setInputVolume(for: device, volume: $0) }
                            ),
                            in: 0...1
                        )
                        .tint(Theme.input)
                        .disabled(s.muted)
                        MeterBar(key: "in:\(device.uid)", levels: levels)
                    }
                    Text("\(Int(s.volume * 100))%")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(silenced ? .secondary.opacity(0.6) : .primary)
                        .frame(width: 38, alignment: .trailing)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(offlineReason != nil ? Color.red.opacity(0.08) : (isSelected ? Theme.input.opacity(0.08) : Theme.cardFill))
        )
        .overlay(alignment: .leading) {
            if let color = tag.color {
                RoundedRectangle(cornerRadius: 2).fill(color)
                    .frame(width: 3)
                    .padding(.vertical, 8)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(offlineReason != nil ? Color.red.opacity(0.45) : (isSelected ? Theme.input.opacity(0.35) : Theme.cardStroke), lineWidth: 1)
        )
        .animation(.easeInOut(duration: 0.15), value: isSelected)
    }
    
    private func toggleButton(_ label: String, active: Bool, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(active ? .black : .secondary)
                .frame(width: 26, height: 22)
                .background(active ? tint : Theme.controlFill, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help(help)
    }
    
    private func iconToggle(_ symbol: String, active: Bool, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .foregroundColor(active ? tint : .secondary)
                .frame(width: 26, height: 22)
                .background(active ? tint.opacity(0.18) : Theme.controlFill, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - Output card (Master / Monitor)

struct OutputBusCard: View {
    let busKey: String
    let title: String
    let icon: String
    let color: Color
    let selectedUID: String?
    let devices: [AudioDevice]
    let volume: Float
    let isMuted: Bool
    let echoOn: Bool
    @ObservedObject var viewModel: MixerViewModel
    @ObservedObject var levels: LevelModel
    var nullText: String = "Select output destination…"
    var offlineReason: String? = nil
    var onRetry: (() -> Void)? = nil
    var monitorID: UUID? = nil
    let onSelect: (String?) -> Void
    let onVolume: (Float) -> Void
    let onToggleMute: () -> Void
    let onToggleEcho: () -> Void
    let onDelete: (() -> Void)?
    
    @State private var showEditor = false
    @State private var showSources = false
    
    var body: some View {
        let tag = viewModel.tag(for: selectedUID)
        let isMissing = selectedUID != nil && !devices.contains { $0.uid == selectedUID }
        
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundColor(color)
                    .font(.title3)
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.secondary)
                
                TagChip(tag: tag)
                Spacer(minLength: 2)
                
                if selectedUID != nil && !isMissing && !isMuted && offlineReason == nil {
                    Text("ACTIVE")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(color.opacity(0.14), in: Capsule())
                }
                
                if let uid = selectedUID {
                    Button { showEditor.toggle() } label: {
                        Image(systemName: tag.isEmpty ? "tag" : "tag.fill")
                            .font(.system(size: 11))
                            .foregroundColor(tag.color ?? .secondary)
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help("Label and color")
                    .popover(isPresented: $showEditor, arrowEdge: .leading) {
                        TagEditor(uid: uid,
                                  deviceName: devices.first { $0.uid == uid }?.name ?? "Output device",
                                  viewModel: viewModel)
                    }
                }
                
                if let onDelete = onDelete {
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help("Delete this monitor")
                }
            }
            
            Picker("", selection: Binding<String?>(get: { selectedUID }, set: { onSelect($0) })) {
                Text(nullText).tag(String?.none)
                if isMissing, let uid = selectedUID {
                    Text("⚠︎ Disconnected device").tag(String?.some(uid))
                }
                ForEach(devices) { dev in
                    Text(dev.name).tag(String?.some(dev.uid))
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            
            if let reason = offlineReason {
                offlineNotice(reason: reason, retry: onRetry)
            } else if selectedUID != nil {
                HStack(spacing: 10) {
                    Button(action: onToggleMute) {
                        Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 11))
                            .foregroundColor(isMuted ? .red : .secondary)
                            .frame(width: 28, height: 24)
                            .background(isMuted ? Color.red.opacity(0.18) : Theme.controlFill,
                                        in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                    .help(isMuted ? "Unmute" : "Mute")
                    
                    VStack(spacing: 3) {
                        Slider(value: Binding(get: { volume }, set: { onVolume($0) }), in: 0...1)
                            .tint(color)
                            .disabled(isMuted)
                        MeterBar(key: busKey, levels: levels)
                    }
                    
                    Text("\(Int(volume * 100))%")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(isMuted ? .secondary.opacity(0.6) : .primary)
                        .frame(width: 38, alignment: .trailing)
                }
                
                Button(action: onToggleEcho) {
                    Label(echoOn ? "Remove Echo" : "Add Echo", systemImage: echoOn ? "waveform.badge.minus" : "waveform.badge.plus")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .foregroundColor(echoOn ? color : .secondary)
                        .background(echoOn ? color.opacity(0.15) : Theme.controlFill, in: Capsule())
                }
                .buttonStyle(.plain)
                .help(echoOn ? "Remove the echo effect from this output" : "Add an echo effect to this output (tune it in Settings)")
                
                if let monitorID = monitorID {
                    let mutedCount = viewModel.mutedSourceCount(monitor: monitorID)
                    Button { showSources.toggle() } label: {
                        Label(mutedCount > 0 ? "Sources · \(mutedCount) muted" : "Sources", systemImage: "ear")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .foregroundColor(mutedCount > 0 ? .orange : .secondary)
                            .background(mutedCount > 0 ? Color.orange.opacity(0.15) : Theme.controlFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Choose which inputs you hear in this monitor (e.g. mute your own mic)")
                    .popover(isPresented: $showSources, arrowEdge: .leading) {
                        MonitorSourcesPopover(monitorID: monitorID, viewModel: viewModel)
                    }
                }
            } else {
                Text("Choose a hardware or virtual output above to route this mix.")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .padding(.vertical, 2)
            }
        }
        .padding(14)
        .cardStyle(cornerRadius: 10, tint: selectedUID != nil ? color : nil)
    }
}

// MARK: - Offline notice

/// Shown in place of the controls when a device failed. Only that device is affected.
func offlineNotice(reason: String, retry: (() -> Void)?) -> some View {
    HStack(spacing: 8) {
        Image(systemName: "bolt.slash.fill").foregroundColor(.red)
        VStack(alignment: .leading, spacing: 1) {
            Text("OFFLINE").font(.system(size: 9, weight: .bold)).foregroundColor(.red)
            Text(reason).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(2)
        }
        Spacer()
        if let retry = retry {
            Button("Retry", action: retry)
                .controlSize(.small)
        }
    }
}

// MARK: - Monitor sources

struct MonitorSourcesPopover: View {
    let monitorID: UUID
    @ObservedObject var viewModel: MixerViewModel
    
    var body: some View {
        let inputs = viewModel.selectedPresentInputs
        VStack(alignment: .leading, spacing: 10) {
            Text("Hear in this monitor").font(.headline)
            Text("Switch a source off to keep it out of this output only. It still goes to the Master and your other monitors.")
                .font(.caption).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            
            if inputs.isEmpty {
                Text("Select some input channels first.")
                    .font(.system(size: 12)).foregroundColor(.secondary)
                    .padding(.vertical, 6)
            } else {
                ForEach(inputs) { device in
                    let heard = !viewModel.isSourceMuted(monitor: monitorID, uid: device.uid)
                    HStack(spacing: 8) {
                        Image(systemName: heard ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            .foregroundColor(heard ? Theme.input : .orange)
                            .frame(width: 18)
                        Text(device.name).font(.system(size: 12)).lineLimit(1)
                        TagChip(tag: viewModel.tag(for: device.uid))
                        Spacer(minLength: 6)
                        Toggle("", isOn: Binding(
                            get: { heard },
                            set: { viewModel.setSourceHeard(monitor: monitorID, uid: device.uid, heard: $0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}

// MARK: - Style helpers

extension View {
    func cardStyle(cornerRadius: CGFloat, tint: Color? = nil) -> some View {
        self
            .background(Theme.cardFill, in: RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(tint?.opacity(0.35) ?? Theme.cardStroke, lineWidth: 1)
            )
    }
}

struct GrowingIconButton: ButtonStyle {
    @State private var isHovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 30, height: 30)
            .background(isHovered ? Theme.controlFill : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            .onHover { isHovered = $0 }
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
    }
}

struct ModernProminentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                LinearGradient(colors: [.purple, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .foregroundColor(.white)
            .font(.body.bold())
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
    }
}

// NSViewRepresentable for the window background (follows light / dark appearance)
struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }
    
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
