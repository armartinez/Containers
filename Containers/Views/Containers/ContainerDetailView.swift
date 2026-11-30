//
//  ContainerDetailView.swift
//  Containers
//
//  Created by Axel Martinez on 2026/02/08.
//

import Containerization
import ContainerizationOCI
import ContainersCore
import SwiftUI

struct ContainerDetailWindow: View {
    @Environment(ContainerManager.self) private var containerManager

    let id: String

    @SwiftUI.State private var container: ManagedContainer?
    @SwiftUI.State private var isLoading: Bool = true
    @SwiftUI.State private var loadError: Error?
    @SwiftUI.State private var toolbarController = DetailToolbarController()

    var body: some View {
        Group {
            if let container {
                ContainerDetailView(
                    container: container,
                    toolbarController: toolbarController
                )
            } else if isLoading {
                // Empty until the detail arrives; the window grows into it.
                Color.clear
                    .frame(
                        width: DetailPlaceholder.container.width,
                        height: DetailPlaceholder.container.height
                    )
            } else {
                ContentUnavailableView {
                    Label {
                        Text("Container Not Found")
                    } icon: {
                        Image(Icon.container)
                    }
                } description: {
                    Text(loadError?.localizedDescription ?? "The container '\(id)' no longer exists.")
                }
                .frame(width: 550, height: 320)
            }
        }
        .background(
            DetailToolbarAttacher(
                controller: toolbarController,
                tabs: ContainerDetailView.toolbarTabs,
                items: ContainerDetailView.placeholderToolbarItems
            )
        )
        .navigationTitle(id)
        .task(id: id, load)
    }

    private func load() async {
        isLoading = true

        defer { isLoading = false }

        do {
            container = try await containerManager.container(withID: id)
            loadError = nil
        } catch {
            container = nil
            loadError = error
        }
    }
}

