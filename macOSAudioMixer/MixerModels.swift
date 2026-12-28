//
//  MixerModels.swift
//  macOSAudioMixer
//
//  Persisted state model + tags + theme colors.
//

import SwiftUI
import AppKit

// MARK: - Limits

enum MixerLimits {
    static let maxMonitors = 8
    static let maxTagLength = 14
}

// MARK: - Persisted State

struct InputSettings: Codable, Equatable {
    var volume: Float
    var muted: Bool = false
    var solo: Bool = false
    /// -1.0 (left) ... 0 (center) ... +1.0 (right)
    var pan: Float = 0
}

/// Master output settings. `uid` is the persistent device UID.
struct BusSettings: Codable, Equatable {
    var uid: String? = nil
    var volume: Float = 0.25
    var muted: Bool = false
    var echo: Bool = false
    
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uid = try c.decodeIfPresent(String.self, forKey: .uid)
        volume = try c.decodeIfPresent(Float.self, forKey: .volume) ?? 0.25
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        echo = try c.decodeIfPresent(Bool.self, forKey: .echo) ?? false
    }
}

struct MonitorSlot: Codable, Equatable, Identifiable {
    var id = UUID()
    var uid: String? = nil
    var volume: Float = 0.25
    var muted: Bool = false
    var echo: Bool = false
    /// Input UIDs this monitor must NOT play (e.g. your own mic in your own headphones).
    var mutedSources: [String] = []
    
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mutedSources = try c.decodeIfPresent([String].self, forKey: .mutedSources) ?? []
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        uid = try c.decodeIfPresent(String.self, forKey: .uid)
        volume = try c.decodeIfPresent(Float.self, forKey: .volume) ?? 0.25
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        echo = try c.decodeIfPresent(Bool.self, forKey: .echo) ?? false
    }
}

struct DeviceTag: Codable, Equatable {
    var colorName: String? = nil
    var text: String = ""

    var isEmpty: Bool { colorName == nil && text.isEmpty }
    var color: Color? { colorName.flatMap { TagColor(rawValue: $0)?.color } }
}

enum TagColor: String, CaseIterable, Identifiable {
    case red, orange, yellow, green, teal, blue, purple, pink
    var id: String { rawValue }
    var color: Color {
        switch self {
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .teal: return .teal
        case .blue: return .blue
        case .purple: return .purple
        case .pink: return .pink
        }
    }
}

/// Everything that is saved between launches. Devices are referenced by UID,
/// so settings of unplugged devices are kept and re-applied when they return.
struct MixerState: Codable, Equatable {
    var selectedInputs: [String] = []
    var inputs: [String: InputSettings] = [:]
    var master = BusSettings()
    var monitors: [MonitorSlot] = [MonitorSlot()]
    var tags: [String: DeviceTag] = [:]
}

// MARK: - Appearance

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

// MARK: - Theme (adaptive for light / dark)

enum Theme {
    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }

    // Accents: slightly deeper in light mode for contrast on white.
    static let input = dynamic(light: NSColor(red: 0.50, green: 0.20, blue: 0.85, alpha: 1),
                               dark: NSColor(red: 0.72, green: 0.45, blue: 1.00, alpha: 1))
    static let master = dynamic(light: NSColor(red: 0.50, green: 0.20, blue: 0.85, alpha: 1),
                                dark: NSColor(red: 0.72, green: 0.45, blue: 1.00, alpha: 1))
    static let monitor = dynamic(light: NSColor(red: 0.05, green: 0.40, blue: 0.90, alpha: 1),
                                 dark: NSColor(red: 0.35, green: 0.62, blue: 1.00, alpha: 1))
    static let live = dynamic(light: NSColor(red: 0.10, green: 0.55, blue: 0.25, alpha: 1),
                              dark: NSColor(red: 0.30, green: 0.85, blue: 0.45, alpha: 1))
    static let standby = dynamic(light: NSColor(red: 0.80, green: 0.45, blue: 0.00, alpha: 1),
                                 dark: NSColor(red: 1.00, green: 0.65, blue: 0.20, alpha: 1))
    static let danger = Color.red

    static let cardFill = dynamic(light: NSColor(white: 1.0, alpha: 0.70),
                                  dark: NSColor(white: 1.0, alpha: 0.05))
    static let cardStroke = dynamic(light: NSColor(white: 0.0, alpha: 0.10),
                                    dark: NSColor(white: 1.0, alpha: 0.10))
    static let controlFill = dynamic(light: NSColor(white: 0.0, alpha: 0.06),
                                     dark: NSColor(white: 1.0, alpha: 0.08))
    static let meterTrack = dynamic(light: NSColor(white: 0.0, alpha: 0.10),
                                    dark: NSColor(white: 1.0, alpha: 0.12))
}
