//
//  VolumeResource+Display.swift
//  Containers
//
//  Created by Axel Martinez on 2026/02/05.
//

import ContainersCore
import Foundation

enum VolumeType: String, CaseIterable, Identifiable {
    case named = "Named"
    case anonymous = "Anonymous"

    var id: String { rawValue }
}

// Nonisolated so that a column can sort by one of these, as a container's can.
nonisolated extension VolumeResource {
    var volumeType: VolumeType {
        isAnonymous ? .anonymous : .named
    }

    /// The labels a person set, without the one that marks a volume anonymous.
    var userLabels: [String: String] {
        configuration.labels.filter { $0.key != VolumeConfiguration.anonymousLabel }
    }

    /// The driver options a person set, without the size recorded alongside them.
    var userOptions: [String: String] {
        configuration.options.filter { $0.key != "KB" }
    }
}

// MARK: - Display Formatting

nonisolated extension VolumeResource {
    var formattedCreated: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short

        return formatter.string(from: creationDate)
    }

    var formattedSize: String? {
        guard let sizeInBytes = configuration.sizeInBytes else {
            return nil
        }

        return ByteCountFormatter.string(fromByteCount: Int64(sizeInBytes), countStyle: .file)
    }
}

// MARK: - Entries

/// What a volume's columns sort by.
nonisolated extension ResourceEntry where Resource == VolumeResource {
    var typeText: String { resource?.volumeType.rawValue ?? "" }

    var stateText: String { isInUse ? "In use" : "Unused" }

    var sizeSort: UInt64 { resource?.configuration.sizeInBytes ?? 0 }

    var createdAt: Date { resource?.creationDate ?? .distantPast }
}
