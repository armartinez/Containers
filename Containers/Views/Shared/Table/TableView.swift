//
//  TableView.swift
//  Containers
//
//  Created by Axel Martinez on 30/05/2026.
//

import ContainersCore
import SwiftUI

enum TableStyle {
    case automatic
    case inset
}

/// What a table does with its rows. Each table says only this; showing
/// details, confirming deletes, the toolbar and the context menu are the
/// table's own.
struct TableRowActions<RowValue> {
    /// What one row is, e.g. "Container".
    var noun: String
    /// What a row is called when asking to delete it.
    var name: (RowValue) -> String
    var open: (RowValue) -> Void
    var canDelete: (RowValue) -> Bool = { _ in true }
    var delete: ([RowValue]) -> Void
    var canStart: ([RowValue]) -> Bool = { _ in false }
    var start: ([RowValue]) -> Void = { _ in }
    var canStop: ([RowValue]) -> Bool = { _ in false }
    var stop: ([RowValue]) -> Void = { _ in }
    /// The work a row only stands in for, whose own menu it gets instead.
    /// Such a row has nothing to show details of, and deleting it removes
    /// the work without asking, as there is nothing behind it to lose.
    ///
    /// No default, here or for `failure`: a table of `ResourceEntry`s gets both from
    /// its rows through the initializer below, which the memberwise one would
    /// otherwise be chosen over.
    var pendingWork: (RowValue) -> ContainerSystemTask.Snapshot?
    /// The failure marked on a row, which the toolbar can clear.
    var failure: (RowValue) -> ContainerSystemTask.Snapshot?
}

extension TableRowActions {
    /// Rows that work can be under way on say for themselves what work they
    /// stand in for and what failure is marked on them.
    init<Resource>(
        noun: String,
        name: @escaping (RowValue) -> String,
        open: @escaping (RowValue) -> Void,
        canDelete: @escaping (RowValue) -> Bool = { _ in true },
        delete: @escaping ([RowValue]) -> Void,
        canStart: @escaping ([RowValue]) -> Bool = { _ in false },
        start: @escaping ([RowValue]) -> Void = { _ in },
        canStop: @escaping ([RowValue]) -> Bool = { _ in false },
        stop: @escaping ([RowValue]) -> Void = { _ in }
    ) where RowValue == ResourceEntry<Resource> {
        self.noun = noun
        self.name = name
        self.open = open
        self.canDelete = canDelete
        self.delete = delete
        self.canStart = canStart
        self.start = start
        self.canStop = canStop
        self.stop = stop
        self.pendingWork = \.pendingWork
        self.failure = \.failure
    }
}

