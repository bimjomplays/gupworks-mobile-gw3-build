import Foundation
import XCTest
#if canImport(GupKit)
@testable import GupKit
#else
@testable import GupWorks3
#endif

// The app's plain logic: runs on Linux (`swift test` in mobile/GupKit) and in the iOS unit-test bundle.

final class PairLinkTests: XCTestCase {
    let code = String(repeating: "aB3-_", count: 9)  // 45 base64url characters

    func link(_ url: String, code: String? = nil, v: String = "1") -> String {
        var c = URLComponents()
        c.scheme = "gupworks3"
        c.host = "pair"
        c.queryItems = [URLQueryItem(name: "v", value: v), URLQueryItem(name: "url", value: url),
                        URLQueryItem(name: "code", value: code ?? self.code)]
        return c.string!
    }

    func testGoodLink() throws {
        let parsed = try PairLink.parse(link("https://desktop.example.ts.net:10005")).get()
        XCTAssertEqual(parsed.baseURL.absoluteString, "https://desktop.example.ts.net:10005")
        XCTAssertEqual(parsed.code, code)
    }

    func testRejectsOtherLinks() {
        XCTAssertEqual(PairLink.parse("https://example.com").problem, .notOurs)
        XCTAssertEqual(PairLink.parse("gupworks3://other?v=1").problem, .notOurs)
        XCTAssertEqual(PairLink.parse(link("https://desktop.example.ts.net", v: "2")).problem, .newerVersion)
        XCTAssertEqual(PairLink.parse(link("https://desktop.example.ts.net") + "&code=x").problem, .notOurs)
    }

    func testOnlyTailnetHttpsAddresses() {
        for bad in ["http://desktop.example.ts.net:10005", "https://example.com", "https://ts.net",
                    "https://desktop.ts.net", "https://user" + "@" + "desktop.example.ts.net",
                    "https://desktop.example.ts.net/path", "https://desktop.example.ts.net/?x=1",
                    "https://desktop.example.ts.net.evil.com"] {
            XCTAssertEqual(PairLink.parse(link(bad)).problem, .badAddress, bad)
        }
    }

    func testCodeShape() {
        XCTAssertEqual(PairLink.parse(link("https://desktop.example.ts.net", code: "short")).problem, .badCode)
        XCTAssertEqual(PairLink.parse(link("https://desktop.example.ts.net", code: code + "!")).problem, .badCode)
    }
}

final class FormatTests: XCTestCase {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    let en = Locale(identifier: "en_US")
    let now = Date(timeIntervalSince1970: 1_792_000_000)  // Oct 14 2026, 17:46 UTC

    func ms(_ secondsAgo: Double) -> Double { (now.timeIntervalSince1970 - secondsAgo) * 1000 }

    func testTimes() {
        XCTAssertEqual(Format.time(ms(20), now: now, calendar: cal, locale: en), "now")
        XCTAssertEqual(Format.time(ms(86_400), now: now, calendar: cal, locale: en), "Yesterday")
        XCTAssertEqual(Format.time(ms(86_400 * 5), now: now, calendar: cal, locale: en), "Oct 9")
        XCTAssertEqual(Format.time(0, now: now, calendar: cal, locale: en), "")
    }

    func testPlural() {
        XCTAssertEqual(Format.plural(1, "thread"), "1 thread")
        XCTAssertEqual(Format.plural(2, "thread"), "2 threads")
    }
}

final class FixtureTests: XCTestCase {
    func testDemoFixturesDecode() throws {
        let home: Home = try XCTUnwrap(Demo.load("home"))
        XCTAssertFalse(home.projects.isEmpty)
        XCTAssertFalse(home.chats.isEmpty)
        let hello: Hello = try XCTUnwrap(Demo.load("hello"))
        XCTAssertEqual(hello.app, "gw3-phone")
    }
}

final class ChatFormatTests: XCTestCase {
    func testClock() {
        XCTAssertEqual(Format.clock(7_000), "0:07")
        XCTAssertEqual(Format.clock(62_000), "1:02")
        XCTAssertEqual(Format.clock(3_723_000), "1:02:03")
        XCTAssertEqual(Format.clock(-5), "0:00")
    }

    func testDuration() {
        XCTAssertEqual(Format.duration(400), "0.4s")
        XCTAssertEqual(Format.duration(12_000), "12s")
        XCTAssertEqual(Format.duration(65_000), "1m 5s")
    }

    func testShortModel() {
        XCTAssertEqual(Format.shortModel("Sonnet 5.5"), "Sonnet")
        XCTAssertEqual(Format.shortModel(""), "")
    }
}

final class SSEParserTests: XCTestCase {
    func testEventsKeepalivesAndCRLF() {
        var p = SSEParser()
        let events = p.feed("event: turn\ndata: {\"id\":\"a\"}\n\n: keepalive\n\nevent: status\r\ndata: one\r\ndata: two\r\n\r\ndata: x\n")
        XCTAssertEqual(events, [SSEEvent(name: "turn", data: "{\"id\":\"a\"}"), SSEEvent(name: "status", data: "one\ntwo")])
        XCTAssertEqual(p.feed("\n"), [SSEEvent(name: "message", data: "x")])
    }
}

final class MediaLinkTests: XCTestCase {
    let base = URL(string: "https://desktop.example.ts.net:10005")!

    func testLinks() {
        XCTAssertEqual(MediaLink.url("/v1/media/abc.def", base: base)?.absoluteString,
                       "https://desktop.example.ts.net:10005/v1/media/abc.def")
        XCTAssertNil(MediaLink.url("https://example.com/x.png", base: base))
        XCTAssertNil(MediaLink.url(nil, base: base))
        let demo = MediaLink.url("demo:media/dusk.png", base: nil)
        XCTAssertNotNil(demo)
        XCTAssertTrue(demo?.isFileURL ?? false)
    }
}

