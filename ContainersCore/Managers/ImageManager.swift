//
//  ImageManager.swift
//  Containers
//
//  Manager for image operations
//
//  Created by Axel Martinez on 2026/02/08.
//

import Containerization
import ContainerizationError
import ContainerizationOCI
import ContainerizationOS
import Foundation
import Logging
import NIO
import Observation

/// A manager that pulls, builds, loads, saves and deletes images.
///
/// Images the container system uses itself, such as the builder's image, are left out of
/// ``list(platform:includeVariants:)``.
@Observable
@MainActor
public final class ImageManager {
    let containerSystem: ContainerSystem

    private let logger: Logger

    /// Creates a manager for the shared container system.
    public init() {
        self.containerSystem = ContainerSystem.shared
        var logger = Logger(label: "app.containers.manager.image")
        logger.logLevel = .info
        self.logger = logger
    }

    #if DEBUG
    /// Creates a manager over the given container system, so tests can use one of their own.
    init(testSystem: ContainerSystem) {
        self.containerSystem = testSystem
        var logger = Logger(label: "app.containers.manager.image.test")
        logger.logLevel = .debug
        self.logger = logger
    }
    #endif

    // MARK: - Public API

    /// Returns every image, except the ones the container system uses itself.
    ///
    /// - Parameters:
    ///   - platform: The platform to read each image's variant for, such as its size and creation date, or `nil`
    ///     to read only the image as a whole.
    ///   - includeVariants: Whether to read every platform in each image's index instead, which means
    ///     reading all their manifests and configurations.
    /// - Returns: The images, each with the variants that were read. One whose variant couldn't be read has none.
    /// - Throws: An error if the container system isn't running.
    public func list(
        platform: Platform? = nil,
        includeVariants: Bool = false
    ) async throws -> [ImageResource] {
        let service = try containerSystem.imageService
        let descriptions = try await service.list().filter {
            !Self.isInfraImage(name: $0.reference)
        }

        guard platform != nil || includeVariants else {
            return descriptions.map {
                ImageResource(name: $0.reference, descriptor: $0.descriptor, variants: [], creationDate: ImageResource.unknownCreationDate)
            }
        }

        var images: [ImageResource] = []

        for description in descriptions {
            var variants: [ImageResource.Variant] = []

            do {
                let image = try await service.image(for: description.reference)

                if includeVariants {
                    variants = try await self.variants(of: image)
                } else if let platform {
                    variants = [try await self.variant(of: image, for: platform)]
                }
            } catch {
                // Listed all the same, as the image as a whole.
            }

            images.append(
                ImageResource(
                    name: description.reference,
                    descriptor: description.descriptor,
                    variants: variants,
                    creationDate: Self.creationDate(from: variants)
                )
            )
        }

        return images
    }

    /// Returns the digests of the images a container was made from.
    public func digestsInUse() async throws -> Set<String> {
        let service = try containerSystem.containerService

        return Set(await service.list().map(\.configuration.image.digest))
    }

    /// Returns the details of an image, including every platform in its index.
    ///
    /// - Parameter image: The image to inspect.
    /// - Returns: The image's details.
    /// - Throws: An error if the image isn't in the container system.
    public func inspect(image: ImageDescription) async throws -> ImageResource {
        let storedImage = try await containerSystem.imageService.image(for: image.reference)
        let index = try await storedImage.index()
        let descriptor = resolvedDescriptor(for: image.descriptor, in: index)
        let variants = try await self.variants(of: storedImage, in: index)

        return ImageResource(
            name: image.reference,
            descriptor: descriptor,
            variants: variants,
            creationDate: Self.creationDate(from: variants)
        )
    }

