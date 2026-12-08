import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#endif

/// A photo or file picked in the composer, sent to the PC before the message that names it.
struct Attachment: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var type: String            // MIME type
    var data: Data
    #if canImport(UIKit)
    var image: UIImage?         // photos: shown as a thumbnail
    #else
    var image: Never?           // no pictures in the Linux tests
    #endif
    var uploaded: String?       // its path on the PC once uploaded
    var duration: Double? = nil // a voice memo: its length in seconds (a161)
    var peaks: [Int]? = nil     // and its loudness across it, 0-100 each, for the player
    var local: URL? = nil       // and its file on the phone, played in the bubble while it sends

    static func == (a: Attachment, b: Attachment) -> Bool { a.id == b.id && a.uploaded == b.uploaded }
}

/// A message from this phone the PC's stream hasn't listed yet: being uploaded or sent, or one that couldn't be sent.
struct Outgoing: Identifiable, Equatable {
    let clientId: String
    var text: String
    var attachments: [Attachment]
    var failed: String?
    /// the PC took it: it goes once the stream's queue lists it or its turn shows (turns seen before it was sent
    /// don't count)
    var accepted = false
    var turnsBefore: Set<String> = []
    /// how the send's answer listed it (queued or sent): drawn as that until the stream says more
    var listed: QueueItem?
    /// the ask card's question it answers
    var ask: AskPick?
    var expectedPick: PickBody?
    var projectText: ProjectTextTarget?
    var wakeProjectText: ProjectTextTarget?
    var wakeReplayOnly = false
    var needsProjectText = false
    var intendedProjectId: String?
    var intendedMode: String?

    var body: OutgoingBody {
        OutgoingBody(clientId: clientId, text: text, files: attachments.compactMap(\.uploaded),
                     ask: ask, expectedPick: expectedPick, projectText: projectText, wakeProjectText: wakeProjectText,
                     wakeReplayOnly: wakeReplayOnly ? true : nil)
    }

    var id: String { clientId }
}

/// One open chat: its header, status and turns, kept live from the PC's event stream. Older turns load on demand.
/// A new chat (id "") has none of these until its first message makes it on the PC.
@Observable
@MainActor
final class ChatStore {
    private(set) var id: String
    private(set) var header: ChatHeader?
    private(set) var status: ChatStatus?
    private(set) var turns: [Turn] = []
    private(set) var more = false
    private(set) var error: APIError?
    private(set) var gone = false
    private(set) var loadingOlder = false
    /// bumps whenever a turn arrives from the stream, so the view can follow the bottom
    private(set) var liveTick = 0
    /// the phone's messages the PC has queued or just sent, as its stream's `queue` event lists them (only the
    /// stream: a send's answer can be older than what the stream already said)
    private(set) var queue: [QueueItem] = []
    /// the phone's messages on their way (not yet in `queue`)
    private(set) var outbox: [Outgoing] = []

    /// The phone's messages to draw after the turns, each once: the stream's queue without the sent ones whose turn
    /// already shows, then the ones the PC took that the stream hasn't listed yet.
    var waiting: [QueueItem] {
        queue.filter { !hasTurn($0) } + outbox.compactMap { $0.accepted ? $0.listed : nil }
    }

    /// the phone's messages still being sent, or not sent (Retry)
    var sending: [Outgoing] {
        outbox.filter { !($0.accepted && $0.listed != nil) }
    }
    private(set) var stopping = false
    /// a send, stop or edit that didn't work, for an alert
    var actionError: String?

    // slice 4
    /// the composer's words (a rewind, Ask btw or a command with words put text here)
    var draft = ""
    /// bumps when something put words in the box: the composer takes the keyboard
    private(set) var focusTick = 0
    /// an answer on its way: the dialog's buttons wait
    private(set) var answering = false
    /// a Bypass flip on its way (Shift+Tab on the PC takes a moment)
    private(set) var switchingMode = false
    private(set) var models: [ModelInfo] = []
    /// what a new chat starts on (the PC's default), until one is picked in the gauge's sheet
    private(set) var defaultPick: PickBody?
    /// a new chat's model and effort, picked before its first message
    private(set) var newPick: PickBody?
    /// A cache timestamp from before a provider change cannot describe the new provider's cache.
    private var invalidatedCacheAt: Double?
    private var selecting: PickBody?
    /// a temporary chat: made with `temporary`, deleted for good when you leave it (5b)
    var temporary = false
    /// the chat was made by its first message (the shell keeps its id, to show it in the menu or delete it)
    var onMade: ((String) -> Void)?
    private(set) var commands: CommandsReply?
    /// /rewind's confirm page, open on the PC for the prompt `rewindText`
    private(set) var rewindDialog: Dialog?
    private(set) var rewindText = ""
    /// the turn the open confirm page rewinds to
    private var rewindTurn = ""
    private(set) var rewinding = false
    /// the dialog just answered: an older status that still has it doesn't bring it back
    private var answered: (sig: String, at: Date)?

