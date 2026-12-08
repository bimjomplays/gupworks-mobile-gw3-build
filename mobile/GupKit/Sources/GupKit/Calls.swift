import Foundation

// a342 (docs/cards/rethink, concept A on the iPhone, mockups A3 and A4): the reply is the decision. A project's call
// is drawn at the end of the reply that made it; the main chat's box answers that call only ("1", "1, and …", or his
// own words), "New topic" sends a normal message and leaves it open, and after answering, Next names the following
// call. These are the rules, testable on Linux; the views are in mobile/ios/Sources/CallViews.swift.

/// What the bound box's words mean (the desktop's FullComposer::parseCallReply): "2", "2.", "1, and turn the widget on
/// too", "1 - but keep the old one", "1 and …" pick with a note; "2 more things" and anything else are his own words.
enum CallReply: Equatable {
    case pick(Int, note: String)
    case words(String)

    static func parse(_ text: String, options: Int) -> CallReply {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = t.first, let n = first.wholeNumberValue, (1...9).contains(n), n <= options else { return .words(t) }
        var rest = Substring(t.dropFirst())
        if rest.first?.isNumber == true { return .words(t) }
        // "2", "2.", "2)", "2:"
        let bare = rest.trimmingCharacters(in: .whitespaces)
        if bare.isEmpty || [".", ")", ":"].contains(bare) { return .pick(n - 1, note: "") }
        // "1, and …", "1 - …", "1: …"
        let marks: Set<Character> = [",", ".", ":", ";", ")", "-", "\u{2013}", "\u{2014}"]
        let lead = rest.drop { $0 == " " }
        if let m = lead.first, marks.contains(m) {
            let note = lead.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
            return note.isEmpty ? .pick(n - 1, note: "") : .pick(n - 1, note: simplified(note))
        }
        // "1 and …", "1 but …": a joining word after a space
        guard rest.first == " " else { return .words(t) }
        rest = rest.drop { $0 == " " }
        let word = rest.prefix { $0.isLetter }.lowercased()
        let joins: Set<String> = ["and", "but", "plus", "with", "then", "also", "only", "if", "so", "though"]
        if joins.contains(word) { return .pick(n - 1, note: simplified(String(rest))) }
        return .words(t)
    }

