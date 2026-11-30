//
//  VolumeCreateForm.swift
//  Containers
//
//  Created by Axel Martinez on 2026/11/22.
//

import ContainersCore
import Foundation

/// The volume a person describes in the Create Volume sheet.
struct VolumeCreateForm {
    var name = ""
    var size: Double = 512
    var sizeUnit: UnitInformationStorage = .gigabytes
    var labels: [KeyValue] = []
    var options: [KeyValue] = []

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isComplete: Bool {
        !trimmedName.isEmpty
    }

    /// The maximum capacity in bytes, or `nil` to leave it unlimited.
    var sizeInBytes: UInt64? {
        guard size > 0 else {
            return nil
        }

        let measurement = Measurement(value: size, unit: sizeUnit)

        return UInt64(measurement.converted(to: .bytes).value)
    }

    /// The labels whose rows have both a key and a value.
    var completeLabels: [KeyValue] {
        labels.filter(Self.isComplete)
    }

    /// The driver options whose rows have both a key and a value.
    var completeOptions: [KeyValue] {
        options.filter(Self.isComplete)
    }

    private static func isComplete(_ pair: KeyValue) -> Bool {
        !pair.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !pair.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