    // a342: the reply is the decision (docs/cards/rethink A3, A4)
    /// the choice he tapped in the call at the end of the reply: it goes in the box, to send or to add a note to
    var callPick: Int?
    /// "New topic": the box sends a normal message and leaves the call open
    var newTopic = false
    /// what this phone sent to answer a call (his message's words) and the line under it
    private(set) var callCaptions: [String: String] = [:]
    /// a call was just answered from this chat: Next names the following one until he swipes it away or leaves
    var answeredCall = false

    /// The bound box sent `a`: his message (with the pick that answers that call only), its line, and Next.
    func send(call a: CallAnswer, attachments: [Attachment] = []) async {
        callCaptions[a.message] = a.caption
        callPick = nil
        newTopic = false
        answeredCall = true
        await send(text: a.message, attachments: attachments, ask: a.pick)
    }

    private let pairing: Pairing?
    private let demo: Bool
    private let api = APIClient()
    private var deferredPickerHeader: ChatHeader?
    private let pickRequest: ((Pairing, String, PickBody) async throws -> PickReply)?
    /// D8: the composer's recorder
    #if canImport(AVFoundation)
    let voice: VoiceController
    #endif
    private var demoCards: [String: CardDetail] = [:]
    private var loaded = false

    init(id: String, pairing: Pairing?, demo: Bool, pickRequest: ((Pairing, String, PickBody) async throws -> PickReply)? = nil) {
        self.id = id
        self.pairing = pairing
        self.demo = demo
        self.pickRequest = pickRequest
        #if canImport(AVFoundation)
        self.voice = VoiceController(pairing: pairing, demo: demo)
        #endif
    }

    var baseURL: URL? { pairing.map { Routes.shared.current(for: $0.baseURL) } }  // where pictures load now

    var isNew: Bool { id.isEmpty }

    /// Claude is on a turn: the composer offers stop, and a message sent now waits as *queued*
    var working: Bool {
        if stopping { return false }
        if let s = status { return s.state == "working" }
        return header?.state == "working"
    }

    /// what Claude asks on its screen now, for the needs-you card
    var dialog: Dialog? {
        guard let s = status, s.live, let d = s.dialog, d.kind != "rewind" else { return nil }
        if let a = answered, a.sig == d.sig, Date().timeIntervalSince(a.at) < 6 { return nil }
        return d
    }

    var composerCanSend: Bool { isNew || header?.id == id }

    /// a plain chat (not a project's): the phone may rename, pin, archive and delete it
    var editable: Bool {
        guard let h = header else { return false }
        return h.role == "chat" && h.project == nil
    }

    /// Loads the newest page, then follows the event stream until the view goes away (the task is cancelled).
    func run() async {
        if demo {
            loadDemo()
            return
        }
        guard let p = pairing, !isNew else { return }
        var wait: UInt64 = 1
        while !Task.isCancelled && !gone {
            do {
                if !loaded {
                    async let h = api.chat(p, id)
                    async let page = api.turns(p, id)
                    let (hh, pp) = try await (h, page)
                    acceptHeader(hh)
                    upsert(pp.turns)
                    more = pp.more
                    loaded = true
                    error = nil
                }
                var q: [URLQueryItem] = []
                if let newest = turns.last?.id { q.append(URLQueryItem(name: "from", value: newest)) }
                var fresh = true
                for try await e in api.events(p, "/v1/chats/\(id)/events", query: q) {
                    if fresh {
                        // each stream starts with an empty queue (the PC only sends one that has something)
                        fresh = false
                        setQueue([])
                    }
                    handle(e)
                    error = nil
                    wait = 1
                    if gone { return }
                }
            } catch is CancellationError {
                return
            } catch let e as APIError {
                if Task.isCancelled { return }
                error = e
                if e == .notPaired { return }
                if e == .server("No such chat.") { gone = true; return }
            } catch {
                if Task.isCancelled { return }
            }
            try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
            wait = min(wait * 2, 15)
        }
    }

    func handle(_ e: SSEEvent) {
        let data = Data(e.data.utf8)
        let dec = JSONDecoder()
        switch e.name {
        case "header":
            if let h = try? dec.decode(ChatHeader.self, from: data) {
                if selecting != nil, header?.role == "main", header?.project != nil {
                    deferredPickerHeader = h
                } else {
                    acceptHeader(h)
                }
            }
        case "status":
            if let s = try? dec.decode(ChatStatus.self, from: data) { status = s }
        case "turn":
            if let t = try? dec.decode(Turn.self, from: data) {
                upsert([t])
                settleOutbox()
                liveTick += 1
            }
        case "queue":
            if let q = try? dec.decode(QueueEvent.self, from: data) {
                setQueue(q.items)
                liveTick += 1
            }
        case "cut":
            if let c = try? dec.decode(CutEvent.self, from: data) { cut(c.ids) }
        case "gone":
            gone = true
        default:
            break
        }
    }

    /// Puts turns in by id (a turn that changed comes again whole) and keeps them in time order.
    func upsert(_ new: [Turn]) {
        var all = turns
        for t in new {
            if let i = all.firstIndex(where: { $0.id == t.id }) {
                if all[i] != t { all[i] = t }
            } else {
                all.append(t)
            }
        }
        all.sort { $0.start < $1.start }
        if all != turns { turns = all }
    }

