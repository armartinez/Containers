//
//  ManagedContainer+Display.swift
//  Containers
//
//  Created by Axel Martinez on 2026/02/05.
//

import Containerization
import ContainerizationExtras
import ContainerizationOCI
import ContainersCore
import Foundation

// Nonisolated so that a column can sort by one of these: the target takes
// its declarations as main-actor by default, and a key path into one of
// those is not the sendable key path a sort comparator asks for.
nonisolated extension ManagedContainer {
    var state: RuntimeStatus { status.state }
    var imageName: String { configuration.image.reference }
    
    /// The published ports, one per line.
    var ports: String {
        configuration.publishedPorts.map {
            "\($0.hostAddress):\($0.hostPort)\u{2192}\($0.containerPort)/\($0.proto.rawValue)"
        }.joined(separator: "\n")
    }
    
    /// The address on the first network the container joins, without its prefix length.
    var ipAddress: String? {
        status.networks.first.map { network in
            let addressString = network.ipv4Address.description
            return String(
                addressString.split(separator: "/").first
                    ?? Substring(addressString)
            )
        }
    }
    
    /// The networks other than the built-in one that the container joins.
    var customNetworks: [String] {
        configuration.networks.map(\.network).filter { $0 != NetworkConfiguration.defaultName }
    }
    
    /// Whether the app can start the container. One on a custom network can't start in the sandbox, which has no
    /// vmnet. See ``NetworkManager/supportsCustomNetworks``.
    var isRunnable: Bool {
        NetworkManager.supportsCustomNetworks || customNetworks.isEmpty
    }
    
    /// Why the app can't start the container, for its row to explain, or `nil` if it can.
    var runNotice: RowNotice? {
        guard !isRunnable else { return nil }

        let networks = customNetworks.map { "“\($0)”" }.formatted(.list(type: .and))
        let noun = customNetworks.count == 1 ? "network" : "networks"

        return RowNotice(
            title: "Custom networks aren’t supported",
            message: "This container joins the \(networks) \(noun), and Containers can only run containers on the default network.",
            help: "Show why the container can’t start"
        )
    }
}

// MARK: - Display Formatting

nonisolated extension ManagedContainer {
    var formattedPorts: String {
        ports.isEmpty ? "-" : ports
    }

    var formattedIPAddress: String {
        ipAddress ?? "-"
    }

    var formattedOS: String {
        platform.os.localizedCapitalized
    }

    var formattedState: String {
        state.rawValue.localizedCapitalized
    }

    func formattedUptime(at date: Date = Date()) -> String {
        guard state == .running, let startedDate = status.startedDate else {
            return "-"
        }

        let interval = max(0, date.timeIntervalSince(startedDate))
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.maximumUnitCount = 2
        formatter.unitsStyle = .abbreviated
        
        return formatter.string(from: interval) ?? "-"
    }
}

// MARK: - Entries

/// What a container's columns show and sort by, which an entry standing in for one still being made has too.
nonisolated extension ResourceEntry where Resource == ManagedContainer {
    var state: RuntimeStatus { resource?.state ?? .unknown }
    /// A container being made shows the image it's made from, which its work carries.
    var imageName: String { resource?.imageName ?? task?.subtitle ?? "" }
    var formattedState: String { resource?.formattedState ?? RuntimeStatus.unknown.rawValue.localizedCapitalized }
    var formattedPorts: String { resource?.formattedPorts ?? "-" }
    var formattedIPAddress: String { resource?.formattedIPAddress ?? "-" }
    var hasIPAddress: Bool { resource?.ipAddress != nil }
    /// What the Uptime column sorts by: one never started sorts oldest.
    var startedSort: Date { resource?.status.startedDate ?? .distantPast }
    var isRunnable: Bool { resource?.isRunnable ?? true }
}
