import AppKit
import Foundation

// 构建期图标生成器：输出 AppIcon.iconset（供 iconutil 转 .icns）与 32px 菜单图标 PNG。
// 用法：swift Tools/make_icon.swift <输出目录>

guard CommandLine.arguments.count >= 2 else {
    fputs("用法：make_icon.swift <输出目录>\n", stderr)
    exit(1)
}
let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let iconset = outDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func render(pixelSize: Int) -> Data? {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                     pixelsWide: pixelSize, pixelsHigh: pixelSize,
                                     bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    let size = CGFloat(pixelSize)
    NSGraphicsContext.saveGraphicsState()
    guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = context
    let ctx = context.cgContext
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))

    // 圆角底板（绿色史莱姆底色）+ 白色史莱姆脸轮廓。
    let inset = size * 0.07
    let bgRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let bgPath = CGPath(roundedRect: bgRect, cornerWidth: size * 0.22, cornerHeight: size * 0.22, transform: nil)
    ctx.addPath(bgPath)
    ctx.setFillColor(CGColor(srgbRed: 0.184, green: 0.561, blue: 0.357, alpha: 1))
    ctx.fillPath()

    // 史莱姆白色身体（半椭圆）+ 两只眼睛。
    let body = CGRect(x: size * 0.20, y: size * 0.22, width: size * 0.60, height: size * 0.52)
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.94))
    ctx.fillEllipse(in: body)
    let eyeSize = max(1.5, size * 0.075)
    for factor in [0.38, 0.62] {
        let eye = CGRect(x: size * CGFloat(factor) - eyeSize / 2, y: size * 0.50, width: eyeSize, height: eyeSize * 1.15)
        ctx.setFillColor(CGColor(srgbRed: 0.122, green: 0.165, blue: 0.141, alpha: 1))
        ctx.fillEllipse(in: eye)
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let variants: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
for (name, pixels) in variants {
    guard let data = render(pixelSize: pixels) else {
        fputs("图标渲染失败：\(name)\n", stderr)
        exit(1)
    }
    try data.write(to: iconset.appendingPathComponent(name))
}
if let data32 = render(pixelSize: 32) {
    try data32.write(to: outDir.appendingPathComponent("icon_32.png"))
}
print("图标已生成：\(iconset.path)")