    /// Turns rewound away (a Restore here or on the PC) leave the list.
    func cut(_ ids: [String]) {
        let gone = Set(ids)
        if turns.contains(where: { gone.contains($0.id) }) { turns.removeAll { gone.contains($0.id) } }
    }

    /// A Restore lands on the chosen prompt: it and everything after it go (the PC says the same a moment later).
    func cutFrom(_ id: String) {
        guard let i = turns.firstIndex(where: { $0.id == id }) else { return }
        cut(turns[i...].map(\.id))
    }

    func loadOlder() async {
        guard more, !loadingOlder, let oldest = turns.first?.id else { return }
        if demo { return await demoLoadOlder() }
        guard let p = pairing else { return }
        loadingOlder = true
        defer { loadingOlder = false }
        do {
            let page = try await api.turns(p, id, before: oldest)
            upsert(page.turns)
            more = page.more
        } catch let e as APIError {
            error = e
        } catch {}
    }

    func card(_ cardId: String) async throws -> CardDetail {
        if demo {
            guard let c = demoCards[cardId] else { throw APIError.server("No such card.") }
            return c
        }
        guard let p = pairing else { throw APIError.notPaired }
        return try await api.card(p, chat: id, card: cardId)
    }

    /// the turn that holds a card (its `rev` changes when the card does)
    func rev(ofCard cardId: String) -> String? {
        turns.first { $0.blocks.contains { $0.id == cardId } }?.rev
    }

    // MARK: talking (slice 3)

    /// Sends a message: photos and files go up first, then the words naming them. A new chat is made by its first
    /// message. Nothing is lost on a failed send: the bubble stays with Retry.
    func send(text: String, attachments: [Attachment], ask: AskPick? = nil) async {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty || !attachments.isEmpty else { return }
        var m = Outgoing(clientId: UUID().uuidString.lowercased(), text: words, attachments: attachments)
        m.ask = ask
        // Bind the request before uploads, network delays or an SSE header can change the displayed provider.
        m.expectedPick = isNew ? newPick : selecting ?? header?.modelId.map { PickBody(model: $0, effort: header?.effort) }
        if !isNew, m.expectedPick?.model.hasPrefix("gemini-") == true,
           header?.project != nil || header?.canPickGoogle == false || header?.role == "main" || header?.role == "worker" {
            m.needsProjectText = true
            m.intendedProjectId = header?.project?.id
            m.intendedMode = header?.mode
            if header?.running == false {
                m.wakeProjectText = projectTextTarget(for: m, sleeping: true)
            } else {
                m.projectText = projectTextTarget(for: m)
            }
        }
        outbox.append(m)
        liveTick += 1
        await deliver(m.clientId)
    }

    private func projectTextTarget(for message: Outgoing, sleeping: Bool = false) -> ProjectTextTarget? {
        guard selecting == nil, let h = header, h.id == id, h.role == "main", h.project?.mainChatId == id,
              h.running != sleeping, let target = sleeping ? h.wakeProjectText : h.projectText,
              target.projectId == h.project?.id, target.projectId == message.intendedProjectId,
              message.expectedPick?.model == h.modelId, message.expectedPick?.effort == h.effort else { return nil }
        return target
    }

    func retry(_ clientId: String) async {
        guard let i = outbox.firstIndex(where: { $0.clientId == clientId }) else { return }
        let message = outbox[i]
        // A previously attempted draft keeps its original binding. A draft with no
        // binding never went onto the wire; Retry can bind only after a desktop reopen.
        if message.needsProjectText, message.projectText == nil, message.wakeProjectText == nil {
            if header?.running == false, header?.wakeProjectText != nil {
                return fail(clientId, "This lead is asleep. Copy your text into a new draft and press Send to wake it.")
            }
            if let target = projectTextTarget(for: message) {
                guard let mode = message.intendedMode, !mode.isEmpty, header?.mode == mode else {
                    return fail(clientId, "The chat’s permission mode changed or was unknown. Check it, then copy your text into a new draft.")
                }
                outbox[i].projectText = target
            }
        }
        outbox[i].wakeReplayOnly = message.wakeProjectText != nil
        outbox[i].failed = nil
        await deliver(clientId)
    }

    func discard(_ clientId: String) {
        outbox.removeAll { $0.clientId == clientId }
    }

