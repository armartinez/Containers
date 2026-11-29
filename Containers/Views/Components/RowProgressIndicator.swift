//
//  RowProgressIndicator.swift
//  Containers
//
//  Created by Axel Martinez on 14/09/2026.
//

import ContainersCore
import SwiftUI

/// A row's task mark: a filling pie, a failure mark, or a retry button once stopped.
struct RowProgressIndicator: View {
    /// Glyphs are sized to it, since a font size draws them larger than the pie.
    static let markSize: CGFloat = 16

    /// Centres every mark alike, however wide its glyph draws.
    static let slot: CGFloat = 18

    let task: ContainerSystemTask.Snapshot
    /// Passed in: AppKit can update a cell after its row is gone, with no environment left.
    let activityCenter: ActivityCenter
    let openReport: (String) -> Void

    @State private var isShowingDetails = false
    @State private var isHovering = false

    private static let failureSymbol = "xmark.octagon.fill"

    var body: some View {
        Group {
            if task.isStopped, task.canRetry {
                Button {
                    task.taskID.map(activityCenter.retry)
                } label: {
                    Image(systemName: "arrow.clockwise.circle")
                        .resizable()
                        .scaledToFit()
                        .frame(width: Self.markSize, height: Self.markSize)
                        .foregroundStyle(.secondary)
                        .frame(width: Self.slot, height: Self.slot)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Retry")
            } else {
                Button {
                    isShowingDetails.toggle()
                } label: {
                    mark
                        .frame(width: Self.slot, height: Self.slot)
                        .contentShape(Rectangle())
                        .onHover { isHovering = $0 }
                }
                .buttonStyle(.plain)
                .help(helpText)
                .popover(isPresented: $isShowingDetails, arrowEdge: .bottom) {
                    TaskDetails(
                        task: task,
                        onStop: { task.taskID.map(activityCenter.stop) },
                        onRetry: { task.taskID.map(activityCenter.retry) },
                        onOpenReport: { reportID in
                            isShowingDetails = false
                            openReport(reportID)
                        }
                    )
                }
            }
        }
        // Stopping swaps the mark for the retry button; the popover mustn't
        // reappear on its own when the work runs again.
        .onChange(of: task.isStopped) { _, _ in
            isShowingDetails = false
        }
    }

    @ViewBuilder
    private var mark: some View {
        if task.failureMessage != nil {
            Image(systemName: isHovering ? "info.circle" : Self.failureSymbol)
                .resizable()
                .scaledToFit()
                .frame(width: Self.markSize, height: Self.markSize)
                .foregroundStyle(.secondary)
        } else if task.isStopped {
            Image(systemName: "stop.circle")
                .resizable()
                .scaledToFit()
                .frame(width: Self.markSize, height: Self.markSize)
                .foregroundStyle(.secondary)
        } else if isHovering {
            Image(systemName: "info.circle")
                .resizable()
                .scaledToFit()
                .frame(width: Self.markSize, height: Self.markSize)
                .rowTint(.blue)
        } else {
            // In the foreground colour, so a selected row turns it white.
            ZStack {
                Circle()
                    .strokeBorder(.foreground, lineWidth: 1)

                PieSlice(fraction: task.fraction ?? 0)
                    .fill(.foreground)
                    .animation(.easeOut(duration: 0.25), value: task.fraction)
            }
            .frame(width: Self.markSize, height: Self.markSize)
            .rowTint(.blue)
        }
    }

    private var helpText: String {
        if task.failureMessage != nil { return "Show error" }
        if task.isStopped { return "Stopped" }
        return "Show progress"
    }
}

/// A row's mark for why nothing can be done with it: the info glyph a task's mark shows, which opens the
/// explanation as the task's opens its details. It shows only while the pointer is over the row, as the row's
/// dimming already says something is off.
struct RowNoticeIndicator: View {
    let notice: RowNotice
    let isRowHovered: Bool

    @State private var isShowingDetails = false

