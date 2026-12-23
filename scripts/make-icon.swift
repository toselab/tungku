import AppKit

let folder = URL(filePath: CommandLine.arguments[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func colour(_ hex: UInt32, _ alpha: Double = 1) -> CGColor {
  CGColor(
    colorSpace: space,
    components: [
      Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255, alpha,
    ])!
}

func fill(_ context: CGContext, _ path: CGPath, from top: UInt32, to bottom: UInt32) {
  let box = path.boundingBox
  let gradient = CGGradient(
    colorsSpace: space, colors: [colour(top), colour(bottom)] as CFArray, locations: [0, 1])!
  context.saveGState()
  context.addPath(path)
  context.clip()
  context.drawLinearGradient(
    gradient, start: CGPoint(x: box.midX, y: box.maxY), end: CGPoint(x: box.midX, y: box.minY),
    options: [])
  context.restoreGState()
}

// note: the flame is drawn in a box of 100 by 130, tip up, and placed under the slab.
typealias Outline = (start: [Double], curves: [[Double]])

let outer: Outline = (
  [54, 2],
  [
    [58, 24, 76, 36, 86, 56], [98, 80, 84, 126, 50, 127], [16, 126, 3, 84, 17, 58],
    [21, 67, 27, 71, 34, 73], [30, 47, 41, 20, 54, 2],
  ]
)
let inner: Outline = (
  [51, 64],
  [
    [55, 78, 70, 86, 70, 103], [70, 117, 61, 125, 50, 125], [39, 125, 30, 117, 30, 103],
    [30, 89, 47, 81, 51, 64],
  ]
)

let upright = CGAffineTransform(a: 3.32, b: 0, c: 0, d: -3.32, tx: 346, ty: 623)

func flame(_ outline: Outline, place: CGAffineTransform = upright) -> CGPath {
  let path = CGMutablePath()
  path.move(to: CGPoint(x: outline.start[0], y: outline.start[1]), transform: place)
  for curve in outline.curves {
    path.addCurve(
      to: CGPoint(x: curve[4], y: curve[5]), control1: CGPoint(x: curve[0], y: curve[1]),
      control2: CGPoint(x: curve[2], y: curve[3]), transform: place)
  }
  path.closeSubpath()
  return path
}

let outerFlame = flame(outer)
let innerFlame = flame(inner)

func drawing(_ outline: Outline) -> String {
  let numbers = { (values: [Double]) in values.map { String(Int($0)) }.joined(separator: " ") }
  return "M" + numbers(outline.start) + outline.curves.map { "C" + numbers($0) }.joined() + "Z"
}

func shade(_ name: String, _ top: String, _ bottom: String) -> String {
  """
  <linearGradient id="\(name)" x1="0" y1="0" x2="0" y2="1">\
  <stop offset="0" stop-color="#\(top)"/><stop offset="1" stop-color="#\(bottom)"/>\
  </linearGradient>
  """
}

let flamePlace = #"transform="translate(346 401) scale(3.32)""#
let logo = """
  <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">
  <defs>
  \(shade("plate", "4A3F3A", "1E1917"))
  \(shade("slab", "F4ECE2", "D9CDBF"))
  \(shade("outer", "FF5A1F", "FFAB2E"))
  \(shade("inner", "FFE9A6", "FFD766"))
  </defs>
  <rect x="100" y="100" width="824" height="824" rx="185" fill="url(#plate)"/>
  <rect x="243" y="251" width="538" height="118" rx="59" fill="url(#slab)"/>
  <g \(flamePlace)>
  <path d="\(drawing(outer))" fill="url(#outer)"/>
  <path d="\(drawing(inner))" fill="url(#inner)"/>
  </g>
  </svg>

  """
let oneColour = """
  <svg xmlns="http://www.w3.org/2000/svg" viewBox="213 221 598 632" fill="currentColor">
  <rect x="243" y="251" width="538" height="118" rx="59"/>
  <path \(flamePlace) fill-rule="evenodd" d="\(drawing(outer))\(drawing(inner))"/>
  </svg>

  """

func picture(_ pixels: Int) -> Data {
  let image = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0)!
  let context = NSGraphicsContext(bitmapImageRep: image)!.cgContext
  context.scaleBy(x: Double(pixels) / 1024, y: Double(pixels) / 1024)
  let plate = CGPath(
    roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185,
    cornerHeight: 185, transform: nil)
  context.saveGState()
  context.setShadow(offset: CGSize(width: 0, height: -12), blur: 24, color: colour(0, 0.35))
  context.addPath(plate)
  context.setFillColor(colour(0x2B2523))
  context.fillPath()
  context.restoreGState()
  fill(context, plate, from: 0x4A3F3A, to: 0x1E1917)
  let slab = CGPath(
    roundedRect: CGRect(x: 243, y: 655, width: 538, height: 118), cornerWidth: 59,
    cornerHeight: 59, transform: nil)
  fill(context, slab, from: 0xF4ECE2, to: 0xD9CDBF)
  fill(context, outerFlame, from: 0xFF5A1F, to: 0xFFAB2E)
  fill(context, innerFlame, from: 0xFFE9A6, to: 0xFFD766)
  return image.representation(using: .png, properties: [:])!
}

let sizes = [16, 32, 128, 256, 512]
for pixels in Set(sizes + sizes.map { $0 * 2 }) {
  try picture(pixels).write(to: folder.appending(path: "icon-\(pixels).png"))
}
let images = sizes.flatMap { size in
  [1, 2].map { scale in
    [
      "idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x",
      "filename": "icon-\(size * scale).png",
    ]
  }
}
// note: the menu bar's drawings are the one-colour mark at 18 points, as template images.
func drawing(_ path: CGPath) -> String {
  var text = ""
  let numbers = { (points: [CGPoint]) in
    points.map { "\(($0.x * 10).rounded() / 10) \(($0.y * 10).rounded() / 10)" }
      .joined(separator: " ")
  }
  path.applyWithBlock { element in
    let points = element.pointee.points
    switch element.pointee.type {
    case .moveToPoint: text += "M" + numbers([points[0]])
    case .addLineToPoint: text += "L" + numbers([points[0]])
    case .addQuadCurveToPoint: text += "Q" + numbers([points[0], points[1]])
    case .addCurveToPoint: text += "C" + numbers([points[0], points[1], points[2]])
    case .closeSubpath: text += "Z"
    @unknown default: break
    }
  }
  return text
}

func disc(_ x: Double, _ y: Double, _ radius: Double) -> CGPath {
  CGPath(
    ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2),
    transform: nil)
}

