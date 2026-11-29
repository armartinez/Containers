//
//  ContainerCreateForm.swift
//  Containers
//
//  Created by Axel Martinez on 2026/11/22.
//

import Containerization
import ContainerizationOCI
import ContainersCore
import Foundation

/// The container a person describes in the Create Container sheet.
struct ContainerCreateForm {
    var imageReference: String
    var process = ContainerProcess()
    var configuration = ContainerConfiguration()
    var options = ContainerManagementOptions()
    var network = NetworkConfiguration.defaultName
    var platform = Platform.current.description
    var sharedMemorySize = ""
    var environments: [KeyValue] = []
    var volumes: [VolumeMount] = []
    var mounts: [Mount] = []
    var ports: [PortMapping] = []
    var capabilities: [Capability] = []
    let registryScheme = RequestScheme.auto.rawValue

    var trimmedImageReference: String {
        imageReference.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isComplete: Bool {
        !trimmedImageReference.isEmpty
    }

    /// The networks to attach to. The default network is the one a container gets without naming any.
    var networks: [String] {
        network == NetworkConfiguration.defaultName ? [] : [network]
    }

    /// `KEY=value` for each row that has both a key and a value.
    var environmentVariables: [String] {
        environments
            .filter {
                !$0.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            .map { "\($0.key)=\($0.value)" }
    }

    /// The size of `/dev/shm` in bytes, or `nil` to keep the default.
    func sharedMemoryInBytes() throws -> UInt64? {
        let trimmedSize = sharedMemorySize.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedSize.isEmpty else {
            return nil
        }

        return try Parser.memoryInBytes(from: trimmedSize)
    }
}