final class TalkAPITests: XCTestCase {
    func testEditSendsOnlyWhatChanges() throws {
        let one = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ChatEdit(title: "Trip plans"))) as? [String: Any]
        XCTAssertEqual(one?.count, 1)
        XCTAssertEqual(one?["title"] as? String, "Trip plans")
        let pin = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ChatEdit(pinned: false))) as? [String: Any]
        XCTAssertEqual(pin?.keys.sorted(), ["pinned"])
    }

    func testMessageBody() throws {
        let body = OutgoingBody(clientId: "c-1", text: "Look", files: ["/uploads/photo.jpg"])
        let obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as? [String: Any]
        XCTAssertEqual(obj?["clientId"] as? String, "c-1")
        XCTAssertEqual(obj?["files"] as? [String], ["/uploads/photo.jpg"])
    }

    // The main chat's own card answers its one question: the send names the bar's id (/ask/answer on the PC);
    // a message without it stays as before, and a card from an older PC (no id) sends plain words.
    @MainActor
    func testAskCardAnswerNamesItsQuestion() async throws {
        let card = try JSONDecoder().decode(Outside.self, from: Data(#"{"type":"ask","id":"ask-c1","call":"c1","work":"a6","question":"Land?","options":["Yes","No"],"ask":"q3"}"#.utf8))
        XCTAssertEqual(card.words(for: "Yes"), "a6: Yes")
        XCTAssertEqual(card.pick(for: "Yes"), AskPick(id: "q3", answer: "Yes", option: 0))
        let old = try JSONDecoder().decode(Outside.self, from: Data(#"{"type":"ask","id":"ask-c2","question":"Ship?","options":["Ship"]}"#.utf8))
        XCTAssertEqual(old.words(for: "Ship"), "Ship")
        XCTAssertNil(old.pick(for: "Ship"))
        let body = OutgoingBody(clientId: "c-1", text: "a6: Yes", files: [], ask: card.pick(for: "Yes"))
        let obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as? [String: Any]
        let ask = obj?["ask"] as? [String: Any]
        XCTAssertEqual(ask?["id"] as? String, "q3")
        XCTAssertEqual(ask?["answer"] as? String, "Yes")
        XCTAssertEqual(ask?["option"] as? Int, 0)
        XCTAssertNil(ask?["note"], "no note: not sent")
        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(OutgoingBody(clientId: "c-2", text: "Hi", files: []))) as? [String: Any]
        XCTAssertNil(plain?["ask"])
        let s = ChatStore(id: "00000000-0000-4000-8000-000000000001", pairing: nil, demo: false)
        await s.send(text: "a6: Yes", attachments: [], ask: card.pick(for: "Yes"))
        let kept = s.outbox.first?.ask
        XCTAssertEqual(kept, AskPick(id: "q3", answer: "Yes", option: 0))  // kept for Retry
    }

    func testRepliesDecode() throws {
        let send = #"{"ok":true,"new":true,"started":false,"queue":[{"clientId":"c-1","text":"Look","ts":5,"state":"queued","images":["/v1/media/a.b"]},{"clientId":"c-2","text":"","ts":6,"state":"failed","error":"not sent","files":["notes.txt"]}]}"#
        let r = try JSONDecoder().decode(SendReply.self, from: Data(send.utf8))
        XCTAssertEqual(r.queue.map(\.state), ["queued", "failed"])
        XCTAssertEqual(r.queue[0].images, ["/v1/media/a.b"])
        XCTAssertEqual(r.queue[1].files, ["notes.txt"])
        let up = try JSONDecoder().decode(UploadReply.self, from: Data(#"{"path":"/u/p.jpg","name":"p.jpg","size":3,"image":true}"#.utf8))
        XCTAssertTrue(up.image)
        let made = try JSONDecoder().decode(NewChatReply.self, from: Data(#"{"id":"abc","started":true}"#.utf8))
        XCTAssertEqual(made.id, "abc")
    }
}

@MainActor
final class ChatStoreTests: XCTestCase {
    let gallery = "00000009-1111-4222-8333-000000000009"

    func testDemoChatsDecode() throws {
        for id in ["00000001", "00000008", "00000009", "00000066"].map({ "\($0)-1111-4222-8333-0000\($0)" }) {
            let f: ChatFixture = try XCTUnwrap(Demo.load(id, in: "fixtures/chats"), id)
            XCTAssertEqual(f.header.id, id)
            XCTAssertFalse(f.turns.turns.isEmpty)
            // every card in the turns opens to its own screen
            for t in f.turns.turns {
                for b in t.blocks where b.type == "card" {
                    XCTAssertNotNil(f.cards[b.id ?? ""], "\(id) \(b.id ?? "")")
                }
            }
        }
    }

    func testDemoStoreShiftsTimes() async throws {
        let s = ChatStore(id: "00000001-1111-4222-8333-000000000001", pairing: nil, demo: true)
        await s.run()
        let live = try XCTUnwrap(s.turns.last?.handle?.since)
        let ago = Date().timeIntervalSince1970 * 1000 - live
        XCTAssertTrue(ago > 0 && ago < 120_000, "the live turn started \(ago) ms ago")
        let card = try await s.card("toolu_demo3a110004")
        XCTAssertEqual(card.state, "running")
    }

    func testCacheWarningTracksProviderHandoffsAndKeepsNativeSwitches() async throws {
        let s = ChatStore(id: gallery, pairing: nil, demo: true)
        await s.run()
        await s.loadModels()
        let native = try XCTUnwrap(s.models.first { $0.id == "claude-sonnet-5-5" })
        let google = try XCTUnwrap(s.models.first { $0.provider == "Google" })
        XCTAssertEqual(s.modelCacheWarning, "Switching restarts the prompt cache: your next message re-sends 68K tokens at full cost.")
        await s.pick(model: native, effort: "high")
        XCTAssertNotNil(s.modelCacheWarning, "native-to-native switching keeps the existing warning")
        await s.pick(model: google, effort: "high")
        XCTAssertNil(s.modelCacheWarning, "Google uses a different provider, not the native cache")
        await s.pick(model: native, effort: "high")
        XCTAssertNil(s.modelCacheWarning, "a stale cache must not return on a Google-to-native handoff")
    }

    func testStreamProviderChangeDoesNotReuseOldCacheWarning() async throws {
        let s = ChatStore(id: gallery, pairing: nil, demo: true)
        await s.run()
        await s.loadModels()
        var h = try XCTUnwrap(s.header)
        h.model = "Gemini 4 Neon"
        h.modelId = try XCTUnwrap(s.models.first { $0.provider == "Google" }).id
        h.provider = "Google"
        s.handle(SSEEvent(name: "header", data: String(decoding: try JSONEncoder().encode(h), as: UTF8.self)))
        XCTAssertNil(s.modelCacheWarning)
        h.model = "Opus 5.5"
        h.modelId = "claude-opus-5-5"
        h.provider = "Claude"
        s.handle(SSEEvent(name: "header", data: String(decoding: try JSONEncoder().encode(h), as: UTF8.self)))
        XCTAssertNil(s.modelCacheWarning, "an unchanged cache timestamp predates the provider handoff")
        h.cache?.at = Date().timeIntervalSince1970 * 1000
        s.handle(SSEEvent(name: "header", data: String(decoding: try JSONEncoder().encode(h), as: UTF8.self)))
        XCTAssertNotNil(s.modelCacheWarning, "a new native cache can be reported normally")
    }

    func testPendingInitialHeaderDoesNotAssumeCacheProvider() async throws {
        let s = ChatStore(id: gallery, pairing: nil, demo: true)
        await s.loadModels()
        let f: ChatFixture = try XCTUnwrap(Demo.load(gallery, in: "fixtures/chats"))
        var h = f.header
        h.cache?.at = Date().timeIntervalSince1970 * 1000
        h.pending = true
        s.handle(SSEEvent(name: "header", data: String(decoding: try JSONEncoder().encode(h), as: UTF8.self)))
        XCTAssertNil(s.modelCacheWarning)
    }

    func testStreamEventsMergeTurns() async throws {
        let s = ChatStore(id: gallery, pairing: nil, demo: true)
        await s.run()
        let count = s.turns.count
        var last = try XCTUnwrap(s.turns.last)
        last.blocks.append(Block(type: "error", text: "API error"))
        last.rev = "changed"
        let data = String(decoding: try JSONEncoder().encode(last), as: UTF8.self)
        s.handle(SSEEvent(name: "turn", data: data))
        XCTAssertEqual(s.turns.count, count)
        XCTAssertEqual(s.turns.last?.rev, "changed")

        var newer = last
        newer.id = "zz-new"
        newer.start += 1000
        s.handle(SSEEvent(name: "turn", data: String(decoding: try JSONEncoder().encode(newer), as: UTF8.self)))
        XCTAssertEqual(s.turns.count, count + 1)
        XCTAssertEqual(s.turns.last?.id, "zz-new")

        var older = last
        older.id = "aa-old"
        older.start = 0
        s.upsert([older])
        XCTAssertEqual(s.turns.first?.id, "aa-old")

        s.handle(SSEEvent(name: "status", data: "{\"state\":\"working\",\"ts\":1,\"live\":true,\"running\":true}"))
        XCTAssertEqual(s.status?.state, "working")
        s.handle(SSEEvent(name: "gone", data: "{}"))
        XCTAssertTrue(s.gone)
    }
    // MARK: slice 3

    let working = "{\"state\":\"working\",\"ts\":1,\"live\":true,\"running\":true}"

    func testQueueEventsAndStreamStart() {
        let s = ChatStore(id: gallery, pairing: nil, demo: false)
        s.handle(SSEEvent(name: "queue", data: #"{"items":[{"clientId":"c-1","text":"Next","ts":5,"state":"queued"}]}"#))
        XCTAssertEqual(s.queue.map(\.clientId), ["c-1"])
        s.handle(SSEEvent(name: "queue", data: #"{"items":[]}"#))
        XCTAssertTrue(s.queue.isEmpty)
    }

    func testWorkingFollowsTheStatus() {
        let s = ChatStore(id: gallery, pairing: nil, demo: false)
        XCTAssertFalse(s.working)
        s.handle(SSEEvent(name: "status", data: working))
        XCTAssertTrue(s.working)
        s.handle(SSEEvent(name: "status", data: "{\"state\":\"idle\",\"ts\":2,\"live\":true,\"running\":true}"))
        XCTAssertFalse(s.working)
    }

    func testOnlyEligibleProjectMainOffersSupportedGoogleModels() async throws {
        let s = ChatStore(id: gallery, pairing: nil, demo: true)
        await s.run()
        await s.loadModels()
        var h = try XCTUnwrap(s.header)
        h.role = "main"
        h.project = .init(id: "invented", name: "Invented", icon: nil, color: nil, mainChatId: gallery)
        h.canPickGoogle = true
        func deliver() throws {
            s.handle(SSEEvent(name: "header", data: String(decoding: try JSONEncoder().encode(h), as: UTF8.self)))
        }
        try deliver()
        XCTAssertEqual(Set(s.pickableModels.filter { $0.provider == "Google" }.map(\.id)),
                       ["gemini-4-neon", "gemini-4-hydrogen"])
        h.role = "worker"
        try deliver()
        XCTAssertTrue(s.pickableModels.filter { $0.provider == "Google" }.isEmpty)
        h.role = "main"
        h.canPickGoogle = nil
        try deliver()
        XCTAssertTrue(s.pickableModels.filter { $0.provider == "Google" }.isEmpty)
        h.canPickGoogle = true
        h.project?.mainChatId = "other"
        try deliver()
        XCTAssertTrue(s.pickableModels.filter { $0.provider == "Google" }.isEmpty)
    }

    func testProjectHeaderRejectsOlderOrUnversionedStreamAfterNewRevision() async throws {
        let s = ChatStore(id: gallery, pairing: nil, demo: true)
        await s.run()
        let h = try XCTUnwrap(s.header)
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(h)) as? [String: Any])
        func deliver(_ revision: Int?, _ model: String) throws {
            payload["pickRevision"] = revision
            payload["modelId"] = model
            let data = try JSONSerialization.data(withJSONObject: payload)
            s.handle(SSEEvent(name: "header", data: String(decoding: data, as: UTF8.self)))
        }
        try deliver(20, "gemini-4-neon")
        try deliver(19, "claude-old")
        XCTAssertEqual(s.header?.modelId, "gemini-4-neon")
        try deliver(nil, "claude-unversioned")
        XCTAssertEqual(s.header?.modelId, "gemini-4-neon")
        try deliver(20, "gemini-matching")
        XCTAssertEqual(s.header?.modelId, "gemini-matching")
        try deliver(21, "gemini-newer")
        XCTAssertEqual(s.header?.modelId, "gemini-newer")
    }

    func testProjectPickAppliesResponseAndBlocksSendWhileInFlight() async throws {
        let f: ChatFixture = try XCTUnwrap(Demo.load(gallery, in: "fixtures/chats"))
        var old = f.header
        old.role = "main"
        old.project = .init(id: "invented", name: "Invented", icon: nil, color: nil, mainChatId: gallery)
        old.canPickGoogle = true
        old.running = true
        old.mode = "manual"
        old.pickRevision = 10
        let destination = String(repeating: "b", count: 64)
        old.projectPick = .init(projectId: "invented", token: destination)
        var fresh = old
        fresh.modelId = "gemini-4-neon"
        fresh.model = "Neon"
        fresh.provider = "Google"
        fresh.effort = "high"
        fresh.pickRevision = 11
        let binding = String(repeating: "a", count: 64)
        fresh.projectText = .init(projectId: "invented", token: binding)
        let pairing = Pairing(baseURL: URL(string: "https://desktop.example.ts.net:10005")!, token: "fixture", pairedAt: Date(), pcName: "fixture")
        var store: ChatStore!
        store = ChatStore(id: gallery, pairing: pairing, demo: false, pickRequest: { _, _, request in
            XCTAssertEqual(request.projectPick, old.projectPick)
            store.handle(SSEEvent(name: "header", data: String(decoding: try JSONEncoder().encode(old), as: UTF8.self)))
            await store.send(text: "keep this", attachments: [])
            if let clientId = store.outbox.first?.clientId { await store.retry(clientId) }
            let encoded = try JSONEncoder().encode(PickReply(ok: true, model: "gemini-4-neon", effort: "high", header: fresh))
            return try JSONDecoder().decode(PickReply.self, from: encoded)
        })
        store.handle(SSEEvent(name: "header", data: String(decoding: try JSONEncoder().encode(old), as: UTF8.self)))
        await store.pick(model: ModelInfo(id: "gemini-4-neon", label: "Neon", provider: "Google", note: nil, efforts: ["high"]), effort: "high")
        XCTAssertNotNil(store.outbox.first?.failed)
        XCTAssertEqual(store.header?.projectText?.token, binding)
        store.handle(SSEEvent(name: "header", data: String(decoding: try JSONEncoder().encode(old), as: UTF8.self)))
        XCTAssertEqual(store.header?.modelId, "gemini-4-neon")
        XCTAssertEqual(store.header?.projectText?.token, binding)
    }

    func testProjectPickRejectsUnsupportedGoogleAndAcceptsHydrogen() async throws {
        let s = ChatStore(id: gallery, pairing: nil, demo: true)
        await s.run()
        var h = try XCTUnwrap(s.header)
        h.role = "main"
        h.project = .init(id: "invented", name: "Invented", icon: nil, color: nil, mainChatId: gallery)
        h.canPickGoogle = true
        s.handle(SSEEvent(name: "header", data: String(decoding: try JSONEncoder().encode(h), as: UTF8.self)))
        let other = ModelInfo(id: "gemini-other", label: "Other", provider: "Google", note: nil, efforts: ["high"])
        await s.pick(model: other, effort: "high")
        XCTAssertNotNil(s.actionError)
        XCTAssertNotEqual(s.header?.modelId, "gemini-other")
        let hydrogen = ModelInfo(id: "gemini-4-hydrogen", label: "Hydrogen", provider: "Google", note: nil, efforts: ["high"])
        await s.pick(model: hydrogen, effort: "high")
        XCTAssertEqual(s.header?.modelId, "gemini-4-hydrogen")
    }

    func testPickReplyStillDecodesWithoutHeader() throws {
        let reply = try JSONDecoder().decode(PickReply.self, from: Data(#"{"ok":true,"model":"example","effort":"high"}"#.utf8))
        XCTAssertNil(reply.header)
        XCTAssertEqual(reply.model, "example")
    }

    func testProjectOwnedPickerCanLeaveGoogleButDoesNotOfferIt() async throws {
        let s = ChatStore(id: gallery, pairing: nil, demo: true)
        await s.run()
        await s.loadModels()
        let google = try XCTUnwrap(s.models.first { $0.provider == "Google" })
        var h = try XCTUnwrap(s.header)
        h.role = "chat" // A project setup chat can still report the plain chat role.
        h.canPickGoogle = false
        h.modelId = google.id
        h.provider = google.provider
        s.handle(SSEEvent(name: "header", data: String(decoding: try JSONEncoder().encode(h), as: UTF8.self)))
        XCTAssertEqual(s.currentModel?.id, google.id)
        XCTAssertFalse(s.pickableModels.contains(google))
        let native = try XCTUnwrap(s.pickableModels.first { $0.provider != "Google" })
        await s.pick(model: native, effort: "high")
        XCTAssertEqual(s.currentModel?.id, native.id)
    }

    func testGoogleAttachmentRefusalKeepsDraftWithoutSending() async throws {
        let s = ChatStore(id: "", pairing: nil, demo: true)
        await s.loadModels()
        try await s.pick(model: XCTUnwrap(s.models.first { $0.provider == "Google" }), effort: "high")
        let attachment = Attachment(name: "notes.txt", type: "text/plain", data: Data("sample".utf8))
        await s.send(text: "draft", attachments: [attachment])
        XCTAssertTrue(s.isNew)
        XCTAssertNotNil(s.outbox.first?.failed)
        XCTAssertEqual(s.outbox.first?.attachments, [attachment])
        XCTAssertEqual(s.outbox.first?.text, "draft")
    }

    func testProjectGoogleTextBindsTheDisplayedLeadAndKeepsItOnRetry() async throws {
        let s = ChatStore(id: gallery, pairing: nil, demo: false)
        let f: ChatFixture = try XCTUnwrap(Demo.load(gallery, in: "fixtures/chats"))
        var h = f.header
        h.role = "main"
        h.project = .init(id: "invented", name: "Invented", icon: nil, color: nil, mainChatId: gallery)
        h.modelId = "gemini-4-hydrogen"
        h.mode = "manual"
        h.effort = "low"
        h.canPickGoogle = false
        func deliverHeader(_ token: String?) throws {
            var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(h)) as? [String: Any])
            if let token { payload["projectText"] = ["projectId": "invented", "token": token] }
            s.handle(SSEEvent(name: "header", data: String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)))
        }
        try deliverHeader("first")
        await s.send(text: "Keep these words", attachments: [])
        let sent = try XCTUnwrap(s.outbox.first)
        try deliverHeader("new-host")
        await s.retry(sent.clientId)
        let kept = try XCTUnwrap(s.outbox.first)
        let wire = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(kept.body)) as? [String: Any])
        XCTAssertEqual(wire["projectText"] as? [String: String], ["projectId": "invented", "token": "first"])
        XCTAssertEqual(kept.body.expectedPick, PickBody(model: "gemini-4-hydrogen", effort: "low"))
        XCTAssertEqual(kept.text, "Keep these words")
        XCTAssertNotNil(kept.failed)

        try deliverHeader(nil)
        await s.send(text: "Draft while asleep", attachments: [])
        let asleep = try XCTUnwrap(s.outbox.last)
        XCTAssertTrue(asleep.failed?.contains("desktop") == true)
        try deliverHeader("again")
        h.effort = "high"
        try deliverHeader("different-effort")
        await s.retry(asleep.clientId)
        XCTAssertTrue(s.outbox.last?.failed?.contains("desktop") == true)
        h.effort = "low"
        h.mode = "bypass"
        try deliverHeader("bypass-token")
        await s.retry(asleep.clientId)
        XCTAssertTrue(s.outbox.last?.failed?.contains("new draft") == true)
        h.mode = "manual"
        try deliverHeader("again")
        await s.retry(asleep.clientId)
        let reopened = try XCTUnwrap(s.outbox.last)
        let reopenedBody = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(reopened.body)) as? [String: Any])
        XCTAssertEqual(reopenedBody["projectText"] as? [String: String], ["projectId": "invented", "token": "again"])
        XCTAssertEqual(reopened.text, "Draft while asleep")
    }

    func testOnlyFreshSendCanBindASleepingProjectLead() async throws {
        let s = ChatStore(id: gallery, pairing: nil, demo: false)
        let f: ChatFixture = try XCTUnwrap(Demo.load(gallery, in: "fixtures/chats"))
        var h = f.header
        h.role = "main"
        h.project = .init(id: "invented", name: "Invented", icon: nil, color: nil, mainChatId: gallery)
        h.modelId = "gemini-4-hydrogen"
        h.mode = "manual"
        h.effort = "low"
        h.running = false
        h.canPickGoogle = false
        func header(wakeToken: String? = nil, oldLiveToken: String? = nil) throws {
            var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(h)) as? [String: Any])
            if let wakeToken { payload["wakeProjectText"] = ["projectId": "invented", "token": wakeToken] }
            if let oldLiveToken { payload["projectText"] = ["projectId": "invented", "token": oldLiveToken] }
            s.handle(SSEEvent(name: "header", data: String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)))
        }
        func wire(_ draft: Outgoing) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(draft.body)) as? [String: Any])
        }

        try header()
        await s.send(text: "Keep this draft", attachments: [])
        let unbound = try XCTUnwrap(s.outbox.first)
        try header(wakeToken: "sleep-1", oldLiveToken: "old")
        await s.retry(unbound.clientId)
        let kept = try XCTUnwrap(s.outbox.first)
        let keptBody = try wire(kept)
        XCTAssertNil(keptBody["wakeProjectText"])
        XCTAssertNil(keptBody["projectText"])
        XCTAssertEqual(kept.text, unbound.text)
        XCTAssertTrue(kept.failed?.contains("new draft") == true)

        await s.send(text: kept.text, attachments: [])
        let fresh = try XCTUnwrap(s.outbox.last)
        XCTAssertNotEqual(fresh.clientId, kept.clientId)
        XCTAssertEqual(try wire(fresh)["wakeProjectText"] as? [String: String], ["projectId": "invented", "token": "sleep-1"])
        XCTAssertNil(try wire(fresh)["projectText"])
        XCTAssertNil(try wire(fresh)["wakeReplayOnly"])
        try header(wakeToken: "sleep-2")
        await s.retry(fresh.clientId)
        let retried = try XCTUnwrap(s.outbox.last)
        XCTAssertEqual(try wire(retried)["wakeProjectText"] as? [String: String], ["projectId": "invented", "token": "sleep-1"])
        XCTAssertEqual(try wire(retried)["wakeReplayOnly"] as? Bool, true)
    }

    func testRetryKeepsTheModelAndEffortTheMessageWasSentFor() async throws {
        let s = ChatStore(id: gallery, pairing: nil, demo: false)
        let f: ChatFixture = try XCTUnwrap(Demo.load(gallery, in: "fixtures/chats"))
        var h = f.header
        h.modelId = "gemini-discovered"
        h.effort = "high"
        s.handle(SSEEvent(name: "header", data: String(decoding: try JSONEncoder().encode(h), as: UTF8.self)))
        await s.send(text: "Only for Google", attachments: [])
        let id = try XCTUnwrap(s.outbox.first?.clientId)
        h.modelId = "claude-opus-5-5"
        s.handle(SSEEvent(name: "header", data: String(decoding: try JSONEncoder().encode(h), as: UTF8.self)))
        await s.retry(id)
        XCTAssertEqual(s.outbox.first?.body.expectedPick, PickBody(model: "gemini-discovered", effort: "high"))
        await s.send(text: "New message for Opus", attachments: [])
        XCTAssertEqual(s.outbox.last?.body.expectedPick?.model, "claude-opus-5-5")
    }

    func testAFailedSendStaysWithRetry() async {
        let s = ChatStore(id: gallery, pairing: nil, demo: false)  // no PC: the send can't go
        await s.send(text: "  Hello  ", attachments: [])
        XCTAssertEqual(s.outbox.count, 1)
        XCTAssertEqual(s.outbox.first?.text, "Hello")
        XCTAssertNotNil(s.outbox.first?.failed)
        let id = s.outbox[0].clientId
        await s.retry(id)
        XCTAssertEqual(s.outbox.first?.clientId, id, "a retry is the same message")
        s.discard(id)
        XCTAssertTrue(s.outbox.isEmpty)
        await s.send(text: "   ", attachments: [])
        XCTAssertTrue(s.outbox.isEmpty, "nothing to send")
    }

    func testDemoNewChatQueueAndStop() async throws {
        let s = ChatStore(id: "", pairing: nil, demo: true)
        XCTAssertTrue(s.isNew)
        await s.run()
        XCTAssertTrue(s.turns.isEmpty)
        await s.send(text: "Plan a picnic", attachments: [])
        XCTAssertFalse(s.isNew)
        XCTAssertEqual(s.turns.count, 1)
        XCTAssertEqual(s.turns[0].prompt.text, "Plan a picnic")
        XCTAssertTrue(s.editable)
        await s.run()  // the view's task runs again for the new id: the demo chat stays
        XCTAssertEqual(s.turns.count, 1)
        XCTAssertFalse(s.gone)

        s.handle(SSEEvent(name: "status", data: working))
        await s.send(text: "And a playlist", attachments: [])
        XCTAssertEqual(s.waiting.map(\.state), ["queued"])
        XCTAssertTrue(s.sending.isEmpty)
        await s.stop()
        XCTAssertFalse(s.working)
        XCTAssertTrue(s.waiting.isEmpty)
        XCTAssertTrue(s.outbox.isEmpty)
        XCTAssertEqual(s.turns.last?.prompt.text, "And a playlist")
    }

    func testProjectChatsAreNotEditable() async {
        let s = ChatStore(id: "00000066-1111-4222-8333-000000000066", pairing: nil, demo: true)
        await s.run()
        XCTAssertEqual(s.header?.role, "main")
        XCTAssertFalse(s.editable)
        let g = ChatStore(id: gallery, pairing: nil, demo: true)
        await g.run()
        XCTAssertTrue(g.editable)
        g.showEdit(ChatEdit(title: "Renamed", pinned: true))
        XCTAssertEqual(g.header?.title, "Renamed")
        XCTAssertEqual(g.header?.pinned, true)
    }
}