struct TableView<RowValue, Columns, Menu>: View
where
    RowValue: Identifiable,
    Columns: TableColumnContent<RowValue, KeyPathComparator<RowValue>>,
    Menu: View
{
    @Environment(ContainerSystem.self) private var containerSystem
    @Environment(ActivityCenter.self) private var activityCenter
    @Environment(ReportManager.self) private var reportManager

    @Binding var selection: Set<RowValue.ID>
    @Binding var actions: SelectionActions
    @Binding var command: SelectionCommand?

    let rows: [RowValue]
    let rowActions: TableRowActions<RowValue>
    let refreshTrigger: Int
    let tableStyle: TableStyle
    let scrollTo: RowValue.ID?
    let activityKind: ResourceID.Kind?
    let onClear: () -> Void
    let onRefresh: () async throws -> Void
    let menu: ([RowValue]) -> Menu
    let columns: Columns

    @State private var sortOrder: [KeyPathComparator<RowValue>]
    @State private var lastUpdated: Date?
    @State private var errorAlert: ErrorAlert?
    @State private var rowsToDelete: [RowValue] = []
    @State private var isConfirmingDelete = false
    @State private var reloaderID = UUID()

    init(
        rows: [RowValue],
        selection: Binding<Set<RowValue.ID>>,
        sortOrder: [KeyPathComparator<RowValue>],
        actions: Binding<SelectionActions>,
        command: Binding<SelectionCommand?>,
        rowActions: TableRowActions<RowValue>,
        refreshTrigger: Int,
        tableStyle: TableStyle = .inset,
        scrollTo: RowValue.ID? = nil,
        activityKind: ResourceID.Kind? = nil,
        onClear: @escaping () -> Void,
        onRefresh: @escaping () async throws -> Void,
        @ViewBuilder menu: @escaping ([RowValue]) -> Menu,
        @TableColumnBuilder<RowValue, KeyPathComparator<RowValue>>
        columns: () -> Columns
    ) {
        self.rows = rows
        self._selection = selection
        self._sortOrder = State(initialValue: sortOrder)
        self._actions = actions
        self._command = command
        self.rowActions = rowActions
        self.refreshTrigger = refreshTrigger
        self.tableStyle = tableStyle
        self.scrollTo = scrollTo
        self.activityKind = activityKind
        self.onClear = onClear
        self.onRefresh = onRefresh
        self.menu = menu
        self.columns = columns()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if containerSystem.isRunning {
                styledTable
            } else {
                SystemStatusView()
            }
        }
        .onChange(of: containerSystem.status, initial: true) {
            guard containerSystem.isRunning else {
                onClear()
                lastUpdated = nil
                return
            }

            Task {
                guard lastUpdated == nil else { return }
                await refresh()
            }
        }
        .onChange(of: refreshTrigger) {
            Task { await refresh() }
        }
        .onAppear {
            if let activityKind {
                // An action on these rows executes until they show its outcome.
                activityCenter.addListReloader(reloaderID, ofKind: activityKind) {
                    guard containerSystem.isRunning else { return }
                    await refresh()
                }
            }

            Task {
                guard containerSystem.isRunning else { return }
                await refresh()
            }
        }
        .onDisappear {
            if let activityKind {
                activityCenter.removeListReloader(reloaderID, ofKind: activityKind)
            }
        }
        .onChange(of: selectionActions, initial: true) { _, newActions in
            actions = newActions
        }
        .onChange(of: command) { _, newCommand in
            guard let newCommand else { return }

            command = nil
            perform(newCommand, on: selection)
        }
        .onDeleteCommand {
            perform(.delete, on: selection)
        }
        .alert($errorAlert)
        .confirmationDialog(
            deleteConfirmationTitle,
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                rowActions.delete(rowsToDelete)
                rowsToDelete = []
            }

            Button("Cancel", role: .cancel) {
                rowsToDelete = []
            }
        } message: {
            Text("You can’t undo this action.")
        }
    }

    private var deleteConfirmationTitle: String {
        if rowsToDelete.count == 1, let row = rowsToDelete.first {
            return "Are you sure you want to delete “\(rowActions.name(row))”?"
        }

        return "Are you sure you want to delete \(rowsToDelete.count) \(pluralNoun.lowercased())?"
    }

    // MARK: - Table

    @ViewBuilder
    private var styledTable: some View {
        switch tableStyle {
        case .automatic:
            table
                .tableStyle(.automatic)
                .background(TableScroller(row: scrollRow))
                .background(TableRowHeight())
        case .inset:
            table
                .tableStyle(.inset)
                .background(TableScroller(row: scrollRow))
                .background(TableRowHeight())
        }
    }

    private var table: some View {
        Table(
            of: RowValue.self,
            selection: $selection,
            sortOrder: $sortOrder,
            columns: { columns },
            rows: { ForEach(sortedRows) }
        )
        .contextMenu(forSelectionType: RowValue.ID.self) { ids in
            contextMenu(for: ids)
        } primaryAction: { ids in
            perform(.showDetails, on: ids)
        }
    }

    @ViewBuilder
    private func contextMenu(for ids: Set<RowValue.ID>) -> some View {
        let selected = rows(for: ids)
        let pendingWork = selected.compactMap(rowActions.pendingWork)

        if !selected.isEmpty, pendingWork.count == selected.count {
            TaskMenuItems(
                work: pendingWork,
                activityCenter: activityCenter,
                reportManager: reportManager
            )
        } else if !selected.isEmpty {
            Button("Show Details", systemImage: "list.bullet.below.rectangle") {
                perform(.showDetails, on: ids)
            }
            .disabled(detailsTarget(in: ids) == nil)

            menu(selected)

            Divider()

            Button(
                selected.count > 1
                    ? "Delete \(selected.count) \(pluralNoun)…"
                    : "Delete \(rowActions.noun)…",
                systemImage: "trash",
                role: .destructive
            ) {
                perform(.delete, on: ids)
            }
            .disabled(deletableRows(in: ids).isEmpty)
        }
    }

    // MARK: - Rows

    private var sortedRows: [RowValue] {
        rows.sorted(using: sortOrder)
    }

    private var pluralNoun: String {
        "\(rowActions.noun)s"
    }

    /// Where the row asked for stands in what the table is showing.
    private var scrollRow: Int? {
        guard let scrollTo else { return nil }

        return sortedRows.firstIndex { $0.id == scrollTo }
    }

    private func rows(for ids: Set<RowValue.ID>) -> [RowValue] {
        rows.filter { ids.contains($0.id) }
    }

    /// Details are shown for one row at a time.
    private func detailsTarget(in ids: Set<RowValue.ID>) -> RowValue? {
        let selected = rows(for: ids)

        guard selected.count == 1, let row = selected.first,
            rowActions.pendingWork(row) == nil
        else { return nil }

        return row
    }

    /// All of the rows, or none where any of them can't be deleted.
    private func deletableRows(in ids: Set<RowValue.ID>) -> [RowValue] {
        let selected = rows(for: ids)

        guard selected.allSatisfy(rowActions.canDelete) else { return [] }

        return selected
    }

    // MARK: - Actions

    private var selectionActions: SelectionActions {
        let selected = rows(for: selection)

        return SelectionActions(
            canShowDetails: detailsTarget(in: selection) != nil,
            canStart: rowActions.canStart(selected),
            canStop: rowActions.canStop(selected),
            canDelete: !deletableRows(in: selection).isEmpty,
            // Every row on show, not only the selected ones.
            failures: rows.compactMap(rowActions.failure)
        )
    }

    private func perform(_ command: SelectionCommand, on ids: Set<RowValue.ID>) {
        let selected = rows(for: ids)

        switch command {
        case .showDetails:
            detailsTarget(in: ids).map(rowActions.open)
        case .start where rowActions.canStart(selected):
            rowActions.start(selected)
        case .stop where rowActions.canStop(selected):
            rowActions.stop(selected)
        case .delete:
            requestDelete(deletableRows(in: ids))
        case .start, .stop:
            break
        }
    }

    private func requestDelete(_ rows: [RowValue]) {
        let pending = rows.filter { rowActions.pendingWork($0) != nil }

        if !pending.isEmpty {
            for id in pending.compactMap(rowActions.pendingWork).compactMap(\.taskID) {
                activityCenter.remove(id)
            }

            selection.subtract(pending.map(\.id))
        }

        let asked = rows.filter { rowActions.pendingWork($0) == nil }

        guard !asked.isEmpty else { return }

        rowsToDelete = asked
        isConfirmingDelete = true
    }

    private func refresh() async {
        do {
            try await onRefresh()
            lastUpdated = Date()
        } catch {
            errorAlert = ErrorAlert(
                "The \(pluralNoun.lowercased()) couldn’t be loaded.",
                error: error
            )
        }
    }
}

