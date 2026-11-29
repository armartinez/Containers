//
//  VolumeInfo.swift
//  Containers
//
//  Created by Axel Martinez on 2026/06/07.
//

import ContainersCore
import SwiftUI

struct VolumeInfo: View {
    let volume: VolumeResource
    let isInUse: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            InfoSection {
                InfoRow(label: "Name", value: volume.name)
                InfoRow(label: "Type", value: volume.volumeType.rawValue)
                InfoRow(
                    label: "State",
                    value: isInUse ? "In use" : "Unused"
                )

                if let formattedSize = volume.formattedSize {
                    InfoRow(label: "Size", value: formattedSize)
                }

                InfoRow(label: "Created", value: volume.formattedCreated)
                InfoRow(label: "Driver", value: volume.configuration.driver)
                InfoRow(label: "Format", value: volume.configuration.format)
            }

            if !volume.userLabels.isEmpty {
                InfoSection {
                    ForEach(sorted(volume.userLabels), id: \.key) { label in
                        InfoRow(label: label.key, value: label.value)
                    }
                }
            }

            if !volume.userOptions.isEmpty {
                InfoSection {
                    ForEach(sorted(volume.userOptions), id: \.key) { option in
                        InfoRow(label: option.key, value: option.value)
                    }
                }
            }
        }
        .padding(20)
    }

    private func sorted(
        _ values: [String: String]
    ) -> [(key: String, value: String)] {
        values.sorted {
            $0.key.localizedStandardCompare($1.key) == .orderedAscending
        }
    }
}
