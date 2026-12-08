import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#endif

/// The app's state: the pairing (Keychain), the last home list and what went wrong last.
@Observable
@MainActor
final class AppModel {
    private(set) var pairing: Pairing?
    private(set) var home: Home? {
        didSet {
            if let h = home {
                // the PC's clock for wait times and snoozes; keys the PC no longer lists need no bridging
                pcSkew = h.now - Date().timeIntervalSince1970 * 1000
                let listed = Set(h.needs?.items.map(\.key) ?? [])
                needsDropped = needsDropped.filter { listed.contains($0) }
            }
        }
    }
    /// the PC's milliseconds minus the phone's, as of the last list
    private(set) var pcSkew: Double = 0
    /// items answered, snoozed or dismissed here a moment ago: off the deck until the PC's next list (a230)
    private(set) var needsDropped: Set<String> = []
    /// the header's count, a notification or gupworks3://needs/<key> asks for the calls (a342: a project's call opens
    /// its chat at the call; "" or anything else: the calls list)
    var openNeeds: String?
    /// a342: Next (or Open reply in the calls list) asks for this call's chat, with the call in view
    var goToCall: NeedItem?
    /// Open chat from the deck: the chat that should bring this question's card into view once it shows (a230)
    var reveal: NeedsRevealRequest?
    private(set) var hello: Hello?
    private(set) var error: APIError?
    private(set) var loading = false
    private(set) var lastRefresh: Date?
    /// a rename, pin, archive or delete the PC refused or never got, for an alert
    var actionError: String?
    /// a gupworks3://pair link the system opened the app with (iPhone camera scan), for the pairing screen
    var incomingLink: String?

    let demo: Bool
    private let api = APIClient()

    /// `demo`: the unit tests' demo model (the app reads -demo from its arguments)
    init(demo forced: Bool? = nil) {
        let args = Demo.args
        demo = forced ?? Demo.isOn
        if demo {
            pairing = args.contains("-unpaired") ? nil : Demo.pairing
        } else {
            pairing = PairingStore.load()
        }
    }

    var isPaired: Bool { pairing != nil }

    /// File transfer (a144): one store for the paired PC, kept while the app runs so files go on up after you leave
    /// the page
    @ObservationIgnored private var transferCache: (key: String?, store: TransferStore)?
    var transfer: TransferStore {
        let key = pairing.map { $0.baseURL.absoluteString + " " + $0.token }
        if let c = transferCache, c.key == key { return c.store }
        let s = TransferStore(pairing: pairing, demo: demo)
        transferCache = (key, s)
        return s
    }

    func pair(with link: PairLink) async throws {
        #if canImport(UIKit)
        let device = UIDevice.current.name
        #else
        let device = "Linux"
        #endif
        let p = try await api.pair(link, device: device)
        guard PairingStore.save(p) else { throw APIError.server("The phone couldn't keep the key (Keychain).") }
        pairing = p
        error = nil
        home = nil  // RootView's task loads the list for the new pairing
    }

    func unpair() {
        if !demo, let p = pairing {
            Routes.shared.forget(p.baseURL)
            // a233: no more pushes to this phone, and its answer-only token goes
            AnswerPassStore.clear()
            let api = self.api
            Task { try? await api.unregisterPush(p) }
        }
        if !demo { PairingStore.clear() }
        pairing = nil
        home = nil
        hello = nil
        error = nil
    }

    /// Keeps the list live from the PC's home stream until the task is cancelled (the app leaves the front).
    func followHome() async {
        guard !demo, let p = pairing else { return }
        var wait: UInt64 = 2
        while !Task.isCancelled {
            do {
                for try await e in api.events(p, "/v1/home/events") where e.name == "home" {
                    if let h = try? JSONDecoder().decode(Home.self, from: Data(e.data.utf8)) {
                        home = h
                        error = nil
                        lastRefresh = Date()
                    }
                    wait = 2
                }
            } catch let e as APIError {
                if Task.isCancelled { return }
                if e == .notPaired { error = e; return }
            } catch {
                if Task.isCancelled { return }
            }
            try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
            wait = min(wait * 2, 30)
        }
    }

