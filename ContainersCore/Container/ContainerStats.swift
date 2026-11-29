//
//  ContainerStats.swift
//  Containers
//
//  Created by Axel Martinez on 15/09/2026.
//

import Foundation

/// One running container's statistics: its memory, CPU time, network traffic and disk I/O, as `container stats` shows them.
public struct ContainerStats: Sendable {
    public let id: String
    public let memoryBytes: UInt64
    /// The most memory the container can use.
    public let memoryLimitBytes: UInt64
    public let cpuUsageMicroseconds: UInt64
    /// The bytes the container's network interfaces received since it started.
    public let networkReceivedBytes: UInt64
    /// The bytes the container's network interfaces sent since it started.
    public let networkSentBytes: UInt64
    /// The bytes read from the container's disks since it started.
    public let diskReadBytes: UInt64
    /// The bytes written to the container's disks since it started.
    public let diskWriteBytes: UInt64
}
