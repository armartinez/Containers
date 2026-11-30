//
//  ContainerSystem+Services.swift
//  Containers
//
//  The services the container system runs.
//
//  Created by Axel Martinez on 2026/11/08.
//

import Containerization
import ContainerizationOCI
import Foundation

extension ContainerSystem {
    /// The services the system runs.
    struct Services {
        let containerService: ContainerService
        let imageService: ImageService
        let networkService: NetworkService
        let volumeService: VolumeService
        let kernelService: KernelService
        let reportService: ReportService
    }

    func makeServices(appRoot: URL) throws -> Services {
        logger.info("Initializing services...")

        let contentStore = try LocalContentStore(
            path: appRoot.appendingPathComponent("content")
        )
        let imageStore = try ImageStore(
            path: appRoot,
            contentStore: contentStore
        )
        let images = try ImageService(
            contentStore: contentStore,
            imageStore: imageStore,
            snapshotsPath: appRoot.appendingPathComponent("snapshots"),
            log: logger
        )
        let networks = NetworkService(appRoot: appRoot, log: logger)
        let volumes = VolumeService(appRoot: appRoot, log: logger)
        let containers = try ContainerService(
            appRoot: appRoot,
            imageService: images,
            networkService: networks,
            log: logger
        )

        return Services(
            containerService: containers,
            imageService: images,
            networkService: networks,
            volumeService: volumes,
            kernelService: try KernelService(log: logger, appRoot: appRoot),
            reportService: try ReportService(appRoot: appRoot, log: logger)
        )
    }

    /// Keeps the system's observable state in step with the services.
    func observe(_ services: Services) async {
        await services.containerService.addStateChangeCallback { @MainActor [weak self] in
            self?.lastContainerStateChange = Date()
        }

        await services.reportService.addChangeCallback { @MainActor [weak self] reports in
            self?.reports = reports
        }
    }

    func createDataDirectories(appRoot: URL) throws {
        logger.info("Creating data directories...")

        // The services create the folders they keep inside it.
        try FileManager.default.createDirectory(
            at: appRoot,
            withIntermediateDirectories: true
        )
    }

    /// The folders work keeps its files in only while it runs: downloads, unpacks and builds.
    static func workFolders(in appRoot: URL) -> [URL] {
        [
            appRoot.appendingPathComponent("content/ingest"),
            appRoot.appendingPathComponent("snapshots/ingest"),
            appRoot.appendingPathComponent("builder"),
        ]
    }

    /// Empties the folders work keeps its files in while it runs, which hold anything only when the app
    /// quit or crashed during it. Called before the services start, so nothing can be using them; no work
    /// is resumed.
    func removeInterruptedWork(appRoot: URL) {
        let fileManager = FileManager.default

        for folder in Self.workFolders(in: appRoot) {
            guard let leftovers = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
                continue
            }

            for leftover in leftovers {
                do {
                    try fileManager.removeItem(at: leftover)
                    logger.info("Removed what interrupted work left: \(leftover.lastPathComponent)")
                } catch {
                    logger.error("Failed to remove what interrupted work left at \(leftover.path): \(error)")
                }
            }
        }
    }
}