    /// Pulls an image from a registry and unpacks it.
    ///
    /// - Parameters:
    ///   - reference: The image's reference, such as `nginx:latest`. A reference without a registry pulls
    ///     from Docker Hub.
    ///   - platform: The platform to pull, or `nil` to pull every platform in the image's index.
    ///   - scheme: The scheme to reach the registry with.
    ///   - progress: A progress that follows the work, step by step, or `nil` to not follow it.
    /// - Throws: An error if the image can't be pulled or unpacked.
    public func pull(
        reference: String,
        platform: Platform? = .current,
        scheme: RequestScheme = .auto,
        progress: Progress? = nil
    ) async throws {
        let service = try containerSystem.imageService
        let processedReference = try Reference.normalized(reference).description
        let insecure = scheme == .http

        logger.info("Pulling image: \(processedReference)")

        let progress = progress ?? Progress(parent: nil)
        progress.totalUnitCount = 2

        // An image pulled again is kept when the pull is cancelled; one the pull added isn't.
        let existed = try await service.list().contains { $0.reference == processedReference }

        do {
            let imageDescription = try await progress.performStep("Fetching image") { step in
                try await service.pull(
                    reference: processedReference,
                    platform: platform,
                    insecure: insecure,
                    progressUpdate: step.updateHandler()
                )
            }

            try Task.checkCancellation()

            logger.info("Unpacking image")

            try await progress.performStep("Unpacking image") { step in
                try await service.unpack(
                    description: imageDescription,
                    platform: platform,
                    progressUpdate: step.updateHandler()
                )
            }
        } catch {
            if Task.isCancelled, !existed {
                logger.info("Pull cancelled, discarding image: \(processedReference)")
                await service.discard(references: [processedReference])
            }

            throw error
        }

        logger.info("Image pulled successfully: \(processedReference)")
    }

    /// Builds an image from a Dockerfile, using BuildKit in the builder container.
    ///
    /// Each build starts the builder container, or restarts it so that it can read the build's files.
    /// The built image is written to `outputs`: an OCI output adds it to the container system's images,
    /// and a tar or local output writes its files to the output's destination.
    ///
    /// - Throws: An error if the builder can't start or the build fails.
    public func build(
        dockerFile: URL,
        contextDirectory: URL,
        tag: String,
        cpus: Int64 = 2,
        memory: UInt64 = 1024.mib(),
        vSockPort: UInt32 = 8088,
        outputs: [BuildImageOutputConfiguration] = [.init(type: .tar, additionalFields: [])],
        platforms: Set<Platform> = [Platform.current],
        buildArguments: [KeyValue] = [],
        labels: [KeyValue] = [],
        noCache: Bool = false,
        targetStage: String = "",
        cacheIn: [String] = [],
        cacheOut: [String] = [],
        progress: Progress? = nil
    ) async throws {
        // Checked here rather than in a service: the build writes its folders in the system's folder before
        // it starts the builder.

        let containerService = try containerSystem.containerService
        let imageService = try containerSystem.imageService
        guard let appRoot = containerSystem.appRoot else {
            throw ContainerSystem.notRunningError
        }

        logger.info("Building image from Dockerfile")

        let didAccessDockerFile = dockerFile.startAccessingSecurityScopedResource()
        let didAccessContextDirectory = contextDirectory.startAccessingSecurityScopedResource()

        defer {
            if didAccessContextDirectory {
                contextDirectory.stopAccessingSecurityScopedResource()
            }
            if didAccessDockerFile {
                dockerFile.stopAccessingSecurityScopedResource()
            }
        }

        let tag = tag.isEmpty ? UUID().uuidString.lowercased() : tag

        // STEP 1: Generate buildID and create export directory FIRST
        let dockerFileData = try await FileIO.shared.contents(of: dockerFile)
        // The folder the builder mounts for its exports.
        let exportPath = appRoot.appendingPathComponent("builder")
        let id = UUID().uuidString

        // Create the buildID subdirectory for exports BEFORE starting builder
        // This ensures the directory exists when virtiofs mounts are established
        let buildIDDir = exportPath.appendingPathComponent(id)
        try FileManager.default.createDirectory(
            at: buildIDDir,
            withIntermediateDirectories: true,
            attributes: nil
        )

        // Set permissions to 777 to ensure BuildKit (root) can write
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: buildIDDir.path)

