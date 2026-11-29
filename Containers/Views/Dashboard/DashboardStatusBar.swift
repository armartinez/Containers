//
//  DashboardStatusBar.swift
//  Containers
//
//  Created by Axel Martinez on 2026/02/05.
//

import AppKit
import ContainersCore
import SwiftUI

/// The foot of the dashboard: the system's status, and what the containers
/// use between them.
struct DashboardStatusBar: View {
    @Environment(ContainerManager.self) private var containerManager
    @Environment(ContainerSystem.self) private var containerSystem

    @Binding var errorAlert: ErrorAlert?

    @SwiftUI.State private var stats = ContainerStatsSummary.zero
    @SwiftUI.State private var isWindowVisible = false

    /// Each container's CPU time at the last reading, to measure the next by. Kept across restarts of the
    /// sampling, which a container starting or stopping causes, so the others' CPU usage carries on.
    @SwiftUI.State private var cpuSamples: [String: CPUSample] = [:]

    private struct CPUSample {
        let usageMicroseconds: UInt64
        let date: Date
    }

    /// What the sampling depends on: it runs only while the readings can be seen, and starts over when a
    /// container starts or stops.
    private struct SamplingTrigger: Equatable {
        let isWindowVisible: Bool
        let systemStatus: ContainerSystem.Status
        let lastContainerChange: Date
    }

    var body: some View {
        HStack(spacing: 16) {
            SystemStatusControl(errorAlert: $errorAlert)

            Divider()
                .frame(height: 16)

            // TODO: Show the disk space the system uses, split into images, containers and volumes as
            // `container system df` does. `ContainerSystem.diskUsage()` measures the total; follow the
            // folder's changes with `FolderEvents` to update it rather than poll.
            // In the order and units of `container stats`, one value each; the tooltips break them down.
            HStack(spacing: 12) {
                reading("cpu", stats.cpuText)
                    .help("CPU usage")
                reading("memorychip", stats.memoryText)
                    .help(stats.memoryDetails)
                reading("network", stats.networkText)
                    .help(stats.networkDetails)
                reading("internaldrive", stats.diskText)
                    .help(stats.diskDetails)
            }
            .foregroundStyle(.secondary)

            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .top) {
            Divider()
        }
        .onWindowVisibilityChange { isVisible in
            isWindowVisible = isVisible
        }
        .task(
            id: SamplingTrigger(
                isWindowVisible: isWindowVisible,
                systemStatus: containerSystem.status,
                lastContainerChange: containerManager.lastContainerChange
            )
        ) {
            await sampleUsage()
        }
    }

    private func reading(_ symbol: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            Text(value)
        }
        .font(.subheadline)
    }

    /// Reads the containers' usage every 2 seconds while the window is visible and a container runs. The
    /// statistics come from each container's VM, so there's nothing to ask while none runs, and nobody
    /// to show them to while the window is hidden.
    private func sampleUsage() async {
        guard containerSystem.status == .running else {
            stats = .zero
            cpuSamples = [:]
            return
        }

        // CPU usage measured across the time the window was hidden would be an average, not what's happening.
        guard isWindowVisible else {
            cpuSamples = [:]
            return
        }

        while !Task.isCancelled {
            guard await containerManager.hasRunningContainers() else {
                stats = .zero
                cpuSamples = [:]
                return
            }

            await updateUsage()

            try? await Task.sleep(for: .seconds(2), tolerance: .seconds(1))
        }
    }

    private func updateUsage() async {
        let now = Date()
        let containers = await containerManager.stats()

        // Per container, so one stopping doesn't cancel out the rest; one that
        // restarted reads as zero for a reading.
        var cpuPercent = 0.0
        var samples: [String: CPUSample] = [:]

        for container in containers {
            let sample = CPUSample(usageMicroseconds: container.cpuUsageMicroseconds, date: now)

            if let previous = cpuSamples[container.id] {
                let elapsed = now.timeIntervalSince(previous.date)

                if elapsed > 0, sample.usageMicroseconds >= previous.usageMicroseconds {
                    let spent = sample.usageMicroseconds - previous.usageMicroseconds

                    cpuPercent += Double(spent) / 1_000_000 / elapsed * 100
                }
            }

            samples[container.id] = sample
        }

        cpuSamples = samples

        stats = ContainerStatsSummary(
            memoryBytes: containers.reduce(0) { $0 + $1.memoryBytes },
            memoryLimitBytes: containers.reduce(0) { $0 + $1.memoryLimitBytes },
            cpuPercent: cpuPercent,
            networkReceivedBytes: containers.reduce(0) { $0 + $1.networkReceivedBytes },
            networkSentBytes: containers.reduce(0) { $0 + $1.networkSentBytes },
            diskReadBytes: containers.reduce(0) { $0 + $1.diskReadBytes },
            diskWriteBytes: containers.reduce(0) { $0 + $1.diskWriteBytes }
        )
    }
}
