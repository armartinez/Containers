//
//  VolumeDetailWindow.swift
//  Containers
//
//  Created by Axel Martinez on 03/10/2026.
//

import ContainersCore
import SwiftUI

struct VolumeDetailWindow: View {
    @Environment(VolumeManager.self) private var volumeManager

    let id: String

    @SwiftUI.State private var volume: VolumeResource?
    @SwiftUI.State private var isInUse = false
    @SwiftUI.State private var isLoading: Bool = true
    @SwiftUI.State private var toolbarController = DetailToolbarController()

    var body: some View {
        Group {
            if let volume {
                VolumeDetailView(
                    volume: volume,
                    isInUse: isInUse,
                    toolbarController: toolbarController
                )
            } else if isLoading {
                // Empty until the detail arrives; the window grows into it.
                Color.clear
                    .frame(
                        width: DetailPlaceholder.volume.width,
                        height: DetailPlaceholder.volume.height
                    )
            } else {
                ContentUnavailableView {
                    Label {
                        Text("Volume Not Found")
                    } icon: {
                        Image(Icon.volume)
                    }
                } description: {
                    Text("The volume '\(id)' no longer exists.")
                }
                .frame(width: 550, height: 320)
            }
        }
        .background(
            DetailToolbarAttacher(
                controller: toolbarController,
                tabs: VolumeDetailView.toolbarTabs,
                items: VolumeDetailView.placeholderToolbarItems
            )
        )
        .navigationTitle(volume.map { Text($0.name) } ?? Text(""))
        .task(id: id, load)
    }

    private func load() async {
        isLoading = true

        defer { isLoading = false }

        do {
            self.volume = try await volumeManager.list().first { $0.id == id }
            self.isInUse = try await volumeManager.namesInUse().contains(id)
        } catch {
            self.volume = nil
        }
    }
}
