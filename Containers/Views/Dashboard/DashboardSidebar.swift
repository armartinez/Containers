//
//  DashboardSidebar.swift
//  Containers
//
//  Created by Axel Martinez on 2026/02/05.
//

import ContainersCore
import SwiftUI

struct DashboardSidebar: View {
    @Environment(ReportManager.self) private var reportManager
    @Environment(\.sidebarRowSize) private var sidebarRowSize
    @Environment(\.isEnabled) private var isSidebarEnabled

    @Binding var selection: NavigationTab

    var body: some View {
        List(selection: listSelection) {
            // Resources need no header; reports get a section of their own.
            ForEach(NavigationTab.resources, content: row)

            Section("Activity") {
                ForEach(NavigationTab.records, content: row)
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        // The toolbar is AppKit's, which carries its own toggle.
        .toolbar(removing: .sidebarToggle)
    }

    private func row(for tab: NavigationTab) -> some View {
        let isEnabled = isSidebarEnabled

        // A sidebar doesn't dim a disabled row, so it's greyed here. An enabled row is left to the
        // sidebar's own styles.
        return Label {
            if isEnabled {
                Text(tab.displayTitle)
            } else {
                Text(tab.displayTitle)
                    .foregroundStyle(.tertiary)
            }
        } icon: {
            if #available(macOS 27, *), isEnabled, tab == .reports {
                icon(for: tab)
                    .rowTint(.secondary)
            } else if isEnabled {
                icon(for: tab)
            } else {
                icon(for: tab)
                    .foregroundStyle(.tertiary)
            }
        }
        .badge(tab == .reports ? reportManager.unreadCount : 0)
        .tag(tab)
        .selectionDisabled(!isEnabled)
        .disabled(!isEnabled)
    }

    /// macOS 27 sizes a sidebar's icons itself.
    @ViewBuilder
    private func icon(for tab: NavigationTab) -> some View {
        if #available(macOS 27, *) {
            Image(tab.icon)
        } else {
            // `imageScale` is ignored in a sidebar, so the size is set on the font.
            Image(tab.icon)
                .font(.system(size: iconSize))
        }
    }

    private var iconSize: CGFloat {
        switch sidebarRowSize {
        case .small: 14
        case .large: 21
        default: 17
        }
    }

    /// A sidebar always has a section chosen.
    private var listSelection: Binding<NavigationTab?> {
        Binding(
            get: { selection },
            set: { tab in
                guard let tab else { return }
                selection = tab
            }
        )
    }
}
