//
//  ContainerService+Processes.swift
//  Containers
//
//  Running commands in, connecting to, and measuring running containers.
//
//  Created by Axel Martinez on 2026/10/24.
//

import Containerization
import ContainerizationError
import Foundation

extension ContainerService {
    /// What each running container is using right now. A container that
    /// cannot say, because it is on its way down, is left out.
    func stats() async -> [ContainerStats] {
        // Taken before the first await: the actor can change underneath it.
        let running = containers.compactMap { id, state in
            state.snapshot.status == .running
                ? state.container.map { (id, $0) } : nil
        }

        // Each container is asked in its own VM, so all at once.
        return await withTaskGroup(of: ContainerStats?.self) { group in
            for (id, container) in running {
                group.addTask {
                    guard let stats = try? await container.statistics(categories: [.memory, .cpu, .network, .blockIO]) else {
                        return nil
                    }

                    // Summed over the container's interfaces and disks.
                    let networks = stats.networks ?? []
                    let devices = stats.blockIO?.devices ?? []

                    return ContainerStats(
                        id: id,
                        memoryBytes: stats.memory?.usageBytes ?? 0,
                        memoryLimitBytes: stats.memory?.limitBytes ?? 0,
                        cpuUsageMicroseconds: stats.cpu?.usageUsec ?? 0,
                        networkReceivedBytes: networks.reduce(0) { $0 + $1.receivedBytes },
                        networkSentBytes: networks.reduce(0) { $0 + $1.transmittedBytes },
                        diskReadBytes: devices.reduce(0) { $0 + $1.readBytes },
                        diskWriteBytes: devices.reduce(0) { $0 + $1.writeBytes }
                    )
                }
            }

            return await group.reduce(into: []) { usage, entry in
                if let entry {
                    usage.append(entry)
                }
            }
        }
    }

    /// Execute a command in a running container and return its output (uses vsock, no networking needed).
    func exec(id: String, arguments: [String]) async throws -> String {
        let container = try runningContainer(id: id)

        let outputURL = containerRoot.appendingPathComponent("\(id)-exec-output.tmp")

        FileManager.default.createFile(atPath: outputURL.path, contents: nil)

        let outputHandle = try FileHandle(forWritingTo: outputURL)
        let writer = MultiWriter(handles: [outputHandle])

        let process = try await container.exec("exec-\(UUID().uuidString)") { config in
            config.arguments = arguments
            config.stdout = writer
            config.stderr = writer
        }

        try await process.start()

        let exitStatus = try await process.wait()

        try? writer.close()

        let output = (try? String(contentsOf: outputURL, encoding: .utf8)) ?? ""

        try? FileManager.default.removeItem(at: outputURL)

        if exitStatus.exitCode != 0 {
            let message = "command failed with exit code \(exitStatus.exitCode): \(output)"
            throw ContainerizationError(.internalError, message: message)
        }

        return output
    }

    func dial(id: String, port: UInt32) async throws -> FileHandle {
        try await runningContainer(id: id).dialVsock(port: port)
    }
}