let inMenuBar = CGAffineTransform(a: 3.32, b: 0, c: 0, d: 3.32, tx: 346, ty: 401)
let slab = CGPath(
  roundedRect: CGRect(x: 243, y: 251, width: 538, height: 118), cornerWidth: 59,
  cornerHeight: 59, transform: nil)
let lit = flame(outer, place: inMenuBar).subtracting(flame(inner, place: inMenuBar))
let unlit = flame(outer, place: inMenuBar).intersection(
  flame(outer, place: inMenuBar).copy(
    strokingWithWidth: 76, lineCap: .round, lineJoin: .round, miterLimit: 10))
let (badgeX, badgeY) = (661.0, 703.0)
let exclamation = CGPath(
  roundedRect: CGRect(x: badgeX - 24, y: badgeY - 96, width: 48, height: 118), cornerWidth: 24,
  cornerHeight: 24, transform: nil
).union(disc(badgeX, badgeY + 72, 29))
let badge = disc(badgeX, badgeY, 150).subtracting(exclamation)

// note: four drawings: the flame lit while any service runs, an outline at half strength
// while none does, each with and without the badge, which is always at full strength.
let catalog = folder.deletingLastPathComponent()
for (name, isLit, isMarked) in [
  ("menu-bar", true, false), ("menu-bar-attention", true, true),
  ("menu-bar-idle", false, false), ("menu-bar-idle-attention", false, true),
] {
  let mark = slab.union(isLit ? lit : unlit)
  let shown = isMarked ? mark.subtracting(disc(badgeX, badgeY, 188)) : mark
  let set = catalog.appending(path: "\(name).imageset")
  try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
  try """
    <svg xmlns="http://www.w3.org/2000/svg" width="17" height="18" viewBox="213 221 598 632">
    <path\(isLit ? "" : #" opacity="0.5""#) d="\(drawing(shown))"/>\
    \(isMarked ? "\n<path d=\"\(drawing(badge))\"/>" : "")
    </svg>

    """.write(to: set.appending(path: "\(name).svg"), atomically: true, encoding: .utf8)
  try """
    {
      "images": [{"filename": "\(name).svg", "idiom": "universal"}],
      "info": {"author": "xcode", "version": 1},
      "properties": {"preserves-vector-representation": true, "template-rendering-intent": "template"}
    }

    """.write(to: set.appending(path: "Contents.json"), atomically: true, encoding: .utf8)
}

let brand = URL(filePath: CommandLine.arguments[2])
try logo.write(to: brand.appending(path: "logo.svg"), atomically: true, encoding: .utf8)
try oneColour.write(to: brand.appending(path: "logo-one-colour.svg"), atomically: true, encoding: .utf8)
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
  .write(to: folder.appending(path: "Contents.json"))
