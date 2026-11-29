//
//  CreateContainerView.swift
//  Containers
//
//  Created by Axel Martinez on 2026/02/05.
//

import Containerization
import ContainerizationOCI
import ContainersCore
import Foundation
import SwiftUI

struct CreateContainerView: View {
    @Environment(ContainerManager.self) private var containerManager
    @Environment(ImageManager.self) private var imageManager
    @Environment(VolumeManager.self) private var volumeManager
    @Environment(NetworkManager.self) private var networkManager
    @Environment(ActivityCenter.self) private var activityCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let mode: Mode

    @SwiftUI.State private var form: ContainerCreateForm
    @SwiftUI.State private var networkNames: [String] = [NetworkConfiguration.defaultName]
    @SwiftUI.State private var localImages: [ImageDescription] = []
    @SwiftUI.State private var availableVolumes: [VolumeResource] = []
    @SwiftUI.State private var errorAlert: ErrorAlert?
    @SwiftUI.State private var showProgressView: Bool = false
    @SwiftUI.State private var creationTask: Task<Void, Never>?
    @SwiftUI.State private var stepTransitionDirection: Int = 1
    @SwiftUI.State private var showStopConfirmation: Bool = false
    @SwiftUI.State private var selectedTab: Tab = .general
    @SwiftUI.State private var expandedLists = CreateContainerManagement.ExpandedLists()

    private static let sheetWidth: CGFloat = 660
    private static let stepAnimation: Animation = .easeOut(duration: 0.2)

    init(imageReference: String, mode: Mode = .create) {
        self.mode = mode
        self._form = SwiftUI.State(initialValue: ContainerCreateForm(imageReference: imageReference))
    }

    var body: some View {
        CreateView(
            title: mode.title,
            errorAlert: $errorAlert,
            isProcessing: showProgressView,
            progressTitle: mode.progressTitle,
            width: Self.sheetWidth,
            height: 460,
            scrollsContent: selectedTab == .management,
            contentPadding: selectedTab == .general ? 20 : 0,
            contentID: showProgressView
                ? AnyHashable("progress") : AnyHashable(selectedTab),
            contentTransition: stepTransition,
            tabBar: {
                CreateViewTabBar(selection: $selectedTab)
            },
            content: {
                tabContent
            },
            actions: {
                Spacer()
                Button {
                    confirmStop()
                } label: {
                    Text("Cancel")
                        .frame(minWidth: .sheetButtonLabelWidth)
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)

                Button {
                    createContainer()
                } label: {
                    Text(mode.buttonTitle)
                        .frame(minWidth: .sheetButtonLabelWidth)
                }
                .defaultAction(enabled: !showProgressView && form.isComplete)
            }
        )
        .confirmationDialog(
            mode == .run ? "Stop Running Container" : "Stop Creating Container",
            isPresented: $showStopConfirmation,
            titleVisibility: .visible
        ) {
            Button("Stop", role: .destructive) {
                cancelCreation()
                dismiss()
            }

            Button("Continue", role: .cancel) {}
        } message: {
            Text(
                "The container hasn’t finished being \(mode == .run ? "started" : "created"). Stopping now discards it."
            )
        }
        .task {
            await preloadLocalImages()
            await preloadVolumes()

            if NetworkManager.supportsCustomNetworks, let networks = try? await networkManager.networks() {
                networkNames = networks.map(\.name)
            }
        }
        .onDisappear {
            self.showProgressView = false
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .general:
            CreateContainerGeneral(
                mode: mode,
                localImages: localImages,
                form: $form
            )
        case .process:
            CreateContainerProcess(form: $form)
        case .management:
            CreateContainerManagement(
                networkNames: networkNames,
                availableVolumes: availableVolumes,
                form: $form,
                expandedLists: $expandedLists
            )
        }
    }

