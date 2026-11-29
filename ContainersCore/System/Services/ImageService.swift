//
//  ImageService.swift
//  Containers
//
//  In-process image management service wrapping ImageStore and EXT4Unpacker.
//
//  Created by Axel on 17/3/26.
//

import Containerization
import ContainerizationError
import ContainerizationExtras
import ContainerizationOCI
import ContainerizationOS
import Foundation
import Logging

/// A service that handles container images, wrapping ImageStore and EXT4Unpacker.
struct ImageService {
    static let snapshotFilename = "snapshot"
    static let snapshotInfoFilename = "snapshot-info"

    private let imageStore: ImageStore
    /// The content the image store's images are made of, which a build also reads and writes.
    let contentStore: ContentStore
    /// The folder unpacked images are kept in, one snapshot per platform.
    let snapshotsPath: URL

    private let ingestPath: URL
    private let log: Logger

    init(contentStore: ContentStore, imageStore: ImageStore, snapshotsPath: URL, log: Logger) throws {
        self.contentStore = contentStore
        self.imageStore = imageStore
        self.snapshotsPath = snapshotsPath
        self.ingestPath = snapshotsPath.appendingPathComponent("ingest")
        self.log = log

        try FileManager.default.createDirectory(at: ingestPath, withIntermediateDirectories: true)
    }

    // MARK: - Internal API

    /// List all images in the store.
    func list() async throws -> [ImageDescription] {
        try await imageStore.list().map(\.description)
    }

    /// The image stored under a reference.
    func image(for reference: String) async throws -> Containerization.Image {
        try await imageStore.get(reference: reference)
    }

    /// The environment variables an image's configuration sets for its process.
    func environment(of description: ImageDescription, platform: Platform) async throws -> [String] {
        let image = try await imageStore.get(reference: description.reference)

        return try await image.config(for: platform).config?.env ?? []
    }

    /// Get a Filesystem representing the unpacked image snapshot.
    func getImageSnapshot(description: ImageDescription, platform: Platform) async throws -> Filesystem {
        let image = try await imageStore.get(reference: description.reference)
        let directory = try await snapshotDirectory(for: image, platform: platform)
        let info = directory.appendingPathComponent(Self.snapshotInfoFilename)

        guard FileManager.default.fileExists(atPath: info.path),
            FileManager.default.fileExists(atPath: directory.appendingPathComponent(Self.snapshotFilename).path)
        else {
            throw ContainerizationError(
                .notFound,
                message: "image snapshot not found at \(directory.path). Was the image unpacked?"
            )
        }

        return try JSONDecoder().decode(Filesystem.self, from: Data(contentsOf: info))
    }

    /// Save images to an OCI layout directory.
    func save(references: [String], out: URL, platform: Platform?) async throws {
        try await imageStore.save(references: references, out: out, platform: platform)
    }

    /// One folder per platform manifest, named for its digest.
    func snapshotDirectory(for image: Containerization.Image, platform: Platform) async throws -> URL {
        let descriptor = try await image.descriptor(for: platform)

        return snapshotsPath.appendingPathComponent(descriptor.digest.digestHex, isDirectory: true)
    }

    /// Pull an image from a remote registry.
    func pull(
        reference: String,
        platform: Platform?,
        insecure: Bool,
        auth: Authentication? = nil,
        progressUpdate: ProgressHandler?
    ) async throws -> ImageDescription {
        // Try provided auth first, then keychain, then environment variables
        let resolvedAuth = auth ?? resolveAuthentication(for: reference)

        let image = try await imageStore.pull(
            reference: reference,
            platform: platform,
            insecure: insecure,
            auth: resolvedAuth,
            progress: progressUpdate
        )
        return image.description
    }

    /// Unpack an image to an EXT4 block device for use as a container rootfs.
    func unpack(
        description: ImageDescription,
        platform: Platform?,
        progressUpdate: ProgressHandler?
    ) async throws {
        let image = try await imageStore.get(reference: description.reference)
        let targetPlatform = platform ?? .current
        let directory = try await snapshotDirectory(for: image, platform: targetPlatform)

        guard !FileManager.default.fileExists(atPath: directory.path) else { return }

        // Unpacked beside the snapshots and moved into place whole, so that a snapshot is never
        // found half written.
        let ingestDirectory = ingestPath.appendingPathComponent(UUID().uuidString)

        try FileManager.default.createDirectory(at: ingestDirectory, withIntermediateDirectories: true)

        do {
            let initImage = DefaultsStore.get(key: .defaultInitImage)
            let capacity = image.reference == initImage ? 512.mib() : 512.gib()
            let unpacker = EXT4Unpacker(capacityInBytes: capacity, journal: .init(defaultMode: .ordered))
            let mount = try await unpacker.unpack(
                image,
                for: targetPlatform,
                at: ingestDirectory.appendingPathComponent(Self.snapshotFilename),
                progress: progressUpdate
            )
            let snapshot = Filesystem.block(
                format: mount.type,
                source: directory.appendingPathComponent(Self.snapshotFilename).path,
                destination: mount.destination,
                options: mount.options
            )
            let info = try JSONEncoder().encode(snapshot)

            try info.write(to: ingestDirectory.appendingPathComponent(Self.snapshotInfoFilename))
            try FileManager.default.moveItem(at: ingestDirectory, to: directory)
        } catch let error as NSError where error.code == NSFileWriteFileExistsError {
            // Another unpack of the same image got there first.
            try? FileManager.default.removeItem(at: ingestDirectory)
        } catch {
            try? FileManager.default.removeItem(at: ingestDirectory)
            throw error
        }
    }

