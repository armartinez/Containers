//
//  VolumesView.swift
//  Containers
//
//  Created by Axel Martinez on 2026/02/05.
//

import ContainersCore
import SwiftUI

struct VolumesView: View {
    typealias Entry = ResourceEntry<VolumeResource>

    @Environment(VolumeManager.self) private var volumeManager
    @Environment(ActivityCenter.self) private var activityCenter
    @Environment(\.openWindow) private var openWindow

    @Binding var searchText: String
    @Binding var selection: Set<Entry.ID>
    @Binding var actions: SelectionActions
    @Binding var command: SelectionCommand?

    var refreshTrigger: Int

    @State private var volumes: [VolumeResource] = []
    @State private var namesInUse: Set<String> = []

    private var trimmedText: String {
        self.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredVolumes: [Entry] {
        if trimmedText.isEmpty {
            return marked(volumes)
        }
        let filtered = self.volumes.filter({
            $0.name.contains(trimmedText)
        })

        return marked(filtered)
    }

    /// Each volume's row, with its work, or an unread failure from an earlier run.
    private func marked(_ volumes: [VolumeResource]) -> [Entry] {
        activityCenter.entries(
            for: volumes,
            ofKind: .volume,
            reportKinds: [.volume],
            isInUse: { namesInUse.contains($0.name) }
        )
    }

    private var rowActions: TableRowActions<Entry> {
        TableRowActions(
            noun: "Volume",
            name: \.name,
            open: openDetails(for:),
            // Not a volume a container is using.
            canDelete: { !$0.isExecuting && !$0.isInUse },
            delete: deleteVolumes
        )
    }

    var body: some View {
        TableView(
            rows: filteredVolumes,
            selection: $selection,
            sortOrder: [KeyPathComparator(\.name)],
            actions: $actions,
            command: $command,
            rowActions: rowActions,
            refreshTrigger: refreshTrigger,
            activityKind: .volume,
            onClear: clearVolumes,
            onRefresh: listVolumes
        ) {
            TableColumn("Name", value: \.name) { volume in
                ResourceNameCell(
                    entry: volume,
                    activityCenter: activityCenter,
                    openReport: openWindow.report
                )
            }
            .width(min: 40, ideal: 40)

            TableColumn("Type", value: \.typeText) { volume in
                Text(volume.typeText)
                    .rowForeground(for: volume)
            }
            .width(80)

            TableColumn("State", value: \.stateText) { volume in
                Group {
                    if volume.isInUse {
                        Text("In use")
                    } else {
                        Text("Unused")
                    }
                }
                .lineLimit(1)
            }
            .width(64)

            TableColumn("Size", value: \.sizeSort) { volume in
                if let size = volume.resource?.formattedSize {
                    Text(size)
                        .rowForeground(for: volume)
                } else {
                    Text("Not Specified")
                        .foregroundStyle(.secondary)
                }
            }
            .width(min: 80, ideal: 80, max: 120)

            TableColumn("Created", value: \.createdAt) { volume in
                Text(volume.resource?.formattedCreated ?? "")
                    .rowForeground(for: volume)
            }
            .width(min: 140, ideal: 180, max: 220)
        }
    }

    private func clearVolumes() {
        volumes = []
    }

    private func openDetails(for row: Entry) {
        guard let volume = row.resource else { return }

        openWindow(id: ContainersApp.volumeDetailWindowID, value: volume.id)
    }

    private func deleteVolumes(_ rows: [Entry]) {
        let volumeManager = volumeManager

        for volume in rows.compactMap(\.resource) {
            activityCenter.start(
                on: volume.resourceID,
                failureTitle: "The volume couldn’t be deleted."
            ) { _ in
                try await volumeManager.delete(volumes: [volume])
            }
        }
    }

    func listVolumes() async throws {
        volumes = try await volumeManager.list()
        namesInUse = try await volumeManager.namesInUse()
    }
}
