// The off-air screens: a TV test card with a joke, never the app's name.
// The camera shows one while the app sends nothing; the app (which also compiles this file) shows them on demand.
// A few frames, the emoji bouncing from one to the next.
import CoreGraphics
import CoreText
import Foundation

struct Card: Codable, Equatable, Identifiable {
    var id: Int
    var emoji, title, line: String

    static let defaults = [
        Card(id: 0, emoji: "☕", title: "Pause café", line: "Je reviens dans deux minutes"),
        Card(id: 1, emoji: "😴", title: "Caméra en sieste", line: "On évite de la réveiller"),
        Card(id: 2, emoji: "🕊️", title: "Image en route", line: "Elle arrive par pigeon voyageur"),
        Card(id: 3, emoji: "💄", title: "Ça arrive !", line: "Ma caméra se refait une beauté"),
        Card(id: 4, emoji: "🛠️", title: "Petit souci technique", line: "Un stagiaire est sur le coup"),
    ]

    static func encode(_ cards: [Card]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(cards)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// nil unless it holds at least one card.
    static func decode(_ text: String) -> [Card]? {
        guard let cards = try? JSONDecoder().decode([Card].self, from: Data(text.utf8)), !cards.isEmpty else { return nil }
        return cards
    }
}

enum Placeholder {
    static let bounce: [CGFloat] = [0, 12, 18, 12]
    static let beat = 0.15   // seconds per frame

    private static let ink = CGColor(red: 0.07, green: 0.07, blue: 0.17, alpha: 1)
    private static let paper = CGColor(red: 1, green: 0.99, blue: 0.97, alpha: 1)
    private static let blue = CGColor(red: 0.1, green: 0.1, blue: 0.72, alpha: 1)
    private static let yellow = CGColor(red: 1, green: 0.9, blue: 0.23, alpha: 1)

    static func draw(_ ctx: CGContext, width: CGFloat, height: CGFloat, card joke: Card, frame: Int) {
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
             at: CGPoint(x: card.midX, y: card.maxY - 150 + lift), fit: card.width - 60)
        text(ctx, joke.title, font: title(64), color: blue, at: CGPoint(x: card.midX, y: card.minY + 104), fit: card.width - 60)
        text(ctx, joke.line, font: CTFontCreateUIFontForLanguage(.emphasizedSystem, 30, nil)!, color: ink,
             at: CGPoint(x: card.midX, y: card.minY + 50), fit: card.width - 60)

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

    /// Centered on `at`, `at.y` being the baseline; smaller if it would be wider than `fit`.
    private static func text(_ ctx: CGContext, _ string: String, font: CTFont, color: CGColor, at: CGPoint, fit: CGFloat = .infinity) {
        let attrs = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color] as CFDictionary
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, attrs)!)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        if width > fit {
            let smaller = CTFontCreateCopyWithAttributes(font, CTFontGetSize(font) * fit / width * 0.99, nil, nil)
            return text(ctx, string, font: smaller, color: color, at: at)
        }
        ctx.textPosition = CGPoint(x: at.x - width / 2, y: at.y)
        CTLineDraw(line, ctx)
    }
}