    func refresh() async {
        guard let p = pairing else { return }
        if demo {
            home = Demo.home
            hello = Demo.load("hello")
            lastRefresh = Date()
            return
        }
        loading = true
        defer { loading = false }
        do {
            home = try await api.home(p)
            error = nil
            lastRefresh = Date()
            if hello == nil { hello = try? await api.hello(p) }
        } catch {
            // a refresh the app stopped (it went to the back, a pull started over) isn't the PC's fault
            let e = APIError.from(error)
            if Task.isCancelled || e.isCancelled { return }
            self.error = e
        }
    }

    // MARK: chat edits (slice 3): shown in the list at once, then sent; the PC's next list has them too

    /// Rename, pin or archive one of the Chats. False when it didn't go through (the list is read again).
    @discardableResult
    func edit(_ id: String, _ e: ChatEdit) async -> Bool {
        showLocally(id, e, deleted: false)
        if demo { return true }
        guard let p = pairing else { return false }
        do {
            try await api.editChat(p, id, e)
            return true
        } catch {
            actionError = APIError.from(error).message
            await refresh()
            return false
        }
    }

    /// Deletes a chat as the desktop does: out of the list and its process ended; the PC keeps its transcript, so
    /// it can be brought back there (`gw3-phone restore`).
    @discardableResult
    func delete(_ id: String) async -> Bool {
        showLocally(id, ChatEdit(), deleted: true)
        if demo { return true }
        guard let p = pairing else { return false }
        do {
            try await api.deleteChat(p, id)
            return true
        } catch {
            actionError = APIError.from(error).message
            await refresh()
            return false
        }
    }

    // MARK: the menu (5c, 5d)

    /// Pinned in its order: chats and projects (an older PC without the order: its pinned chats).
    var pinnedItems: [PinItem] { home.map(Self.pinnedItems) ?? [] }

    static func pinnedItems(_ h: Home) -> [PinItem] {
        let chats = h.setups + h.chats
        guard let order = h.pinned else { return chats.filter(\.pinned).map { .chat($0) } }
        return order.compactMap { r in
            if r.kind == "project" { return h.listed.first { $0.id == r.id }.map { .project($0) } }
            return chats.first { $0.id == r.id }.map { .chat($0) }
        }
    }

    /// every other chat, newest first
    var recents: [ChatRow] { home.map(Self.recents) ?? [] }

    static func recents(_ h: Home) -> [ChatRow] {
        let pinned = Set(pinnedItems(h).compactMap { if case .chat(let c) = $0 { return c.id } else { return nil } })
        return (h.setups + h.chats).filter { !pinned.contains($0.id) && !$0.pinned }
            .sorted { $0.lastActive > $1.lastActive }
    }

    /// a project or chat waits on you: the menu button's violet dot
    var needsYou: Bool {
        guard let h = home else { return false }
        let waiting: Set<String> = ["needs", "permission"]
        return h.listed.contains { waiting.contains($0.state) } || (h.setups + h.chats).contains { waiting.contains($0.state) }
            || !(h.studioNeeds ?? []).isEmpty
    }

    func isPinned(project id: String) -> Bool {
        home?.pinned?.contains(PinRef(kind: "project", id: id)) ?? false
    }

    /// Pins a project (first in Pinned) or unpins it; projects are pinned only on the phone.
    func togglePin(project id: String) async {
        let ref = PinRef(kind: "project", id: id)
        var order = pinnedItems.map(\.ref)
        if order.contains(ref) { order.removeAll { $0 == ref } } else { order.insert(ref, at: 0) }
        await setPinned(order)
    }

    /// YouTube Studio's icon and colour (a191): shown at once, then kept by the PC, which the desktop reads too.
    func setStudioLook(icon: String, color: String?) async {
        guard var h = home, h.studio != nil else { return }
        h.studio?.icon = icon
        h.studio?.color = color
        home = h
        if demo { return }
        guard let p = pairing else { return }
        do {
            home = try await api.setStudioLook(p, icon: icon, color: color)
        } catch {
            actionError = APIError.from(error).message
            await refresh()
        }
    }

    /// Pinned in a new order (5d's Done, or a pin or unpin): shown at once, then sent; the PC answers with the home.
    func setPinned(_ order: [PinRef]) async {
        guard var h = home else { return }
        let chats = Set(order.filter { $0.kind == "chat" }.map(\.id))
        h.pinned = order
        h.setups = h.setups.map { var c = $0; c.pinned = chats.contains(c.id); return c }
        h.chats = h.chats.map { var c = $0; c.pinned = chats.contains(c.id); return c }
        home = h
        if demo { return }
        guard let p = pairing else { return }
        do {
            home = try await api.setPinned(p, order)
        } catch {
            actionError = APIError.from(error).message
            await refresh()
        }
    }