    private var stepTransition: AnyTransition {
        let distance = Self.sheetWidth / 3
        let shift = stepTransitionDirection > 0 ? distance : -distance

        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: shift)),
            removal: .identity
        )
    }

    private func preloadLocalImages() async {
        guard localImages.isEmpty else { return }

        localImages = (try? await imageManager.list().map(\.imageDescription)) ?? []

        if form.imageReference.isEmpty, let first = localImages.first {
            form.imageReference = first.reference
        }
    }

    private func preloadVolumes() async {
        guard availableVolumes.isEmpty else { return }
        availableVolumes = (try? await volumeManager.list()) ?? []
    }

    /// Work under way is only stopped on purpose, so the button asks first.
    private func confirmStop() {
        guard showProgressView else {
            dismiss()
            return
        }

        showStopConfirmation = true
    }

    /// Stops work still in flight, so that closing the sheet leaves nothing
    /// running behind it.
    private func cancelCreation() {
        guard showProgressView else { return }

        creationTask?.cancel()
        creationTask = nil
        showProgressView = false
    }

    private func createContainer() {
        guard form.isComplete else {
            self.errorAlert = ErrorAlert(
                "The container needs an image.",
                message: "Choose the image to create the container from."
            )
            return
        }

        let sharedMemoryInBytes: UInt64?

        do {
            sharedMemoryInBytes = try form.sharedMemoryInBytes()
        } catch {
            self.errorAlert = ErrorAlert(
                "The shared memory size isn’t valid.",
                message: "Enter a size such as 64M or 1G."
            )
            return
        }

        let form = form

        stepTransitionDirection = 1

        withAnimation(Self.stepAnimation) {
            self.showProgressView = true
        }

        creationTask = Task {
            do {
                let resolved = try ResolvedMounts(
                    mounts: form.mounts,
                    volumes: form.volumes
                )

                var process = form.process
                var configuration = form.configuration
                var options = form.options

                configuration.platform = try Platform(from: form.platform)
                configuration.shmSize = sharedMemoryInBytes
                // From the system's config.toml.
                configuration.resources.cpus = DefaultsStore.getInt(key: .defaultContainerCPUs) ?? configuration.resources.cpus
                configuration.resources.memoryInBytes =
                    DefaultsStore.getUInt64(key: .defaultContainerMemory) ?? configuration.resources.memoryInBytes
                configuration.capAdd = form.capabilities.names
                configuration.publishedPorts = form.ports.compactMap(\.publishedPort)
                process.environments = form.environmentVariables
                options.networks = form.networks
                // Settled here rather than left to the manager, so that the
                // row the work appears in can be titled with the name the
                // container is going to have.
                options.name = try ContainerManager.createContainerID(
                    name: options.name
                )

                startCreation(
                    imageReference: form.trimmedImageReference,
                    process: process,
                    configuration: configuration,
                    mounts: resolved,
                    options: options,
                    registryScheme: form.registryScheme
                )

                dismiss()

                // The start is followed on the container's dashboard row, which a detail window doesn't show.
                if mode == .run {
                    openURL(AppLink.containers.url)
                }

                return
            } catch is CancellationError {
                // The sheet was closed on purpose; there is nothing to report.
            } catch {
                self.errorAlert = ErrorAlert(
                    mode.failureTitle,
                    error: error,
                    showsDetails: false
                )
            }

            self.stepTransitionDirection = -1

            withAnimation(Self.stepAnimation) {
                self.showProgressView = false
            }
        }
    }

    /// Hands the work over to the row it will appear in, which is where it is watched and stopped from now on.
    ///
    /// The volumes are made as part of the work, so that a retry makes them again after a stop has deleted them.
    private func startCreation(
        imageReference: String,
        process: ContainerProcess,
        configuration: ContainerConfiguration,
        mounts: ResolvedMounts,
        options: ContainerManagementOptions,
        registryScheme: String
    ) {
        let containerManager = containerManager
        let volumeManager = volumeManager
        let mode = mode

        activityCenter.start(
            on: .container(options.name),
            subtitle: imageReference,
            failureTitle: mode.failureTitle
        ) { progress in
            // What the work made, which goes again if it's stopped, as no work is resumed.
            var madeVolumes: [VolumeResource] = []
            var isCreated = false

            do {
                let existingVolumes = try await volumeManager.list()
                var volumes: [VolumeResource] = []

                for request in mounts.volumes {
                    let volume = try await volumeManager.volume(named: request.name, among: existingVolumes)

                    if !existingVolumes.contains(where: { $0.name == volume.name }) {
                        madeVolumes.append(volume)
                    }

                    volumes.append(volume)
                }

                var mounted = configuration
                mounted.mounts = mounts.filesystems(with: volumes)
                let configuration = mounted

                func create(progress: Progress) async throws -> String {
                    try await containerManager.create(
                        from: imageReference,
                        arguments: [],
                        process: process,
                        configuration: configuration,
                        options: options,
                        registryScheme: registryScheme,
                        progress: progress
                    )
                }

                guard mode == .run else {
                    _ = try await create(progress: progress)
                    return
                }

                // Starting weighs as one of creating's six steps.
                progress.totalUnitCount = 7

                let containerID = try await progress.performStep(
                    pendingUnitCount: 6
                ) { step in
                    try await create(progress: step)
                }

                isCreated = true

                try await progress.performStep { step in
                    _ = try await containerManager.run(
                        id: containerID,
                        progress: step
                    )
                }
            } catch {
                if Task.isCancelled {
                    // A creation stopped part way deletes its own container; one stopped while starting is
                    // deleted here.
                    if isCreated {
                        try? await containerManager.delete(ids: [options.name], force: true)
                    }

                    if !madeVolumes.isEmpty {
                        try? await volumeManager.delete(volumes: madeVolumes)
                    }
                }

                throw error
            }
        }
    }
}
