import Testing
import UIKit
@testable import UIComponent

/// A label `Text` showed before draws the next `Text` as it was measured, whatever the first one's paragraph style was.
@Suite("Text Label Reuse Tests")
@MainActor
struct TextLabelReuseTests {
    private let font = UIFont.systemFont(ofSize: 15)
    private let korean = "손글씨를 올가미로 선택하면 편집할 수 있는 텍스트로 바뀝니다. 레이어를 사용해 노트의 여러 부분을 나눠 보세요."
    private let english = "Lasso your handwriting to turn it into text you can edit. Use layers to keep the parts of a note apart."
    private let widths = stride(from: CGFloat(180), through: 640, by: 23)

    /// Text the label shows first, each with a paragraph style that would change the next text's height or alignment.
    private var previousTexts: [(String, Text)] {
        func styled(_ name: String, _ configure: (NSMutableParagraphStyle) -> Void) -> (String, Text) {
            let style = NSMutableParagraphStyle()
            configure(style)
            let string = NSAttributedString(
                string: "레이어를 사용해 노트의 여러 부분을 나눠 보세요. Lasso your handwriting.",
                attributes: [.font: UIFont.systemFont(ofSize: 17), .paragraphStyle: style]
            )
            return (name, Text(attributedString: string))
        }
        return [
            styled("line spacing") { $0.lineSpacing = 4; $0.lineBreakStrategy = .pushOut },
            styled("line height") { $0.lineHeightMultiple = 1.5 },
            styled("centered") { $0.alignment = .center },
        ]
    }

    /// Text the label shows next, none with a paragraph style of its own.
    private var nextTexts: [(String, Text)] {
        var texts: [(String, Text)] = []
        for (language, words) in [("Korean", korean), ("English", english)] {
            texts.append(("\(language) string", Text(words)))
            texts.append(("\(language) string with a font", Text(words, font: font)))
            texts.append(("\(language) attributed string", Text(attributedString: NSAttributedString(string: words, attributes: [.font: font]))))
            if #available(iOS 15, tvOS 15, *) {
                var string = AttributedString(words)
                string.font = font
                texts.append(("\(language) Swift attributed string", Text(attributedString: string)))
            }
        }
        return texts
    }

    @Test func testTheNextTextIsDrawnAsMeasured() {
        for (previousName, previous) in previousTexts {
            for (nextName, next) in nextTexts {
                for width in widths {
                    let constraint = Constraint(maxSize: CGSize(width: width, height: .infinity))
                    let label = UILabel()
                    previous.layout(constraint).updateView(label)
                    let node = next.layout(constraint)
                    node.updateView(label)
                    let needed = label.sizeThatFits(CGSize(width: node.size.width.rounded(.up), height: .greatestFiniteMagnitude)).height
                    #expect(abs(node.size.height - needed) < 1, "\(previousName), then \(nextName), \(width) points wide")
                    #expect(label.textAlignment == .natural, "\(previousName), then \(nextName)")
                }
            }
        }
    }

    @Test func testTheNextTextKeepsItsLineLimit() {
        for (previousName, previous) in previousTexts {
            let constraint = Constraint(maxSize: CGSize(width: 200, height: CGFloat.infinity))
            let label = UILabel()
            previous.layout(constraint).updateView(label)
            Text(english, font: font, numberOfLines: 1, lineBreakMode: .byTruncatingTail).layout(constraint).updateView(label)
            #expect(label.numberOfLines == 1, "\(previousName)")
            #expect(label.lineBreakMode == .byTruncatingTail, "\(previousName)")
        }
    }
}