    /// Chats whose words match (5c's search): the PC's search; the demo's comes from its fixture.
    func search(_ q: String) async -> [SearchHit] {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        if demo {
            let r: SearchReply? = Demo.load("search")
            return r?.chats ?? []
        }
        guard let p = pairing else { return [] }
        return (try? await api.search(p, q))?.chats ?? []
    }

    // MARK: the Projects page (a121)

    /// Projects whose chats say the words (the Projects page's search past their names).
    func searchProjects(_ q: String) async -> [ProjectHit] {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        if demo {
            let r: ProjectSearchReply? = Demo.load("search")
            return r?.projects ?? []
        }
        guard let p = pairing else { return [] }
        return (try? await api.searchProjects(p, q))?.projects ?? []
    }

    /// Archives or brings back a project: it moves between the list and Archived at once, then the PC's list follows.
    func setArchived(project id: String, _ on: Bool) async {
        if var h = home {
            var all = h.projects + (h.archivedProjects ?? [])
            all = all.filter { $0.id == id } + all.filter { $0.id != id }
            if let row = all.first {
                h.projects.removeAll { $0.id == id }
                h.archivedProjects?.removeAll { $0.id == id }
                if on { h.archivedProjects = [row] + (h.archivedProjects ?? []) } else { h.projects.insert(row, at: 0) }
                if on { h.pinned?.removeAll { $0 == PinRef(kind: "project", id: id) } }
                home = h
            }
        }
        if demo { return }
        guard let p = pairing else { return }
        do {
            _ = try await api.archiveProject(p, id, on)
            await refresh()
        } catch {
            actionError = APIError.from(error).message
            await refresh()
        }
    }

    /// The folders in the projects folder a new project can start in.
    func projectFolders() async -> FoldersReply? {
        if demo { return Demo.load("folders") }
        guard let p = pairing else { return nil }
        return try? await api.projectFolders(p)
    }

