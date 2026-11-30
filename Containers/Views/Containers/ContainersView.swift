//
//  ContainersView.swift
//  Containers
//
//  Created by Axel Martinez on 2026/02/05.
//

import ContainersCore
import SwiftUI

struct ContainersView: View {
    typealias Entry = ResourceEntry<ManagedContainer>

    @Environment(ContainerManager.self) private var containerManager
    @Environment(ContainerSystem.self) private var containerSystem
    @Environment(VolumeManager.self) private var volumeManager
    @Environment(ActivityCenter.self) private var activityCenter
    @Environment(\.openWindow) private var openWindow

    @Binding var searchText: String
    @Binding var runningContainersOnly: Bool
    @Binding var selection: Set<Entry.ID>
    @Binding var actions: SelectionActions
    @Binding var command: SelectionCommand?

    var refreshTrigger: Int

    @State private var containers: [ManagedContainer] = []
    @State private var refreshTask: Task<Void, Error>?
    @State private var needsRefresh = false

    private var trimmedText: String {
        self.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A container still being made gets a row of its own whatever the filter
    /// says, keyed by the name it will have, so it becomes that row in place.
    private func withCreations(
        _ containers: [ManagedContainer]
    ) -> [Entry] {
        activityCenter.entries(
            for: containers,
            ofKind: .container,
            reportKinds: [.container],
            // An unread failure from an earlier run, unless the container has
            // started since.
            showsReport: { $0.state != .running },
            includesPending: true
        )
        .sorted { $0.name < $1.name }
    }

    private var filteredContainers: [Entry] {
        if trimmedText.isEmpty {
            return withCreations(
                runningContainersOnly
                    ? containers.filter({ $0.state == .running }) : containers
            )
        }

        let filtered = self.containers.filter({
            $0.id.contains(trimmedText) == true
                || $0.imageName.contains(trimmedText)
                || $0.formattedPorts.contains(trimmedText) == true
                || $0.formattedIPAddress.contains(trimmedText) == true
        })

        return withCreations(
            runningContainersOnly
                ? filtered.filter({ $0.state == .running }) : filtered
        )
    }

    private func startable(_ rows: [Entry]) -> [ManagedContainer] {
        rows.filter { !$0.isDisabled && $0.state == .stopped && $0.isRunnable }.compactMap(\.resource)
    }

    private func stoppable(_ rows: [Entry]) -> [ManagedContainer] {
        rows.filter { !$0.isDisabled && $0.state == .running }.compactMap(\.resource)
    }

    /// Why the app can't start a container, which its row shows.
    private func notice(for row: Entry) -> RowNotice? {
        row.resource?.runNotice
    }

    private var rowActions: TableRowActions<Entry> {
        TableRowActions(
            noun: "Container",
            name: \.name,
            open: openDetails(for:),
            canDelete: { !$0.isExecuting },
            delete: deleteContainers,
            canStart: { !startable($0).isEmpty },
            start: { startContainers(startable($0)) },
            canStop: { !stoppable($0).isEmpty },
            stop: { stopContainers(stoppable($0)) }
        )
    }

    var body: some View {
        TableView(
            rows: filteredContainers,
            selection: $selection,
            sortOrder: [KeyPathComparator(\.name)],
            actions: $actions,
            command: $command,
            rowActions: rowActions,
            refreshTrigger: refreshTrigger,
            tableStyle: .automatic,
            activityKind: .container,
            onClear: { containers = [] },
            onRefresh: refreshContainers,
            menu: { selected in
                Button("Start", systemImage: "play") {
                    startContainers(startable(selected))
                }
                .disabled(startable(selected).isEmpty)

                Button("Stop", systemImage: "stop") {
                    stopContainers(stoppable(selected))
                }
                .disabled(stoppable(selected).isEmpty)
            }
        ) {
            TableColumn("State", value: \.formattedState) { container in
                // The name is on the tooltip and for VoiceOver.
                Image(systemName: stateSymbol(for: container))
                    .font(.system(size: 8))
                    .rowTint(stateColor(for: container))
                    .frame(maxWidth: .infinity)
                    .help(stateLabel(for: container))
                    .accessibilityLabel(stateLabel(for: container))
            }
            .width(min: 36, ideal: 44, max: 60)

            TableColumn("Name", value: \.name) { container in
                ResourceNameCell(
                    entry: container,
                    activityCenter: activityCenter,
                    openReport: openWindow.report,
                    notice: notice(for: container)
                )
            }
            .width(min: 100, ideal: 150, max: 250)

            TableColumn("Image", value: \.imageName) { container in
                Text(container.imageName)
                    .lineLimit(1)
                    .rowForeground(for: container, isDimmed: notice(for: container) != nil)
            }
            .width(min: 120, ideal: 180, max: 300)

            TableColumn("IP Address", value: \.formattedIPAddress) { container in
                Text(
                    !container.isPending
                        ? container.formattedIPAddress : "—"
                )
                .lineLimit(1)
                .font(.system(.body, design: .monospaced))
                .rowForeground(for: container, isDimmed: !container.hasIPAddress || notice(for: container) != nil)
                .textSelection(.enabled)
            }
            .width(min: 100, ideal: 120, max: 140)

            TableColumn("Uptime", value: \.startedSort) { container in
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    Text(container.resource?.formattedUptime(at: context.date) ?? "—")
                        .lineLimit(1)
                        .font(.system(.body, design: .monospaced))
                        .rowForeground(for: container, isDimmed: container.state != .running || notice(for: container) != nil)
                }
            }
            .width(min: 80, ideal: 100, max: 140)
        }
        .onChange(of: containerManager.lastContainerChange) {
            Task {
                guard containerSystem.isRunning else { return }
                try? await refreshContainers()
            }
        }
    }

