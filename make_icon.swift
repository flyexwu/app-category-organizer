import Cocoa

// 生成 1024x1024 的 macOS 风格应用图标 PNG
let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("用法: swift make_icon.swift <输出PNG路径>\n", stderr)
    exit(1)
}
let outPath = args[1]
let size = 1024

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fputs("无法创建位图缓冲区\n", stderr)
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
    fputs("无法创建图形上下文\n", stderr)
    exit(1)
}
NSGraphicsContext.current = ctx
let cg = ctx.cgContext

// macOS 标准圆角矩形留白与圆角半径
let canvasRect = CGRect(x: 96, y: 96, width: 832, height: 832)
let outerPath = NSBezierPath(roundedRect: canvasRect, xRadius: 185, yRadius: 185)

// 外层柔光阴影
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.32)
shadow.shadowOffset = NSSize(width: 0, height: -18)
shadow.shadowBlurRadius = 32
NSGraphicsContext.saveGraphicsState()
shadow.set()
NSColor(calibratedRed: 0.12, green: 0.25, blue: 0.62, alpha: 1.0).setFill()
outerPath.fill()
NSGraphicsContext.restoreGraphicsState()

// 背景渐变（深海蓝 -> 靛蓝）
NSGraphicsContext.saveGraphicsState()
outerPath.addClip()
let bgGradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.11, green: 0.28, blue: 0.72, alpha: 1.0),
    NSColor(calibratedRed: 0.22, green: 0.45, blue: 0.92, alpha: 1.0),
    NSColor(calibratedRed: 0.34, green: 0.32, blue: 0.85, alpha: 1.0)
])
bgGradient?.draw(in: outerPath, angle: 120)

// 顶部微亮高光边框
let innerHighlight = NSBezierPath(roundedRect: canvasRect.insetBy(dx: 4, dy: 4), xRadius: 181, yRadius: 181)
innerHighlight.lineWidth = 6
NSColor.white.withAlphaComponent(0.22).setStroke()
innerHighlight.stroke()

// 绘制中心 2x2 分类文件夹卡片矩阵
let cardColors: [NSColor] = [
    NSColor.white.withAlphaComponent(0.95),
    NSColor(calibratedRed: 0.85, green: 0.93, blue: 1.0, alpha: 0.92),
    NSColor(calibratedRed: 0.87, green: 0.96, blue: 0.94, alpha: 0.92),
    NSColor(calibratedRed: 0.94, green: 0.90, blue: 1.0, alpha: 0.95)
]

let gridStartX: CGFloat = 246
let gridStartY: CGFloat = 246
let cardSize: CGFloat = 242
let gap: CGFloat = 48

let positions: [(CGFloat, CGFloat)] = [
    (gridStartX, gridStartY + cardSize + gap),
    (gridStartX + cardSize + gap, gridStartY + cardSize + gap),
    (gridStartX, gridStartY),
    (gridStartX + cardSize + gap, gridStartY)
]

for (idx, pos) in positions.enumerated() {
    let cardRect = CGRect(x: pos.0, y: pos.1, width: cardSize, height: cardSize)
    let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 54, yRadius: 54)

    let cardShadow = NSShadow()
    cardShadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
    cardShadow.shadowOffset = NSSize(width: 0, height: -8)
    cardShadow.shadowBlurRadius = 16

    NSGraphicsContext.saveGraphicsState()
    cardShadow.set()
    cardColors[idx].setFill()
    cardPath.fill()
    NSGraphicsContext.restoreGraphicsState()

    // 在卡片上方绘制小文件夹标签条
    let tabRect = CGRect(x: pos.0 + 34, y: pos.1 + cardSize - 58, width: 84, height: 22)
    let tabPath = NSBezierPath(roundedRect: tabRect, xRadius: 11, yRadius: 11)
    NSColor(calibratedRed: 0.22, green: 0.44, blue: 0.88, alpha: 0.28).setFill()
    tabPath.fill()

    // 在右下角卡片叠加整理星标符号
    if idx == 3 {
        let badgeRect = CGRect(x: pos.0 + 56, y: pos.1 + 52, width: 130, height: 130)
        let badgePath = NSBezierPath(ovalIn: badgeRect)
        NSColor(calibratedRed: 0.16, green: 0.44, blue: 0.92, alpha: 1.0).setFill()
        badgePath.fill()

        // 对勾图形
        let tick = NSBezierPath()
        tick.lineWidth = 20
        tick.lineCapStyle = .round
        tick.lineJoinStyle = .round
        tick.move(to: NSPoint(x: badgeRect.minX + 35, y: badgeRect.midY - 2))
        tick.line(to: NSPoint(x: badgeRect.midX - 6, y: badgeRect.minY + 40))
        tick.line(to: NSPoint(x: badgeRect.maxX - 32, y: badgeRect.maxY - 38))
        NSColor.white.setStroke()
        tick.stroke()
    } else {
        // 其余卡片内部的微型应用方格装饰
        let miniSize: CGFloat = 52
        let miniGap: CGFloat = 18
        let baseX = pos.0 + 52
        let baseY = pos.1 + 48
        for r in 0..<2 {
            for c in 0..<2 {
                let mRect = CGRect(
                    x: baseX + CGFloat(c) * (miniSize + miniGap),
                    y: baseY + CGFloat(r) * (miniSize + miniGap),
                    width: miniSize,
                    height: miniSize
                )
                let mPath = NSBezierPath(roundedRect: mRect, xRadius: 14, yRadius: 14)
                NSColor(calibratedRed: 0.22, green: 0.42, blue: 0.86, alpha: 0.24).setFill()
                mPath.fill()
            }
        }
    }
}

NSGraphicsContext.restoreGraphicsState()
_ = cg
NSGraphicsContext.restoreGraphicsState()

guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("无法导出 PNG 数据\n", stderr)
    exit(1)
}
try pngData.write(to: URL(fileURLWithPath: outPath))