        // Create a session directory for this build's context
        let buildSessionDir = exportPath.appendingPathComponent("session-\(id)")
        try FileManager.default.createDirectory(
            at: buildSessionDir,
            withIntermediateDirectories: true,
            attributes: nil
        )

        // Removed however the build ends, a cancelled one included, as no build is resumed.
        defer {
            try? FileManager.default.removeItem(at: buildSessionDir)
            try? FileManager.default.removeItem(at: buildIDDir)
        }

        let exportDestination = buildIDDir.appendingPathComponent("out.tar")

        // STEP 2: Start/restart the builder NOW with the directory already in place
        let builderController = BuilderController()

        let progress = progress ?? Progress(parent: nil)
        progress.totalUnitCount = 3

        try await progress.performStep("Starting builder") { step in
            try await builderController.restart(cpus: cpus, memory: memory, progress: step)
        }

        // STEP 3: Connect to the (re)started builder
        let timeout: Duration = .seconds(120)
        let buildkitId = BuilderController.builderContainerId
        // TODO: Consider `NIOSingletons.posixEventLoopGroup`, which the DNS servers use: shared and never shut down,
        // it would leave no group to make or shut down here. The build would then share its threads with them.
        // One group for every attempt to connect, and the build that follows.
        let eventLoopGroup = MultiThreadedEventLoopGroup(numberOfThreads: System.coreCount)

        // Shut down however the build ends. `defer` can't wait, and nothing needs the threads once it has ended.
        defer {
            Task { try? await eventLoopGroup.shutdownGracefully() }
        }

        let builder: Builder = try await withThrowingTaskGroup(of: Builder.self) { group in
            defer {
                group.cancelAll()
            }

            group.addTask { [self] in
                for _ in 0..<10 {
                    do {
                        self.logger.info("Getting Builder container")

                        // Check if builder container exists and is running
                        let containerList = await containerService.list()
                        guard
                            let builderContainer = containerList.first(where: {
                                $0.configuration.id == buildkitId
                            })
                        else {
                            throw ContainerizationError(.notFound, message: "Builder container not found")
                        }

                        guard builderContainer.status == .running else {
                            throw ContainerizationError(
                                .invalidState,
                                message: "Builder container not running"
                            )
                        }

                        self.logger.info("Dialing Builder...")

                        let fileHandle = try await containerService.dial(id: buildkitId, port: vSockPort)

                        // Use SandboxedBuilder to avoid XPC-based ClientImage calls
                        let builder = try await Builder(
                            socket: fileHandle,
                            group: eventLoopGroup,
                            imageService: imageService
                        )

                        do {
                            // If this call succeeds, then BuildKit is running.
                            _ = try await builder.info()
                        } catch {
                            builder.close()
                            throw error
                        }

                        return builder
                    } catch {
                        // wait (seconds) for builder to start listening on vSock
                        try await Task.sleep(for: .seconds(5))

                        continue
                    }
                }

                throw ContainerizationError(.timeout, message: "Failed to connect to builder")
            }

            group.addTask {
                try await Task.sleep(for: timeout)

                throw ContainerizationError(.timeout, message: "Timeout waiting for connection to builder")
            }

            guard let builder = try await group.next() else {
                throw ContainerizationError(.timeout, message: "Failed to connect to builder")
            }

            return builder
        }

        defer {
            builder.close()
        }

        // Copy context directory to a temporary location accessible by the builder
        // This is necessary because sandboxed apps can't directly share user-selected directories with the VM
        let tempContextDir = buildSessionDir.appendingPathComponent("context")

        logger.info("Copying context directory from: \(contextDirectory.path)")
        logger.info("Copying context directory to: \(tempContextDir.path)")

