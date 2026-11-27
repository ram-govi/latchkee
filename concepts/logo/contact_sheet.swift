import AppKit

let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let names = ["l-keeper-dark", "l-keeper-light", "latch-plate-dark", "latch-plate-light"]
let sizes: [CGFloat] = [256, 128, 64, 32, 16]
let cell: CGFloat = 300
let width = cell * CGFloat(names.count)
let height = cell * CGFloat(sizes.count)

let canvas = NSImage(size: NSSize(width: width, height: height))
canvas.lockFocus()

NSColor(calibratedWhite: 0.45, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: width, height: height).fill()

NSColor(calibratedWhite: 0.5, alpha: 1).setStroke()
for i in 0...names.count {
    let x = CGFloat(i) * cell
    let path = NSBezierPath()
    path.move(to: NSPoint(x: x, y: 0))
    path.line(to: NSPoint(x: x, y: height))
    path.stroke()
}
for i in 0...sizes.count {
    let y = CGFloat(i) * cell
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 0, y: y))
    path.line(to: NSPoint(x: width, y: y))
    path.stroke()
}

for (row, size) in sizes.enumerated() {
    for (col, name) in names.enumerated() {
        guard let image = NSImage(contentsOfFile: "\(dir)/\(name).png") else { continue }
        let x = CGFloat(col) * cell + (cell - size) / 2
        let y = CGFloat(sizes.count - 1 - row) * cell + (cell - size) / 2
        image.draw(in: NSRect(x: x, y: y, width: size, height: size),
                   from: .zero, operation: .sourceOver, fraction: 1)
    }
}

canvas.unlockFocus()

guard let tiff = canvas.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fatalError("Could not encode contact sheet")
}
try png.write(to: URL(fileURLWithPath: "\(dir)/contact-sheet.png"))
print("Wrote contact-sheet.png")
