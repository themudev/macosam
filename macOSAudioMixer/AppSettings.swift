//
//  AppSettings.swift
//  macOSAudioMixer
//
//  Created by Mauricio Alcala on 05/12/25.
//

import Foundation
import Combine

class AppSettings: ObservableObject {
    static let shared = AppSettings()
    
    @Published var defaultVolume: Double {
        didSet {
            UserDefaults.standard.set(defaultVolume, forKey: "defaultVolume")
        }
    }
    
    @Published var monitorGain: Double {
        didSet {
            UserDefaults.standard.set(monitorGain, forKey: "monitorGain")
        }
    }
    
    @Published var masterGain: Double {
        didSet {
            UserDefaults.standard.set(masterGain, forKey: "masterGain")
        }
    }
    
    /// Echo delay time in seconds
    @Published var echoTime: Double {
        didSet { UserDefaults.standard.set(echoTime, forKey: "echoTime") }
    }
    /// Echo repeats, 0...80 (%)
    @Published var echoFeedback: Double {
        didSet { UserDefaults.standard.set(echoFeedback, forKey: "echoFeedback") }
    }
    /// Echo wet/dry mix, 0...100 (%)
    @Published var echoMix: Double {
        didSet { UserDefaults.standard.set(echoMix, forKey: "echoMix") }
    }
    
    /// Hardware buffer size in frames: 128 (lowest latency) / 256 / 512 (safest).
    @Published var latencyFrames: Int {
        didSet { UserDefaults.standard.set(latencyFrames, forKey: "latencyFrames") }
    }

    @Published var limiterEnabled: Bool {
        didSet {
            UserDefaults.standard.set(limiterEnabled, forKey: "limiterEnabled")
        }
    }
    
    @Published var appearance: AppearanceMode {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: "appearance")
        }
    }
    
    private init() {
        // Load from UserDefaults or use defaults
        // Note: We use 'object(forKey:)' to check for existence, falling back if nil
        let defaults = UserDefaults.standard
        
        self.defaultVolume = defaults.object(forKey: "defaultVolume") as? Double ?? 0.25
        self.monitorGain = defaults.object(forKey: "monitorGain") as? Double ?? 15.0
        self.masterGain = defaults.object(forKey: "masterGain") as? Double ?? 1.0
        self.echoTime = defaults.object(forKey: "echoTime") as? Double ?? 0.3
        self.echoFeedback = defaults.object(forKey: "echoFeedback") as? Double ?? 35
        self.echoMix = defaults.object(forKey: "echoMix") as? Double ?? 30
        self.latencyFrames = defaults.object(forKey: "latencyFrames") as? Int ?? 256
        self.limiterEnabled = defaults.object(forKey: "limiterEnabled") as? Bool ?? true
        self.appearance = AppearanceMode(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
    }
}