        do {
            try await FileIO.shared.copyItem(at: contextDirectory, to: tempContextDir)
            logger.info("Context directory copied successfully")
        } catch {
            logger.error("Failed to copy context directory: \(error)")
            throw error
        }

        let imageName = try Reference.normalized(tag).description

        let exports: [Builder.BuildExport] = try outputs.map { output in
            try output.verify()

            var export = output.buildExport

            // Set destination to host path where BuildKit will write the export
            // Use flat file structure to avoid virtiofs subdirectory sync issues
            if export.destination == nil {
                export.destination = exportDestination
            }

            return export
        }

        var quiet = true

        #if DEBUG
        quiet = false
        #endif

        // What the builder says is only shown as progress while the build
        // runs; a build that fails is when it is worth having kept.
        let transcript = BuildTranscript()

        try await progress.performStep("Building image") { step in
            let config = Builder.BuildConfig.init(
                id: id,
                args: buildArguments.map { "\($0.key)=\($0.value)" },
                contextDir: tempContextDir.path,
                dockerfile: dockerFileData,
                labels: labels.map { "\($0.key)=\($0.value)" },
                noCache: noCache,
                platforms: [Platform](platforms),
                terminal: nil,
                tags: [imageName],
                target: targetStage,
                quiet: quiet,
                exports: exports,
                cacheIn: cacheIn,
                cacheOut: cacheOut,
                statusUpdate: { [step, transcript] line in
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)

                    if !trimmed.isEmpty {
                        step.localizedAdditionalDescription = trimmed.components(separatedBy: .newlines).last
                    }

                    await MainActor.run {
                        transcript.append(line)
                    }
                }
            )

            logger.info("Starting sandboxed build with config: buildID=\(id), contextDir=\(tempContextDir.path)")