    var body: some View {
        Button {
            isShowingDetails.toggle()
        } label: {
            Image(systemName: "info.circle")
                .resizable()
                .scaledToFit()
                .frame(width: RowProgressIndicator.markSize, height: RowProgressIndicator.markSize)
                .foregroundStyle(.secondary)
                .frame(width: RowProgressIndicator.slot, height: RowProgressIndicator.slot)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isRowHovered || isShowingDetails ? 1 : 0)
        .help(notice.help)
        .popover(isPresented: $isShowingDetails, arrowEdge: .bottom) {
            // Laid out as a task's details, which the popover inherits the cell's one-line limit from too.
            VStack(alignment: .leading, spacing: 4) {
                Text(notice.title)
                    .font(.subheadline)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)

                Text(notice.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(width: 340, alignment: .leading)
        }
    }
}

/// Stop, Retry and Delete for rows that stand for work.
struct TaskMenuItems: View {
    let work: [ContainerSystemTask.Snapshot]
    /// Not read from the environment, for the same reason as the mark's.
    let activityCenter: ActivityCenter
    let reportManager: ReportManager

    var body: some View {
        let running = work.filter(\.isExecuting)
        let ended = work.filter { !$0.isExecuting }
        let retryable = ended.filter(\.canRetry)
        // Deleting a mark read back from a report deletes the report.
        let reported = ended.filter(\.isReported).compactMap(\.reportID)

        if !running.isEmpty {
            Button("Stop", systemImage: "stop") {
                for id in running.compactMap(\.taskID) { activityCenter.stop(id) }
            }
        }

        if !retryable.isEmpty {
            Button("Retry", systemImage: "arrow.clockwise") {
                for id in retryable.compactMap(\.taskID) { activityCenter.retry(id) }
            }
        }

        if !ended.isEmpty {
            if !running.isEmpty || !retryable.isEmpty {
                Divider()
            }

            Button(
                reported.isEmpty ? "Delete" : "Delete Report",
                systemImage: "trash",
                role: .destructive
            ) {
                for id in ended.compactMap(\.taskID) { activityCenter.remove(id) }

                Task { await reportManager.delete(ids: reported) }
            }
        }
    }
}

private struct TaskDetails: View {
    let task: ContainerSystemTask.Snapshot
    let onStop: () -> Void
    let onRetry: () -> Void
    let onOpenReport: (String) -> Void

    /// Shown in the detail line, since a tooltip needs a wait.
    @State private var hovered: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // The popover inherits the cell's one-line limit.
            Text(heading)
                .font(.subheadline)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                // Takes the slack, so the buttons stay put.
                account
                    .frame(maxWidth: .infinity, alignment: .leading)

                if task.isExecuting {
                    button("xmark.circle.fill", "Stop the work", action: onStop)
                } else if task.canRetry {
                    button("arrow.clockwise.circle.fill", "Run it again", action: onRetry)
                }

                if let reportID = task.reportID {
                    button("arrow.up.forward.circle", "Show the report of what happened") {
                        onOpenReport(reportID)
                    }
                }
            }

            if task.isExecuting {
                Text(hovered ?? task.detail)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(12)
        .frame(width: 340)
        // The pointer can leave the popover without a button seeing it go.
        .onContinuousHover { phase in
            if case .ended = phase { hovered = nil }
        }
        .onDisappear { hovered = nil }
    }

    @ViewBuilder
    private var account: some View {
        if let failureMessage = task.failureMessage {
            Text(hovered ?? failureMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else if task.isStopped {
            Text(hovered ?? "Stopped")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else {
            // Linear for both, or unmeasured work draws a spinner.
            Group {
                if let fraction = task.fraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView()
                }
            }
            .progressViewStyle(.linear)
        }
    }

    private func button(
        _ symbol: String,
        _ describing: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        // `onHover` can miss the pointer leaving, which leaves the line stale.
        .onContinuousHover { phase in
            switch phase {
            case .active:
                hovered = describing
            case .ended:
                if hovered == describing { hovered = nil }
            }
        }
    }

    private var heading: String {
        if task.failureMessage != nil {
            return task.failureTitle ?? "Something went wrong"
        }

        if task.isStopped {
            return "Stopped"
        }

        return task.step.isEmpty ? "Starting…" : task.step
    }
}

nonisolated private struct PieSlice: Shape {
    var fraction: Double

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()

        path.move(to: center)
        path.addArc(
            center: center,
            radius: min(rect.width, rect.height) / 2,
            startAngle: .degrees(-90),
            endAngle: .degrees(-90 + 360 * min(max(fraction, 0), 1)),
            clockwise: false
        )
        path.closeSubpath()

        return path
    }
}
