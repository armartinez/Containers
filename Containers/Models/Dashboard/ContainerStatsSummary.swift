//
//  ContainerStatsSummary.swift
//  Containers
//
//  Created by Axel Martinez on 10/2/26.
//

import Foundation

/// What the running containers use between them, as `container stats` shows it for each one.
struct ContainerStatsSummary {
    static let zero = ContainerStatsSummary(
        memoryBytes: 0,
        memoryLimitBytes: 0,
        cpuPercent: 0,
        networkReceivedBytes: 0,
        networkSentBytes: 0,
        diskReadBytes: 0,
        diskWriteBytes: 0
    )

    let memoryBytes: UInt64
    let memoryLimitBytes: UInt64
    let cpuPercent: Double
    /// The bytes the containers' network interfaces received since each started.
    let networkReceivedBytes: UInt64
    /// The bytes the containers' network interfaces sent since each started.
    let networkSentBytes: UInt64
    /// The bytes read from the containers' disks since each started.
    let diskReadBytes: UInt64
    /// The bytes written to the containers' disks since each started.
    let diskWriteBytes: UInt64

    // One value each, with the values that make it up in its details.

    var cpuText: String { String(format: "%.2f%%", cpuPercent) }
    var memoryText: String { Self.formatted(memoryBytes) }
    var memoryDetails: String { "Memory used \(Self.formatted(memoryBytes)) of \(Self.formatted(memoryLimitBytes))" }
    var networkText: String { Self.formatted(networkReceivedBytes + networkSentBytes) }
    var networkDetails: String { "Network received \(Self.formatted(networkReceivedBytes)), sent \(Self.formatted(networkSentBytes))" }

    var diskText: String { Self.formatted(diskReadBytes + diskWriteBytes) }
    var diskDetails: String { "Block I/O read \(Self.formatted(diskReadBytes)), written \(Self.formatted(diskWriteBytes))" }

    /// A byte count in binary units with two decimals, and never less than KiB, as `container stats` formats it.
    private static func formatted(_ bytes: UInt64) -> String {
        let kib = 1024.0
        let mib = kib * 1024
        let gib = mib * 1024
        let value = Double(bytes)

        if value >= gib {
            return String(format: "%.2f GiB", value / gib)
        } else if value >= mib {
            return String(format: "%.2f MiB", value / mib)
        } else {
            return String(format: "%.2f KiB", value / kib)
        }
    }
}
