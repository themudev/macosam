//
//  AudioDevice.swift
//  macOSAudioMixer
//
//  Created by Mauricio Alcala on 05/12/25.
//

import CoreAudio
import Foundation

/**
 * Part of Component 2: Device Manager
 * A model struct representing a Core Audio device.
 */
struct AudioDevice: Identifiable, Hashable {
    // Core Audio object ID (only valid for the current session; used for Core Audio calls)
    let id: AudioObjectID
    // Persistent device UID (stable across reboots / re-plugs; used for saving settings)
    let uid: String
    // Human-readable name
    let name: String
    // For convenience: is it an input device?
    let isInput: Bool
    
    static func == (lhs: AudioDevice, rhs: AudioDevice) -> Bool {
        return lhs.uid == rhs.uid && lhs.id == rhs.id
    }
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(uid)
    }
}
