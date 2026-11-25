import AppKit
import CoreImage
import CoreText
import RecorderCore

/// Core Text subtitle raster shared by preview and export (EDT-054). The
/// box is cached by content and size; the entrance/exit is applied as a
/// transform per frame, so animation costs no re-raster (except typing).
enum SubtitleRasterizer {
    private final class Cache: @unchecked Sendable {
        let storage: NSCache<NSString, CIImage> = {
            let cache = NSCache<NSString, CIImage>()
            cache.countLimit = 96
            return cache
        }()
    }
    private static let cache = Cache()
    static let entranceDuration: TimeInterval = 0.28

    private static func font(_ style: SubtitleStyle, size: CGFloat) -> NSFont {
        if let family = style.fontFamily,
           let named = NSFontManager.shared.font(withFamily: family, traits: style.bold ? .boldFontMask : [],
                                                 weight: style.bold ? 9 : 5, size: size) {
            return named
        }
        let weight: NSFont.Weight = style.bold ? .semibold : .regular
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        let design: NSFontDescriptor.SystemDesign = switch style.font {
        case .system: .default
        case .rounded: .rounded
        case .serif: .serif
        case .mono: .monospaced
        }
        return base.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    }

    /// Detects the primary high-salience keyword span (metrics, shortcuts, English APIs, or action verbs)
    /// for `.accentPill` kinetic highlighting.
    static func emphasisRange(in text: String) -> NSRange? {
        let ns = text as NSString
        guard ns.length >= 2 else { return nil }
        let patterns = [
            #"[0-9]+(?:\.[0-9]+)?\s*(?:%|倍|x|X|ms|s|秒|分钟|fps|FPS|K|k|MB|GB)"#,
            #"(?:⌘|⌥|⌃|⇧)\s*[A-Za-z0-9+]+"#,
            #"[A-Za-z][A-Za-z0-9_.-]{2,18}"#,
            #"(?:一键|自动|实时|零延迟|无损|高清|智能|核心|关键|重点)[^\s，。！？,!?]{0,4}"#,
        ]
        for pat in patterns {
            if let regex = try? NSRegularExpression(pattern: pat),
               let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
               match.range.length > 0, match.range.length < ns.length {
                return match.range
            }
        }
        return nil
    }