    private func openDetails(for row: Entry) {
        guard let container = row.resource else { return }

        openWindow(
            id: ContainersApp.containerDetailWindowID,
            value: container.id
        )
    }

    /// Unknown gets its own mark: it shares the stopped colour, and a hollow
    /// ring would pass it off as stopped.
    private func stateSymbol(for container: Entry) -> String {
        switch container.state {
        case .starting, .running, .stopping, .unknown: "circle.fill"
        case .stopped: "circle"
        }
    }

    private func stateLabel(for container: Entry) -> String {
        container.state == .unknown
            ? "Unknown" : container.state.rawValue.localizedCapitalized
    }

    private func stateColor(for container: Entry) -> Color {
        switch container.state {
        case .running: return .green
        case .starting, .stopping: return .orange
        case .stopped: return .secondary
        // Black, or white in dark mode, where black wouldn't show.
        case .unknown: return .primary
        }
    }

    /// Run as row work, so a failure shows in the row like a creation's.
    private func startContainers(_ containers: [ManagedContainer]) {
        let containerManager = containerManager

        for container in containers {
            let id = container.id

            activityCenter.start(
                on: container.resourceID,
                subtitle: container.imageName,
                failureTitle: "The container couldn’t be started.",
                // The state dot shows it.
                showsProgress: false
            ) { _ in
                try await containerManager.run(id: id)
            }
        }
    }

    private func stopContainers(_ containers: [ManagedContainer]) {
        let containerManager = containerManager
        let timeout = Int32(UserDefaults.stopContainerTimeoutSeconds)

        for container in containers {
            let id = container.id

            activityCenter.start(
                on: container.resourceID,
                subtitle: container.imageName,
                failureTitle: "The container couldn’t be stopped.",
                // The state dot shows it.
                showsProgress: false
            ) { _ in
                try await containerManager.stop(
                    ids: [id],
                    timeoutSeconds: timeout
                )
            }
        }
    }

    private func deleteContainers(_ rows: [Entry]) {
        let containerManager = containerManager

        for container in rows.compactMap(\.resource) {
            let id = container.id

            activityCenter.start(
                on: container.resourceID,
                subtitle: container.imageName,
                failureTitle: "The container couldn’t be deleted."
            ) { _ in
                try await containerManager.delete(
                    ids: [id],
                    force: true
                )
            }
        }
    }

    /// Refreshes run one at a time. Several containers changing at once fire
    /// overlapping refreshes, and an older list landing last would leave the
    /// state dots behind. A call made mid-refresh reruns it once that's done,
    /// and every caller waits for a list fetched after it asked.
    private func refreshContainers() async throws {
        needsRefresh = true

        let task =
            refreshTask
            ?? Task {
                defer { refreshTask = nil }

                while needsRefresh {
                    needsRefresh = false
                    containers = try await containerManager.list()
                }
            }

        refreshTask = task
        try await task.value
    }
}

#if DEBUG
#Preview {
    let reportManager = ReportManager.preview

    ContainersView(
        searchText: .constant(""),
        runningContainersOnly: .constant(false),
        selection: .constant([]),
        actions: .constant(SelectionActions()),
        command: .constant(nil),
        refreshTrigger: 0
    )
    .environment(ContainerManager.preview)
    .environment(ContainerSystem.preview)
    .environment(SystemActions(containerSystem: .preview))
    .environment(ActivityCenter(reportManager: reportManager))
    .environment(reportManager)
}
#endif
