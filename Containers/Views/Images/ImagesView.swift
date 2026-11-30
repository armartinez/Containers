//
//  ImagesView.swift
//  Containers
//
//  Created by Axel Martinez on 2026/02/05.
//

import Containerization
import ContainerizationOCI
import ContainersCore
import SwiftUI
import TipKit

struct ImagesView: View {
    typealias Entry = ResourceEntry<ContainersCore.ImageResource>

    @Environment(ImageManager.self) private var imageManager
    @Environment(ActivityCenter.self) private var activityCenter
    @Environment(\.openWindow) private var openWindow

    @Binding var searchText: String
    @Binding var selection: Set<Entry.ID>
    @Binding var actions: SelectionActions
    @Binding var command: SelectionCommand?

    var refreshTrigger: Int

    private let runContainerTip = RunContainerTip()

    @SwiftUI.State private var images: [ContainersCore.ImageResource] = []
    @SwiftUI.State private var digestsInUse: Set<String> = []
    @SwiftUI.State private var imageToRun: ContainersCore.ImageResource? = nil

    private var trimmedText: String {
        self.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// An image still on its way gets a row of its own, keyed by the reference
    /// it will have, so it becomes that row in place when it lands.
    private var allImages: [Entry] {
        activityCenter.entries(
            for: images,
            ofKind: .image,
            // Builds, pulls and deletions are all reported under the image's identity.
            reportKinds: [.image, .build],
            isInUse: { digestsInUse.contains($0.indexDigest) },
            includesPending: true
        )
    }

    private var filteredImages: [Entry] {
        let all = allImages

        if trimmedText.isEmpty {
            return all
        }

        let filtered = all.filter({
            $0.repository.contains(trimmedText) || $0.tag.contains(trimmedText)
        })

        return filtered
    }

    /// Running asks for a container's settings, so it is one image at a time.
    private func runnable(_ rows: [Entry]) -> ContainersCore.ImageResource? {
        guard rows.count == 1, let row = rows.first, !row.isDisabled
        else { return nil }

        return row.resource
    }

    private var rowActions: TableRowActions<Entry> {
        TableRowActions(
            noun: "Image",
            name: \.displayName,
            open: openDetails(for:),
            // Not an image a container was made from.
            canDelete: { !$0.isExecuting && ($0.isPending || !$0.isInUse) },
            delete: deleteImages,
            canStart: { runnable($0) != nil },
            start: { run(runnable($0)) }
        )
    }

    var body: some View {
        TableView(
            rows: filteredImages,
            selection: $selection,
            sortOrder: [KeyPathComparator(\.repository), KeyPathComparator(\.tag)],
            actions: $actions,
            command: $command,
            rowActions: rowActions,
            refreshTrigger: refreshTrigger,
            activityKind: .image,
            onClear: { images = [] },
            onRefresh: listImages,
            menu: { selected in
                Button("Run Container…", systemImage: "play") {
                    run(runnable(selected))
                }
                .disabled(runnable(selected) == nil)
            }
        ) {
            TableColumn("Name", value: \.repository) { image in
                ResourceNameCell(
                    entry: image,
                    title: image.repository,
                    activityCenter: activityCenter,
                    openReport: openWindow.report
                )
            }
            .width(min: 150, ideal: 180)

            TableColumn("Tag", value: \.tag) { image in
                if image.hasTag {
                    Text(image.tag)
                        .lineLimit(1)
                        .rowForeground(for: image)
                } else {
                    Text("—")
                        .foregroundStyle(.secondary)
                }
            }
            .width(min: 22, ideal: 30)

            TableColumn("Digest", value: \.indexDigest) { image in
                if !image.isPending {
                    Text(image.indexDigest.trimmedDigest)
                        .lineLimit(1)
                        .font(.system(.body, design: .monospaced))
                        .rowForeground(for: image)
                        .textSelection(.enabled)
                } else {
                    Text("—")
                        .foregroundStyle(.secondary)
                }
            }
            .width(min: 150, ideal: 200, max: 250)
        }
        .sheet(
            item: $imageToRun,
            onDismiss: {
                Task { try? await listImages() }
            },
            content: { image in
                CreateContainerView(
                    imageReference: image.name,
                    mode: .run
                )
            }
        )
    }

    private func openDetails(for row: Entry) {
        guard let image = row.resource else { return }

        openWindow(
            id: ContainersApp.imageDetailWindowID,
            value: image.name
        )
    }

    private func run(_ image: ContainersCore.ImageResource?) {
        guard let image else { return }

        runContainerTip.invalidate(reason: .actionPerformed)
        imageToRun = image
    }

    /// Run as row work, so a failure shows in the row like a pull's.
    private func deleteImages(_ rows: [Entry]) {
        let imageManager = imageManager

        for image in rows.compactMap(\.resource) {
            let description = image.imageDescription

            activityCenter.start(
                on: image.resourceID,
                failureTitle: "The image couldn’t be deleted."
            ) { _ in
                try await imageManager.delete(images: [description])
            }
        }
    }

    func listImages() async throws {
        images = try await imageManager.list(platform: .current)
        digestsInUse = try await imageManager.digestsInUse()
    }
}

#if DEBUG
#Preview {
    let reportManager = ReportManager.preview

    ImagesView(
        searchText: .constant(""),
        selection: .constant([]),
        actions: .constant(SelectionActions()),
        command: .constant(nil),
        refreshTrigger: 0
    )
    .environment(ContainerManager.preview)
    .environment(NetworkManager.preview)
    .environment(ContainerSystem.preview)
    .environment(SystemActions(containerSystem: .preview))
    .environment(ActivityCenter(reportManager: reportManager))
    .environment(reportManager)
}
#endif
