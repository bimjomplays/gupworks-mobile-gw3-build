import SwiftUI
import UIKit

/// What the main screen shows: a new chat (5a, fresh each time) or one of the chats.
enum Current: Hashable {
    case new(UUID)
    case chat(String, sheet: Bool)

    static var fresh: Current { .new(UUID()) }
}

/// A place from the menu's top rows, pushed over the chat.
enum Place: String, Hashable, CaseIterable {
    case projects, studio, scheduled, quick, transfer, bot

    var title: String {
        switch self {
        case .projects: return "Projects"
        case .studio: return "Studio"
        case .scheduled: return "Scheduled"
        case .quick: return "Quick actions"
        case .transfer: return "File transfer"
        case .bot: return "Gup Bot"
        }
    }

    /// the menu's top rows: YouTube Studio is a row of the Projects list instead (a191), as on the desktop
    static var menuRows: [Place] { allCases.filter { $0 != .studio } }

    /// a page with its own menu button instead of a back button
    var hasMenu: Bool { self == .projects || self == .studio || self == .transfer }
}

/// What the main chat needs from the shell around it: the menu, a new chat, the temporary switch.
struct ChatShell {
    var openMenu: () -> Void
    var newChat: () -> Void
    /// the chat went away (deleted or archived): a new chat takes its place
    var leave: () -> Void
    var temporary: Bool
    var toggleTemporary: () -> Void
    /// the new chat was made on the PC by its first message
    var made: (String) -> Void
    /// something waits on you: the menu button's violet dot
    var menuDot: Bool
    /// read when the keyboard would come up: not over an open menu
    var menuIsOpen: () -> Bool = { false }
}

