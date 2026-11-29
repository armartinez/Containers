//
//  ResourceNameCell.swift
//  Containers
//
//  Created by Axel Martinez on 22/11/2026.
//

import SwiftUI

/// The cell for an entry's name, followed by the mark of the work under way on it, or of why nothing can be
/// done with it.
struct ResourceNameCell<Resource: ResourceIdentifiable>: View {
    let entry: ResourceEntry<Resource>
    /// What the entry is shown as, where that isn't its name.
    var title: String?
    /// Passed in, as the mark's is: AppKit can update a cell after its row is gone, with no environment left.
    let activityCenter: ActivityCenter
    let openReport: (String) -> Void
    /// Why nothing can be done with the entry, which dims its row.
    var notice: RowNotice?

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 4) {
            Text(title ?? entry.name)
                .lineLimit(1)
                .rowForeground(for: entry, isDimmed: notice != nil)

            if let task = entry.task, task.showsProgress {
                Spacer(minLength: 0)

                RowProgressIndicator(
                    task: task,
                    activityCenter: activityCenter,
                    openReport: openReport
                )
            } else if let notice {
                Spacer(minLength: 0)

                RowNoticeIndicator(notice: notice, isRowHovered: isHovering)
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active: isHovering = true
            case .ended: isHovering = false
            }
        }
        .onDisappear { isHovering = false }
    }
}
