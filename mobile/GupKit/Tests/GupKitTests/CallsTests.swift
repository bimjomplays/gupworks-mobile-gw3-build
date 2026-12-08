import Foundation
import XCTest
#if canImport(GupKit)
@testable import GupKit
#else
@testable import GupWorks3
#endif

/// a342: the reply is the decision on the iPhone (docs/cards/rethink A3, A4): the bound box, open calls, captions.
final class CallsTests: XCTestCase {
    func testTheBoxReadsPicksNotesAndWords() {
        XCTAssertEqual(CallReply.parse("2", options: 2), .pick(1, note: ""))
        XCTAssertEqual(CallReply.parse(" 1. ", options: 2), .pick(0, note: ""))
        XCTAssertEqual(CallReply.parse("1)", options: 2), .pick(0, note: ""))
        XCTAssertEqual(CallReply.parse("1, and turn the widget on too", options: 2), .pick(0, note: "and turn the widget on too"))
        XCTAssertEqual(CallReply.parse("1 - but keep   the old one", options: 2), .pick(0, note: "but keep the old one"))
        XCTAssertEqual(CallReply.parse("2 and ship it Friday", options: 2), .pick(1, note: "and ship it Friday"))
        XCTAssertEqual(CallReply.parse("2 more things first", options: 2), .words("2 more things first"), "a number in a sentence")
        XCTAssertEqual(CallReply.parse("3", options: 2), .words("3"), "no third answer")
        XCTAssertEqual(CallReply.parse("12", options: 9), .words("12"))
        XCTAssertEqual(CallReply.parse("ship it, but on Friday", options: 2), .words("ship it, but on Friday"))
        XCTAssertEqual(CallReply.parse("0", options: 2), .words("0"))
    }

    func item(_ key: String, chat: String = "main", since: Double = 1, work: String? = nil, kind: String = "ask") -> NeedItem {
        NeedItem(key: "ask:p:\(key)", kind: kind, source: "project", projectId: "p", askId: key, chatId: chat, name: "P",
                 title: "Send?", question: "Send build 0.9.16 to your phone now?", summary: nil, body: nil,
                 options: [.init(label: "Send it now", detail: "On your phone in about 20 min", n: nil),
                           .init(label: "Wait for the widget fix", detail: "One build with both", n: nil)],
                 recommended: 0, other: true, otherChoice: nil, since: since, sig: nil, work: work, workTitle: nil,
                 pictures: nil, ifIgnored: "wait")
    }

    func testTheBoxIsBoundToItsChatsNewestOpenCall() {
        let needs = NeedsState(items: [item("q1", since: 1), item("q2", since: 5), item("q9", chat: "other", since: 9)],
                               parked: [], snoozed: ["ask:p:q2": 9e15], dismissed: [:])
        let bound = BoundCall.of(chat: "main", needs: needs)
        XCTAssertEqual(bound?.askId, "q2", "the newest, even snoozed off the list: it is still open in its chat")
        XCTAssertEqual(bound?.strip, "Answering: Send build 0.9.16 to your phone now?")
        XCTAssertEqual(BoundCall.of(chat: "main", needs: needs, dropped: ["ask:p:q2"])?.askId, "q1")
        XCTAssertNil(BoundCall.of(chat: "plain", needs: needs))
        XCTAssertNil(BoundCall.of(chat: "main", needs: nil))
        var gone = needs
        gone.dismissed["ask:p:q2"] = 6
        XCTAssertEqual(BoundCall.of(chat: "main", needs: gone)?.askId, "q1", "dismissed: let the project decide")
    }