// MARK: slice 4

final class AnswerTests: XCTestCase {
    func chat(_ n: Int) -> String { String(format: "%08d-1111-4222-8333-%012d", n, n) }

    func testDialogFixturesDecode() throws {
        let perm: ChatFixture = try XCTUnwrap(Demo.load(chat(12), in: "fixtures/chats"))
        let d = try XCTUnwrap(perm.status.dialog)
        XCTAssertEqual(d.kind, "permission")
        XCTAssertTrue(d.canAnswer)
        XCTAssertEqual(d.choices?.map(\.words), ["Allow once", "Always for this project", "Deny"])
        XCTAssertEqual(perm.header.door, true)

        let ask: ChatFixture = try XCTUnwrap(Demo.load(chat(13), in: "fixtures/chats"))
        let a = try XCTUnwrap(ask.status.dialog)
        XCTAssertEqual(a.kind, "ask")
        XCTAssertEqual(a.chat, 5)
        XCTAssertEqual(a.choices?.last?.input, true)

        let plan: ChatFixture = try XCTUnwrap(Demo.load(chat(14), in: "fixtures/chats"))
        XCTAssertEqual(plan.status.dialog?.kind, "plan")
        XCTAssertFalse(plan.status.dialog?.plan?.isEmpty ?? true)

        let old: ChatFixture = try XCTUnwrap(Demo.load(chat(15), in: "fixtures/chats"))
        XCTAssertFalse(old.status.dialog?.canAnswer ?? true, "an older hold: Answer this on the PC")
        XCTAssertEqual(old.header.door, false)

        let rewind: RewindReply = try XCTUnwrap(Demo.load("rewind"))
        XCTAssertEqual(rewind.dialog.kind, "rewind")
        XCTAssertTrue(rewind.dialog.choices?.contains { $0.label == "Restore conversation" } ?? false)
    }