            // Use sandboxed builder which handles image resolution without XPC
            do {
                try await builder.build(config)
            } catch {
                throw BuildFailure(
                    message: (error as? ContainerizationError)?.message ?? error.localizedDescription,
                    transcript: transcript.text
                )
            }
        }

        logger.info("Build completed successfully")

        // Currently, only a single export can be specified.
        for exp in exports {
            switch exp.type {
            case BuildImageOutputConfiguration.BuildType.oci.rawValue:
                try Task.checkCancellation()

                guard let dest = exp.destination else {
                    throw ContainerizationError(.invalidArgument, message: "dest is required \(exp.rawValue)")
                }

                guard FileManager.default.fileExists(atPath: dest.path) else {
                    throw ContainerizationError(
                        .notFound,
                        message: "Build output was not created at \(dest.path)"
                    )
                }

                let extractedLayoutDirectory =
                    buildSessionDir
                    .appendingPathComponent("oci-layout")
                try await FileIO.shared.extractArchive(at: dest, to: extractedLayoutDirectory)

                // Images built before under the same tag are kept when the build is cancelled.
                let existing = Set(try await imageService.list().map(\.reference))
                var imageDescriptions: [ImageDescription] = []

                do {
                    imageDescriptions = try await imageService.load(
                        from: extractedLayoutDirectory,
                        force: false
                    ).0

                    try await progress.performStep("Unpacking built image") { step in
                        let update = step.updateHandler()

                        for imageDesc in imageDescriptions {
                            try Task.checkCancellation()

                            try await imageService.unpack(
                                description: imageDesc,
                                platform: Platform?.none,
                                progressUpdate: update
                            )
                        }
                    }
                } catch {
                    if Task.isCancelled {
                        await imageService.discard(
                            references: imageDescriptions.map(\.reference).filter { !existing.contains($0) }
                        )
                    }

                    throw error
                }

            case BuildImageOutputConfiguration.BuildType.tar.rawValue:
                guard let dest = exp.destination else {
                    throw ContainerizationError(.invalidArgument, message: "destination is required.")
                }

                let tarURL = exportDestination

                try await FileIO.shared.moveItem(at: tarURL, to: dest)

            case BuildImageOutputConfiguration.BuildType.local.rawValue:
                guard let dest = exp.destination else {
                    throw ContainerizationError(.invalidArgument, message: "destination is required.")
                }

                let localDir = buildSessionDir.appendingPathComponent("local")

                guard FileManager.default.fileExists(atPath: localDir.path)
                else {
                    throw ContainerizationError(.invalidArgument, message: "expected local output not found")
                }

                // Only a copy the build made is removed when it's cancelled, never what was there before.
                let destinationExisted = FileManager.default.fileExists(atPath: dest.path)

                do {
                    try await FileIO.shared.copyItem(at: localDir, to: dest)
                } catch {
                    if Task.isCancelled, !destinationExisted {
                        try? FileManager.default.removeItem(at: dest)
                    }

                    throw error
                }
            default:
                throw ContainerizationError(.invalidArgument, message: "invalid exporter.")
            }
        }

        logger.info("Image built successfully: \(tag)")
    }

    /// Saves images to a tar archive in the OCI image layout.
    ///
    /// - Parameters:
    ///   - images: The images to save.
    ///   - platform: The platform to save.
    ///   - outputURL: Where to write the archive.
    /// - Throws: An error if an image can't be saved or the archive can't be written.
    public func save(images: [ImageDescription], platform: Platform = .current, outputURL: URL) async throws {
        let service = try containerSystem.imageService

        logger.info("Saving \(images.count) image(s)")

        let references: [String] = images.map(\.reference)
        let stagingDirectory = FileManager.default.temporaryDirectory
            .appending(path: "oci-layout-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: stagingDirectory)
        }

        try await service.save(references: references, out: stagingDirectory, platform: platform)

        try await FileIO.shared.writeArchive(directory: stagingDirectory, to: outputURL)

        logger.info("Saved \(images.count) image(s)")
    }

    /// Loads the images in a tar archive and unpacks them.
    ///
    /// - Parameters:
    ///   - tar: The archive to load.
    ///   - force: Whether to load the archive even if some of its entries were rejected while extracting it,
    ///     such as entries with unsafe paths.
    ///   - progress: A progress that follows the work, step by step, or `nil` to not follow it.
    ///   - willLoad: Given the references of the images the archive holds once it has been read, before any is
    ///     recorded. Throwing stops the load with nothing recorded.
    /// - Returns: The images the archive held, which is only known once it has been read.
    /// - Throws: An error if the archive can't be read or loaded, or if it has rejected
    ///   entries and `force` is `false`.
    @discardableResult
    public func load(
        tar: URL,
        force: Bool = false,
        progress: Progress? = nil,
        willLoad: (@Sendable ([String]) async throws -> Void)? = nil
    ) async throws -> [ImageDescription] {
        let service = try containerSystem.imageService
        let didAccessTar = tar.startAccessingSecurityScopedResource()
        defer {
            if didAccessTar {
                tar.stopAccessingSecurityScopedResource()
            }
        }

        var isDirectory: ObjCBool = false
        guard
            FileManager.default.fileExists(atPath: tar.path, isDirectory: &isDirectory)
        else {
            throw ContainerizationError(.invalidArgument, message: "File does not exist")
        }

        logger.info("Loading image from: \(tar.lastPathComponent)")

        let progress = progress ?? Progress(parent: nil)
        progress.totalUnitCount = 2

        let source: URL
        let stagingDirectory: URL?

        if isDirectory.boolValue {
            source = tar
            stagingDirectory = nil
        } else {
            source = FileManager.default.temporaryDirectory
                .appending(path: "oci-layout-\(UUID().uuidString)")
            stagingDirectory = source
        }

        // Removed however the load ends, a cancelled extraction included.
        defer {
            if let stagingDirectory {
                try? FileManager.default.removeItem(at: stagingDirectory)
            }
        }

        if let stagingDirectory {
            try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)

            let rejectedMembers = try await FileIO.shared
                .extractArchive(at: tar, to: stagingDirectory)

            if !rejectedMembers.isEmpty && !force {
                let rejectedList = rejectedMembers.joined(separator: ", ")
                throw ContainerizationError(
                    .invalidArgument,
                    message: "Cannot load tar image with rejected paths: \(rejectedList)"
                )
            }
        }

        try await willLoad?(try service.references(inLayout: source))

        // Images the archive holds that were there before are kept when the load is cancelled.
        let existing = Set(try await service.list().map(\.reference))
        var loaded: [ImageDescription] = []

        do {
            loaded = try await progress.performStep("Loading tar archive") { _ in
                try await service.load(from: source, force: force).0
            }

            logger.info("Unpacking images")

            try await progress.performStep("Unpacking image") { step in
                let update = step.updateHandler()

                for imageDescription in loaded {
                    try await service.unpack(
                        description: imageDescription,
                        platform: Platform?.none,
                        progressUpdate: update
                    )
                }
            }
        } catch {
            if Task.isCancelled {
                await service.discard(references: loaded.map(\.reference).filter { !existing.contains($0) })
            }

            throw error
        }

        logger.info("Images loaded successfully")

        return loaded
    }

    /// Deletes images, along with any reports about pulling or building them.
    ///
    /// The images the container system uses itself aren't deleted.
    ///
    /// - Parameter images: The images to delete.
    /// - Throws: An error that lists each image that couldn't be deleted.
    public func delete(images: [ImageDescription]) async throws {
        let service = try containerSystem.imageService
        logger.info("Deleting \(images.count) image(s)")

        var deleted: [String] = []
        var failed: [(String, Error)] = []
        var didDeleteAnyImage = false

        for image in images {
            guard !Self.isInfraImage(name: image.reference) else {
                continue
            }
            do {
                try await service.delete(reference: image.reference, garbageCollect: false)
                didDeleteAnyImage = true
                deleted.append(image.reference)
                logger.info("Image deleted: \(image.reference)")
            } catch {
                logger.error("Failed to delete image \(image.reference): \(error)")
                failed.append((image.reference, error))
            }
        }

        // Deleting an image only removes its reference; its snapshots and the content no other image
        // shares are deleted once, after all of them.
        if didDeleteAnyImage {
            let (_, freedBytes) = try await service.cleanUpOrphanedBlobs()
            let freed = ByteCountFormatter.string(fromByteCount: Int64(freedBytes), countStyle: .file)

            logger.info("Reclaimed \(freed) in disk space")
        }

        // A build is reported against the image it was making, so both go with the image.
        try await containerSystem.reportService.delete(named: deleted, ofKind: [.image, .build])

        if !failed.isEmpty {
            let failures = (failed.map({ "\($0.0): \($0.1)" })).joined(separator: "\n")
            let message = "failed to delete one or more images: \n\(failures))"

            throw ContainerizationError(.internalError, message: message)
        }

        if didDeleteAnyImage {
            logger.info("Images deleted successfully")
        }
    }

    /// Returns the layers of an image for a platform, with the step of the image's history that created each one.
    ///
    /// - Parameters:
    ///   - imageReference: The image's reference.
    ///   - platform: The platform whose layers to return.
    /// - Returns: The image's layers.
    /// - Throws: An error if the image or its configuration can't be read.
    public func layers(of imageReference: String, platform: Platform) async throws -> [ImageLayer] {
        logger.info("Getting layer information for image: \(imageReference)")

        let image = try await containerSystem.imageService.image(for: imageReference)

        // Get both manifest (for layer sizes) and image config (for history/commands)
        let manifest = try await image.manifest(for: platform)
        let imageData = try await image.config(for: platform)

        var layers: [ImageLayer] = []
        let history = imageData.history ?? []
        var layerIndex = 0

        if history.isEmpty {
            layers = manifest.layers.map { layer in
                ImageLayer(
                    digest: layer.digest,
                    size: layer.size,
                    createdBy: nil,
                    comment: "Media type: \(layer.mediaType)",
                    emptyLayer: false
                )
            }
        } else {
            for historyEntry in history {
                let isEmptyLayer = historyEntry.emptyLayer ?? false
                let layer =
                    isEmptyLayer || layerIndex >= manifest.layers.count
                    ? nil : manifest.layers[layerIndex]

                if !isEmptyLayer {
                    layerIndex += 1
                }

                layers.append(
                    ImageLayer(
                        digest: layer?.digest,
                        size: layer?.size ?? 0,
                        createdBy: historyEntry.createdBy,
                        comment: historyEntry.comment
                            ?? layer.map { "Media type: \($0.mediaType)" },
                        emptyLayer: isEmptyLayer
                    )
                )
            }

            if layerIndex < manifest.layers.count {
                layers.append(
                    contentsOf: manifest.layers[layerIndex...].map { layer in
                        ImageLayer(
                            digest: layer.digest,
                            size: layer.size,
                            createdBy: nil,
                            comment: "Media type: \(layer.mediaType)",
                            emptyLayer: false
                        )
                    }
                )
            }
        }

        logger.info("Found \(layers.count) history entries for image: \(imageReference)")

        return layers.reversed()
    }

    // MARK: - Private Helper Methods (moved from Utility)

    /// One variant per platform manifest in the index, skipping any whose
    /// manifest or config can't be read.
    private func variants(
        of image: Containerization.Image,
        in index: Index? = nil
    ) async throws -> [ImageResource.Variant] {
        let index = if let index { index } else { try await image.index() }
        var variants: [ImageResource.Variant] = []

        for manifestDescriptor in index.manifests {
            guard let platform = manifestDescriptor.platform else {
                continue
            }

            do {
                let config = try await image.config(for: platform)
                let manifest = try await image.manifest(for: platform)
                let size =
                    manifestDescriptor.size + manifest.config.size
                    + manifest.layers.reduce(0) { $0 + $1.size }
                let variant = ImageResource.Variant(
                    platform: platform,
                    digest: manifestDescriptor.digest,
                    size: size,
                    config: config
                )

                variants.append(variant)
            } catch {
                continue
            }
        }

        return variants
    }

    private func variant(
        of image: Containerization.Image,
        for platform: Platform
    ) async throws -> ImageResource.Variant {
        let descriptor = try await image.descriptor(for: platform)
        let config = try await image.config(for: platform)
        let manifest = try await image.manifest(for: platform)
        let size = descriptor.size + manifest.config.size + manifest.layers.reduce(0) { $0 + $1.size }

        return ImageResource.Variant(platform: platform, digest: descriptor.digest, size: size, config: config)
    }

    private func resolvedDescriptor(for descriptor: Descriptor, in index: Index) -> Descriptor {
        let isIndirect = descriptor.annotations?[AnnotationKeys.containerizationIndexIndirect]?.lowercased()
        guard let isIndirect,
            ["1", "true"].contains(isIndirect),
            let firstManifest = index.manifests.first
        else {
            return descriptor
        }

        return firstManifest
    }

    private static func creationDate(from variants: [ImageResource.Variant]) -> Date {
        for variant in variants {
            guard let created = variant.config.created, let date = date(from: created) else {
                continue
            }

            return date
        }

        return ImageResource.unknownCreationDate
    }

    private static func date(from string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        if let date = formatter.date(from: string) {
            return date
        }

        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)
    }

    /// The repositories of the images the system runs itself, whatever their version, such as
    /// `ghcr.io/apple/containerization/vminit`.
    private nonisolated static let infraRepositories: Set<String> = [
        repository(of: DefaultsStore.get(key: .defaultBuilderImage)),
        repository(of: DefaultsStore.get(key: .defaultInitImage)),
    ]

    nonisolated static func isInfraImage(name: String) -> Bool {
        infraRepositories.contains(repository(of: name))
    }

    /// The reference without its tag or digest: `ghcr.io/apple/containerization/vminit:0.28.0`
    /// becomes `ghcr.io/apple/containerization/vminit`.
    private nonisolated static func repository(of reference: String) -> String {
        let name = reference.split(separator: "@", maxSplits: 1).first.map(String.init) ?? reference

        // A colon after the last slash starts the tag; one before it ends a registry's host.
        guard let colon = name.lastIndex(of: ":"), !name[colon...].contains("/") else {
            return name
        }

        return String(name[..<colon])
    }
}