    /// A new project (03): its files go up first, then the PC makes it and starts its main chat.
    func createProject(name: String, goal: String, icon: String?, color: String?, folder: String,
                       files: [Attachment], clientId: String) async throws -> NewProjectReply {
        if demo {
            let id = name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: "-")
            let row = ProjectRow(id: id, name: name, state: "working", detail: "", needs: 0, permission: 0, working: 1,
                                 paused: false, mainChatId: nil, icon: icon, color: color,
                                 lastActive: Date().timeIntervalSince1970 * 1000,
                                 created: Date().timeIntervalSince1970 * 1000)
            home?.projects.insert(row, at: 0)
            return NewProjectReply(projectId: id, mainChatId: nil, running: true, name: name)
        }
        guard let p = pairing else { throw APIError.notPaired }
        var paths: [String] = []
        for a in files {
            paths.append(try await api.upload(p, a.data, name: a.name, type: a.type, chat: "new").path)
        }
        let r = try await api.createProject(p, NewProjectBody(name: name, goal: goal, icon: icon, color: color,
                                                              folder: folder, files: paths, clientId: clientId))
        await refresh()
        return r
    }

    /// a project row by id, archived ones too
    func projectRow(_ id: String) -> ProjectRow? {
        guard let h = home else { return nil }
        return (h.projects + (h.archivedProjects ?? [])).first { $0.id == id }
    }

    /// Settings' changes shown in the list at once (name, icon, colour).
    func showProject(_ s: ProjectSettings) {
        guard var h = home else { return }
        func change(_ rows: [ProjectRow]) -> [ProjectRow] {
            rows.map { r in
                guard r.id == s.id else { return r }
                var r = r
                r.name = s.name
                r.icon = s.icon
                r.color = s.color
                return r
            }
        }
        h.projects = change(h.projects)
        h.archivedProjects = h.archivedProjects.map(change)
        home = h
    }

    /// Settings (11): the project's own settings with what its pickers offer.
    func projectSettings(_ id: String) async throws -> ProjectSettings {
        if demo {
            if let f: ProjectFixture = Demo.load(id, in: "fixtures/projects"), let s = f.settings { return s }
            let r = projectRow(id)
            let models: ModelsReply? = Demo.load("models")
            return ProjectSettings(id: id, name: r?.name ?? id, icon: r?.icon, color: r?.color, goal: "",
                                   instructions: "", folder: "/work/Projects/\(id)", notes: "", parts: [], mainModel: "",
                                   mainEffort: "", mainLabel: "Default", threadModels: [:], threadLabel: "Automatic",
                                   usage: "None yet", paused: r?.paused ?? false,
                                   archived: home?.archivedProjects?.contains { $0.id == id } ?? false,
                                   models: models?.models ?? [])
        }
        guard let p = pairing else { throw APIError.notPaired }
        return try await api.projectSettings(p, id)
    }

    /// Settings' ✓: only what changed goes; the list shows the new name and look at once.
    func updateProject(_ id: String, _ patch: ProjectPatch) async throws -> ProjectSettings {
        if demo {
            var s = try await projectSettings(id)
            if let v = patch.name { s.name = v }
            if let v = patch.goal { s.goal = v }
            if let v = patch.instructions { s.instructions = v }
            if let v = patch.icon { s.icon = v }
            if let v = patch.color { s.color = v.isEmpty ? nil : v }
            showProject(s)
            return s
        }
        guard let p = pairing else { throw APIError.notPaired }
        let s = try await api.updateProject(p, id, patch)
        showProject(s)
        return s
    }

    /// Settings' Pause project: every thread stops after its step.
    func pauseProject(_ id: String, _ on: Bool) async throws {
        if demo {
            if var h = home, let i = h.projects.firstIndex(where: { $0.id == id }) {
                h.projects[i].paused = on
                home = h
            }
            return
        }
        guard let p = pairing else { throw APIError.notPaired }
        _ = try await api.pauseProject(p, id, on)
        await refresh()
    }

    /// Settings' Delete (after typing delete): the project's record goes; its folder and notes stay on the PC.
    func deleteProject(_ id: String) async throws {
        if !demo {
            guard let p = pairing else { throw APIError.notPaired }
            try await api.deleteProject(p, id)
        }
        forgetProject(id)
        if !demo { await refresh() }
    }

    /// Usage (12): the project's tokens from its chats' transcripts.
    func projectUsage(_ id: String) async throws -> ProjectUsage {
        if demo {
            let f: ProjectFixture? = Demo.load(id, in: "fixtures/projects")
            if let u = f?.usage { return u }
            return ProjectUsage(total: 0, totalText: "0 tokens", since: "nothing used yet", main: 0, mainText: "0",
                                threads: 0, threadsText: "0", threadCount: 0, models: [], biggest: [], cacheReads: 0,
                                plan: nil, footer: "")
        }
        guard let p = pairing else { throw APIError.notPaired }
        return try await api.projectUsage(p, project: id)
    }

    /// A deleted project leaves the lists at once.
    func forgetProject(_ id: String) {
        guard var h = home else { return }
        h.projects.removeAll { $0.id == id }
        h.archivedProjects?.removeAll { $0.id == id }
        h.pinned?.removeAll { $0 == PinRef(kind: "project", id: id) }
        home = h
    }

    private func showLocally(_ id: String, _ e: ChatEdit, deleted: Bool) {
        guard var h = home else { return }
        let ref = PinRef(kind: "chat", id: id)
        if deleted || e.archived == true || e.pinned == false {
            h.pinned?.removeAll { $0 == ref }
        } else if e.pinned == true, h.pinned?.contains(ref) == false {
            h.pinned?.insert(ref, at: 0)  // a fresh pin goes first, as the PC lists it
        }
        var archived = 0
        func change(_ rows: [ChatRow]) -> [ChatRow] {
            var out: [ChatRow] = []
            for var c in rows {
                guard c.id == id else { out.append(c); continue }
                if deleted || e.archived == true {
                    if e.archived == true { archived += 1 }
                    continue
                }
                if let t = e.title { c.title = t }
                if let p = e.pinned { c.pinned = p }
                out.append(c)
            }
            // pinned first, as the PC lists them (the rest keep their order)
            return out.filter(\.pinned) + out.filter { !$0.pinned }
        }
        h.setups = change(h.setups)
        h.chats = change(h.chats)
        h.archivedCount += archived
        home = h
    }
}

// MARK: the needs-you bar (a230): the card deck's state and what its buttons do
extension AppModel {
    var pcNow: Double { Date().timeIntervalSince1970 * 1000 + pcSkew }

    var needsDeck: NeedsDeck { NeedsDeck(home?.needs, now: pcNow, dropped: needsDropped) }