extension TableView where Menu == EmptyView {
    /// A table with nothing of its own in the context menu, beyond showing
    /// details and deleting.
    init(
        rows: [RowValue],
        selection: Binding<Set<RowValue.ID>>,
        sortOrder: [KeyPathComparator<RowValue>],
        actions: Binding<SelectionActions>,
        command: Binding<SelectionCommand?>,
        rowActions: TableRowActions<RowValue>,
        refreshTrigger: Int,
        tableStyle: TableStyle = .inset,
        scrollTo: RowValue.ID? = nil,
        activityKind: ResourceID.Kind? = nil,
        onClear: @escaping () -> Void,
        onRefresh: @escaping () async throws -> Void,
        @TableColumnBuilder<RowValue, KeyPathComparator<RowValue>>
        columns: () -> Columns
    ) {
        self.init(
            rows: rows,
            selection: selection,
            sortOrder: sortOrder,
            actions: actions,
            command: command,
            rowActions: rowActions,
            refreshTrigger: refreshTrigger,
            tableStyle: tableStyle,
            scrollTo: scrollTo,
            activityKind: activityKind,
            onClear: onClear,
            onRefresh: onRefresh,
            menu: { _ in EmptyView() },
            columns: columns
        )
    }
}

/// What the toolbar can do with the rows selected in a table.
struct SelectionActions: Equatable {
    var canShowDetails = false
    var canStart = false
    var canStop = false
    var canDelete = false
    /// The failures marked on the rows the table shows, for the toolbar to clear.
    var failures: [ContainerSystemTask.Snapshot] = []
}

/// A toolbar button pressed, for the view that has the rows to act on.
enum SelectionCommand {
    case showDetails
    case start
    case stop
    case delete
}
