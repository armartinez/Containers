//
//  SystemSettingsView.swift
//  Containers
//
//  Created by Axel Martinez on 2026/11/15.
//

import AppKit
import ContainersCore
import SwiftUI

struct SystemSettingsView: View {
    @Environment(ContainerSystem.self) private var containerSystem

    @State private var errorAlert: ErrorAlert?
    @State private var storageLocation = UserDefaults.applicationDataRoot

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if !canChangeSystem {
                SettingsSection {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.orange)

                        Text("Stop the container system to change these settings.")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            storageLocationSection
        }
        .task { storageLocation = UserDefaults.applicationDataRoot }
        .alert($errorAlert)
    }

    private var canChangeSystem: Bool {
        switch containerSystem.status {
        case .notStarted, .failed: true
        case .starting, .running, .stopping: false
        }
    }

    private var storageLocationSection: some View {
        SettingsSection(title: "Storage") {
            SettingsRow(
                description: """
                    Containers, images, volumes, and other container system data are stored in this folder.
                    Changes take effect the next time the container system starts.
                    """
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    PathControl(url: .constant(storageLocation))

                    HStack {
                        Button("Change…", action: chooseStorageLocation)

                        Button("Reset", action: resetStorageLocation)
                            .disabled(UserDefaults.usesDefaultApplicationDataRoot)
                    }
                }
                .disabled(!canChangeSystem)
            }
        }
    }

    private func chooseStorageLocation() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = storageLocation
        panel.prompt = "Choose"
        panel.message =
            "Choose where Containers stores containers, images, volumes, kernels, and build data."

        Task {
            guard let url = await panel.presentAsSheet() else { return }

            keepStorageLocation(url)
        }
    }

    private func keepStorageLocation(_ url: URL) {
        // The container CLI would change the folder under the system.
        guard ContainerSystem.canStoreData(in: url) else {
            errorAlert = ErrorAlert(
                "That folder belongs to the container CLI.",
                message: "Choose a folder outside the container CLI’s, so that the two don’t change each other’s data."
            )

            return
        }

        setStorageLocation(url)
    }

    private func setStorageLocation(_ url: URL) {
        do {
            let bookmarkData = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )

            let didAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            try FileManager.default.createDirectory(
                at: url,
                withIntermediateDirectories: true
            )
            UserDefaults.setApplicationDataRoot(url, bookmarkData: bookmarkData)
            storageLocation = UserDefaults.applicationDataRoot
            restartIfRefused()
        } catch {
            errorAlert = ErrorAlert(
                "The storage location couldn’t be changed.",
                error: error
            )
        }
    }

    private func resetStorageLocation() {
        UserDefaults.resetApplicationDataRoot()
        storageLocation = UserDefaults.applicationDataRoot
        restartIfRefused()
    }

    /// A start refused for its folder, which the dashboard sends the user here to change, is tried again in the new one.
    private func restartIfRefused() {
        guard containerSystem.startupError is ContainerSystem.AppRootError else { return }

        Task {
            // Failures show on the dashboard.
            try? await containerSystem.start(appRoot: UserDefaults.applicationDataRoot)
        }
    }
}

#if DEBUG
#Preview {
    SystemSettingsView()
        .environment(ContainerSystem.preview)
        .padding(24)
        .frame(width: 560)
}
#endif
