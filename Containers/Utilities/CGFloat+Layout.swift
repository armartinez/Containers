//
//  CGFloat+Layout.swift
//  Containers
//
//  Created by Axel Martinez on 10/08/2026.
//

import Foundation

extension CGFloat {
    /// Set on the label: a macOS button keeps its intrinsic width whatever its frame.
    static let sheetButtonLabelWidth: CGFloat = 64

    static let fieldControlWidth: CGFloat = 260

    /// Shared by the sheets that create images, containers and volumes, so they match.
    static let createSheetWidth: CGFloat = 660
    static let createSheetHeight: CGFloat = 480

    /// Between a sheet's progress or failure mark and the text below it.
    nonisolated static let sheetMarkSpacing: CGFloat = 12

    /// Shared by every strip across a window, so scope bars and sheet tabs match.
    static let barHeight: CGFloat = 30
}