    func testWhatTheBoxSends() throws {
        let call = BoundCall(item("q3"))
        let pick = try XCTUnwrap(call.answer("1"))
        XCTAssertEqual(pick.message, "Send it now")
        XCTAssertEqual(pick.pick, AskPick(id: "q3", answer: "Send it now", option: 0, note: nil))
        XCTAssertEqual(pick.caption, "Answered your call \u{00B7} Send it now")

        let tapped = try XCTUnwrap(call.answer("and turn the widget on in 0.9.17 too", picked: 0))
        XCTAssertEqual(tapped.message, "Send it now, and turn the widget on in 0.9.17 too")
        XCTAssertEqual(tapped.pick.option, 0)
        XCTAssertEqual(tapped.pick.note, "and turn the widget on in 0.9.17 too")
        XCTAssertEqual(tapped.caption, "Answered your call \u{00B7} Send it now + note")
        XCTAssertEqual(call.answer("", picked: 1)?.message, "Wait for the widget fix", "a tapped choice sends on its own")

        let words = try XCTUnwrap(call.answer("send it after lunch"))
        XCTAssertEqual(words.pick, AskPick(id: "q3", answer: "send it after lunch"))
        XCTAssertEqual(words.caption, "Answered your call \u{00B7} in your words")
        XCTAssertNil(call.answer("   "))

        let thread = BoundCall(item("q4", work: "a21"))
        XCTAssertEqual(thread.answer("2, but keep the list on phones")?.message, "a21: Wait for the widget fix, but keep the list on phones")
        XCTAssertEqual(thread.answer("2, but keep the list on phones")?.pick.answer, "Wait for the widget fix, but keep the list on phones",
                       "the PC adds the thread itself")
    }

    func testACallInTheReplyIsOpenWhileThePCListsIt() throws {
        let o = try JSONDecoder().decode(Outside.self, from: Data(#"{"type":"ask","id":"ask-c","answered":true,"question":"Send?","options":["Send it now"],"ask":"q3"}"#.utf8))
        let needs = NeedsState(items: [item("q3")], parked: [], snoozed: [:], dismissed: [:])
        XCTAssertTrue(CallState.isOpen(o, chat: "main", needs: needs), "open on the list: open, whatever came after it")
        XCTAssertFalse(CallState.isOpen(o, chat: "main", needs: needs, dropped: ["ask:p:q3"]), "answered here a moment ago")
        XCTAssertFalse(CallState.isOpen(o, chat: "main", needs: .empty), "the PC no longer lists it")
        XCTAssertFalse(CallState.isOpen(o, chat: "main", needs: nil), "no list: until he wrote again")
        var old = o
        old.answered = false
        XCTAssertTrue(CallState.isOpen(old, chat: "main", needs: nil))
        XCTAssertEqual(CallState.item(o, chat: "main", needs: needs)?.key, "ask:p:q3")
        XCTAssertEqual(CallState.note(ifIgnored: "wait"), "waits for you")
        XCTAssertEqual(CallState.note(ifIgnored: "1"), "goes ahead with 1 if you don't answer")
        XCTAssertNil(CallState.note(ifIgnored: nil))
    }

    func testTheLineUnderHisAnswer() throws {
        let call = try JSONDecoder().decode(Outside.self, from: Data(#"{"type":"ask","id":"ask-c","work":"a21","question":"Ship?","options":["Ship the grid","Keep the list"],"ask":"q7"}"#.utf8))
        func turn(_ id: String, _ text: String, ask: Outside? = nil) -> Turn {
            Turn(id: id, kind: "prompt", start: 0, state: "done", prompt: Prompt(text: text), open: false, blocks: [],
                 outside: ask.map { [$0] }, rev: id)
        }
        let turns = [turn("t1", "How is it going?", ask: call), turn("t2", "a21: Ship the grid, and tell the client"),
                     turn("t3", "Ship the grid"), turn("t4", "something new")]
        let c = CallState.captions(turns, sent: ["something new": "Answered your call \u{00B7} in your words"])
        XCTAssertEqual(c["t2"], "Answered your call \u{00B7} Ship the grid + note")
        XCTAssertNil(c["t3"], "only the message right after the call answers it")
        XCTAssertEqual(c["t4"], "Answered your call \u{00B7} in your words", "what this phone sent says itself")
        XCTAssertNil(c["t1"])
    }
}