    /// The unanimated box at its resting place (Core Image coordinates).
    /// Supports `.classic`, `.minimalAir` (optical drop-shadow), `.accentPill` (keyword highlight),
    /// and `.wordKaraoke` (progressive spoken coloration), plus bottom-zone pointer avoidance.
    private static func box(
        for subtitle: FrameSubtitleScene,
        visibleCharacters: Int?,
        karaokeCharacters: Int?,
        canvasRect: CGRect
    ) -> CIImage? {
        let style = subtitle.style
        let key = "\(subtitle.text)|\(subtitle.secondaryText ?? "")|\(style)|\(canvasRect.size)|\(visibleCharacters ?? -1)|\(karaokeCharacters ?? -1)|\(subtitle.pointerInBottomZone)" as NSString
        if let cached = cache.storage.object(forKey: key) { return cached }
        let baseSize = max(canvasRect.height * CGFloat(style.fontScale), 8)
        let c = style.textColor.components
        let baseColor = CGColor(red: c.red, green: c.green, blue: c.blue, alpha: 1)
        let dimmedColor = CGColor(red: c.red, green: c.green, blue: c.blue, alpha: 0.72)
        let ac = style.accentColor.components
        let accentCG = CGColor(red: ac.red, green: ac.green, blue: ac.blue, alpha: 1)
        let clear = CGColor(gray: 0, alpha: 0)
        let maxWidth = canvasRect.width * 0.9

        let keywordRange: NSRange? = style.kineticMode == .accentPill ? emphasisRange(in: subtitle.text) : nil

        func line(_ text: String, size: CGFloat, hiddenFrom: Int?, isPrimary: Bool) -> CTLine {
            let defaultFG = (isPrimary && style.kineticMode == .wordKaraoke) ? dimmedColor : baseColor
            let string = NSMutableAttributedString(string: text, attributes: [
                .font: font(style, size: size),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): defaultFG,
            ])
            if isPrimary {
                if style.kineticMode == .wordKaraoke, let karaokeCharacters {
                    let activeUTF16 = min(String(Array(text).prefix(max(karaokeCharacters, 0))).utf16.count, string.length)
                    if activeUTF16 > 0 {
                        string.addAttribute(
                            NSAttributedString.Key(kCTForegroundColorAttributeName as String),
                            value: accentCG,
                            range: NSRange(location: 0, length: activeUTF16)
                        )
                    }
                } else if style.kineticMode == .accentPill, let kw = keywordRange, NSMaxRange(kw) <= string.length {
                    string.addAttribute(
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String),
                        value: accentCG,
                        range: kw
                    )
                }
            }
            if let hiddenFrom, hiddenFrom < string.length {
                string.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String), value: clear,
                                    range: NSRange(location: hiddenFrom, length: string.length - hiddenFrom))
            }
            return CTLineCreateWithAttributedString(string)
        }
        func width(_ line: CTLine) -> CGFloat { CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) }

        let hiddenFrom = visibleCharacters.map { String(Array(subtitle.text).prefix($0)).utf16.count }
        let secondaryText = subtitle.secondaryText.flatMap { $0.isEmpty ? nil : $0 }
        var primarySize = baseSize, secondarySize = baseSize * 0.72
        var primary = line(subtitle.text, size: primarySize, hiddenFrom: hiddenFrom, isPrimary: true)
        var secondary = secondaryText.map { line($0, size: secondarySize, hiddenFrom: nil, isPrimary: false) }
        if width(primary) > maxWidth {
            primarySize *= maxWidth / width(primary)
            primary = line(subtitle.text, size: primarySize, hiddenFrom: hiddenFrom, isPrimary: true)
        }
        if let current = secondary, width(current) > maxWidth, let secondaryText {
            secondarySize *= maxWidth / width(current)
            secondary = line(secondaryText, size: secondarySize, hiddenFrom: nil, isPrimary: false)
        }

        let padding = baseSize * (style.kineticMode == .minimalAir ? 0.55 : 0.45)
        let primaryHeight = primarySize * 1.25, secondaryHeight = secondary == nil ? 0 : secondarySize * 1.3
        let gap = secondary == nil ? 0 : baseSize * 0.12
        let contentWidth = max(width(primary), secondary.map(width) ?? 0)
        let boxSize = CGSize(width: ceil(contentWidth + padding * 2),
                             height: ceil(primaryHeight + gap + secondaryHeight + padding * 1.15))
        guard boxSize.width > 1, boxSize.height > 1,
              let context = CGContext(
                data: nil, width: Int(boxSize.width), height: Int(boxSize.height), bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }

        let effectiveBG: Double = style.kineticMode == .minimalAir
            ? min(style.backgroundOpacity, 0.26)
            : style.backgroundOpacity
        if effectiveBG > 0.001 {
            let pillRect = CGRect(origin: .zero, size: boxSize).insetBy(dx: 1, dy: 1)
            let corner = style.kineticMode == .minimalAir ? boxSize.height * 0.46 : baseSize * 0.34
            context.setFillColor(CGColor(red: 0.05, green: 0.06, blue: 0.08, alpha: CGFloat(effectiveBG)))
            context.addPath(CGPath(roundedRect: pillRect, cornerWidth: corner, cornerHeight: corner, transform: nil))
            context.fillPath()
            if style.kineticMode != .classic {
                context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: CGFloat(min(effectiveBG * 0.24, 0.18))))
                context.setLineWidth(1.0)
                context.addPath(CGPath(roundedRect: pillRect, cornerWidth: corner, cornerHeight: corner, transform: nil))
                context.strokePath()
            }
        }

        // Draw subtle accent capsule behind emphasized span in `.accentPill` mode
        var baseline = padding * 0.55 + secondarySize * 0.32
        let primaryY = secondary == nil ? (boxSize.height - primarySize * 0.72) / 2 : baseline + secondaryHeight + gap + primarySize * 0.08
        let primaryX = (boxSize.width - width(primary)) / 2

        if style.kineticMode == .accentPill, let kw = keywordRange {
            let startOffset = CTLineGetOffsetForStringIndex(primary, kw.location, nil)
            let endOffset = CTLineGetOffsetForStringIndex(primary, NSMaxRange(kw), nil)
            let spanW = abs(endOffset - startOffset)
            if spanW > 2 {
                let hlRect = CGRect(
                    x: primaryX + min(startOffset, endOffset) - primarySize * 0.14,
                    y: primaryY - primarySize * 0.22,
                    width: spanW + primarySize * 0.28,
                    height: primarySize * 1.16
                )
                context.saveGState()
                context.setFillColor(CGColor(red: ac.red, green: ac.green, blue: ac.blue, alpha: 0.18))
                context.addPath(CGPath(roundedRect: hlRect, cornerWidth: primarySize * 0.22, cornerHeight: primarySize * 0.22, transform: nil))
                context.fillPath()
                context.restoreGState()
            }
        }

        if style.kineticMode == .minimalAir || effectiveBG < 0.35 {
            context.setShadow(
                offset: CGSize(width: 0, height: -max(primarySize * 0.05, 1.5)),
                blur: max(primarySize * 0.28, 6),
                color: CGColor(gray: 0, alpha: 0.72)
            )
        }

        if let secondary {
            context.textPosition = CGPoint(x: (boxSize.width - width(secondary)) / 2, y: baseline)
            CTLineDraw(secondary, context)
            baseline += secondaryHeight + gap
        }
        context.textPosition = CGPoint(x: primaryX, y: primaryY)
        CTLineDraw(primary, context)
        guard let cgImage = context.makeImage() else { return nil }
        let x = canvasRect.midX - boxSize.width / 2
        let targetMargin = subtitle.pointerInBottomZone
            ? max(style.bottomMargin, 0.24)
            : style.bottomMargin
        let y = canvasRect.minY + canvasRect.height * CGFloat(targetMargin)
        let image = CIImage(cgImage: cgImage).transformed(by: CGAffineTransform(translationX: x, y: y))
        cache.storage.setObject(image, forKey: key)
        return image
    }

    static func image(for subtitle: FrameSubtitleScene, canvasRect: CGRect) -> CIImage? {
        let style = subtitle.style
        let duration = entranceDuration
        let enter = min(subtitle.elapsed / duration, 1)
        let exit = min(subtitle.remaining / duration, 1)
        let eased = 1 - pow(1 - min(enter, exit), 3)
        var visible: Int?
        if style.entrance == .typewriter {
            let count = subtitle.text.count
            let typing = min(subtitle.elapsed / max(min(Double(count) * 0.045, 1.2), 0.01), 1)
            visible = typing < 1 ? Int(Double(count) * typing) : nil
        }
        var karaokeChars: Int?
        if style.kineticMode == .wordKaraoke {
            let totalCue = max(subtitle.elapsed + subtitle.remaining, 0.08)
            let count = subtitle.text.count
            let ratio = min(max(subtitle.elapsed / (totalCue * 0.88), 0), 1)
            // Quantize to 1-character steps so NSCache stays bounded and efficient
            karaokeChars = max(1, Int((Double(count) * ratio).rounded(.up)))
        }
        guard let base = box(for: subtitle, visibleCharacters: visible, karaokeCharacters: karaokeChars, canvasRect: canvasRect) else { return nil }
        guard style.entrance != .none, style.entrance != .typewriter || exit < 1 else { return base }
        let opacity = style.entrance == .typewriter ? exit : eased
        var image = base
        let center = CGPoint(x: base.extent.midX, y: base.extent.midY)
        switch style.entrance {
        case .rise:
            image = image.transformed(by: CGAffineTransform(translationX: 0, y: -CGFloat(1 - eased) * base.extent.height * 0.35))
        case .pop:
            let scale = 0.86 + 0.14 * CGFloat(eased)
            image = image.transformed(by: CGAffineTransform(translationX: -center.x, y: -center.y)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: center.x, y: center.y)))
        default: break
        }
        guard opacity < 0.999 else { return image }
        return image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(opacity))])
    }

    /// The resting box in top-left canvas points, for canvas hit-testing.
    static func boxRect(for subtitle: FrameSubtitleScene, canvasSize: CGSize) -> CGRect? {
        let rect = CGRect(origin: .zero, size: canvasSize)
        guard let image = box(for: subtitle, visibleCharacters: nil, karaokeCharacters: nil, canvasRect: rect) else { return nil }
        let e = image.extent
        return CGRect(x: e.minX, y: canvasSize.height - e.maxY, width: e.width, height: e.height)
    }
}