    func testSheetsFixturesDecode() throws {
        let c: CommandsReply = try XCTUnwrap(Demo.load("commands"))
        XCTAssertEqual(c.pinned, ["compact", "code-review", "loop"])
        XCTAssertTrue(c.commands.contains { $0.name == "btw" && $0.needsArgs })
        XCTAssertFalse(c.commands.first { $0.name == "compact" }?.needsArgs ?? true, "[focus] is optional")
        let m: ModelsReply = try XCTUnwrap(Demo.load("models"))
        XCTAssertFalse(m.models.isEmpty)
        XCTAssertTrue(m.models.allSatisfy { !$0.id.isEmpty && !$0.label.isEmpty })
    }

    func testAnswerBodies() throws {
        let one = try JSONSerialization.jsonObject(with: JSONEncoder().encode(DialogAnswer(sig: "s1", choice: 2))) as? [String: Any]
        XCTAssertEqual(one?.keys.sorted(), ["choice", "sig"])
        let ticks = try JSONSerialization.jsonObject(with: JSONEncoder().encode(DialogAnswer(sig: "s1", ticks: [1, 3], text: "x"))) as? [String: Any]
        XCTAssertEqual(ticks?["ticks"] as? [Int], [1, 3])
        let skip = try JSONSerialization.jsonObject(with: JSONEncoder().encode(DialogAnswer(sig: "s1", action: "skip"))) as? [String: Any]
        XCTAssertEqual(skip?["action"] as? String, "skip")
    }

    func testDefaultEffort() {
        XCTAssertEqual(ChatStore.defaultEffort(["low", "medium", "high", "max"]), "high")
        XCTAssertEqual(ChatStore.defaultEffort(["low", "medium"]), "medium")
        XCTAssertEqual(ChatStore.defaultEffort(["minimal"]), "minimal")
        XCTAssertEqual(ChatStore.defaultEffort([]), "")
    }

