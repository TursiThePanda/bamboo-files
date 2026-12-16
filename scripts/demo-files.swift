// Makes the sample files the README screenshots show:
//   swift scripts/demo-files.swift "<empty folder>" ["<folder with the demo photos>"]
// The demo photos are six CC0 photos from Wikimedia Commons, kept outside the repository; their
// names, sources and photographers are listed in docs/demo-photos.md. Without that folder the
// photos are drawn here instead. Screenshots: docs/screenshots.
import AppKit
import Foundation
let root = URL(fileURLWithPath: CommandLine.arguments[1])
let photos = CommandLine.arguments.count > 2 ? URL(fileURLWithPath: CommandLine.arguments[2]) : nil
let fm = FileManager.default
for d in ["Photos", "Documents", "Projects/Website", "Projects/App icons", "Music", "Backups"] {
    try! fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true)
}
func png(_ name: String, _ w: Int, _ h: Int, draw: (CGContext, CGFloat, CGFloat) -> Void) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw(NSGraphicsContext.current!.cgContext, CGFloat(w), CGFloat(h))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: name.hasSuffix(".jpg") ? .jpeg : .png, properties: [.compressionFactor: 0.85])!
        .write(to: root.appendingPathComponent(name))
}
func gradient(_ c: CGContext, _ w: CGFloat, _ h: CGFloat, _ a: NSColor, _ b: NSColor) {
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [a.cgColor, b.cgColor] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(g, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: 0), options: [])
}
// Landscapes: sky gradient, sun, layered hills. In the order of their names they follow one day:
// the sun rises on the left, stands highest at noon and sets on the right.
let scenes: [(String, NSColor, NSColor, [NSColor])] = [
    ("Photos/Dawn at the lake.jpg", NSColor(red: 0.55, green: 0.8, blue: 0.95, alpha: 1), NSColor(red: 0.95, green: 0.9, blue: 0.75, alpha: 1), [NSColor(red: 0.3, green: 0.55, blue: 0.4, alpha: 1), NSColor(red: 0.25, green: 0.45, blue: 0.65, alpha: 1)]),
    ("Photos/Forest in the morning.jpg", NSColor(red: 0.75, green: 0.9, blue: 0.7, alpha: 1), NSColor(red: 0.3, green: 0.55, blue: 0.3, alpha: 1), [NSColor(red: 0.2, green: 0.45, blue: 0.2, alpha: 1), NSColor(red: 0.1, green: 0.3, blue: 0.15, alpha: 1)]),
    ("Photos/Midday desert.jpg", NSColor(red: 0.95, green: 0.75, blue: 0.5, alpha: 1), NSColor(red: 0.85, green: 0.5, blue: 0.3, alpha: 1), [NSColor(red: 0.7, green: 0.4, blue: 0.25, alpha: 1), NSColor(red: 0.5, green: 0.28, blue: 0.18, alpha: 1)]),
    ("Photos/Snowy peaks.jpg", NSColor(red: 0.6, green: 0.75, blue: 0.95, alpha: 1), NSColor(red: 0.9, green: 0.95, blue: 1, alpha: 1), [NSColor(red: 0.85, green: 0.9, blue: 0.95, alpha: 1), NSColor(red: 0.45, green: 0.55, blue: 0.7, alpha: 1)]),
    ("Photos/Sunset over the hills.jpg", .systemOrange, .systemPink, [NSColor(red: 0.35, green: 0.2, blue: 0.35, alpha: 1), NSColor(red: 0.2, green: 0.1, blue: 0.25, alpha: 1)]),
    ("Photos/Twilight city.jpg", NSColor(red: 0.1, green: 0.1, blue: 0.3, alpha: 1), NSColor(red: 0.4, green: 0.2, blue: 0.5, alpha: 1), [NSColor(red: 0.08, green: 0.08, blue: 0.15, alpha: 1), NSColor(red: 0.05, green: 0.05, blue: 0.1, alpha: 1)]),
]
let photoNames = ["Dawn in the clouds", "Lake in the morning", "Meadows at noon", "Midday dunes", "Sunset on the peak", "Under the stars"]
if let photos {
    // Sorted by name they follow one day, like the drawn scenes below. Two also lie in the top folder.
    for n in photoNames {
        try! fm.copyItem(at: photos.appendingPathComponent(n + ".jpg"), to: root.appendingPathComponent("Photos/\(n).jpg"))
    }
    for n in ["Lake in the morning", "Sunset on the peak"] {
        try! fm.copyItem(at: photos.appendingPathComponent(n + ".jpg"), to: root.appendingPathComponent("\(n).jpg"))
    }
}
for (i, s) in scenes.enumerated() where photos == nil {
    png(s.0, 1600, 1066) { c, w, h in
        gradient(c, w, h, s.1, s.2)
        c.setFillColor(NSColor.white.withAlphaComponent(0.8).cgColor)
        let t = CGFloat(i) / CGFloat(scenes.count - 1)
        c.fillEllipse(in: CGRect(x: w * (0.1 + 0.8 * t) - 80, y: h * (0.5 + 0.3 * sin(.pi * t)), width: 160, height: 160))
        for (j, color) in s.3.enumerated() {
            c.setFillColor(color.cgColor)
            c.move(to: CGPoint(x: 0, y: 0))
            var x: CGFloat = 0
            while x <= w {
                let y = h * (0.42 - 0.14 * CGFloat(j)) + 70 * sin(x / (180 + 60 * CGFloat(j)) + CGFloat(i + j))
                c.addLine(to: CGPoint(x: x, y: y)); x += 20
            }
            c.addLine(to: CGPoint(x: w, y: 0)); c.closePath(); c.fillPath()
        }
    }
}
for (n, col) in [("Bamboo green", NSColor(red: 0.36, green: 0.58, blue: 0.2, alpha: 1)), ("Ocean blue", NSColor.systemBlue), ("Sunrise", NSColor.systemOrange)] {
    png("Projects/App icons/\(n).png", 1024, 1024) { c, w, h in
        c.setFillColor(col.cgColor)
        c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 190, cornerHeight: 190, transform: nil)); c.fillPath()
        c.setFillColor(NSColor.white.withAlphaComponent(0.9).cgColor)
        c.fillEllipse(in: CGRect(x: 312, y: 312, width: 400, height: 400))
    }
}
func pdf(_ name: String, _ title: String, _ body: String) {
    let url = root.appendingPathComponent(name)
    var box = CGRect(x: 0, y: 0, width: 595, height: 842)
    let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
    ctx.beginPDFPage(nil)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSColor(red: 0.36, green: 0.58, blue: 0.2, alpha: 1).setFill(); NSRect(x: 0, y: 762, width: 595, height: 80).fill()
    (title as NSString).draw(at: NSPoint(x: 50, y: 785), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 26), .foregroundColor: NSColor.white])
    (body as NSString).draw(in: NSRect(x: 50, y: 100, width: 495, height: 630), withAttributes: [.font: NSFont.systemFont(ofSize: 13)])
    NSGraphicsContext.restoreGraphicsState()
    ctx.endPDFPage(); ctx.closePDF()
}
let lorem = String(repeating: "Plans, notes and figures for the coming year. Every section lists what is done, what is next and who looks after it.\n\n", count: 8)
pdf("Documents/Project plan.pdf", "Project plan 2027", lorem)
pdf("Documents/Invoice 0042.pdf", "Invoice 0042", "Item one ........ 120.00\nItem two ........ 80.00\n\nTotal ........ 200.00")
pdf("Documents/User guide.pdf", "User guide", lorem)
try! "# Notes\n\n- Ask about the NAS backup\n- Order bamboo plants\n".write(to: root.appendingPathComponent("Documents/Notes.md"), atomically: true, encoding: .utf8)
try! "Month,Income,Expenses\nJanuary,3200,2100\nFebruary,3100,2400\nMarch,3400,2000\n".write(to: root.appendingPathComponent("Documents/Budget 2027.csv"), atomically: true, encoding: .utf8)
try! "<!doctype html><title>Home</title><h1>Hello</h1>".write(to: root.appendingPathComponent("Projects/Website/index.html"), atomically: true, encoding: .utf8)
try! "body { font-family: system-ui; }".write(to: root.appendingPathComponent("Projects/Website/style.css"), atomically: true, encoding: .utf8)
try! "console.log('hello')".write(to: root.appendingPathComponent("Projects/Website/app.js"), atomically: true, encoding: .utf8)
try! "Remember to water the bamboo.".write(to: root.appendingPathComponent("Readme.txt"), atomically: true, encoding: .utf8)
// A voice memo and a zipped copy of the website, as the screenshots show them in the top folder.
func run(_ tool: String, _ args: [String]) {
    let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
    try! p.run(); p.waitUntilExit()
}
run("/usr/bin/say", ["-o", root.appendingPathComponent("Voice memo.m4a").path, "--file-format=m4af", "--data-format=aac", "Remember to water the bamboo."])
run("/usr/bin/ditto", ["-c", "-k", "--keepParent", root.appendingPathComponent("Projects/Website").path, root.appendingPathComponent("Website.zip").path])