    static func simplified(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// The open call a project's main chat's box answers: the newest open one of that chat (one open call per project).
struct BoundCall: Equatable {
    var key: String
    var askId: String
    var projectId: String
    var question: String
    var work: String?
    var options: [NeedItem.Option]
    var ifIgnored: String?

    init(_ item: NeedItem) {
        key = item.key
        askId = item.askId ?? ""
        projectId = item.projectId ?? ""
        let q = (item.question ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        question = q.isEmpty ? item.title : q
        let w = (item.work ?? "").trimmingCharacters(in: .whitespaces)
        work = w.isEmpty ? nil : w
        options = item.options
        ifIgnored = item.ifIgnored
    }

    /// `chat`'s bound call: its newest open project call, if it is a project's main chat with one
    static func of(chat: String, needs: NeedsState?, dropped: Set<String> = []) -> BoundCall? {
        CallState.open(needs, dropped: dropped)
            .filter { $0.chatId == chat }
            .max { $0.since != $1.since ? $0.since < $1.since : $0.key < $1.key }
            .map(BoundCall.init)
    }

    /// What the box sends: his message to the chat (it shows as his bubble), the pick that answers this call only,
    /// and the line under his bubble. `picked`: a choice he tapped in the reply (then the words are its note).
    func answer(_ draft: String, picked: Int? = nil) -> CallAnswer? {
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let reply: CallReply
        if let picked, options.indices.contains(picked) {
            reply = .pick(picked, note: CallReply.simplified(words))
        } else {
            reply = CallReply.parse(words, options: options.count)
        }
        switch reply {
        case .pick(let i, let note):
            let label = options[i].label
            let answer = note.isEmpty ? label : "\(label), \(note)"
            return CallAnswer(message: prefixed(answer),
                              pick: AskPick(id: askId, answer: answer, option: i, note: note.isEmpty ? nil : note),
                              caption: "Answered your call \u{00B7} \(label)" + (note.isEmpty ? "" : " + note"))
        case .words(let w):
            guard !w.isEmpty else { return nil }
            return CallAnswer(message: prefixed(w), pick: AskPick(id: askId, answer: w),
                              caption: "Answered your call \u{00B7} in your words")
        }
    }

    /// a thread's question: "a21: Ship the grid", as the desktop's card sends it
    private func prefixed(_ s: String) -> String { work.map { "\($0): \(s)" } ?? s }

    /// "Answering: Ship the new gallery grid?"
    var strip: String { "Answering: \(question)" }
}

struct CallAnswer: Equatable {
    var message: String
    var pick: AskPick
    var caption: String
}

/// Which calls are open, and what the call at the end of a reply shows.
enum CallState {
    /// every open project call (snoozed and parked ones too: they are still open in their chat), without the ones the
    /// phone answered a moment ago or dismissed
    static func open(_ needs: NeedsState?, dropped: Set<String> = []) -> [NeedItem] {
        guard let n = needs else { return [] }
        return n.items.filter { i in
            guard i.source == "project", i.askId != nil, i.kind == "ask" || i.kind == "next" else { return false }
            if dropped.contains(i.key) { return false }
            if let d = n.dismissed[i.key], d >= i.since { return false }
            return true
        }
    }

    /// Is the call at the end of this reply still open? With the PC's list: when the list holds it. Without one (an
    /// older PC, the demo without -needs): until he wrote again after it.
    static func isOpen(_ o: Outside, chat: String, needs: NeedsState?, dropped: Set<String> = []) -> Bool {
        guard let needs, let id = o.ask, !id.isEmpty else { return o.answered != true }
        return open(needs, dropped: dropped).contains { $0.askId == id && $0.chatId == chat }
    }

    /// the item the call is, for its details and pictures
    static func item(_ o: Outside, chat: String, needs: NeedsState?) -> NeedItem? {
        guard let id = o.ask, !id.isEmpty else { return nil }
        return needs?.items.first { $0.askId == id && $0.chatId == chat }
    }

    /// "goes ahead with 1 if you don't answer" / "waits for you" (the desktop's YOUR CALL line), nil when not said
    static func note(ifIgnored: String?) -> String? {
        guard let s = ifIgnored?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        if s == "wait" { return "waits for you" }
        if Int(s) != nil { return "goes ahead with \(s) if you don't answer" }
        return nil
    }

    /// A4's line under his bubble: "Answered your call · Send it now + note". From the turns themselves when his
    /// message is a choice of the call just before it (so it shows after a reload and from the desktop too), else from
    /// what this phone sent (`sent`: his message's words to its line).
    static func captions(_ turns: [Turn], sent: [String: String] = [:]) -> [String: String] {
        var out: [String: String] = [:]
        var last: Outside?
        for t in turns {
            if let text = t.prompt.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                if let c = sent[text] {
                    out[t.id] = c
                } else if let call = last, let c = caption(text, for: call) {
                    out[t.id] = c
                }
            }
            if let ask = t.outside?.last(where: { $0.type == "ask" }) {
                last = ask
            } else if t.prompt.text?.isEmpty == false {
                last = nil  // a call answers from the very next message only
            }
        }
        return out
    }

    static func caption(_ text: String, for call: Outside) -> String? {
        var t = text
        if let w = call.work, !w.isEmpty, t.hasPrefix("\(w): ") { t = String(t.dropFirst(w.count + 2)) }
        for o in call.options ?? [] {
            if t.caseInsensitiveCompare(o) == .orderedSame { return "Answered your call \u{00B7} \(o)" }
            if t.lowercased().hasPrefix(o.lowercased() + ", ") { return "Answered your call \u{00B7} \(o) + note" }
        }
        return nil
    }
}