    private func deliver(_ clientId: String) async {
        if selecting != nil, header?.role == "main", header?.project != nil {
            return fail(clientId, "Wait for the model change to finish, then retry your message.")
        }
        if let m = outbox.first(where: { $0.clientId == clientId }), !m.attachments.isEmpty,
           m.expectedPick?.model.hasPrefix("gemini-") == true {
            return fail(clientId, "Google chats accept text only. Remove attachments to send.")
        }
        if let m = outbox.first(where: { $0.clientId == clientId }), m.needsProjectText && m.projectText == nil && m.wakeProjectText == nil {
            return fail(clientId, "Open the Google project chat on the desktop and send a message there first. Your text was kept.")
        }
        if demo { return demoDeliver(clientId) }
        guard let p = pairing else { return fail(clientId, APIError.notPaired.message) }
        do {
            guard var m = outbox.first(where: { $0.clientId == clientId }) else { return }
            for (i, a) in m.attachments.enumerated() where a.uploaded == nil {
                let up = try await api.upload(p, a.data, name: a.name, type: a.type, chat: isNew ? "new" : id)
                m.attachments[i].uploaded = up.path
                update(clientId) { $0.attachments[i].uploaded = up.path }
            }
            let body = m.body
            if isNew {
                let pick = m.expectedPick
                let made = try await api.newChat(p, NewChatBody(clientId: clientId, text: body.text, files: body.files,
                                                               model: pick?.model, effort: pick?.effort,
                                                               temporary: temporary ? true : nil))
                update(clientId) { $0.accepted = true; $0.turnsBefore = [] }
                id = made.id  // the view's task starts following the new chat
                onMade?(made.id)
            } else {
                let before = Set(turns.map(\.id))
                let reply = try await api.send(p, chat: id, body)
                took(clientId, before: before, queue: reply.queue)
            }
        } catch let e as APIError {
            fail(clientId, e.message)
        } catch {
            fail(clientId, APIError.from(error).message)
        }
    }

    /// Ends Claude's running turn (a message waiting in the queue goes next).
    func stop() async {
        guard working, !stopping else { return }
        stopping = true
        defer { stopping = false }
        if demo { return demoStop() }
        guard let p = pairing else { return }
        do {
            try await api.stop(p, chat: id)
            // the PC's status turns idle within a tick or two; until then the stop button stays hidden
            try? await Task.sleep(nanoseconds: 2_500_000_000)
        } catch let e as APIError {
            if e != .server("This chat isn't running.") { actionError = e.message }
        } catch {}
    }

    /// "Send now" on a queued message: it goes into the running turn at Claude's next step. The label goes at once
    /// (the message shows as sent); if the PC refuses, it's queued again with the reason in `actionError`.
    func sendNow(_ clientId: String) async {
        if (selecting?.model ?? header?.modelId)?.hasPrefix("gemini-") == true {
            actionError = "Send now is not available in Google chats."
            return
        }
        markState(clientId, "sent")
        guard !demo else { return }
        guard let p = pairing else { return markState(clientId, "queued") }
        do {
            try await api.sendNow(p, chat: id, clientId: clientId)
        } catch let e as APIError {
            markState(clientId, "queued")
            actionError = e.message
        } catch {
            markState(clientId, "queued")
            actionError = APIError.from(error).message
        }
    }

    /// Draws a message as `state` before the stream says so (the stream's next queue event replaces it).
    func markState(_ clientId: String, _ state: String) {
        queue = queue.map { var q = $0; if q.clientId == clientId { q.state = state }; return q }
        for i in outbox.indices where outbox[i].listed?.clientId == clientId { outbox[i].listed?.state = state }
        liveTick += 1
    }

    // MARK: answering, picking, commands (slice 4)

    /// Answers the needs-you card as the desktop's button would. A chat on an older hold turns the card into
    /// "Answer this on the PC"; a question that changed meanwhile shows the new one.
    func answer(_ a: DialogAnswer) async {
        guard !answering else { return }
        answering = true
        defer { answering = false }
        if demo { return demoAnswer(a) }
        guard let p = pairing else { return }
        do {
            let reply = try await api.answer(p, chat: id, a)
            answered = (a.sig, Date())
            showDialog(reply.dialog)
        } catch APIError.refused(let text, let old, let newer) {
            if old {
                markOld()
            } else {
                if let newer { showDialog(newer) }
                actionError = text
            }
        } catch let e as APIError {
            actionError = e.message
        } catch {
            actionError = APIError.from(error).message
        }
    }

    /// the dialog on the PC's screen after an answer: the next tab of a question, or none (Claude goes on)
    private func showDialog(_ d: Dialog?) {
        guard var s = status else { return }
        s.dialog = d
        if d == nil {
            s.waiting = nil
            s.state = "working"
            header?.state = "working"
        }
        status = s
        liveTick += 1
    }

    private func markOld() {
        guard var s = status, var d = s.dialog else { return }
        d.answerable = false
        s.dialog = d
        status = s
        header?.door = false
    }

    /// Bypass on or off: the red word in the title follows once the PC's mode line says so.
    func setBypass(_ on: Bool) async {
        guard !switchingMode, header?.bypass != on else { return }
        switchingMode = true
        defer { switchingMode = false }
        if demo {
            try? await Task.sleep(nanoseconds: 400_000_000)
            header?.bypass = on
            header?.mode = on ? "bypass" : "manual"
            return
        }
        guard let p = pairing else { return }
        do {
            let r = try await api.setBypass(p, chat: id, on)
            header?.bypass = r.bypass
            header?.mode = r.mode
        } catch APIError.refused(_, true, _) {
            header?.door = false
            actionError = "This chat runs on an older GupWorks. Change Bypass on the PC, or restart the chat there."
        } catch let e as APIError {
            actionError = e.message
        } catch {
            actionError = APIError.from(error).message
        }
    }

