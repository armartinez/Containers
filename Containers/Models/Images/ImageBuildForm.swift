//
//  ImageBuildForm.swift
//  Containers
//

import ContainerizationOCI
import ContainersCore
import Foundation

/// The image a person describes to build in the Create Image sheet.
struct ImageBuildForm {
    var contextDirectory: URL?
    var dockerFile: URL?
    var tag = ""
    var platform: PlatformSelection = .platform(.current)
    var arguments: [KeyValue] = []
    var targetStage = ""

    var isComplete: Bool {
        contextDirectory != nil && dockerFile != nil
    }

    /// The tag, or a generated one when it's empty, so the row has a title.
    func resolvedTag() -> String {
        tag.isEmpty ? UUID().uuidString.lowercased() : tag
    }

    var targetPlatform: Platform {
        platform.platform ?? .current
    }

    var namedArguments: [KeyValue] {
        arguments.filter {
            !$0.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}
