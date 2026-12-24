// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import SwiftUI
import Kotodama

extension UInt32 {
    var swatch: Color { Color(nsColor: srgb) }
    var srgb: NSColor {
        NSColor(srgbRed: CGFloat((self >> 16) & 255) / 255, green: CGFloat((self >> 8) & 255) / 255,
                blue: CGFloat(self & 255) / 255, alpha: 1)
    }
    func blended(toward target: UInt32, by fraction: Double) -> UInt32 {
        func channel(_ shift: Int) -> UInt32 {
            let from = Double((self >> shift) & 255)
            let to = Double((target >> shift) & 255)
            return UInt32((from + fraction * (to - from)).rounded()) << shift
        }
        return channel(16) | channel(8) | channel(0)
    }
    @MainActor static func rgb(_ color: Color) -> UInt32? {
        guard let value = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        func byte(_ value: CGFloat) -> UInt32 { UInt32((Swift.min(1, Swift.max(0, value)) * 255).rounded()) }
        return byte(value.redComponent) << 16 | byte(value.greenComponent) << 8 | byte(value.blueComponent)
    }
}

@MainActor @Observable
final class Theme {
    static let shared = Theme()
    var choice: AppColors {
        didSet { UserDefaults.standard.set(choice.rawValue, forKey: "appearance.colors") }
    }
    private var custom: CustomColors {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(custom), forKey: "appearance.custom") }
    }
    var customColors: CustomColors { custom }
    var colors: CustomColors { choice.colors ?? custom }
    var opacity: Double {
        didSet { UserDefaults.standard.set(opacity, forKey: "appearance.opacity") }
    }
    private(set) var wallpaper: NSImage?
    private(set) var importing = false
    var imageError: String?
    private let file = URL.applicationSupportDirectory.appending(path: "MakkuroScope/Appearance/background.png")

    private init() {
        let defaults = UserDefaults.standard
        choice = defaults.string(forKey: "appearance.colors").flatMap(AppColors.init(rawValue:)) ?? .mint
        custom = defaults.data(forKey: "appearance.custom").flatMap { try? JSONDecoder().decode(CustomColors.self, from: $0) }
            ?? AppColors.mint.colors!
        opacity = min(1, max(0, defaults.object(forKey: "appearance.opacity") as? Double ?? 0.35))
        if FileManager.default.fileExists(atPath: file.path) { load(url: file, importing: false) }
    }

    func update(_ field: WritableKeyPath<ColorPair, UInt32>, to value: Color, dark: Bool) {
        guard let rgb = UInt32.rgb(value) else { return }
        var palette = colors
        if dark { palette.dark[keyPath: field] = rgb } else { palette.light[keyPath: field] = rgb }
        custom = palette
        choice = .custom
    }

    func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Wallpaper.types
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = tr("Choose a local background image")
        if panel.runModal() == .OK, let url = panel.url { load(url: url, importing: true) }
    }

    func load(url: URL, importing shouldCopy: Bool) {
        guard !importing else { return }
        importing = true
        imageError = nil
        let destination = file
        Task {
            defer { importing = false }
            do {
                let image = try await Task.detached(priority: .userInitiated) {
                    try Wallpaper.load(url, saveTo: shouldCopy ? destination : nil)
                }.value
                wallpaper = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            } catch {
                imageError = "Could not load the image. Choose a supported image up to 64 MB and 100 megapixels."
            }
        }
    }

    func removeImage() {
        guard !importing else { return }
        do {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            wallpaper = nil
            imageError = nil
        } catch { imageError = "Could not remove the saved background." }
    }
}

@MainActor
enum Palette {
    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            (appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light).srgb
        })
    }

    static var canvas: Color {
        let p = Theme.shared.colors
        return adaptive(p.light.background, p.dark.background)
    }
    static var sidebar: Color {
        let p = Theme.shared.colors
        return adaptive(p.light.background.blended(toward: p.light.highlight, by: 0.045),
                        p.dark.background.blended(toward: p.dark.highlight, by: 0.055))
    }
    static var surface: Color {
        let p = Theme.shared.colors
        return adaptive(p.light.background.blended(toward: 0xFFFFFF, by: 0.90),
                        p.dark.background.blended(toward: 0x222C32, by: 0.75))
    }
    static var accent: Color {
        let p = Theme.shared.colors
        return adaptive(p.light.highlight, p.dark.highlight)
    }
    static var selected: Color {
        let p = Theme.shared.colors
        return adaptive(p.light.background.blended(toward: p.light.highlight, by: 0.20),
                        p.dark.background.blended(toward: p.dark.highlight, by: 0.18))
    }
}

struct DashboardBackground: View {
    private let theme = Theme.shared

    var body: some View {
        Palette.canvas.overlay {
            if let image = theme.wallpaper {
                GeometryReader { proxy in
                    Image(nsImage: image)
                        .resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped().opacity(theme.opacity)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}