    func loadModels() async {
        if demo {
            if models.isEmpty, let m: ModelsReply = Demo.load("models") {
                models = m.models
                defaultPick = m.default
            }
            return
        }
        guard let p = pairing, let m = try? await api.models(p) else { return }
        models = m.models
        defaultPick = m.default
    }

    private func canPick(_ model: ModelInfo) -> Bool {
        guard model.provider.lowercased() == "google" else { return true }
        let ordinary = isNew || (header?.role == "chat" && header?.project == nil && header?.canPickGoogle != false)
        let projectMain = header?.role == "main" && header?.id == id && header?.project?.mainChatId == id && header?.canPickGoogle == true
        return ordinary || (projectMain && ["gemini-4-neon", "gemini-4-hydrogen"].contains(model.id))
    }

    var pickableModels: [ModelInfo] { models.filter { canPick($0) } }

    /// The model the next turn runs on: the chat's, or a new chat's pick (else the PC's default).
    var currentModel: ModelInfo? {
        if isNew {
            let want = newPick?.model ?? defaultPick?.model
            guard let want else { return models.first }
            return models.first { $0.id == want }
        }
        guard let h = header else { return nil }
        return models.first { $0.id == h.modelId } ?? models.first { $0.label == h.model }
    }

    private func acceptHeader(_ h: ChatHeader) {
        if let revision = header?.pickRevision, (h.pickRevision ?? -1) < revision { return }
        if let before = header, let old = before.provider, let new = h.provider,
           old.caseInsensitiveCompare(new) != .orderedSame, before.cache?.at == h.cache?.at {
            invalidatedCacheAt = before.cache?.at
        } else if header == nil, h.pending == true {
            // With no earlier header, the cache's provider cannot be established during a pending handoff.
            invalidatedCacheAt = h.cache?.at
        }
        header = h
    }

    /// The cache warning applies only to a known native-provider cache.
    var modelCacheWarning: String? {
        guard let h = header, !isNew, currentModel?.provider.lowercased() == "claude",
              h.provider == nil || h.provider?.lowercased() == "claude",
              let c = h.cache, let at = c.at, at != invalidatedCacheAt,
              Format.cacheLeft(c, now: Date()) != nil else { return nil }
        let tokens = h.usage.first { $0.label == "ctx" }?.tokens
        let what = tokens.map { "\(Format.tokens($0)) tokens" } ?? "the whole chat"
        return "Switching restarts the prompt cache: your next message re-sends \(what) at full cost."
    }

    /// the effort the next turn runs at
    var currentEffort: String? {
        if isNew {
            guard let m = currentModel else { return newPick?.effort ?? defaultPick?.effort }
            let want = newPick?.effort ?? (m.id == defaultPick?.model ? defaultPick?.effort : nil)
            return want.flatMap { m.efforts.contains($0) ? $0 : nil } ?? Self.defaultEffort(m.efforts)
        }
        return header?.effort
    }

    /// The model and effort for the next turn, as the desktop's picker sets them.
    func pick(model: ModelInfo, effort: String?) async {
        if !canPick(model) {
            actionError = "Google models are not available in this chat."
            return
        }
        let effort = effort.flatMap { model.efforts.contains($0) ? $0 : nil } ?? Self.defaultEffort(model.efforts)
        if isNew {  // kept on the phone; the first message makes the chat on it
            newPick = PickBody(model: model.id, effort: effort)
            return
        }
        // One host acknowledgement at a time. An arriving old SSE header is not the intent of a send from this picker.
        guard selecting == nil else { return }
        selecting = PickBody(model: model.id, effort: effort)
        defer {
            selecting = nil
            if let h = deferredPickerHeader { acceptHeader(h) }
            deferredPickerHeader = nil
        }
        let before = header
        let previousInvalidatedCacheAt = invalidatedCacheAt
        if let prior = currentModel?.provider ?? header?.provider,
           prior.caseInsensitiveCompare(model.provider) != .orderedSame {
            invalidatedCacheAt = header?.cache?.at
        }
        header?.model = model.label
        header?.modelId = model.id
        header?.provider = model.provider
        header?.effort = effort
        header?.pending = true
        if demo { return }
        guard let p = pairing else { return }
        do {
            let body = PickBody(model: model.id, effort: effort, projectPick: before?.projectPick)
            let r: PickReply
            if let pickRequest { r = try await pickRequest(p, id, body) }
            else { r = try await api.pick(p, chat: id, body) }
            if let h = r.header { acceptHeader(h) } else { header?.effort = r.effort }
        } catch let e as APIError {
            header = before
            invalidatedCacheAt = previousInvalidatedCacheAt
            actionError = e.message
        } catch {
            header = before
            invalidatedCacheAt = previousInvalidatedCacheAt
            actionError = APIError.from(error).message
        }
    }

    /// the desktop's choice when a model has no effort picked: high, else medium, else the first
    nonisolated static func defaultEffort(_ efforts: [String]) -> String {
        efforts.contains("high") ? "high" : efforts.contains("medium") ? "medium" : efforts.first ?? ""
    }

    func loadCommands() async {
        if demo {
            if commands == nil { commands = Demo.load("commands") }
            return
        }
        guard let p = pairing else { return }
        let c: CommandsReply?
        if isNew { c = try? await api.commands(p) } else { c = try? await api.commands(p, chat: id) }
        if let c { commands = c }
    }