    /// gupworks3://needs/<key> (or a notification's userInfo "needs"): open the deck at that card
    func open(needsLink url: URL) -> Bool {
        guard url.scheme == "gupworks3", url.host == "needs" else { return false }
        openNeeds = String(url.path.drop { $0 == "/" }).removingPercentEncoding ?? ""
        return true
    }

    /// One tap on an answer (`option`) or "Something else…" (`text`). True when the PC took it; the card leaves at once
    /// and comes back with an error if not. Memory's Show memory is the caller's sheet.
    @discardableResult
    func answer(need item: NeedItem, option: Int? = nil, text: String? = nil) async -> Bool {
        let stays = item.kind == "memory"  // the warning stays while memory is full (Sleep idle chats moves its numbers)
        if !stays { needsDropped.insert(item.key) }
        return await needsAction("answer", NeedsAction(key: item.key, option: option, text: text), item: item, drop: !stays)
    }

    /// a342: the chat's bound box answered this call (the message carries the answer): off the list and the box at
    /// once, until the PC's next list says so too
    func answered(call key: String) {
        needsDropped.insert(key)
        if demo { applyLocally("answer", NeedsAction(key: key)) }
    }

    @discardableResult
    func snooze(need item: NeedItem) async -> Bool {
        needsDropped.insert(item.key)
        return await needsAction("snooze", NeedsAction(key: item.key), item: item, drop: true)
    }

    @discardableResult
    func dismiss(need item: NeedItem) async -> Bool {
        needsDropped.insert(item.key)
        return await needsAction("dismiss", NeedsAction(key: item.key), item: item, drop: true)
    }

    /// Bring back (or Park) a project: its questions come back to the deck
    @discardableResult
    func park(project id: String, _ parked: Bool) async -> Bool {
        await needsAction("park", NeedsAction(projectId: id, parked: parked), item: nil, drop: false)
    }

    private func needsAction(_ what: String, _ body: NeedsAction, item: NeedItem?, drop: Bool) async -> Bool {
        if demo {
            applyLocally(what, body)
            return true
        }
        guard let p = pairing else { return false }
        do {
            let r = try await api.needs(p, what, body)
            if let n = r.needs, var h = home {
                h.needs = n
                home = h
            }
            return true
        } catch {
            if let item { needsDropped.remove(item.key) }
            actionError = APIError.from(error).message
            return false
        }
    }

    /// The demo's PC: what the real one would list after the action
    private func applyLocally(_ what: String, _ b: NeedsAction) {
        guard var h = home, var n = h.needs else { return }
        let now = pcNow
        switch what {
        case "answer":
            if let k = b.key, !k.hasPrefix("memory:") { n.items.removeAll { $0.key == k } }
        case "dismiss":
            if let k = b.key { n.dismissed[k] = now; n.items.removeAll { $0.key == k && !k.hasPrefix("memory:") } }
        case "snooze":
            if let k = b.key { n.snoozed[k] = now + 3_600_000 }
        case "park":
            if let id = b.projectId {
                n.parked.removeAll { $0.projectId == id }
                if b.parked == true, let name = n.items.first(where: { $0.projectId == id })?.name {
                    n.parked.append(ParkedProject(projectId: id, name: name))
                }
            }
        default: break
        }
        h.needs = n
        home = h
    }

    func memory() async throws -> MemoryView {
        if demo, let m: MemoryView = Demo.load("memory") { return m }
        guard let p = pairing else { throw APIError.notPaired }
        return try await api.memory(p)
    }

    func sleep(_ body: SleepBody) async throws -> SleepReply {
        if demo {
            return body.all == true ? SleepReply(sleptChats: ["00000003-1111-4222-8333-000000000003"], awakeCount: 3)
                : SleepReply(chat: body.chatId, sleptOne: true)
        }
        guard let p = pairing else { throw APIError.notPaired }
        return try await api.sleep(p, body)
    }
}

/// One row of the menu's Pinned.
enum PinItem: Identifiable, Equatable {
    case chat(ChatRow)
    case project(ProjectRow)

    var ref: PinRef {
        switch self {
        case .chat(let c): return PinRef(kind: "chat", id: c.id)
        case .project(let p): return PinRef(kind: "project", id: p.id)
        }
    }

    var id: String { "\(ref.kind)-\(ref.id)" }

    var title: String {
        switch self {
        case .chat(let c): return c.title
        case .project(let p): return p.name
        }
    }
}
