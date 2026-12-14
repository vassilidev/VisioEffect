// What the call sees while the app sends nothing: a TV test card with a joke, never the app's name.
// A few frames, the emoji bouncing from one to the next.
import CoreGraphics
import CoreText
import Foundation

enum Placeholder {
    static let jokes: [(emoji: String, title: String, line: String)] = [
        ("☕", "Pause café", "Je reviens dans deux minutes"),
        ("😴", "Caméra en sieste", "On évite de la réveiller"),
        ("🕊️", "Image en route", "Elle arrive par pigeon voyageur"),
        ("💄", "Ça arrive !", "Ma caméra se refait une beauté"),
        ("🛠️", "Petit souci technique", "Un stagiaire est sur le coup"),
    ]
    static let bounce: [CGFloat] = [0, 12, 18, 12]

    private static let ink = CGColor(red: 0.07, green: 0.07, blue: 0.17, alpha: 1)
    private static let paper = CGColor(red: 1, green: 0.99, blue: 0.97, alpha: 1)
    private static let blue = CGColor(red: 0.1, green: 0.1, blue: 0.72, alpha: 1)
    private static let yellow = CGColor(red: 1, green: 0.9, blue: 0.23, alpha: 1)

    static func draw(_ ctx: CGContext, width: CGFloat, height: CGFloat, joke: (emoji: String, title: String, line: String), frame: Int) {
        let bars: [(CGFloat, CGFloat, CGFloat)] = [(1, 0.99, 0.97), (1, 0.9, 0.23), (0.24, 0.84, 0.96), (0.18, 0.83, 0.48),
                                                   (1, 0.36, 0.64), (1, 0.29, 0.24), (0.1, 0.1, 0.72)]
        let low: [CGColor] = [blue, ink, CGColor(red: 1, green: 0.36, blue: 0.64, alpha: 1), ink,
                              CGColor(red: 0.24, green: 0.84, blue: 0.96, alpha: 1), ink, paper]
        let w = width / CGFloat(bars.count), foot = height * 0.16
        for (i, c) in bars.enumerated() {
            ctx.setFillColor(CGColor(red: c.0, green: c.1, blue: c.2, alpha: 1))
            ctx.fill(CGRect(x: CGFloat(i) * w, y: foot, width: w + 1, height: height - foot))
            ctx.setFillColor(low[i])
            ctx.fill(CGRect(x: CGFloat(i) * w, y: 0, width: w + 1, height: foot))
        }

        let card = CGRect(x: width * 0.2, y: height * 0.27, width: width * 0.6, height: height * 0.48)
        let shape = CGPath(roundedRect: card, cornerWidth: 34, cornerHeight: 34, transform: nil)
        ctx.saveGState()
        ctx.translateBy(x: 14, y: -14)   // hard shadow
        ctx.addPath(shape)
        ctx.setFillColor(ink)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(shape)
        ctx.setFillColor(paper)
        ctx.fillPath()
        ctx.addPath(shape)
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(6)
        ctx.strokePath()

        let lift = bounce[frame % bounce.count]
        text(ctx, joke.emoji, font: CTFontCreateWithName("AppleColorEmoji" as CFString, 120, nil), color: ink,
             at: CGPoint(x: card.midX, y: card.maxY - 150 + lift))
        text(ctx, joke.title, font: title(64), color: blue, at: CGPoint(x: card.midX, y: card.minY + 104))
        text(ctx, joke.line, font: CTFontCreateUIFontForLanguage(.emphasizedSystem, 30, nil)!, color: ink,
             at: CGPoint(x: card.midX, y: card.minY + 50))

        // the sticker on the card's corner, a little crooked
        ctx.saveGState()
        ctx.translateBy(x: card.minX + 70, y: card.maxY - 6)
        ctx.rotate(by: 0.12)
        let tag = CGRect(x: -150, y: -30, width: 300, height: 60)
        ctx.addPath(CGPath(roundedRect: tag, cornerWidth: 14, cornerHeight: 14, transform: nil))
        ctx.setFillColor(yellow)
        ctx.fillPath()
        ctx.addPath(CGPath(roundedRect: tag, cornerWidth: 14, cornerHeight: 14, transform: nil))
        ctx.setLineWidth(5)
        ctx.strokePath()
        text(ctx, "HORS ANTENNE", font: title(30), color: ink, at: CGPoint(x: 0, y: -12))
        ctx.restoreGState()
    }

    /// Bagel Fat One, the round heavy font of the app, bundled with the camera; the system's heaviest if it is missing.
    private static func title(_ size: CGFloat) -> CTFont {
        if let url = Bundle.main.url(forResource: "BagelFatOne-Regular", withExtension: "ttf"),
           let descriptor = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first {
            return CTFontCreateWithFontDescriptor(descriptor, size, nil)
        }
        return CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil)!
    }

    /// Centered on `at`, `at.y` being the baseline.
    private static func text(_ ctx: CGContext, _ string: String, font: CTFont, color: CGColor, at: CGPoint) {
        let attrs = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color] as CFDictionary
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, attrs)!)
        ctx.textPosition = CGPoint(x: at.x - CTLineGetTypographicBounds(line, nil, nil, nil) / 2, y: at.y)
        CTLineDraw(line, ctx)
    }
}