/// 5a-5d: ChatGPT's layout. The app opens on a new chat with the keyboard up; the menu slides out from the left
/// (its button, or a swipe right anywhere in the chat) and the chat slides over to the right, dimmed. A swipe left
/// anywhere (the menu or the chat's strip) closes it the same way.
struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var current: Current
    @State private var path = NavigationPath()
    @State private var menuOpen: Bool
    /// how far a swipe has moved the chat so far (0 when nothing moves)
    @State private var drag: CGFloat = 0
    /// a pin is lifted for sorting: a sideways move drags the pin, not the menu
    @State private var pinLifted = false
    /// the touch swiped the menu: the row it started on doesn't count as tapped
    @State private var swiped = SwipeMark()
    @State private var temporary: Bool
    /// the temporary chat once its first message made it: deleted when you leave
    @State private var temporaryId: String?
    /// the chat the new chat became, for the menu's highlight
    @State private var madeId: String?
    @State private var showSettings = false
    /// a342: a notification's call that came before the first list (it opens once the list is in)
    @State private var pendingCall: String?
    @State private var opened = 0
    /// the stack starts at a page with its own menu button (Projects, File transfer): it and a project's chat opened
    /// from it take the menu's swipe too
    @State private var onProjects = false
    /// a141: the Overview of the project whose main chat is on top, slid in from the right over it
    @State private var overview = OverviewHost()
    private let alerts = StudioAlerts.shared

    init() {
        let args = Demo.args
        // the demo's flags for the screenshot tests
        var start = Current.fresh
        if Demo.isOn, let i = args.firstIndex(of: "-open"), i + 1 < args.count {
            start = .chat(args[i + 1], sheet: args.contains("-sheet"))
        }
        _current = State(initialValue: start)
        _menuOpen = State(initialValue: Demo.isOn && args.contains("-menu"))
        _temporary = State(initialValue: Demo.isOn && args.contains("-temporary"))
        if Demo.isOn, let i = args.firstIndex(of: "-place"), i + 1 < args.count, let p = Place(rawValue: args[i + 1]) {
            var path = NavigationPath([p])
            if p == .studio, let j = args.firstIndex(of: "-studio"), j + 1 < args.count {
                // -studio <pid>[/<vid>[/<stage>]]: the channel page, its video's overview or one stage
                let parts = args[j + 1].split(separator: "/").map(String.init)
                path.append(StudioRoute.channel(parts[0]))
                if parts.count > 1 { path.append(StudioRoute.video(parts[0], parts[1], stage: parts.count > 2 ? parts[2] : nil)) }
            }
            if let j = args.firstIndex(of: "-push"), j + 1 < args.count {
                path.append(ChatRoute(id: args[j + 1], sheet: args.contains("-sheet")))
            }
            _path = State(initialValue: path)
            _onProjects = State(initialValue: p.hasMenu)
        }
        // a181: the Studio's Edit stage on the demo's test video (and its chat over it)
        if Demo.isOn, args.contains("-studioEdit") {
            var path = NavigationPath([Place.studio])
            path.append(StudioEditRoute(projectId: "studio-test", videoId: "keeper", title: "The Keeper of Gull Point"))
            if args.contains("-studioChat") {
                path.append(ChatRoute(id: "studio-demo-chat", context: "Edit · shot 6 selected"))
            }
            _path = State(initialValue: path)
            _onProjects = State(initialValue: true)
        }
    }

    /// the status bar's height, read from the window: inside the full-screen reader below the proxy reports no inset
    private static var statusBarHeight: CGFloat {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)?.safeAreaInsets.top ?? 0
    }

    var body: some View {
        GeometryReader { geo in
            let swipe = MenuDrag(width: max(geo.size.width - 91, 240))
            let width = swipe.width
            let x = swipe.x(open: menuOpen, dx: drag)
            let slide = OverviewDrag(width: Double(geo.size.width))
            let p = overview.progress
            ZStack(alignment: .topLeading) {
                MenuView(current: shownId, open: menuOpen,
                         pick: { c in if !swiped.now { pick(c) } },
                         newChat: { if !swiped.now { newChat() } },
                         place: { p in if !swiped.now { go(p) } },
                         settings: { if !swiped.now { showSettings = true } },
                         lifting: { pinLifted = $0 })
                    .padding(.top, Self.statusBarHeight)
                    .frame(width: width)
                    .offset(x: (x - width) * 0.25)
                    .opacity(menuOpen || x > 0 ? 1 : 0)
                    .accessibilityHidden(!menuOpen)
                    .ignoresSafeArea(.keyboard)
                stack
                    .frame(width: geo.size.width)
                    .clipShape(RoundedRectangle(cornerRadius: x > 0 ? 44 : 0, style: .continuous))
                    .overlay {
                        if x > 0 {
                            RoundedRectangle(cornerRadius: 44, style: .continuous)
                                .stroke(Color(hex: 0x2A2A2A), lineWidth: 1)
                                .ignoresSafeArea()
                            Color.black.opacity(0.42 * x / width)
                                .clipShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
                                .ignoresSafeArea()
                                .contentShape(Rectangle())
                                .onTapGesture { close() }
                                .accessibilityLabel("Close the menu")
                                .accessibilityAddTraits(.isButton)
                                .accessibilityIdentifier("closeMenu")
                        }
                    }
                    .overlay {
                        // 1a: the chat dims under the Overview
                        if p > 0 {
                            Color.black.opacity(OverviewDrag.dim * p).ignoresSafeArea().allowsHitTesting(false)
                        }
                    }
                    .offset(x: x + CGFloat(slide.chatX(p)))
                    .accessibilityHidden(p >= 1)
                // a frame kept while the main chat is up, off the right edge when closed: its offset animates in
                // and out (an inserted view with a move transition kept reading off screen to accessibility); the
                // page itself is only in it while shown
                if let store = overview.store {
                    ZStack {
                        if overview.shown {
                            OverviewLayer(host: overview, store: store).transition(.identity)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .shadow(color: .black.opacity(0.5 * p), radius: 18, x: -4)
                    .offset(x: CGFloat(slide.overviewX(p)))
                    .allowsHitTesting(p > 0)
                }
            }
            .background(Color.black)
            // one pan over the whole screen opens and closes, so a swipe starting anywhere (the menu's rows, its
            // empty space, the chat's strip) follows the finger the same way
            .gesture(MenuSwipe(closing: menuOpen,
                               enabled: menuOpen ? !pinLifted
                                   : p == 0 && path.count <= (onProjects ? 1 : 0),
                               mark: swiped,
                               changed: { dx in drag = dx },
                               ended: { dx, v in
                                   let open = swipe.endsOpen(open: menuOpen, dx: dx, velocity: v)
                                   withAnimation(.snappy(duration: 0.3)) {
                                       drag = 0
                                       if open && !menuOpen { openMenu() }
                                       if !open { menuOpen = false }
                                   }
                               }))
            // a141: a swipe left in a project's main chat slides its Overview in; a swipe right takes it back
            // (a second UIKit pan beside the menu's; each lets the other run, and they start on opposite moves)
            .gesture(OverviewSwipe(closing: overview.open,
                                   enabled: overview.store != nil && !menuOpen && drag == 0
                                       && (overview.open ? overview.path.isEmpty : true),
                                   changed: { dx in overview.moved(slide.progress(open: overview.open, dx: Double(dx))) },
                                   ended: { dx, v in
                                       overview.settle(open: slide.endsOpen(open: overview.open, dx: Double(dx),
                                                                             velocity: Double(v)))
                                   }))
        }
        // up to the screen's top (a130): the GeometryReader sat below the status bar, so the chat stopped there and the
        // strip around the Dynamic Island was only black; now the turns scroll under it (the menu keeps its place)
        .ignoresSafeArea(edges: .top)
        .environment(overview)
        .sensoryFeedback(.impact(weight: .light), trigger: opened)
        .sheet(isPresented: $showSettings) { SettingsView() }
        // a342: every call (the header's count); a notification or gupworks3://needs/<key> opens that call's chat at
        // the call instead (the list when it is the memory warning or not known)
        .sheet(isPresented: Binding(get: { model.openNeeds == CallsListView.listMode || model.openNeeds == "" },
                                    set: { if !$0 { model.openNeeds = nil } })) {
            CallsListView { item in openFromDeck(item) }
                .environment(model)
        }
        .onChange(of: model.openNeeds) { _, key in
            if let key { want(call: key) }
        }
        .onChange(of: model.home != nil) { _, loaded in
            if loaded, let key = pendingCall {
                pendingCall = nil
                want(call: key)
            }
        }
        .onChange(of: model.goToCall) { _, item in
            // Next (A4): that chat, with its call in view
            guard let item else { return }
            model.goToCall = nil
            openFromDeck(item)
        }
        .onChange(of: alerts.needs) { _, key in
            // a needs-you notification was tapped: its call
            guard let key else { return }
            alerts.needs = nil
            model.openNeeds = key
        }
        .onAppear {
            // a233: the tap that launched the app came before this screen was there to see it change
            if let key = alerts.needs {
                alerts.needs = nil
                model.openNeeds = key
            }
        }
        .alert("That didn't work", isPresented: Binding(get: { model.actionError != nil },
                                                       set: { if !$0 { model.actionError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.actionError ?? "")
        }
    }

    private var stack: some View {
        NavigationStack(path: $path) {
            root
                .id(current)
                .navigationDestination(for: ChatRoute.self) { r in
                    ChatView(id: r.id, pairing: model.pairing, demo: model.demo, projectSheet: r.sheet, context: r.context)
                }
                .navigationDestination(for: StudioEditRoute.self) { r in
                    StudioEditScreen(route: r, pairing: model.pairing, demo: model.demo)
                }
                .navigationDestination(for: Place.self) { p in
                    if p == .projects {
                        ProjectsPage(openMenu: { withAnimation(.snappy(duration: 0.3)) { openMenu() } })
                    } else if p == .studio {
                        StudioHomePage(openMenu: { withAnimation(.snappy(duration: 0.3)) { openMenu() } })
                    } else if p == .quick {
                        QuickActionsView(pairing: model.pairing, demo: model.demo)
                    } else if p == .transfer {
                        TransferPage(openMenu: { withAnimation(.snappy(duration: 0.3)) { openMenu() } })
                    } else {
                        ComingSoonPage(place: p)
                    }
                }
                .navigationDestination(for: StudioRoute.self) { r in
                    switch r {
                    case .channel(let pid): StudioChannelPage(projectId: pid)
                    case .video(let pid, let vid, let stage): StudioVideoPage(projectId: pid, videoId: vid, stage: stage)
                    }
                }
        }
        .environment(\.openChat, { (id: String) in path.append(ChatRoute(id: id)) })
        .environment(\.openStudio, { (r: StudioRoute) in path.append(r) })
        .environment(\.pushRoute, { (r: any Hashable) in path.append(r) })
        .onChange(of: alerts.open) { _, r in
            // a Studio notification was tapped: its video over the Studio home
            guard let r else { return }
            alerts.open = nil
            openNeed(r)
        }
        .environment(\.openChatRoute, { (r: ChatRoute) in path.append(r) })
    }

    @ViewBuilder
    private var root: some View {
        let shell = ChatShell(openMenu: { withAnimation(.snappy(duration: 0.3)) { openMenu() } },
                              newChat: { newChat() },
                              leave: { leaveGone() },
                              temporary: temporary,
                              toggleTemporary: { temporary.toggle() },
                              made: { id in
                                  madeId = id
                                  if temporary { temporaryId = id }
                              },
                              menuDot: model.needsYou,
                              menuIsOpen: { menuOpen || !path.isEmpty })
        switch current {
        case .new:
            ChatView(id: nil, pairing: model.pairing, demo: model.demo, shell: shell)
        case .chat(let id, let sheet):
            ChatView(id: id, pairing: model.pairing, demo: model.demo, projectSheet: sheet, shell: shell)
        }
    }

    /// the chat on screen, for the menu's highlight
    private var shownId: String? {
        switch current {
        case .new: return madeId
        case .chat(let id, _): return id
        }
    }

    private func openMenu() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        // leaving a temporary chat deletes it (5b): a fresh new chat waits behind the menu
        if dropTemporary() { current = .fresh }
        menuOpen = true
        opened += 1
    }

    private func close() {
        withAnimation(.snappy(duration: 0.3)) {
            menuOpen = false
            drag = 0
        }
    }

    /// a chat (or a pinned project's main chat) from the menu. They all become the main screen, so a swipe right
    /// goes back to the menu; only the Projects page puts a project's chat over itself (back goes to Projects).
    private func pick(_ c: Current) {
        _ = dropTemporary()
        temporary = false
        if c != current {
            current = c
            madeId = nil
        }
        path = NavigationPath()
        onProjects = false
        close()
    }

    private func newChat() {
        _ = dropTemporary()
        temporary = false
        madeId = nil
        current = .fresh
        path = NavigationPath()
        onProjects = false
        close()
    }

    /// a Studio video that needs you (its notification, a channel card): Studio, the channel, the video
    private func openNeed(_ r: StudioRoute) {
        guard case .video(let pid, _, _) = r else { return }
        _ = dropTemporary()
        var p = NavigationPath([Place.studio])
        p.append(StudioRoute.channel(pid))
        p.append(r)
        path = p
        onProjects = true
        close()
    }

    /// a342: a call asked for by its key (a notification, a link): a project's call or a chat's question opens its chat
    /// with it in view; the memory warning, or one no longer listed, opens the calls list. Before the first list came,
    /// it waits for it.
    private func want(call key: String) {
        guard key != CallsListView.listMode, !key.isEmpty else { return }
        guard let needs = model.home?.needs else {
            if model.home == nil { pendingCall = key }
            model.openNeeds = model.home == nil ? nil : CallsListView.listMode
            return
        }
        if let item = needs.items.first(where: { $0.key == key }), item.kind != "memory", NeedsRevealRequest(item) != nil {
            model.openNeeds = nil
            openFromDeck(item)
        } else {
            model.openNeeds = CallsListView.listMode
        }
    }

    /// Open chat on a card (or a tap on its name): that chat on the main screen, which brings the card into view
    private func openFromDeck(_ item: NeedItem) {
        guard let r = NeedsRevealRequest(item) else { return }
        model.reveal = r
        pick(.chat(r.chatId, sheet: false))
    }

    private func go(_ p: Place) {
        path = NavigationPath([p])
        onProjects = p.hasMenu
        close()
    }

    /// the chat on screen was deleted or archived
    private func leaveGone() {
        temporaryId = nil
        temporary = false
        madeId = nil
        current = .fresh
        path = NavigationPath()
        onProjects = false
    }

    /// Deletes the temporary chat if one was made; true when it did.
    private func dropTemporary() -> Bool {
        guard let id = temporaryId else { return false }
        temporaryId = nil
        temporary = false
        madeId = nil
        Task { await model.delete(id) }
        return true
    }
}

/// A row's button fires when the finger lifts over it, even after a swipe across it (seen on the old menu: a flick
/// to close from Gup Bot's row opened Gup Bot). The menu's actions check this first and skip a touch that swiped.
///
/// MenuSwipe sets it in UIKit's own callbacks: cleared when a finger touches down, set the moment UIKit lets the swipe
/// begin. It used to be a 0.4 s clock started from the swipe's SwiftUI callbacks, and those can come after the row's
/// tap: on a fast flick (a busy phone, CI's cold simulator) the finger lifted 40 ms after UIKit began the swipe, the
/// row's action ran before SwiftUI had heard of the swipe, and the menu closed with the row's page opening (a131).
final class SwipeMark {
    /// the finger on the screen now (or the last one) swiped the menu
    private(set) var now = false

    /// a new finger: whatever it does is its own
    func touchDown() { now = false }

    /// UIKit is beginning the swipe
    func swipes() { now = true }
}

/// Where the chat sits while a swipe moves it, and where it ends up when the finger lets go. Opening and closing
/// feel the same: the chat follows the finger 1:1, and letting go past 35% of the way, or a flick (500 pt/s) that
/// way, finishes the move; a flick back cancels it.
struct MenuDrag {
    /// how far the chat moves over when the menu is open
    let width: CGFloat

    static let flick: CGFloat = 500
    static let past: CGFloat = 0.35

    /// the chat's left edge for the menu's state and how far the finger has moved since the swipe began
    func x(open: Bool, dx: CGFloat) -> CGFloat {
        min(max((open ? width : 0) + dx, 0), width)
    }

    /// whether the menu is open once a swipe of `dx` lets go at `velocity` (both in points, right is positive)
    func endsOpen(open: Bool, dx: CGFloat, velocity: CGFloat) -> Bool {
        if abs(velocity) >= Self.flick { return velocity > 0 }
        let moved = open ? -dx : dx
        return moved > width * Self.past ? !open : open
    }
}

/// The menu's swipe (5a): a UIKit pan over the whole screen, so it works beside the scroll views and the pin's long
/// press. Closed, it starts on a mostly sideways move to the right; open, on one to the left. It measures in the
/// window's points, so the chat moving under the finger doesn't shrink the swipe. Once a close starts, the scroll
/// views under the finger stop, so the menu list doesn't drift up or down while it slides away.
struct MenuSwipe: UIGestureRecognizerRepresentable {
    /// the menu is open: a swipe left closes it
    var closing: Bool
    var enabled: Bool
    /// told in UIKit's callbacks when a finger lands and when the swipe begins, so the rows can skip a swiped touch
    var mark: SwipeMark
    var changed: (CGFloat) -> Void
    var ended: (CGFloat, CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        context.coordinator.mark = mark
        g.delegate = context.coordinator
        g.cancelsTouchesInView = false
        g.maximumNumberOfTouches = 1
        return g
    }

    func updateUIGestureRecognizer(_ g: UIPanGestureRecognizer, context: Context) {
        // read when a swipe would start (the menu doesn't open or close while one is under way)
        context.coordinator.closing = closing
        context.coordinator.mark = mark
        let moving = g.state == .began || g.state == .changed
        g.isEnabled = enabled
        // turned off mid-swipe (a pin lifted under the finger): the chat goes back to where it was
        if moving && !enabled { Task { @MainActor in ended(0, 0) } }
    }

    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let dx = g.translation(in: nil).x, v = g.velocity(in: nil).x, state = g.state
        let coordinator = context.coordinator
        let act = {
            switch state {
            case .began:
                if coordinator.closing { coordinator.stopScrolling() }
                changed(dx)
            case .changed:
                if coordinator.closing { coordinator.stopScrolling() }
                changed(dx)
            case .ended: ended(dx, v)
            case .cancelled, .failed: ended(0, 0)
            default: break
            }
        }
        // -slowSwipe (demo, a UI test): SwiftUI hears of the swipe late, as on a busy phone
        if Demo.slowSwipe { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: act) } else { act() }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var closing = false
        weak var mark: SwipeMark?
        /// the scroll views' pans this touch also reaches
        private var scrolls: [WeakPan] = []

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer, !MenuSwipe.pinHeld, !startedOwn else { return false }
            let v = pan.velocity(in: nil)
            let sideways = abs(v.x) > 1.5 * abs(v.y)

            // a wide table or code panel scrolled sideways under the finger scrolls back first
            if !closing, sideways, v.x > 0, scrollsBack(pan) { return false }
            let begins = sideways && (closing ? v.x < 0 : v.x > 0)
            if begins { mark?.swipes() }
            return begins
        }

        /// the view UIKit found under the finger when the touch began
        private weak var touched: UIView?
        /// the touch began on a view that drags sideways itself (MenuSwipe.ownDrag)
        private var startedOwn = false

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // a new touch (a second finger mid-swipe doesn't clear it)
            if g.state == .possible { mark?.touchDown() }
            touched = touch.view
            startedOwn = MenuSwipe.ownsDrag(touch.location(in: nil))
            return true
        }

        /// whether a sideways scroll view under the touch is scrolled away from its start (a swipe right moves it)
        private func scrollsBack(_ pan: UIPanGestureRecognizer) -> Bool {
            if Self.scrollsBack(from: touched) { return true }
            guard let root = pan.view else { return false }
            return Self.scrollsBack(from: root.hitTest(pan.location(in: root), with: nil))
        }

        static func scrollsBack(from start: UIView?) -> Bool {
            var v = start
            while let view = v {
                if let s = view as? UIScrollView, s.contentSize.width > s.bounds.width + 1,
                   s.contentOffset.x > -s.adjustedContentInset.left + 0.5 {
                    return true
                }
                v = view.superview
            }
            return false
        }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            // a lifted pin owns the touch: whichever starts first wins, so the menu never slides while a pin sorts
            if other.name == MenuSwipe.pinLift { return false }
            if let pan = other as? UIPanGestureRecognizer, let scroll = other.view as? UIScrollView,
               scroll.panGestureRecognizer === pan {
                scrolls.removeAll { $0.pan == nil || $0.pan === pan }
                scrolls.append(WeakPan(pan: pan))
            }
            return true
        }

        /// cancels the scroll views' pans (turning one off and on again ends its touch; it stays where it is)
        func stopScrolling() {
            for w in scrolls {
                guard let pan = w.pan, pan.state == .began || pan.state == .changed else { continue }
                pan.isEnabled = false
                pan.isEnabled = true
            }
        }
    }

    /// the name of the pins' long press (PinLift in MenuView.swift)
    static let pinLift = "pinLift"
    /// a pin's long press holds the finger. PinLift sets it in UIKit's own callback, so the swipe can't start in the
    /// gap before SwiftUI turns it off (`enabled`): on a busy phone that gap outlasted the finger's first move.
    static var pinHeld = false

    /// places where a sideways drag belongs to the view under the finger (an audio card's waveform scrubs), by the
    /// view's id, in window points: neither the menu's swipe nor the Overview's starts on a touch that lands in one
    static var ownDrag: [UUID: CGRect] = [:]

    static func ownsDrag(_ p: CGPoint) -> Bool {
        ownDrag.values.contains { $0.insetBy(dx: -4, dy: -6).contains(p) }
    }

    struct WeakPan {
        weak var pan: UIPanGestureRecognizer?
    }
}

/// Scheduled, Transfer and Gup Bot: places for what comes next.
struct ComingSoonPage: View {
    let place: Place

    var body: some View {
        VStack(spacing: 12) {
            MenuIcon(place: place).foregroundStyle(Theme.secondary).scaleEffect(1.6).padding(.bottom, 6)
            Text(place.title).font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.title)
            Text("Coming soon").font(.system(size: 16)).foregroundStyle(Theme.secondary)
                .accessibilityIdentifier("comingSoon")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .navigationTitle(place.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// a place's icon, as in the menu
struct MenuIcon: View {
    let place: Place

    var body: some View {
        switch place {
        case .projects: Image(systemName: "folder").font(.system(size: 19))
        case .studio: LucideIcon(name: "clapperboard", size: 20)
        case .scheduled: Image(systemName: "clock").font(.system(size: 19))
        case .quick: Image(systemName: "bolt").font(.system(size: 19))
        case .transfer: Image(systemName: "arrow.up.arrow.down").font(.system(size: 19))
        case .bot: Icons.bot(size: 23)
        }
    }
}
