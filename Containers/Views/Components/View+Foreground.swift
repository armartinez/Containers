//
//  View+Foreground.swift
//  Containers
//
//  Created by Axel Martinez on 12/10/2026.
//

import SwiftUI

extension View {
    /// Shows a cell's content as secondary while nothing can be done with its entry, or while `isDimmed` holds.
    func rowForeground<Resource>(for entry: ResourceEntry<Resource>, isDimmed: Bool = false) -> some View {
        foregroundStyle(entry.isDisabled || isDimmed ? .secondary : .primary)
    }
}