/// Where and in which format a build writes the image it produces.
public struct BuildImageOutputConfiguration {
    /// Creates an output configuration.
    ///
    /// - Parameters:
    ///   - type: The format to write the image in.
    ///   - destinationDirectory: Where to write the image. Required for every format except OCI.
    ///   - additionalFields: Extra settings to pass to BuildKit for this output.
    public init(type: BuildType, destinationDirectory: URL? = nil, additionalFields: [KeyValue] = []) {
        self.type = type
        self.destinationDirectory = destinationDirectory
        self.additionalFields = additionalFields
    }

    /// The formats a build can write an image in.
    public enum BuildType: String, Identifiable {
        /// An image in the OCI format, added to the container system's images.
        case oci
        /// A tar archive of the image's files.
        case tar
        /// The image's files, in a folder.
        case local

        public var id: String {
            self.rawValue
        }
    }

    /// The format to write the image in.
    public let type: BuildType

    /// Where to write the image, or `nil` for the OCI format.
    public let destinationDirectory: URL?

    private var destination: URL? {
        switch self.type {
        case .local:
            destinationDirectory?.appending(path: "\(Date().ISO8601Format()).tar")
        case .tar:
            destinationDirectory?.appending(path: "\(Date().ISO8601Format()).tar")
        case .oci:
            nil
        }
    }

