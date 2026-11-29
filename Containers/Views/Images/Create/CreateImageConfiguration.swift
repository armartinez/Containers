//
//  CreateImageConfiguration.swift
//  Containers
//
//  Created by Axel Martinez on 28/06/2026.
//

import ContainerizationOCI
import ContainersCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct CreateImageConfiguration: View {
    let selectedMethod: CreateImageView.CreationMethod?
    let defaultFileDialogDirectory: URL?
    let tarContentTypes: [UTType]
    let shouldLoadPullFeaturedImages: Bool
    let onFileSelection: () -> Void

    @Binding var pullImageName: String
    @Binding var pullTag: String
    @Binding var pullPlatform: PlatformSelection
    @Binding var buildForm: ImageBuildForm
    @Binding var tarFile: URL?
    @Binding var forceLoad: Bool

    var body: some View {
        Group {
            switch selectedMethod {
            case .pull:
                PullImageView(
                    shouldLoadFeaturedImages: shouldLoadPullFeaturedImages,
                    imageName: $pullImageName,
                    tag: $pullTag,
                    platform: $pullPlatform
                )
            case .build:
                BuildDockerfileView(
                    defaultFileDialogDirectory: defaultFileDialogDirectory,
                    onSelection: onFileSelection,
                    contextDirectory: $buildForm.contextDirectory,
                    dockerFile: $buildForm.dockerFile,
                    buildTag: $buildForm.tag,
                    buildPlatform: $buildForm.platform,
                    buildArguments: $buildForm.arguments,
                    targetStage: $buildForm.targetStage
                )
            case .load:
                LoadTarImageView(
                    tarFile: $tarFile,
                    force: $forceLoad,
                    tarContentTypes: tarContentTypes,
                    defaultDirectory: defaultFileDialogDirectory,
                    onSelection: onFileSelection
                )
            case .none:
                EmptyView()
            }
        }
    }
}