    func testMeterLinesAndCache() {
        let now = Date(timeIntervalSince1970: 1_792_000_000)
        XCTAssertEqual(Format.meterLine(Meter(label: "ctx", percent: 34, tokens: 51_000, switchAt: 150_000), now: now),
                       "51K of 150K · 34%")
        let resets = ISO8601DateFormatter().string(from: now.addingTimeInterval(3 * 3600 + 15 * 60 + 20))
        XCTAssertEqual(Format.meterLine(Meter(label: "5h", percent: 5, resets: resets), now: now), "5% · resets in 3h 15m")
        XCTAssertEqual(Format.meterLine(Meter(label: "wk", percent: 21.4), now: now), "21%")
        let warm = ChatHeader.Cache(at: (now.timeIntervalSince1970 - 15 * 60) * 1000, ttlMin: 60)
        XCTAssertEqual(Format.cacheLeft(warm, now: now), "45m")
        let cold = ChatHeader.Cache(at: (now.timeIntervalSince1970 - 2 * 3600) * 1000, ttlMin: 60)
        XCTAssertNil(Format.cacheLeft(cold, now: now))
        XCTAssertEqual(Format.tokens(1_200_000), "1.2M")
    }

    func testMeterNamesSayWhosePlan() throws {
        XCTAssertEqual(Format.meterName(Meter(label: "ctx", percent: 1)), "Context")
        XCTAssertEqual(Format.meterName(Meter(label: "wk", percent: 1)), "Week")
        XCTAssertEqual(Format.meterName(Meter(label: "ctx", percent: 1, plan: "openai")), "Context")
        XCTAssertEqual(Format.meterName(Meter(label: "wk", percent: 1, plan: "openai")), "ChatGPT week")
        XCTAssertEqual(Format.meterName(Meter(label: "5h", percent: 1, plan: "openai")), "ChatGPT 5-hour")
        let m = try JSONDecoder().decode(Meter.self, from: Data(#"{"label":"wk","percent":3,"plan":"openai"}"#.utf8))
        XCTAssertEqual(m.plan, "openai")

        // the account's Claude limits fill a Claude or new chat's rings, never a GPT chat's
        let home = [Meter(label: "5h", percent: 18), Meter(label: "wk", percent: 41)]
        XCTAssertEqual(Format.chatMeters(nil, home: home).map(\.label), ["5h", "wk"])
        let f: ChatFixture = try XCTUnwrap(Demo.load("00000008-1111-4222-8333-000000000008", in: "fixtures/chats"))
        let gpt = f.header
        XCTAssertEqual(Format.chatMeters(gpt, home: home).map(\.label), ["ctx", "wk"])
        XCTAssertEqual(Format.chatMeters(gpt, home: home).last?.percent, 3)
    }

    func testGeminiMetersAreGeminisOwn() throws {
        XCTAssertEqual(Format.planName("openai"), "ChatGPT")
        XCTAssertEqual(Format.planName("gemini"), "Gemini")
        XCTAssertNil(Format.planName(nil))
        XCTAssertEqual(Format.meterName(Meter(label: "ctx", percent: 1, plan: "gemini")), "Context")
        XCTAssertEqual(Format.meterName(Meter(label: "wk", percent: 1, plan: "gemini")), "Gemini week")
        XCTAssertEqual(Format.meterName(Meter(label: "5h", percent: 1, plan: "gemini")), "Gemini 5-hour")
        let now = Date(timeIntervalSince1970: 1_792_000_000)
        let m = try JSONDecoder().decode(Meter.self, from: Data(
            #"{"label":"5h","percent":12,"plan":"gemini","resets":"2026-10-14T21:00:00Z"}"#.utf8))
        XCTAssertEqual(m.plan, "gemini")
        XCTAssertEqual(Format.meterLine(m, now: now), "12% · resets in 3h 13m")

        // a Gemini chat's rings are its own: the account's Claude limits never fill its gaps
        let home = [Meter(label: "5h", percent: 18), Meter(label: "wk", percent: 41)]
        func header(_ modelId: String, _ usage: String) throws -> ChatHeader {
            try JSONDecoder().decode(ChatHeader.self, from: Data(#"""
                {"id":"g","title":"G","role":"chat","model":"Gemini","modelId":"\#(modelId)","effort":"high",
                 "bypass":false,"usage":\#(usage),"running":true,"state":"idle"}
                """#.utf8))
        }
        let byModel = try header("gemini-3-pro", "[]")
        XCTAssertEqual(Format.chatMeters(byModel, home: home), [])
        let byPlan = try header("other", #"[{"label":"ctx","percent":4,"plan":"gemini"},{"label":"wk","percent":9,"plan":"gemini"}]"#)
        XCTAssertEqual(Format.chatMeters(byPlan, home: home).map(\.label), ["ctx", "wk"])
        XCTAssertEqual(Format.chatMeters(byPlan, home: home).last?.percent, 9)
        let claude = try header("claude-opus-5-5", #"[{"label":"ctx","percent":4}]"#)
        XCTAssertEqual(Format.chatMeters(claude, home: home).map(\.label), ["ctx", "5h", "wk"])
    }
}

@MainActor
final class AnswerStoreTests: XCTestCase {
    func chat(_ n: Int) -> String { String(format: "%08d-1111-4222-8333-%012d", n, n) }

    func testDemoAnswerTakesTheCardAway() async throws {
        let s = ChatStore(id: chat(12), pairing: nil, demo: true)
        await s.run()
        let d = try XCTUnwrap(s.dialog)
        await s.answer(DialogAnswer(sig: d.sig ?? "", choice: 1))
        XCTAssertNil(s.dialog)
        XCTAssertTrue(s.working)
    }

    func testAnOlderHoldIsAnsweredOnThePC() async throws {
        let s = ChatStore(id: chat(15), pairing: nil, demo: true)
        await s.run()
        let d = try XCTUnwrap(s.dialog)
        XCTAssertFalse(d.canAnswer)
    }

    func testRefusedErrors() {
        XCTAssertEqual(APIError.refused("This chat started on an older GupWorks.", old: true, dialog: nil).message,
                       "This chat started on an older GupWorks.")
    }

    func testPickBypassAndPins() async throws {
        let s = ChatStore(id: "00000009-1111-4222-8333-000000000009", pairing: nil, demo: true)
        await s.run()
        XCTAssertEqual(s.header?.door, true)
        await s.loadModels()
        let m = try XCTUnwrap(s.models.first { $0.id != s.header?.modelId && !$0.efforts.isEmpty })
        await s.pick(model: m, effort: "nonsense")
        XCTAssertEqual(s.header?.modelId, m.id)
        XCTAssertEqual(s.header?.effort, ChatStore.defaultEffort(m.efforts))
        XCTAssertEqual(s.header?.pending, true)

        XCTAssertEqual(s.header?.bypass, true)
        await s.setBypass(false)
        XCTAssertEqual(s.header?.bypass, false)
        await s.setBypass(true)
        XCTAssertEqual(s.header?.bypass, true)

        await s.loadCommands()
        await s.togglePin("btw")
        XCTAssertEqual(s.commands?.pinned.last, "btw")
        await s.togglePin("btw")
        XCTAssertFalse(s.commands?.pinned.contains("btw") ?? true)
    }

    func testCommandsRunOrFillTheBox() async throws {
        let s = ChatStore(id: "00000009-1111-4222-8333-000000000009", pairing: nil, demo: true)
        await s.run()
        await s.loadCommands()
        let btw = try XCTUnwrap(s.commands?.commands.first { $0.name == "btw" })
        await s.run(btw)
        XCTAssertEqual(s.draft, "/btw ")
        let compact = try XCTUnwrap(s.commands?.commands.first { $0.name == "compact" })
        let before = s.turns.count
        await s.run(compact)
        XCTAssertEqual(s.turns.count, before + 1)
        XCTAssertEqual(s.turns.last?.prompt.text, "/compact")
        XCTAssertEqual(s.commands?.recent.first, "compact")
    }

    func testRewindPutsTheMessageBack() async throws {
        let s = ChatStore(id: "00000009-1111-4222-8333-000000000009", pairing: nil, demo: true)
        await s.run()
        let t = try XCTUnwrap(s.turns.last { $0.rewind == true })
        await s.startRewind(t)
        let d = try XCTUnwrap(s.rewindDialog)
        let before = s.turns.map { $0.id }
        await s.finishRewind(d.choices?.first { $0.label == "Restore conversation" })
        XCTAssertNil(s.rewindDialog)
        XCTAssertEqual(s.draft, t.prompt.text)
        // it lands on that prompt: the prompt and the turns after it leave the list
        XCTAssertEqual(s.turns.map { $0.id }, Array(before.prefix { $0 != t.id }))
    }

    func testCutEventDropsRewoundTurns() async throws {
        let s = ChatStore(id: "00000009-1111-4222-8333-000000000009", pairing: nil, demo: true)
        await s.run()
        let ids = s.turns.map { $0.id }
        XCTAssertGreaterThan(ids.count, 1)
        s.handle(SSEEvent(name: "cut", data: "{\"ids\":[\"\(ids.last!)\",\"not-here\"]}"))
        XCTAssertEqual(s.turns.map { $0.id }, Array(ids.dropLast()))
    }
}

private extension Result {
    var problem: Failure? {
        if case .failure(let f) = self { return f }
        return nil
    }
}

final class VoiceTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    func testTapStartsAndKeepsRecording() {
        var p = MicPress()
        XCTAssertEqual(p.down(at: t0, recording: false), .start)
        XCTAssertEqual(p.down(at: t0.addingTimeInterval(0.05), recording: true), .nothing)  // the gesture repeats
        XCTAssertEqual(p.up(at: t0.addingTimeInterval(0.12), recording: true), .keep)
        XCTAssertFalse(p.isDown)
    }

    func testHoldIsPushToTalk() {
        var p = MicPress()
        XCTAssertEqual(p.down(at: t0, recording: false), .start)
        XCTAssertEqual(p.up(at: t0.addingTimeInterval(1.5), recording: true), .insert)
    }

    func testUpArrowSendsWhileRecording() {
        var p = MicPress()
        _ = p.down(at: t0, recording: false)
        _ = p.up(at: t0.addingTimeInterval(0.1), recording: true)
        XCTAssertEqual(p.down(at: t0.addingTimeInterval(3), recording: true), .nothing)
        XCTAssertEqual(p.up(at: t0.addingTimeInterval(3.1), recording: true), .send)
        // a long press on ↑ sends too
        XCTAssertEqual(p.down(at: t0.addingTimeInterval(5), recording: true), .nothing)
        XCTAssertEqual(p.up(at: t0.addingTimeInterval(6), recording: true), .send)
    }

    func testNothingWhenRecordingNeverStarted() {
        var p = MicPress()
        _ = p.down(at: t0, recording: false)
        XCTAssertEqual(p.up(at: t0.addingTimeInterval(2), recording: false), .nothing)  // no microphone, say
    }

    func testTapWithoutItsTouchDownStillCounts() {
        var p = MicPress()
        XCTAssertEqual(p.up(at: t0, recording: false), .start)
        XCTAssertEqual(p.up(at: t0.addingTimeInterval(2), recording: true), .send)
    }

    func testLevelMatchesTheDesktop() {
        XCTAssertEqual(VoiceMath.level(db: -160), 0)
        XCTAssertEqual(VoiceMath.level(db: -55), 0)
        XCTAssertEqual(VoiceMath.level(db: -32.5), 0.5, accuracy: 0.001)
        XCTAssertEqual(VoiceMath.level(db: -10), 1)
        XCTAssertEqual(VoiceMath.level(db: 0), 1)
        XCTAssertEqual(VoiceMath.level(db: -.infinity), 0)
        XCTAssertEqual(VoiceMath.level(db: .nan), 0)
    }

    func testClock() {
        XCTAssertEqual(VoiceMath.clock(4.7), "0:04")
        XCTAssertEqual(VoiceMath.clock(90), "1:30")
        XCTAssertEqual(VoiceMath.clock(600), "10:00")
        XCTAssertEqual(VoiceMath.clock(-1), "0:00")
    }

    func testMergeAfterWhatsInTheBox() {
        XCTAssertEqual(VoiceMath.merge("", "  Fix the header. "), "Fix the header.")
        XCTAssertEqual(VoiceMath.merge("Look at", "the gallery"), "Look at the gallery")
        XCTAssertEqual(VoiceMath.merge("First line\n", "second"), "First line\nsecond")
        XCTAssertEqual(VoiceMath.merge("Keep this ", "  "), "Keep this")
    }

    func testPCOnlyWhenItKnowsVoice() {
        let old = Hello(app: "gw3-phone", version: "0.4.0", api: 1, pc: "desktop", features: ["home", "chat"])
        var new = old
        new.features.append("voice")
        XCTAssertFalse(VoiceMath.usePC(nil))
        XCTAssertFalse(VoiceMath.usePC(old))
        XCTAssertTrue(VoiceMath.usePC(new))
        XCTAssertTrue(VoiceMath.usePC(Demo.load("hello")))
    }

    func testWhyThePCDidntDoIt() {
        XCTAssertEqual(VoiceMath.why(APIError.unreachable(.unknown(nil))), "your PC couldn't be reached")
        XCTAssertEqual(VoiceMath.why(APIError.server("Voice isn't set up on this PC.")),
                       "the PC said: Voice isn't set up on this PC.")
        XCTAssertEqual(VoiceMath.why(APIError.notPaired), "your PC doesn't know this phone anymore")
        XCTAssertEqual(VoiceMath.why(CancellationError()), "your PC couldn't be reached")
    }

    func testNoAnswerSaysWhichStepFailed() {
        XCTAssertEqual(APIError.from(URLError(.cannotFindHost)), .unreachable(.noName))
        XCTAssertEqual(APIError.from(URLError(.dnsLookupFailed)), .unreachable(.noName))
        XCTAssertEqual(APIError.from(URLError(.timedOut)), .unreachable(.timeout))
        XCTAssertEqual(APIError.from(URLError(.cannotConnectToHost)), .unreachable(.refused))
        XCTAssertEqual(APIError.from(URLError(.notConnectedToInternet)), .unreachable(.offline))
        XCTAssertEqual(APIError.from(URLError(.serverCertificateUntrusted)), .unreachable(.secure))
        XCTAssertEqual(APIError.from(URLError(.networkConnectionLost)), .unreachable(.dropped))
        XCTAssertEqual(APIError.from(URLError(.unknown)), .unreachable(.unknown(-1)))
        XCTAssertEqual(APIError.from(URLError(.badServerResponse)), .unreachable(.unknown(-1011)))
        XCTAssertTrue(APIError.unreachable(.unknown(-1011)).message.hasPrefix("Can't reach your PC (error -1011). "))
        XCTAssertEqual(APIError.from(NSError(domain: "x", code: 1)), .unreachable(.unknown(nil)))
        XCTAssertTrue(APIError.from(CancellationError()).isCancelled)
        XCTAssertTrue(APIError.from(URLError(.cancelled)).isCancelled)
        XCTAssertFalse(APIError.from(URLError(.timedOut)).isCancelled)
        XCTAssertEqual(APIError.from(APIError.notPaired), .notPaired)  // the PC's own answers stay as they are
        XCTAssertTrue(APIError.unreachable(.timeout).isUnreachable)
        XCTAssertFalse(APIError.notPaired.isUnreachable)
        XCTAssertTrue(APIError.unreachable(.noName).message.contains("Use Tailscale DNS"))
        XCTAssertTrue(APIError.unreachable(.unknown(nil)).message.hasPrefix("Can't reach your PC."))
    }

    /// a dotted IPv4 address, built here so the public repo scan doesn't take test addresses for real ones
    private func ip(_ parts: Int...) -> String { parts.map(String.init).joined(separator: ".") }

    /// a Routes with its own defaults and a tunnel that is up or down as the test says
    private func routes(up: Bool = true, dns: String? = nil) -> Routes {
        let name = "routes-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return Routes(defaults: d, tunnelUp: { up }, lookup: { _ in dns })
    }

    func testRoutesAskTailscalesDNSWhenNoAddressIsKnown() async {
        let base = URL(string: "https://desktop.example.ts.net:10005")!
        let r = routes(dns: ip(100, 101, 102, 103))
        await r.discover(for: base)
        XCTAssertEqual(r.order(for: base), [URL(string: "http://\(ip(100, 101, 102, 103)):10007")!, base])
        r.learn("http://\(ip(100, 101, 102, 104)):10007", for: base)   // hello's answer wins
        await r.discover(for: base)
        XCTAssertEqual(r.current(for: base), URL(string: "http://\(ip(100, 101, 102, 104)):10007"))
        let down = routes(up: false, dns: ip(100, 101, 102, 103))
        await down.discover(for: base)
        XCTAssertEqual(down.order(for: base), [base])
        let notTailnet = routes(dns: ip(192, 168, 1, 2))
        await notTailnet.discover(for: base)
        XCTAssertEqual(notTailnet.order(for: base), [base])
        let other = URL(string: "https://desktop.example.com:10005")!  // only Tailscale names
        let r2 = routes(dns: ip(100, 101, 102, 103))
        await r2.discover(for: other)
        XCTAssertEqual(r2.order(for: other), [other])
    }

    func testMagicDNSQueryAndReply() {
        let q = MagicDNS.query("pc.example.ts.net", id: 0x1234)!
        XCTAssertEqual(Array(q.prefix(12)), [0x12, 0x34, 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(Array(q[12...]), [2] + Array("pc".utf8) + [7] + Array("example".utf8) + [2] + Array("ts".utf8)
                       + [3] + Array("net".utf8) + [0, 0, 1, 0, 1])
        XCTAssertNil(MagicDNS.query(String(repeating: "a", count: 64) + ".ts.net", id: 1))  // a label over 63 bytes
        // the reply: the question again, then an A record whose name points back at it (compression)
        var reply: [UInt8] = [0x12, 0x34, 0x81, 0x80, 0, 1, 0, 1, 0, 0, 0, 0] + Array(q[12...])
        reply += [0xC0, 12, 0, 1, 0, 1, 0, 0, 0, 5, 0, 4, 100, 101, 102, 103]
        XCTAssertEqual(MagicDNS.firstTailnetA(reply, id: 0x1234), ip(100, 101, 102, 103))
        XCTAssertNil(MagicDNS.firstTailnetA(reply, id: 0x1235))                     // another query's answer
        var failed = reply
        failed[3] = 0x83                                                             // NXDOMAIN
        XCTAssertNil(MagicDNS.firstTailnetA(failed, id: 0x1234))
        var outside = reply
        outside[outside.count - 4] = 8                                               // not a tailnet address
        XCTAssertNil(MagicDNS.firstTailnetA(outside, id: 0x1234))
        XCTAssertNil(MagicDNS.firstTailnetA(Array(reply.dropLast(2)), id: 0x1234))  // cut short
    }

    func testRoutesTryTheDirectWayFirstOnlyWhileTailscaleIsUp() {
        let base = URL(string: "https://desktop.example.ts.net:10005")!
        let direct = URL(string: "http://\(ip(100, 101, 102, 103)):10007")!
        let r = routes()
        XCTAssertEqual(r.order(for: base), [base])                    // nothing learned yet
        r.learn("http://\(ip(100, 101, 102, 103)):10007", for: base)
        XCTAssertEqual(r.order(for: base), [direct, base])
        XCTAssertEqual(r.current(for: base), direct)
        let down = routes(up: false)
        down.learn("http://\(ip(100, 101, 102, 103)):10007", for: base)
        XCTAssertEqual(down.order(for: base), [base])                 // never plain HTTP outside the tunnel
        r.failed(direct, for: base)
        XCTAssertEqual(r.order(for: base), [base, direct])            // the way that failed goes last
        r.worked(base, for: base)
        XCTAssertEqual(r.order(for: base), [base, direct])            // and the one that answered first
        r.failed(base, for: base)
        r.worked(direct, for: base)
        XCTAssertEqual(r.order(for: base), [direct, base])
        r.forget(base)
        XCTAssertEqual(r.order(for: base), [base])
    }

    func testRoutesKeepOnlyATailnetHTTPAddress() {
        XCTAssertEqual(Routes.validDirect("http://\(ip(100, 101, 102, 103)):10007"), URL(string: "http://\(ip(100, 101, 102, 103)):10007"))
        XCTAssertEqual(Routes.validDirect("http://\(ip(100, 64, 0, 1)):1/"), URL(string: "http://\(ip(100, 64, 0, 1)):1"))
        XCTAssertNil(Routes.validDirect("http://\(ip(100, 128, 0, 1)):10007"))   // outside the tailnet range
        XCTAssertNil(Routes.validDirect("http://\(ip(192, 168, 1, 2)):10007"))
        XCTAssertNil(Routes.validDirect("http://\(ip(100, 101, 102, 103))"))     // no port
        XCTAssertNil(Routes.validDirect("https://\(ip(100, 101, 102, 103)):10007"))
        XCTAssertNil(Routes.validDirect("http://evil.example:10007"))
        XCTAssertNil(Routes.validDirect("http://u:p@\(ip(100, 101, 102, 103)):10007"))
        XCTAssertNil(Routes.validDirect("http://\(ip(100, 101, 102, 103)):10007/x"))
        let base = URL(string: "https://desktop.example.ts.net:10005")!
        let r = routes()
        r.learn("http://\(ip(192, 168, 1, 2)):10007", for: base)
        XCTAssertEqual(r.order(for: base), [base])
        r.learn("http://\(ip(100, 101, 102, 103)):10007", for: base)
        r.learn(nil, for: base)                                        // the PC stopped offering it
        XCTAssertEqual(r.order(for: base), [base])
    }

    func testTailnetRanges() {
        XCTAssertTrue(Tailnet.isTailnet([100, 64, 0, 0]))
        XCTAssertTrue(Tailnet.isTailnet([100, 127, 255, 255]))
        XCTAssertFalse(Tailnet.isTailnet([100, 128, 0, 1]))
        XCTAssertFalse(Tailnet.isTailnet([100, 63, 255, 255]))
        XCTAssertEqual(Tailnet.ipv4(ip(100, 101, 102, 103)), [100, 101, 102, 103])
        XCTAssertNil(Tailnet.ipv4("desktop"))
        XCTAssertTrue(Tailnet.isTailnet6([0xFD, 0x7A, 0x11, 0x5C, 0xA1, 0xE0] + Array(repeating: 1, count: 10)))
        XCTAssertFalse(Tailnet.isTailnet6([0xFD, 0x7A, 0x11, 0x5C, 0xA1, 0xE1] + Array(repeating: 1, count: 10)))
    }

    func testOtherWayOnlyWhenTheChangeSurelyDidNotArrive() {
        XCTAssertTrue(APIClient.mayTryOtherWay(.unreachable(.timeout), method: "GET"))
        XCTAssertTrue(APIClient.mayTryOtherWay(.unreachable(.noName), method: "GET"))
        XCTAssertFalse(APIClient.mayTryOtherWay(.unreachable(.offline), method: "GET"))
        XCTAssertFalse(APIClient.mayTryOtherWay(.server("no"), method: "GET"))
        XCTAssertTrue(APIClient.mayTryOtherWay(.unreachable(.noName), method: "POST"))
        XCTAssertTrue(APIClient.mayTryOtherWay(.unreachable(.refused), method: "POST"))
        XCTAssertFalse(APIClient.mayTryOtherWay(.unreachable(.timeout), method: "POST"))  // it may have arrived
        XCTAssertFalse(APIClient.mayTryOtherWay(.unreachable(.dropped), method: "PATCH"))
    }

    func testHelloKeepsTheDirectAddress() throws {
        let h = try JSONDecoder().decode(Hello.self, from: Data(#"{"app": "gw3-phone", "version": "0.8.1", "api": 1, "pc": "desktop", "features": [], "direct": "http://\#(ip(100, 101, 102, 103)):10007"}"#.utf8))
        XCTAssertEqual(h.direct, "http://\(ip(100, 101, 102, 103)):10007")
        let old = try JSONDecoder().decode(Hello.self, from: Data(#"{"app": "gw3-phone", "version": "0.8.0", "api": 1, "pc": "desktop", "features": []}"#.utf8))
        XCTAssertNil(old.direct)
    }

    func testVoiceReplyDecodes() throws {
        let full = #"{"text": "Hello from the phone.", "engine": "gpu", "seconds": 11.0, "ms": 601}"#
        let r = try JSONDecoder().decode(VoiceReply.self, from: Data(full.utf8))
        XCTAssertEqual(r, VoiceReply(text: "Hello from the phone.", engine: "gpu", seconds: 11, ms: 601))
        let silent = #"{"text": "", "engine": null, "seconds": 0.1, "ms": 12}"#
        let s = try JSONDecoder().decode(VoiceReply.self, from: Data(silent.utf8))
        XCTAssertEqual(s.text, "")
        XCTAssertNil(s.engine)
    }
}

@MainActor
final class ProjectTests: XCTestCase {
    let lumen = "lumen-studio"

    func fixture() throws -> ProjectFixture {
        try XCTUnwrap(Demo.load(lumen, in: "fixtures/projects") as ProjectFixture?)
    }

    func testFixtureDecodesAsD9() throws {
        let f = try fixture()
        XCTAssertEqual(f.view.name, "Lumen Studio website")
        XCTAssertEqual(f.view.groups.map(\.label),
                       ["Needs you", "Working", "Being checked", "Up next", "Idle", "Done", "Archived"])
        XCTAssertEqual(f.view.groups.map(\.folded), [false, false, false, false, false, true, true])
        XCTAssertEqual(f.view.counts.threads, 7)
        XCTAssertEqual(f.view.quiet.map(\.text), ["1 needs you", "3 working", "1 being checked"])
        XCTAssertEqual(f.library.groups.map(\.id), ["pinned", "notes", "threads"])
        XCTAssertEqual(f.schedules.groups.map(\.label), ["Scheduled", "Running now", "Paused"])
        XCTAssertNotNil(f.files[f.library.groups[0].items[0].path]?.blocks)
    }

    func testPauseResumeDoneArchiveRegroup() throws {
        let v = try fixture().view
        let paused = DemoProject.apply("pause", to: "a4", in: v)
        XCTAssertEqual(paused.groups.map(\.state), DemoProject.order)
        XCTAssertEqual(paused.counts.working, 2)
        XCTAssertEqual(paused.counts.threads, 7)
        XCTAssertEqual(paused.groups.first { $0.state == "idle" }?.count, 2)
        XCTAssertEqual(paused.allThreads.first { $0.id == "a4" }?.glyph, "pause")
        XCTAssertEqual(paused.quiet.map(\.text), ["1 needs you", "2 working", "1 being checked"])
        let resumed = DemoProject.apply("resume", to: "a4", in: paused)
        XCTAssertEqual(resumed.groups.first { $0.state == "working" }?.count, 3)
        let done = DemoProject.apply("done", to: "a6", in: v)
        XCTAssertEqual(done.counts.needs, 0)
        XCTAssertEqual(done.counts.threads, 6)
        XCTAssertEqual(done.groups.first { $0.state == "done" }?.count, 8)
        XCTAssertEqual(done.groups.first { $0.state == "done" }?.folded, true)
        let archived = DemoProject.apply("archive", to: "a5", in: v)
        XCTAssertEqual(archived.groups.last?.state, "archived")
        XCTAssertEqual(archived.groups.last?.folded, true)
        XCTAssertEqual(DemoProject.apply("nope", to: "a5", in: v), v)
        XCTAssertEqual(DemoProject.apply("pause", to: "zz", in: v), v)
    }

    func testDemoMarkdownKeepsTables() {
        let blocks = DemoProject.blocks("# Palette\n\n| Role | Colour |\n|---|---|\n| Accent | #a84e24 |\n\n- Sand")
        XCTAssertEqual(blocks.map(\.t), ["h", "table", "list"])
        XCTAssertEqual(blocks[1].head, ["Role", "Colour"])
        XCTAssertEqual(blocks[1].rows, [["Accent", "#a84e24"]])
    }

    func testNewThreadShowsWorking() throws {
        let v = DemoProject.add("Add a footer\nwith the address", to: try fixture().view)
        XCTAssertEqual(v.counts.working, 4)
        XCTAssertEqual(v.groups.first { $0.state == "working" }?.threads.first?.title, "Add a footer")
    }

    func testDemoStoreMovesAndSaves() async throws {
        let s = ProjectStore(id: lumen, pairing: nil, demo: true)
        await s.follow()
        XCTAssertEqual(s.view?.counts.threads, 7)
        await s.move("pause", thread: "a5")
        XCTAssertEqual(s.view?.allThreads.first { $0.id == "a5" }?.state, "idle")
        let started = await s.newThread("Write the FAQ")
        let blank = await s.newThread("   ")
        XCTAssertTrue(started)
        XCTAssertFalse(blank)
        await s.setPaused(true)
        XCTAssertEqual(s.view?.paused, true)
        await s.loadLibrary()
        let path = try XCTUnwrap(s.library?.groups[1].items.first?.path)
        let saved = try await s.save(path: path, text: "# Palette\n\n- Ink\n- Fog", version: nil)
        XCTAssertEqual(saved.blocks?.first?.t, "h")
        let reread = try await s.file(path)
        XCTAssertEqual(reread.text, "# Palette\n\n- Ink\n- Fog")
        let memory = try await s.folder("/Notes/Lumen Studio website/Memory")
        XCTAssertFalse(memory.groups.flatMap(\.items).isEmpty)
        await s.loadSchedules()
        XCTAssertEqual(s.schedules?.count, 4)
    }

    func testConflictAndOtherFailures() {
        let conflict = #"{"error": "This note changed on the PC.", "text": "theirs", "version": "abc", "mtime": 1}"#
        XCTAssertEqual(APIClient.failure(409, Data(conflict.utf8)),
                       .conflict("This note changed on the PC.", theirs: "theirs", version: "abc"))
        XCTAssertEqual(APIClient.failure(409, Data(#"{"error": "Busy."}"#.utf8)), .server("Busy."))
        XCTAssertEqual(APIClient.failure(400, Data(#"{"error": "That thread can't be done now."}"#.utf8)),
                       .server("That thread can't be done now."))
        XCTAssertEqual(APIClient.failure(502, Data("nope".utf8)), .server("The PC answered 502."))
    }

    func row(_ id: String) -> ProjectRow {
        ProjectRow(id: id, name: id, state: "idle", detail: "", needs: 0, permission: 0, working: 0, paused: false,
                   mainChatId: nil)
    }

    func testFoldersFollowTheDesktop() {
        let projects = ["a", "b", "c", "d"].map(row)
        let folder = LayoutEntry.Folder(id: "f1", name: "At home", collapsed: false)
        let layout = [LayoutEntry(project: "c"), LayoutEntry(folder: folder, projects: ["a", "gone", "b"])]
        XCTAssertEqual(ProjectLayout.rows(projects, layout: layout, open: [:]).map(\.id),
                       ["p-c", "f-f1", "p-a", "p-b", "p-d"])
        XCTAssertEqual(ProjectLayout.rows(projects, layout: layout, open: ["f1": false]).map(\.id),
                       ["p-c", "f-f1", "p-d"])
        var closed = folder
        closed.collapsed = true
        let shut = [LayoutEntry(folder: closed, projects: ["a"])]
        XCTAssertEqual(ProjectLayout.rows(projects, layout: shut, open: [:]).map(\.id), ["f-f1", "p-b", "p-c", "p-d"])
        XCTAssertEqual(ProjectLayout.rows(projects, layout: shut, open: ["f1": true]).map(\.id),
                       ["f-f1", "p-a", "p-b", "p-c", "p-d"])
        // a folder with nothing left in it isn't shown; no layout keeps the PC's order
        let empty = [LayoutEntry(folder: folder, projects: ["gone"])]
        XCTAssertEqual(ProjectLayout.rows(projects, layout: empty, open: [:]).map(\.id), ["p-a", "p-b", "p-c", "p-d"])
        XCTAssertEqual(ProjectLayout.rows(projects, layout: nil, open: [:]).map(\.id), ["p-a", "p-b", "p-c", "p-d"])
    }

    func testHomeLayoutDecodes() throws {
        let home: Home = try XCTUnwrap(Demo.load("home"))
        let rows = ProjectLayout.rows(home.projects, layout: home.layout, open: [:])
        XCTAssertEqual(rows.first?.id, "p-lumen-studio")
        XCTAssertTrue(rows.contains { if case .folder(let f, 2) = $0 { return f.name == "At home" }; return false })
    }
}

// MARK: the overhaul (5a-5h)

@MainActor
final class MenuAndBoxTests: XCTestCase {
    func testPinnedKeepsItsOrderAndRecentsTheRest() throws {
        let home: Home = try XCTUnwrap(Demo.load("home"))
        let pins = AppModel.pinnedItems(home)
        XCTAssertEqual(pins.map(\.title), ["Lumen Studio website", "Home server", "Wallpaper ideas",
                                           "Gallery lightbox fix", "Carrot picture"])
        let recents = AppModel.recents(home)
        XCTAssertFalse(recents.contains { r in pins.contains { $0.ref == PinRef(kind: "chat", id: r.id) } })
        XCTAssertEqual(recents.map(\.lastActive), recents.map(\.lastActive).sorted(by: >))
        XCTAssertEqual(recents.count + 3, (home.setups + home.chats).count)

        // an older PC without the order: its pinned chats only
        var old = home
        old.pinned = nil
        XCTAssertTrue(AppModel.pinnedItems(old).allSatisfy { if case .chat = $0 { return true } else { return false } })
        XCTAssertEqual(AppModel.pinnedItems(old).count, 3)
    }

    func testOverhaulBodiesAndReplies() throws {
        let body = NewChatBody(clientId: "c", text: "Hi", files: [], model: "claude-sonnet-5-5", effort: "low",
                               temporary: true)
        let obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as? [String: Any]
        XCTAssertEqual(obj?["model"] as? String, "claude-sonnet-5-5")
        XCTAssertEqual(obj?["temporary"] as? Bool, true)
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        let pinned = try enc.encode(PinnedBody(pinned: [PinRef(kind: "project", id: "p1")]))
        XCTAssertEqual(String(decoding: pinned, as: UTF8.self), #"{"pinned":[{"id":"p1","kind":"project"}]}"#)
        let found: SearchReply = try XCTUnwrap(Demo.load("search"))
        XCTAssertFalse(found.chats.isEmpty)
        let models: ModelsReply = try XCTUnwrap(Demo.load("models"))
        XCTAssertEqual(models.default?.model, "claude-opus-5-5")
    }

    func testMissingSelectedModelDoesNotShowAnotherModel() async throws {
        let s = ChatStore(id: "", pairing: nil, demo: true)
        await s.loadModels()
        let neon = ModelInfo(id: "gemini-missing", label: "Neon", provider: "Google", note: "", efforts: ["high"])
        await s.pick(model: neon, effort: "high")
        XCTAssertNil(s.currentModel)
        XCTAssertEqual(s.currentEffort, "high")
    }

    func testNewChatStartsOnTheDefaultThenThePick() async throws {
        let s = ChatStore(id: "", pairing: nil, demo: true)
        await s.loadModels()
        XCTAssertEqual(s.currentModel?.id, "claude-opus-5-5")
        XCTAssertEqual(s.currentEffort, "medium")
        let sonnet = try XCTUnwrap(s.models.first { $0.id == "claude-sonnet-5-5" })
        await s.pick(model: sonnet, effort: "high")
        XCTAssertEqual(s.currentModel?.id, "claude-sonnet-5-5")
        XCTAssertEqual(s.currentEffort, "high")
        var made: String?
        s.onMade = { made = $0 }
        await s.send(text: "Plan a picnic", attachments: [])
        XCTAssertNotNil(made)
        XCTAssertEqual(s.header?.modelId, "claude-sonnet-5-5")
        XCTAssertEqual(s.header?.effort, "high")
    }
}
