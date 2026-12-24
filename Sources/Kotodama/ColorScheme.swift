// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// One sRGB canvas and accent for each macOS appearance.
public struct ColorPair: Codable, Equatable, Sendable {
    public var background: UInt32
    public var highlight: UInt32
    public init(_ background: UInt32, _ highlight: UInt32) {
        self.background = background
        self.highlight = highlight
    }
}

public enum AppColors: String, CaseIterable, Sendable, Codable {
    case mint = "Mint"
    case blue = "Ocean"
    case rose = "Blossom"
    case violet = "Iris"
    case gold = "Amber"
    case custom = "Custom"

    public var colors: CustomColors? {
        switch self {
        case .mint: .init(light: .init(0xF6F9F9, 0x006C60), dark: .init(0x141C20, 0x7DE3C8))
        case .blue: .init(light: .init(0xEEF5FC, 0x1558AE), dark: .init(0x111C30, 0x82BCFF))
        case .rose: .init(light: .init(0xFFF2F3, 0xB02253), dark: .init(0x291822, 0xFFA3BC))
        case .violet: .init(light: .init(0xF3F0FB, 0x6844BF), dark: .init(0x1B192B, 0xBCA7FF))
        case .gold: .init(light: .init(0xFBF5E9, 0x94500C), dark: .init(0x261E16, 0xFFBD6D))
        case .custom: nil
        }
    }
}

public struct CustomColors: Codable, Equatable, Sendable {
    public var light: ColorPair
    public var dark: ColorPair
    public init(light: ColorPair, dark: ColorPair) { self.light = light; self.dark = dark }
}
