//
//  SettingsView.swift
//  macOSAudioMixer
//
//  Created by Mauricio Alcala on 05/12/25.
//

import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: MixerViewModel
    @ObservedObject var settings = AppSettings.shared
    @Environment(\.dismiss) private var dismiss
    @State private var confirmReset = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings")
                .font(.title2).bold()
                .padding(.bottom, 14)
            
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    
                    section("Appearance") {
                        Picker("", selection: $settings.appearance) {
                            ForEach(AppearanceMode.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    
                    section("Latency",
                            note: "Smaller buffers mean less delay in your monitors but more CPU, and may crackle on slow or Bluetooth devices. Changing this briefly restarts audio. It sets the devices' hardware buffer, so other apps using the same devices are affected too.") {
                        Picker("", selection: $settings.latencyFrames) {
                            Text("Lowest (128)").tag(128)
                            Text("Low (256)").tag(256)
                            Text("Safe (512)").tag(512)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }

                    section("Default Input Volume: \(Int(settings.defaultVolume * 100))%",
                            note: "Initial volume for newly added inputs.") {
                        Slider(value: $settings.defaultVolume, in: 0...1)
                    }
                    
                    section("Monitor Gain Boost: \(String(format: "%.1fx", settings.monitorGain))",
                            note: "Software pre-amp for every monitor output.") {
                        Slider(value: $settings.monitorGain, in: 1.0...30.0, step: 0.5)
                    }
                    
                    section("Master Gain Boost: \(String(format: "%.1fx", settings.masterGain))",
                            note: "Software pre-amp for the master output.") {
                        Slider(value: $settings.masterGain, in: 1.0...5.0, step: 0.1)
                    }
                    
                    section("Echo Effect",
                            note: "Applies to any output where you click \"Add Echo\". Remove it with the same button.") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack { Text("Delay"); Spacer(); Text("\(Int(settings.echoTime * 1000)) ms").foregroundColor(.secondary) }
                            Slider(value: $settings.echoTime, in: 0.05...1.0, step: 0.01)
                            HStack { Text("Repeats"); Spacer(); Text("\(Int(settings.echoFeedback))%").foregroundColor(.secondary) }
                            Slider(value: $settings.echoFeedback, in: 0...80, step: 1)
                            HStack { Text("Mix"); Spacer(); Text("\(Int(settings.echoMix))%").foregroundColor(.secondary) }
                            Slider(value: $settings.echoMix, in: 0...100, step: 1)
                        }
                        .font(.system(size: 12))
                    }
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Peak limiter on outputs", isOn: $settings.limiterEnabled)
                        Text("Prevents harsh clipping when gain boosts push the signal past full scale.")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    
                    Divider()
                    
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Reset").font(.headline)
                        Text("Deselects every input and output device, removes extra monitors and resets all volumes, mutes, solos and pans. Labels and colors are kept.")
                            .font(.caption).foregroundColor(.secondary)
                        Button(role: .destructive) { confirmReset = true } label: {
                            Label("Reset All Devices & Levels", systemImage: "arrow.counterclockwise")
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(.trailing, 6)
            }
            
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 12)
        }
        .padding(20)
        .frame(width: 440, height: 600)
        .confirmationDialog("Reset the mixer?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset Everything", role: .destructive) { viewModel.resetAll() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("All inputs and outputs will be deselected and all levels reset.")
        }
    }
    
    private func section<Content: View>(_ title: String, note: String? = nil,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            content()
            if let note = note {
                Text(note).font(.caption).foregroundColor(.secondary)
            }
        }
    }
}