    /// Pins a command, or unpins it: the desktop's palette has the same pins.
    func togglePin(_ name: String) async {
        guard var c = commands else { return }
        let before = c.pinned
        if let i = c.pinned.firstIndex(of: name) { c.pinned.remove(at: i) } else { c.pinned.append(name) }
        commands = c
        if demo { return }
        guard let p = pairing else { return }
        do {
            let r = try await api.setPins(p, c.pinned)
            commands?.pinned = r.pinned
            commands?.recent = r.recent
        } catch let e as APIError {
            commands?.pinned = before
            actionError = e.message
        } catch {
            commands?.pinned = before
            actionError = APIError.from(error).message
        }
    }

    /// A command from D4: one that needs words goes into the box with the keyboard up; the rest runs now.
    func run(_ cmd: CommandInfo) async {
        if cmd.needsArgs {
            put("/\(cmd.name) ")
            return
        }
        if var c = commands {  // first in Recent, as the PC lists it next time
            c.recent.removeAll { $0 == cmd.name }
            c.recent.insert(cmd.name, at: 0)
            commands = c
        }
        await send(text: "/\(cmd.name)", attachments: [])
    }

    /// words into the composer, keyboard up
    func put(_ text: String) {
        draft = text
        focusTick += 1
    }

    /// the box takes the keyboard (5a: a new chat opens with it up)
    func focus() {
        focusTick += 1
    }

    /// D7's Rewind to here: opens /rewind on the PC at that prompt; its confirm page comes back to answer.
    func startRewind(_ turn: Turn) async {
        guard !rewinding, turn.rewind == true else { return }
        rewinding = true
        defer { rewinding = false }
        if demo {
            if let r: RewindReply = Demo.load("rewind") {
                rewindText = turn.prompt.text ?? r.text
                rewindTurn = turn.id
                rewindDialog = r.dialog
            }
            return
        }
        guard let p = pairing else { return }
        do {
            let r = try await api.rewind(p, chat: id, turn: turn.id)
            rewindText = r.text
            rewindTurn = turn.id
            rewindDialog = r.dialog
        } catch APIError.refused(_, true, _) {
            actionError = "This chat runs on an older GupWorks. Rewind it on the PC, or restart the chat there."
        } catch let e as APIError {
            actionError = e.message
        } catch {
            actionError = APIError.from(error).message
        }
    }

    /// One of the confirm page's choices: Restore puts the message back in the phone's box to edit and send.
    func finishRewind(_ c: Dialog.Choice?) async {
        guard let d = rewindDialog else { return }
        rewindDialog = nil
        let restore = c.map { $0.label.hasPrefix("Restore") && $0.label.lowercased().contains("conversation") } ?? false
        let lines = rewindText.components(separatedBy: "\n").count
        if demo {
            if restore { put(rewindText); cutFrom(rewindTurn) }
            return
        }
        guard let p = pairing, let sig = d.sig else { return }
        let a = c.map { DialogAnswer(sig: sig, choice: $0.n, lines: lines) } ?? DialogAnswer(sig: sig, action: "skip")
        do {
            _ = try await api.answer(p, chat: id, a)
            if restore { put(rewindText); cutFrom(rewindTurn) }
        } catch let e as APIError {
            actionError = e.message
        } catch {
            actionError = APIError.from(error).message
        }
    }

    /// what a rename or pin on this phone looks like before the PC's header comes back with it
    func showEdit(_ edit: ChatEdit) {
        guard var h = header else { return }
        if let t = edit.title { h.title = t }
        if let p = edit.pinned { h.pinned = p }
        if let b = edit.onBar { h.onBar = b }
        header = h
    }

    private func update(_ clientId: String, _ change: (inout Outgoing) -> Void) {
        guard let i = outbox.firstIndex(where: { $0.clientId == clientId }) else { return }
        change(&outbox[i])
    }

    private func fail(_ clientId: String, _ why: String) {
        update(clientId) { $0.failed = why }
        liveTick += 1
    }

    /// The PC took a message: its answer lists the queue as it was then. Only this message's own entry is kept, on
    /// the outbox copy, which goes as soon as the stream lists it or its turn shows (that may already be so: the
    /// answer can come back after the stream showed the turn). The answer never replaces the stream's queue.
    func took(_ clientId: String, before: Set<String>, queue items: [QueueItem]) {
        update(clientId) {
            $0.accepted = true
            $0.failed = nil
            $0.turnsBefore = before
            $0.listed = items.first { $0.clientId == clientId }
        }
        settleOutbox()
    }

    /// the stream's queue (each stream starts with an empty one)
    func setQueue(_ items: [QueueItem]) {
        if items != queue { queue = items }
        settleOutbox()
    }

    /// Drops the outbox's messages the stream lists (it has them, even when the send's answer was lost) and the
    /// taken ones whose turn shows.
    func settleOutbox() {
        let listed = Set(queue.map(\.clientId))
        let left = outbox.filter { m in
            if listed.contains(m.clientId) { return false }
            guard m.accepted else { return true }
            return !turns.contains { $0.kind == "prompt" && !m.turnsBefore.contains($0.id) }
        }
        if left != outbox { outbox = left }
    }