    /// Extra settings to pass to BuildKit for this output.
    public let additionalFields: [KeyValue]

    private static func keyValueString(key: String, value: String) -> String {
        "\(key)=\(value)"
    }

    var buildExport: Builder.BuildExport {
        var rawInput = Self.keyValueString(key: "type", value: type.rawValue)

        if let destination {
            rawInput = "\(rawInput),\(Self.keyValueString(key: "dest", value: destination.path(percentEncoded: true)))"
        }

        if !additionalFields.isEmpty {
            let additionalFieldString = additionalFields.map {
                "\($0.key)=\($0.value)"
            }.joined(separator: ",")
            rawInput = "\(rawInput),\(additionalFieldString)"
        }

        let additionalFieldsDict = additionalFields.reduce(into: [String: String]()) { dict, item in
            dict[item.key] = item.value
        }

        return .init(
            type: type.rawValue,
            destination: destination,
            additionalFields: additionalFieldsDict,
            rawValue: rawInput
        )
    }

    /// Checks that the configuration has a destination for formats that need one.
    public func verify() throws {
        guard let destinationDirectory = self.destinationDirectory else {
            if self.type == .oci {
                return
            }

            throw ContainerizationError(
                .invalidArgument,
                message: "Destination required for output type \(self.type.rawValue)"
            )
        }

        if self.type == .oci {
            throw ContainerizationError(.invalidArgument, message: "Destination cannot be specified for OCI.")

        }

        let fileManager = FileManager.default

        guard fileManager.fileExists(atPath: destinationDirectory.absoluteString) else {
            throw ContainerizationError(.invalidArgument, message: "Destination directory does not exist.")
        }

        if !destinationDirectory.isDirectory {
            throw ContainerizationError(
                .invalidArgument,
                message: "Specified Destination is not a directory."
            )
        }
    }
}

/// What the builder said while a build ran, kept in case it fails.
@MainActor
private final class BuildTranscript {
    private var lines: [String] = []

    var text: String {
        lines.joined(separator: "\n")
    }

    func append(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmed.isEmpty else { return }

        lines.append(trimmed)
    }
}