    /// The references loading the OCI layout in `directory` records, read from its index in the order the image
    /// store reads them, so they're known before any is recorded.
    ///
    /// - Parameter directory: The OCI layout.
    /// - Returns: One reference for each image in the layout.
    /// - Throws: An error if the layout's index can't be read.
    func references(inLayout directory: URL) throws -> [String] {
        let data = try Data(contentsOf: directory.appendingPathComponent("index.json"))
        let index = try JSONDecoder().decode(ContainerizationOCI.Index.self, from: data)

        return index.manifests.map { descriptor in
            let annotations = descriptor.annotations ?? [:]

            return annotations[AnnotationKeys.containerizationImageName]
                ?? annotations[AnnotationKeys.containerdImageName]
                ?? annotations[AnnotationKeys.openContainersImageName]
                ?? "untagged@\(descriptor.digest)"
        }
    }

    /// Load images from an OCI layout directory on disk.
    func load(from directory: URL, force: Bool = false) async throws -> ([ImageDescription], [String]) {
        let images = try await imageStore.load(from: directory)
        let descriptions = images.map { $0.description }
        let references = descriptions.map { $0.reference }
        return (descriptions, references)
    }

    /// Tag an image with a new reference.
    func tag(existing: String, new: String) async throws -> ImageDescription {
        let image = try await imageStore.tag(existing: existing, new: new)
        return image.description
    }

    /// Push an image to a remote registry.
    func push(
        reference: String,
        platform: Platform?,
        insecure: Bool,
        auth: Authentication? = nil,
        progressUpdate: ProgressHandler?
    ) async throws {
        let resolvedAuth = auth ?? resolveAuthentication(for: reference)

        try await imageStore.push(
            reference: reference,
            platform: platform,
            insecure: insecure,
            auth: resolvedAuth,
            progress: progressUpdate
        )
    }

    /// Delete an image by reference.
    func delete(reference: String, garbageCollect: Bool = false) async throws {
        try await imageStore.delete(reference: reference, performCleanup: garbageCollect)
    }

    /// Deletes images that work which was cancelled had added, with the content and snapshots only they used,
    /// as no work is resumed. Each is deleted as far as it can be: what's left behind can't make the
    /// cancellation fail.
    ///
    /// - Parameter references: The images' references.
    func discard(references: [String]) async {
        guard !references.isEmpty else { return }

        // One the work never got to record, such as a pull stopped while fetching, has nothing to delete.
        let stored = Set((try? await list().map(\.reference)) ?? references)

        for reference in references where stored.contains(reference) {
            do {
                try await delete(reference: reference)
            } catch {
                log.error("Failed to discard image \(reference): \(error)")
            }
        }

        do {
            try await cleanUpOrphanedBlobs()
        } catch {
            log.error("Failed to clean up after discarding images: \(error)")
        }
    }

    /// Deletes the snapshots and content that no image uses anymore, which deleting an image leaves behind.
    ///
    /// - Returns: The digests of the content deleted, and the bytes freed on disk.
    @discardableResult
    func cleanUpOrphanedBlobs() async throws -> (deleted: [String], freed: UInt64) {
        let freedSnapshotBytes = try await cleanUpSnapshots(keepingSnapshotsFor: try await imageStore.list())
        let (deleted, freedContentBytes) = try await imageStore.cleanUpOrphanedBlobs()

        return (deleted, freedContentBytes + freedSnapshotBytes)
    }

    // MARK: - Private Helpers

    /// Deletes every snapshot except those of `images`, leaving the folder that unpacks are made in.
    ///
    /// - Returns: The bytes freed on disk.
    private func cleanUpSnapshots(keepingSnapshotsFor images: [Containerization.Image]) async throws -> UInt64 {
        var namesToKeep: Set<String> = [ingestPath.lastPathComponent]

        for image in images {
            for manifest in try await image.index().manifests {
                guard let platform = manifest.platform else { continue }

                namesToKeep.insert(try await image.descriptor(for: platform).digest.digestHex)
            }
        }

        let names = try FileManager.default.contentsOfDirectory(atPath: snapshotsPath.path)
        var freedBytes: UInt64 = 0

        for name in names where !namesToKeep.contains(name) {
            let directory = snapshotsPath.appendingPathComponent(name, isDirectory: true)

            freedBytes += UInt64(await FileIO.shared.allocatedSize(of: directory))
            try FileManager.default.removeItem(at: directory)
        }

        return freedBytes
    }

    /// Security domain for keychain credential lookups.
    private static let keychainDomain = "app.containers.registry"

    /// Resolve authentication for a registry reference.
    private func resolveAuthentication(for reference: String) -> Authentication? {
        guard let hostname = Self.extractHostname(from: reference) else {
            return nil
        }

        // 1. Check environment variables (highest priority, enables CI/CD)
        let env = ProcessInfo.processInfo.environment
        if env["CONTAINER_REGISTRY_HOST"] == hostname,
            let user = env["CONTAINER_REGISTRY_USER"],
            let token = env["CONTAINER_REGISTRY_TOKEN"]
        {
            return BasicAuthentication(username: user, password: token)
        }

        // 2. Check macOS Keychain (credentials stored via `container registry login`)
        let keychain = KeychainHelper(securityDomain: Self.keychainDomain)
        if let keychainAuth = try? keychain.lookup(hostname: hostname) {
            return keychainAuth
        }

        // 3. No credentials found — return nil for anonymous access.
        // The RegistryClient handles the 401 → Bearer token exchange for public images.
        return nil
    }

    /// Extract the registry hostname from an image reference.
    private static func extractHostname(from reference: String) -> String? {
        guard let parsed = try? ContainerizationOCI.Reference.parse(reference)
        else {
            return nil
        }
        return parsed.resolvedDomain
    }
}