struct ContainerDetailView: View {
    @Environment(ContainerManager.self) private var containerManager
    @Environment(ActivityCenter.self) private var activityCenter
    @Environment(ReportManager.self) private var reportManager
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openURL) private var openURL

    @SwiftUI.State private var container: ManagedContainer
    /// Opens on the logs, which is usually why the window was opened.
    @SwiftUI.State private var selectedCategory: DetailCategory = .logs
    @SwiftUI.State private var errorAlert: ErrorAlert?
    @SwiftUI.State private var showDeleteConfirmation = false
    @SwiftUI.State private var isOperationInProgress = false

    enum DetailCategory: String, CaseIterable, Hashable {
        case logs
        case inspect
        case info
    }

    let toolbarController: DetailToolbarController

    init(
        container: ManagedContainer,
        toolbarController: DetailToolbarController = DetailToolbarController()
    ) {
        self.toolbarController = toolbarController
        self._container = State(initialValue: container)
    }

    var body: some View {
        DetailView(
            selectedTab: $selectedCategory,
            toolbarItems: toolbarItems,
            tabTitle: { tab in
                tab.rawValue.localizedCapitalized
            },
            tabIcon: { Self.tabIcon($0) },
            tabMaxHeight: { tab in
                switch tab {
                case .info: nil
                case .logs: 450
                case .inspect: 450
                }
            },
            tabContentWidth: { tab in
                switch tab {
                case .info: DetailPlaceholder.width
                case .logs, .inspect: nil
                }
            },
            toolbarController: toolbarController,
            tabContent: { tab in
                switch tab {
                case .info:
                    ContainerInfo(container: container)
                        .contentReady(true)
                case .inspect:
                    InspectView(value: container)
                        .contentReady(true)
                case .logs:
                    ContainerLogs(containerID: container.id)
                }
            }
        )
        .alert($errorAlert)
        .confirmationDialog(
            "Are you sure you want to delete “\(container.id)”?",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                Task {
                    do {
                        try await containerManager.delete(
                            ids: [container.id],
                            force: true
                        )

                        errorAlert = nil
                        dismissWindow(
                            id: ContainersApp.containerDetailWindowID,
                            value: container.id
                        )
                    } catch {
                        self.errorAlert = ErrorAlert(
                            "The container couldn’t be deleted.",
                            error: error
                        )
                    }
                }
            }

            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can’t undo this action.")
        }
        .onChange(of: containerManager.lastContainerChange) {
            Task {
                await refresh()
            }
        }
    }

    /// Always the same items in the same order, since the toolbar is built before the
    /// container arrives and changing the set would rebuild it visibly. Only titles,
    /// actions and enabled states change.
    private var toolbarItems: [DetailToolbarItem] {
        let busy = isOperationInProgress || activityCenter.isWorking(on: container.resourceID)
        let isRunning = container.state == .running
        let isStopped = container.state == .stopped

        return [
            .reports(
                about: container.id,
                ofKind: [.container],
                from: reportManager,
                openURL: openURL
            ),
            DetailToolbarItem(
                id: "run",
                title: isRunning ? "Stop" : "Start",
                icon: isRunning ? "stop.fill" : "play.fill",
                help: runHelp(isRunning: isRunning),
                isEnabled: !busy && (isRunning || (isStopped && container.isRunnable))
            ) {
                if isRunning {
                    stopContainer()
                } else {
                    runContainer()
                }
            },
            DetailToolbarItem(
                id: "delete",
                title: "Delete",
                icon: "trash",
                help: "Delete container",
                isEnabled: !busy
            ) {
                showDeleteConfirmation = true
            },
        ]
    }

    /// The Start or Stop tooltip, which says why the button is off where the container can't start.
    private func runHelp(isRunning: Bool) -> String {
        if isRunning {
            "Stop container"
        } else if container.isRunnable {
            "Start container"
        } else {
            "Containers on custom networks can’t be started"
        }
    }

    /// The same items, inert, so the toolbar can be built before the container loads.
    static var placeholderToolbarItems: [DetailToolbarItem] {
        [
            .reportsPlaceholder,
            DetailToolbarItem(
                id: "run",
                title: "Start",
                icon: "play.fill",
                isEnabled: false
            ) {},
            DetailToolbarItem(
                id: "delete",
                title: "Delete",
                icon: "trash",
                isEnabled: false
            ) {},
        ]
    }

    static var toolbarTabs: [DetailToolbarController.Tab] {
        DetailCategory.allCases.map {
            .init(title: $0.rawValue.localizedCapitalized, icon: tabIcon($0))
        }
    }

    static func tabIcon(_ tab: DetailCategory) -> String {
        switch tab {
        case .info: "info.circle"
        case .logs: "list.bullet.rectangle"
        case .inspect: "curlybraces"
        }
    }

    private func refresh() async {
        do {
            container = try await containerManager.container(withID: container.id)
            errorAlert = nil
        } catch {
            self.errorAlert = ErrorAlert(
                "The container couldn’t be refreshed.",
                error: error
            )
        }
    }

    /// Runs through the activity center, so progress and failures show on the
    /// container's dashboard row.
    private func runContainer() {
        let containerManager = containerManager
        let id = container.id

        activityCenter.start(
            on: container.resourceID,
            subtitle: container.imageName,
            failureTitle: "The container couldn’t be started.",
            showsProgress: false
        ) { _ in
            try await containerManager.run(id: id)
        }
    }

    private func stopContainer() {
        let containerManager = containerManager
        let id = container.id
        let timeout = UserDefaults.stopContainerTimeoutSeconds

        activityCenter.start(
            on: container.resourceID,
            subtitle: container.imageName,
            failureTitle: "The container couldn’t be stopped.",
            showsProgress: false
        ) { _ in
            try await containerManager.stop(ids: [id], timeoutSeconds: timeout)
        }
    }
}

#if DEBUG
#Preview {
    let reportManager = ReportManager.preview

    ContainerDetailView(
        container: ManagedContainer(
            configuration: ContainerConfiguration(
                id: "preview-container",
                image: ImageDescription(
                    reference: "nginx:latest",
                    descriptor: ContainerizationOCI.Descriptor(
                        mediaType:
                            "application/vnd.oci.image.manifest.v1+json",
                        digest: "sha256:1234567890abcdef",
                        size: 1024
                    )
                ),
                process: ProcessConfiguration(
                    executable: "/bin/sh",
                    arguments: [],
                    environment: [],
                    workingDirectory: "/",
                    terminal: false
                )
            ),
            status: ContainerStatus(state: .running, networks: [], startedDate: Date())
        )
    )
    .frame(width: 550)
    .environment(ContainerManager.preview)
    .environment(ActivityCenter(reportManager: reportManager))
    .environment(reportManager)
}
#endif