    /// A sent message whose turn the stream already showed (a prompt with its words that started after the PC
    /// got it; the PC drops it a moment later, or not at all when its words came out different).
    private func hasTurn(_ q: QueueItem) -> Bool {
        let words = q.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.state == "sent", !words.isEmpty else { return false }
        return turns.contains { t in
            t.kind == "prompt" && t.start >= q.ts
                && (t.prompt.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(words)
        }
    }

    // MARK: demo

    /// The demo answers itself: the card goes and Claude works on (nothing leaves the phone).
    private func demoAnswer(_ a: DialogAnswer) {
        answered = (a.sig, Date())
        showDialog(nil)
    }

    /// The demo has no PC: a message waits as *queued* while the chat works (taken as a PC's answer lists it), else it
    /// shows as a turn with a short made-up answer. Nothing leaves the phone.
    private func demoDeliver(_ clientId: String) {
        guard let m = outbox.first(where: { $0.clientId == clientId }) else { return }
        if working {
            took(clientId, before: Set(turns.map(\.id)),
                 queue: [QueueItem(clientId: clientId, text: m.text, ts: Date().timeIntervalSince1970 * 1000,
                                   state: "queued", error: nil, images: nil, files: nil)])
            liveTick += 1
            return
        }
        outbox.removeAll { $0.clientId == clientId }
        if isNew {
            let m0 = currentModel, effort = currentEffort ?? "medium"
            id = "demo-new"
            loaded = true
            header = ChatHeader(id: id, title: m.text.isEmpty ? "New chat" : String(m.text.prefix(40)), role: "chat",
                                model: m0?.label ?? "Opus 5.5", modelId: m0?.id ?? "claude-opus-5-5",
                                provider: m0?.provider ?? "Claude", effort: effort,
                                bypass: false, usage: [], branch: nil, folder: nil, running: true, state: "idle",
                                project: nil, pinned: false)
            status = ChatStatus(state: "idle", ts: Date().timeIntervalSince1970 * 1000, live: true, running: true)
            onMade?(id)
        }
        demoTurn(m.text, audio: Self.demoAudio(m.attachments), call: m.ask != nil)
        liveTick += 1
    }

    /// the demo's sent sounds as the PC lists them (a161): each written to a temporary file the bubble plays
    static func demoAudio(_ attachments: [Attachment]) -> [MDItem]? {
        let items: [MDItem] = attachments.filter { MemoMath.isAudio(type: $0.type, name: $0.name) }.compactMap { a in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("demo-sent-" + a.name)
            guard (try? a.data.write(to: file)) != nil else { return nil }
            return MDItem(kind: "audio", url: file.absoluteString, name: a.name, duration: a.duration, peaks: a.peaks)
        }
        return items.isEmpty ? nil : items
    }

    private func demoTurn(_ text: String, audio: [MDItem]? = nil, call: Bool = false) {
        let now = Date().timeIntervalSince1970 * 1000
        let words = call ? "Got it, that answers my call. This is the demo, so nothing went to a PC."
            : "This is the demo, so nothing went to a PC. Paired with your PC, Claude answers here as it does on the desktop."
        let answer = Block(type: "text", id: "demo-a-\(turns.count)", answer: true, md: [MD(t: "p", text: words)])
        upsert([Turn(id: "demo-t-\(turns.count)", kind: "prompt", start: now, state: "done",
                     prompt: Prompt(text: text, audio: audio), open: false, blocks: [answer], rev: "demo")])
    }

    private func demoStop() {
        let now = Date().timeIntervalSince1970 * 1000
        status = ChatStatus(state: "idle", ts: now, live: true, running: true)
        header?.state = "idle"
        if let i = turns.indices.last, turns[i].state == "working" {
            turns[i].state = "done"
            if var h = turns[i].handle {
                h.title = "Stopped"
                h.since = nil
                turns[i].handle = h
            }
        }
        // what waited goes now
        let waited = waiting
        queue = []
        outbox.removeAll { $0.accepted }
        for q in waited { demoTurn(q.text) }
        liveTick += 1
    }

    private func loadDemo() {
        if isNew || loaded { return }
        loaded = true
        guard let f: ChatFixture = Demo.load(id, in: "fixtures/chats") else {
            error = .server("No such chat.")
            gone = true
            return
        }
        let shift = Date().timeIntervalSince1970 * 1000 - f.now
        header = f.header
        if let at = f.header.cache?.at { header?.cache?.at = at + shift }
        header?.usage = Demo.shiftResets(f.header.usage, by: shift)
        status = f.status
        turns = f.turns.turns.map { $0.shifted(shift) }
        more = Demo.args.contains("-older")
        demoCards = f.cards.mapValues { $0.shifted(shift) }
        if Demo.args.contains("-long") { upsert([Self.demoPlan(steps: 40, at: Date().timeIntervalSince1970 * 1000)]) }
        if Demo.args.contains("-stream") { demoStream() }
    }

    // a229: what the scroll tests need: a long reply (`-long`), a reply that streams in (`-stream`), and older pages
    // that load at the top (`-older`). Invented words only.

    static let demoPlanPrompt = "Write the whole plan out, step by step."

    /// one line of the made-up plan; lines differ in length so they wrap to different heights
    static func demoStep(_ n: Int) -> String {
        let tails = ["the walls get the warm grey and the trim stays white.",
                     "check the light at noon and again in the evening before the second coat goes on, so the colour "
                        + "reads the same in both.",
                     "tape the window frames.",
                     "the hall ceiling takes the paler mix; it makes the narrow part feel wider and keeps the "
                        + "stairs bright without a lamp on."]
        return "Step \(n) of the plan: " + tails[n % tails.count]
    }

    /// Claude's reply of `steps` lines, done (a turn of its own after the chat's)
    static func demoPlan(steps: Int, at start: Double, working: Bool = false) -> Turn {
        let md = (0..<steps).map { MD(t: "p", text: demoStep($0 + 1)) }
        return Turn(id: working ? "demo-stream" : "demo-plan", kind: "prompt", start: start,
                    state: working ? "working" : "done", prompt: Prompt(text: demoPlanPrompt),
                    handle: working ? Handle(title: "Working", stats: "", since: start) : nil, open: false,
                    blocks: steps == 0 ? [] : [Block(type: "text", id: "demo-plan-a", answer: true, md: md)],
                    rev: "demo-\(steps)")
    }

    /// the demo's reply streams in, a line every 0.4 s for 160 lines (a minute: time to scroll away and back), as the PC's turn events bring it.
    /// a236: with `-stepped` it grows only when a test asks (`demoStreamNext`), so the test steps it instead of racing a timer.
    private func demoStream() {
        let start = Date().timeIntervalSince1970 * 1000
        status = ChatStatus(state: "working", ts: start, live: true, running: true)
        header?.state = "working"
        upsert([Self.demoPlan(steps: 0, at: start, working: true)])
        demoStreamStart = start
        demoStreamLines = 0
        if Demo.args.contains("-stepped") {
            Self.demoStreaming = self
            return
        }
        Task { [weak self] in
            for _ in 1...Self.demoStreamTotal {
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard let self, !Task.isCancelled else { return }
                self.demoStreamNext()
            }
        }
    }

    static let demoStreamTotal = 160
    /// a236: the chat whose `-stepped` demo reply waits for `demoStreamNext`
    static weak var demoStreaming: ChatStore?
    @ObservationIgnored private var demoStreamStart = 0.0
    @ObservationIgnored private(set) var demoStreamLines = 0

    /// the demo reply's next `k` lines arrive, as one turn event each; after the last one the turn is done
    func demoStreamNext(_ k: Int = 1) {
        for _ in 0..<k where demoStreamLines < Self.demoStreamTotal {
            demoStreamLines += 1
            upsert([Self.demoPlan(steps: demoStreamLines, at: demoStreamStart, working: demoStreamLines < Self.demoStreamTotal)])
            liveTick += 1
            if demoStreamLines == Self.demoStreamTotal {
                status = ChatStatus(state: "idle", ts: Date().timeIntervalSince1970 * 1000, live: true, running: true)
                header?.state = "idle"
            }
        }
    }

    /// `-older`: three older pages, two turns each, 2.5 s after the top is reached (time to see where things were)
    private var demoOlderPages = 0

    private func demoLoadOlder() async {
        guard Demo.args.contains("-older"), let first = turns.first else { more = false; return }
        loadingOlder = true
        defer { loadingOlder = false }
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        demoOlderPages += 1
        let page = demoOlderPages
        let older = (0..<2).map { k -> Turn in
            let n = page * 2 - k
            let answer = Block(type: "text", id: "demo-old-a-\(n)", answer: true,
                               md: [MD(t: "p", text: "Earlier answer \(n): the samples went up on the hall wall in "
                                       + "three squares, side by side, and the middle one looked best in the "
                                       + "morning light."),
                                    MD(t: "p", text: "Earlier answer \(n), second part: the trim stays as it is.")])
            return Turn(id: "demo-old-\(n)", kind: "prompt", start: first.start - Double(k + 1) * 60_000,
                        state: "done", prompt: Prompt(text: "Earlier question \(n)"), open: false, blocks: [answer],
                        rev: "demo")
        }
        upsert(older)
        more = page < 3
    }
}

private struct CutEvent: Decodable {
    var ids: [String]
}

private struct QueueEvent: Decodable {
    var items: [QueueItem]
}

// The demo fixtures were recorded at `now`; moving every time by the same amount keeps live clocks right.
extension Turn {
    func shifted(_ ms: Double) -> Turn {
        var t = self
        t.start += ms
        t.handle?.since = handle?.since.map { $0 + ms }
        t.blocks = blocks.map { b in
            var b = b
            b.since = b.since.map { $0 + ms }
            return b
        }
        return t
    }
}

extension CardDetail {
    func shifted(_ ms: Double) -> CardDetail {
        var c = self
        c.since = since.map { $0 + ms }
        c.rows = rows.map { r in
            var r = r
            r.since = r.since.map { $0 + ms }
            return r
        }
        return c
    }
}
