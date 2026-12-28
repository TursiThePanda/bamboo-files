import AppKit
import SwiftUI

/// How a folder in the Icons view shows what is in it (Settings > View, David 2026-12-28).
enum FolderPreviewStyle: String, CaseIterable, Identifiable {
    case open, grid, single, off
    var id: String { rawValue }

    var title: String {
        switch self {
        case .open: return String(localized: "Open folder", comment: "Folder previews: the files stand in an open folder")
        case .grid: return String(localized: "Grid", comment: "Folder previews: four small pictures on the folder")
        case .single: return String(localized: "Single picture", comment: "Folder previews: one picture on the folder")
        case .off: return String(localized: "Off", comment: "Folder previews: plain folder icons")
        }
    }

    /// How many files are drawn.
    var count: Int {
        switch self {
        case .open: return 2
        case .grid: return 4
        case .single: return 1
        case .off: return 0
        }
    }
}

/// Folder icons with a look inside. The pictures come from Quick Look through Thumbnails, so they wait in
/// the same line as those of files, and are kept in memory.
@MainActor
enum FolderPreview {
    /// Below this the pictures would be specks (points).
    static let minSize: CGFloat = 48

    /// Finished pictures, no larger than they are drawn.
    private static let drawn: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 96 << 20   // bytes: about 1500 folders at 64 pt, 90 at 256 pt
        return cache
    }()
    /// Folders that were looked into and keep their plain icon, so scrolling back does not read them again.
    private static let plain: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 5000
        return cache
    }()

    static func applies(to item: FileItem, size: CGFloat) -> Bool {
        size >= minSize && item.isBrowsable && item.url.isFileURL && Settings.shared.folderPreviews != .off
    }

    /// Also the identity of a cell's loading: whatever changes the drawing is in it.
    static func key(_ item: FileItem, size: CGFloat) -> String {
        "\(item.url.path)#\(item.modified?.timeIntervalSinceReferenceDate ?? 0)#\(Thumbnails.bucket(size))#\(FileIconsRefresh.shared.generation)"
            + "#\(Settings.shared.folderPreviews.rawValue)#\(IconTint.shared.color)#\(IconTint.shared.folderColor)"
    }

    /// Memory only, for the first drawing of a cell that scrolled back.
    static func cached(_ item: FileItem, size: CGFloat) -> NSImage? {
        applies(to: item, size: size) ? drawn.object(forKey: key(item, size: size) as NSString) : nil
    }

    /// Nil: the folder keeps its plain icon (nothing to show, its own icon, a guarded place).
    static func image(for item: FileItem, size: CGFloat) async -> NSImage? {
        guard applies(to: item, size: size) else { return nil }
        let style = Settings.shared.folderPreviews, key = key(item, size: size) as NSString
        if let hit = drawn.object(forKey: key) { return hit }
        if plain.object(forKey: key) != nil { return nil }
        guard let found = await load(item.url, count: style.count), !Task.isCancelled else { return nil }
        guard !found.images.isEmpty || found.hasFolders else { plain.setObject(1, forKey: key); return nil }
        let folder = FolderIcon.themed(FileIcons.quick(name: "", isDirectory: true, isPackage: false))
        // As pixels: a drawing would keep the thumbnails it is made of, megabytes for a screen of folders.
        guard let image = flattened(draw(style, found.images, hasFolders: found.hasFolders, folder: folder), side: Thumbnails.bucket(size)) else { return nil }
        let bytes = (image.representations.first as? NSBitmapImageRep).map { $0.bytesPerRow * $0.pixelsHigh } ?? 0
        drawn.setObject(image, forKey: key, cost: bytes)
        return image
    }

    private static func flattened(_ image: NSImage, side: CGFloat) -> NSImage? {
        let pixels = Int(side * (NSScreen.main?.backingScaleFactor ?? 2))
        guard let rep = bitmap(image, pixels) else { return nil }
        rep.size = NSSize(width: side, height: side)
        let flat = NSImage(size: rep.size)
        flat.addRepresentation(rep)
        return flat
    }

    private static func bitmap(_ image: NSImage, _ pixels: Int) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        return rep
    }

    /// Folders on shares that are looked into at a time. Fewer than Quick Look's slots, so the thumbnails of
    /// the files beside them always have room: folders come first in the list and would take every slot.
    private static let shareSlots = AsyncGate(slots: 2)

    /// Nil when the caller went away meanwhile.
    private static func load(_ folder: URL, count: Int) async -> (images: [NSImage], hasFolders: Bool)? {
        let path = folder.path
        // Off the main thread too. A share is not asked about access: the user is already looking at a folder in it.
        guard let place = try? await offMainBlocking(qos: .utility, { () -> FolderPeek.Place in
            let place = FolderPeek.place(of: path, mounts: MountTable.entries())
            return place == .disk && FolderPeek.isGuarded(path, home: NSHomeDirectory()) && !FileAccess.hasFullDiskAccess ? .other : place
        }) else { return nil }
        switch place {
        case .other: return ([], false)
        case .disk: return await pictures(of: folder, count: count)
        case .share: return (try? await shareSlots.run { await pictures(of: folder, count: count) }) ?? nil
        }
    }

    private static func pictures(of folder: URL, count: Int) async -> (images: [NSImage], hasFolders: Bool)? {
        let path = folder.path
        // More than are drawn: Quick Look has no picture of some.
        guard let look = try? await VolumeGate.shared.run(on: folder, qos: .utility, { FolderPeek.look(in: path, limit: count * 3) }) else { return nil }
        var images: [NSImage] = []
        // A folder inside takes one of the places, but never the only one.
        let places = look.hasFolders ? max(1, count - 1) : count
        for file in look.files where images.count < places {
            // Not the smallest thumbnails: at those a text has no page. The result is not kept: only the
            // finished folder is.
            if let image = await Thumbnails.image(for: file.url, size: 128, modified: file.modified, keep: false) { images.append(image) }
            if Task.isCancelled { return nil }
        }
        return (images, look.hasFolders)
    }

    // MARK: Drawing

    /// Drawn on a square of 256 with y downwards, the measures of the system's folder icon: its back reaches
    /// from 34 (the tab) to 222, its front from 67.
    private static let canvas: CGFloat = 256

    static func draw(_ style: FolderPreviewStyle, _ images: [NSImage], hasFolders: Bool, folder: NSImage) -> NSImage {
        let tones = style == .open ? tones(of: folder) : nil
        return NSImage(size: NSSize(width: canvas, height: canvas), flipped: true) { rect in
            guard let context = NSGraphicsContext.current else { return false }
            context.imageInterpolation = .high
            switch style {
            case .open:
                guard let tones else { return false }
                drawOpen(images, tones, inner: hasFolders ? folder : nil)
            case .grid:
                folder.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                func place(_ i: Int) -> NSRect { NSRect(x: 34 + CGFloat(i % 2) * 98, y: 83 + CGFloat(i / 2) * 65, width: 90, height: 58) }
                for (i, image) in images.prefix(4).enumerated() { card(image, place(i), radius: 5) }
                if hasFolders { small(folder, middle: NSPoint(x: place(images.count).midX, y: place(images.count).midY), side: 72) }
            case .single:
                folder.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                if let image = images.first { card(image, NSRect(x: 28, y: 82, width: 200, height: 126), radius: 7) }
                if hasFolders { small(folder, middle: images.isEmpty ? NSPoint(x: 128, y: 146) : NSPoint(x: 194, y: 178), side: images.isEmpty ? 118 : 84) }
            case .off:
                break
            }
            return true
        }
    }

    /// The files stand inside: their tops stay below the tab, their feet behind the low front, which leans
    /// towards the viewer.
    private static func drawOpen(_ images: [NSImage], _ tones: Tones, inner: NSImage?) {
        shadowed(blur: 8, y: 4) { tones.back.last?.setFill(); backPath().fill() }
        fill(backPath(), tones.back, from: 34, to: 222)
        if let inner {
            small(inner, middle: images.isEmpty ? NSPoint(x: 128, y: 108) : NSPoint(x: 178, y: 112), side: images.isEmpty ? 140 : 112)
            if let image = images.first { card(image, NSRect(x: 34, y: 43, width: 92, height: 130), radius: 6, turn: -3) }
        } else if images.count > 1 {
            card(images[1], NSRect(x: 128, y: 52, width: 90, height: 122), radius: 6, turn: 4)
            card(images[0], NSRect(x: 38, y: 43, width: 98, height: 130), radius: 6, turn: -3)
        } else if let image = images.first {
            card(image, NSRect(x: 66, y: 43, width: 124, height: 130), radius: 6, turn: -2)
        }
        let front = frontPath()
        shadowed(blur: 6, y: -2) { tones.front.last?.setFill(); front.fill() }
        fill(front, tones.front, from: 152, to: 223)
    }

    private static func backPath() -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 16, y: 206))
        p.line(to: NSPoint(x: 16, y: 50))
        p.curve(to: NSPoint(x: 32, y: 34), controlPoint1: NSPoint(x: 16, y: 40), controlPoint2: NSPoint(x: 22, y: 34))
        p.line(to: NSPoint(x: 78, y: 34))
        p.curve(to: NSPoint(x: 110, y: 50), controlPoint1: NSPoint(x: 94, y: 34), controlPoint2: NSPoint(x: 94, y: 50))
        p.line(to: NSPoint(x: 224, y: 50))
        p.curve(to: NSPoint(x: 240, y: 66), controlPoint1: NSPoint(x: 234, y: 50), controlPoint2: NSPoint(x: 240, y: 56))
        p.line(to: NSPoint(x: 240, y: 206))
        p.curve(to: NSPoint(x: 226, y: 220), controlPoint1: NSPoint(x: 240, y: 215), controlPoint2: NSPoint(x: 235, y: 220))
        p.line(to: NSPoint(x: 30, y: 220))
        p.curve(to: NSPoint(x: 16, y: 206), controlPoint1: NSPoint(x: 21, y: 220), controlPoint2: NSPoint(x: 16, y: 215))
        p.close()
        return p
    }

    private static func frontPath() -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 4.4, y: 166))
        p.curve(to: NSPoint(x: 16, y: 152), controlPoint1: NSPoint(x: 3, y: 158), controlPoint2: NSPoint(x: 7, y: 152))
        p.line(to: NSPoint(x: 240, y: 152))
        p.curve(to: NSPoint(x: 251.6, y: 166), controlPoint1: NSPoint(x: 249, y: 152), controlPoint2: NSPoint(x: 253, y: 158))
        p.line(to: NSPoint(x: 243, y: 210))
        p.curve(to: NSPoint(x: 226, y: 223), controlPoint1: NSPoint(x: 241, y: 218), controlPoint2: NSPoint(x: 236, y: 223))
        p.line(to: NSPoint(x: 30, y: 223))
        p.curve(to: NSPoint(x: 13, y: 210), controlPoint1: NSPoint(x: 20, y: 223), controlPoint2: NSPoint(x: 15, y: 218))
        p.close()
        return p
    }

    /// One picture, filling its place; what does not fit is cut at the sides or at the bottom, so a page
    /// keeps its heading.
    private static func card(_ image: NSImage, _ rect: NSRect, radius: CGFloat, turn: CGFloat = 0) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if turn != 0 {
            let t = NSAffineTransform()
            t.translateX(by: rect.midX, yBy: rect.maxY)
            t.rotate(byDegrees: turn)
            t.translateX(by: -rect.midX, yBy: -rect.maxY)
            t.concat()
        }
        let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        shadowed(blur: 5, y: 1.5) { NSColor.white.setFill(); shape.fill() }
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        let scale = max(rect.width / image.size.width, rect.height / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.minY, width: size.width, height: size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.setStroke()
        shape.lineWidth = 3
        shape.stroke()
    }

    /// A folder inside the folder: the same icon, with a white edge as the pictures have, or it would be lost
    /// on its own colour.
    private static func small(_ folder: NSImage, middle: NSPoint, side: CGFloat) {
        let rect = NSRect(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side)
        let white = NSImage(size: NSSize(width: 128, height: 128), flipped: false) { all in
            folder.draw(in: all)
            NSColor.white.setFill()
            all.fill(using: .sourceAtop)
            return true
        }
        for step in 0..<16 {
            let angle = CGFloat(step) * .pi / 8
            white.draw(in: rect.offsetBy(dx: cos(angle) * 3, dy: sin(angle) * 3), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        folder.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private static func shadowed(blur: CGFloat, y: CGFloat, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        // A shadow ignores the drawing's scale and direction, so both are given in its own units.
        let scale = abs(NSGraphicsContext.current?.cgContext.userSpaceToDeviceSpaceTransform.d ?? 1)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: 0.3)
        shadow.shadowBlurRadius = blur * scale
        shadow.shadowOffset = NSSize(width: 0, height: -y * scale)
        shadow.set()
        body()
    }

    private static func fill(_ path: NSBezierPath, _ colors: [NSColor], from: CGFloat, to: CGFloat) {
        guard let gradient = NSGradient(colors: colors) else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        path.addClip()
        gradient.draw(from: NSPoint(x: 0, y: from), to: NSPoint(x: 0, y: to), options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
    }

    private struct Tones { let back: [NSColor]; let front: [NSColor] }

    /// The shades of the folder icon itself, from top to bottom, so an open folder beside a closed one has
    /// the same colour whatever macOS or Settings picked.
    private static func tones(of folder: NSImage) -> Tones? {
        guard let rep = bitmap(folder, 256) else { return nil }
        func shades(_ rows: [Int]) -> [NSColor] { rows.compactMap { rep.colorAt(x: 50, y: $0) }.filter { $0.alphaComponent > 0.9 } }
        let back = shades([38, 48, 60]), front = shades([74, 84, 96, 108, 132, 180, 216])
        return back.count > 1 && front.count > 1 ? Tones(back: back, front: front) : nil
    }
}
