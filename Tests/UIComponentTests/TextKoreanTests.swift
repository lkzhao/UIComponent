import Testing
import UIKit
@testable import UIComponent

/// `Text` measures Korean in the lines its label draws it in.
@Suite("Korean Text Tests")
@MainActor
struct TextKoreanTests {
    private let font = UIFont.systemFont(ofSize: 15)
    private let korean = "손글씨를 올가미로 선택하면 편집할 수 있는 텍스트로 바뀝니다. 레이어를 사용해 노트의 여러 부분을 나눠 보세요."
    private let widths = stride(from: CGFloat(80), through: 600, by: 10)

    /// Laid out in `width`, `text` is as tall as its label needs in the frame it gets.
    private func check(_ text: Text, in width: CGFloat, sourceLocation: SourceLocation = #_sourceLocation) {
        let node = text.layout(Constraint(maxSize: CGSize(width: width, height: .infinity)))
        let label = UILabel()
        node.updateView(label)
        let needed = label.sizeThatFits(CGSize(width: node.size.width.rounded(.up), height: .greatestFiniteMagnitude)).height
        #expect(abs(node.size.height - needed) < 1, "\(width) points wide", sourceLocation: sourceLocation)
    }

    @Test func testEveryLineFits() {
        for width in widths {
            check(Text(korean, font: font), in: width)
            check(Text(korean), in: width)
            check(Text(attributedString: NSAttributedString(string: korean, attributes: [.font: font])), in: width)
            check(Text(korean + "\nAnd in English, with a little more of it.", font: font), in: width)
        }
    }

    @Test func testEveryLineFitsUnderALimit() {
        // It takes fewer lines than the limit, so the words decide.
        for width in widths where width >= 200 {
            check(Text(korean, font: font, numberOfLines: 12), in: width)
        }
    }

    @Test func testAParagraphStyleIsKept() {
        // A label follows the text's own style, which breaks Korean anywhere unless it says otherwise.
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        let string = NSAttributedString(string: korean, attributes: [.font: font, .paragraphStyle: style])
        #expect(string.breakingHangulAsLabels() == string)
        for width in widths {
            check(Text(attributedString: string), in: width)
        }
    }

    @Test func testOtherLanguagesAreUntouched() {
        for words in ["Lasso your handwriting to turn it into text.", "手書きをなげなわで選択します。", "用图层，把笔记的不同内容分开。", ""] {
            let string = NSAttributedString(string: words, attributes: [.font: font])
            #expect(string.breakingHangulAsLabels() === string)
        }
    }
}
