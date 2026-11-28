import Foundation
import PureMouseKit
import Testing
@testable import puremouse

/// `text` actions (#162): how the text is split into the events that type it.
@Suite struct InsertTextTypingTests {
    func steps(_ text: String) -> [TypingStep] { SystemActions.typingSteps(for: text) }

    @Test func plainTextIsOneChunk() {
        #expect(steps("Kind regards,") == [.text("Kind regards,")])
        #expect(steps("") == [])
    }

    @Test func returnAndTabAreKeysNotText() {
        #expect(steps("a\nb") == [.text("a"), .key(36), .text("b")])
        #expect(steps("a\tb") == [.text("a"), .key(48), .text("b")])
        #expect(steps("\n\n") == [.key(36), .key(36)])
        #expect(steps("\r") == [.key(36)])
    }

    @Test func aCarriageReturnAndLineFeedAreOneReturn() {
        #expect(steps("a\r\nb") == [.text("a"), .key(36), .text("b")])
        #expect(steps("a\r\n\r\nb") == [.text("a"), .key(36), .key(36), .text("b")])
    }

    @Test func aLongTextBreaksIntoChunksOfAtMostTwentyUnits() {
        let text = String(repeating: "abcdefghij", count: 10)
        let chunks = steps(text).compactMap { step -> String? in if case .text(let t) = step { t } else { nil } }
        #expect(chunks.count == 5)
        #expect(chunks.allSatisfy { $0.utf16.count <= 20 })
        #expect(chunks.joined() == text)
        let longest = String(repeating: "x", count: 1000)
        let all = steps(longest).compactMap { step -> String? in if case .text(let t) = step { t } else { nil } }
        #expect(all.count == 50 && all.allSatisfy { $0.utf16.count == 20 } && all.joined() == longest)
    }

    @Test func aSurrogatePairIsNeverSplit() {
        // 19 units, then an emoji of 2: it starts the next chunk.
        let text = String(repeating: "a", count: 19) + "😀" + "b"
        #expect(steps(text) == [.text(String(repeating: "a", count: 19)), .text("😀b")])
        let emoji = steps(String(repeating: "😀", count: 11))
        #expect(emoji == [.text(String(repeating: "😀", count: 10)), .text("😀")])
    }

    @Test func aGraphemeClusterIsNeverSplit() {
        let family = "👩‍👩‍👧‍👦"  // 11 UTF-16 units
        #expect(family.utf16.count == 11)
        #expect(steps(family + family) == [.text(family), .text(family)])
        let accented = "e\u{301}"  // a letter and its combining mark
        let text = String(repeating: "a", count: 19) + accented
        #expect(steps(text) == [.text(String(repeating: "a", count: 19)), .text(accented)])
        let flag = "🇦🇺"
        #expect(steps(String(repeating: "a", count: 17) + flag) == [.text(String(repeating: "a", count: 17)), .text(flag)])
    }

    @Test func oneCharacterLongerThanTheLimitIsAChunkOfItsOwn() {
        let zalgo = "a" + String(repeating: "\u{301}", count: 30)
        #expect(zalgo.count == 1 && zalgo.utf16.count > 20)
        #expect(steps("x" + zalgo + "y") == [.text("x"), .text(zalgo), .text("y")])
    }

    @Test func textAfterAKeyStartsAFreshChunk() {
        let ten = String(repeating: "a", count: 10)
        #expect(steps(ten + "\n" + ten + ten) == [.text(ten), .key(36), .text(ten + ten)])
    }

    @Test func typingNeedsPermissionToPostEvents() {
        let action = Action.insertText("Hi")
        #expect(action.postsEvents)
        #expect(!Config.Binding.action(action).isPerformable(canPostEvents: false))
        #expect(Config.Binding.action(action).isPerformable(canPostEvents: true))
    }
}
