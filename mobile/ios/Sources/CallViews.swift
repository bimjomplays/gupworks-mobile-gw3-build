import SwiftUI
import UIKit

// a342: the reply is the decision on the iPhone (docs/cards/rethink, concept A, mockups A3 and A4). A project's call is
// drawn at the end of the reply that made it; the box under it answers that call only (Composer's strip); after an
// answer, Next names the following call; the header's count (it replaced the "need you" chip and the card deck) opens
// every call. The rules are GupKit's (Calls.swift, Needs.swift).

extension EnvironmentValues {
    /// the chat whose replies hold the calls: its box answers the open one
    @Entry var callStore: ChatStore? = nil
}

enum CallLook {
    static let label = Color(hex: 0xA78BFA)
    static let rail = Color(hex: 0x8B7CF0)
    static let railDone = Color(hex: 0x3A3A40)
    static let question = Color(hex: 0xF2F2F2)
    static let row = Color(hex: 0x1C1C1F)
    static let rowEdge = Color(hex: 0x2E2E33)
    static let rec = Color(hex: 0x16203A)
    static let recEdge = Color(hex: 0x3D5FA8)
    static let picked = Color(hex: 0x6E9BFF)
    static let badge = Color(hex: 0x3767D6)
    static let badgeGrey = Color(hex: 0x34343A)
    static let detail = Color(hex: 0x9A9AA2)
    static let next = Color(hex: 0x15141F)
    static let nextEdge = Color(hex: 0x34305A)
}

/// A3's "Your call", inside the reply: a violet rail, YOUR CALL, the question, one full-width row per answer (the first
/// is the recommended one). A tap puts the answer in the box below, to send or to add a note to; answered (or no longer
/// open on the PC), it folds to its question.
struct CallInReply: View {
    let item: Outside
    @Environment(AppModel.self) private var model
    @Environment(\.callStore) private var store
    @Environment(\.messageActions) private var actions
    /// an older PC (no list to say what is open): a tap answers at once, as the old card did
    @State private var sent: String?

    var body: some View {
        let chat = store?.id ?? ""
        let needs = model.home?.needs
        let open = sent == nil && CallState.isOpen(item, chat: chat, needs: needs, dropped: model.needsDropped)
        let need = CallState.item(item, chat: chat, needs: needs)
        let bound = BoundCall.of(chat: chat, needs: needs, dropped: model.needsDropped)
        let boxed = store != nil && item.ask != nil && bound?.askId == item.ask
        VStack(alignment: .leading, spacing: 0) {
            head(open: open, ifIgnored: need?.ifIgnored)
            Text(Inline.text(item.question ?? "", color: open ? CallLook.question : ChatStyle.dim))
                .font(.system(size: 17, weight: .semibold))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
                .accessibilityIdentifier("callQuestion")
            if open {
                let pics = need?.pictures ?? []
                if !pics.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(Array(pics.prefix(2).enumerated()), id: \.offset) { _, p in CallPicture(pic: p) }
                    }
                    .padding(.top, 12)
                }
                VStack(spacing: 8) {
                    ForEach(Array((item.options ?? []).enumerated()), id: \.offset) { i, o in
                        row(i, o, boxed: boxed, need: need)
                    }
                }
                .padding(.top, 12)
            } else if let s = sent {
                Text("You answered \u{201C}\(s)\u{201D}")
                    .font(.system(size: 14))
                    .foregroundStyle(ChatStyle.dim)
                    .padding(.top, 6)
            }
        }
        .padding(.leading, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5).fill(open ? CallLook.rail : CallLook.railDone).frame(width: 3)
        }
        .padding(.top, 16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(open ? "call" : "callAnswered")
    }

    /// YOUR CALL · a21 (and what happens if he doesn't answer), or YOUR CALL · ANSWERED
    private func head(open: Bool, ifIgnored: String?) -> some View {
        let work = (item.work ?? "").isEmpty ? "" : " \u{00B7} \(item.work!)"
        return HStack(spacing: 6) {
            Text(open ? "YOUR CALL\(work)" : "YOUR CALL \u{00B7} ANSWERED")
                .font(.system(size: 12.5, weight: .semibold))
                .tracking(0.7)
                .foregroundStyle(open ? CallLook.label : ChatStyle.faint)
            if open, let note = CallState.note(ifIgnored: ifIgnored), ifIgnored != "wait" {
                Text(note).font(.system(size: 12.5)).foregroundStyle(ChatStyle.faint).lineLimit(1)
            }
        }
    }

    /// where answer `i` leads: the reply's own line, else the list's
    static func detail(_ i: Int, _ item: Outside, _ need: NeedItem?) -> String {
        if let d = item.details, d.indices.contains(i) { return d[i] }
        guard let n = need, n.options.indices.contains(i) else { return "" }
        return n.options[i].detail ?? ""
    }

    private func row(_ i: Int, _ label: String, boxed: Bool, need: NeedItem?) -> some View {
        let picked = boxed && store?.callPick == i
        let detail = Self.detail(i, item, need)
        let rec = i == 0
        return Button {
            if boxed, let store {
                store.newTopic = false
                store.callPick = picked ? nil : i
            } else {
                sent = label
                actions.reply(item.words(for: label), item.pick(for: label))
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Text("\(i + 1)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(rec || picked ? .white : Color(hex: 0xC8C8CC))
                    .frame(width: 24, height: 24)
                    .background(rec || picked ? CallLook.badge : CallLook.badgeGrey, in: RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.system(size: 16.5, weight: .medium))
                        .foregroundStyle(Color(hex: 0xF0F0F0))
                        .fixedSize(horizontal: false, vertical: true)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 14))
                            .foregroundStyle(CallLook.detail)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if picked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CallLook.picked)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(rec ? CallLook.rec : CallLook.row, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(picked ? CallLook.picked : rec ? CallLook.recEdge : CallLook.rowEdge, lineWidth: picked ? 1.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(i + 1), \(label)" + (detail.isEmpty ? "" : ", \(detail)") + (rec ? ", recommended" : ""))
        .accessibilityValue(picked ? "In the box" : "")
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityIdentifier("callOption-\(i)")
    }
}

/// a call's Before/After picture, side by side in the reply
struct CallPicture: View {
    let pic: NeedItem.Picture
    @Environment(AppModel.self) private var model

    var body: some View {
        // a filled picture asks for its own width; drawn over a clear box it takes the column's half and no more
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: 120)
            .overlay { RemoteImage(url: MediaLink.url(pic.url, base: model.pairing?.baseURL), fill: true) }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                if let c = pic.caption, !c.isEmpty {
                    Text(c)
                        .font(.system(size: 12))
                        .foregroundStyle(Color(hex: 0xE4E4E8))
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(hex: 0x0E0E10).opacity(0.85))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(CallLook.rowEdge, lineWidth: 1))
            .accessibilityElement()
            .accessibilityLabel(pic.caption ?? "Picture")
            .accessibilityIdentifier("callPicture")
    }
}

/// The bound box's strip (A3 3): "↵ Answering: Send 0.9.16 now?" with New topic; after a tap on an answer, that answer as
/// a chip (× takes it out). New topic: the box sends a normal message and the call stays open.
struct CallStrip: View {
    let call: BoundCall
    @Bindable var store: ChatStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: store.newTopic ? "text.bubble" : "arrow.turn.down.left")
                    .font(.system(size: 12.5, weight: .semibold))
                Text(store.newTopic ? "New topic \u{00B7} your call stays open" : call.strip)
                    .font(.system(size: 14))
                    .lineLimit(1)
                    .accessibilityIdentifier("callStripText")
                Spacer(minLength: 8)
                Button(store.newTopic ? "Back to your call" : "New topic") {
                    store.newTopic.toggle()
                    if store.newTopic { store.callPick = nil }
                }
                .font(.system(size: 14))
                .foregroundStyle(Color(hex: 0x9A9AA0))
                .buttonStyle(.plain)
                .accessibilityIdentifier("callNewTopic")
            }
            .foregroundStyle(store.newTopic ? Color(hex: 0x9A9AA0) : CallLook.label)
            if !store.newTopic, let i = store.callPick, call.options.indices.contains(i) {
                HStack(spacing: 6) {
                    Text("\(i + 1)").font(.system(size: 12, weight: .semibold))
                        .frame(width: 18, height: 18)
                        .background(CallLook.badge, in: RoundedRectangle(cornerRadius: 5))
                    Text(call.options[i].label).font(.system(size: 14.5, weight: .medium)).lineLimit(1)
                    Button { store.callPick = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Take the answer out")
                    .accessibilityIdentifier("callPickClear")
                }
                .foregroundStyle(.white)
                .padding(.leading, 6)
                .padding(.trailing, 4)
                .frame(height: 30)
                .background(CallLook.rec, in: Capsule())
                .overlay(Capsule().stroke(CallLook.recEdge, lineWidth: 1))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("callPickChip")
            }
        }
        .padding(.top, 12)
        .padding(.horizontal, 20)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("callStrip")
    }
}

/// A4 2: after an answer, the next call that isn't in this chat: "NEXT CALL · HOME SERVER", its question and how many are
/// left. A tap opens that chat at its call; a swipe sideways leaves it for later.
struct NextCallCard: View {
    let item: NeedItem
    let left: Int
    let open: () -> Void
    let away: () -> Void
    @State private var dx: CGFloat = 0

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("NEXT CALL \u{00B7} \(item.kind == "memory" ? "THE PC" : item.name.uppercased())")
                        .font(.system(size: 12, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(CallLook.label)
                        .lineLimit(1)
                    Text(item.listTitle)
                        .font(.system(size: 15.5))
                        .foregroundStyle(Color(hex: 0xECECEC))
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Text("\(left) left").font(.system(size: 13)).foregroundStyle(ChatStyle.dim).fixedSize()
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(ChatStyle.dim)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(CallLook.next, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(CallLook.nextEdge, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .offset(x: dx)
        .opacity(1 - min(0.7, abs(dx) / 260))
        .simultaneousGesture(DragGesture(minimumDistance: 14)
            .onChanged { v in if abs(v.translation.width) > abs(v.translation.height) { dx = v.translation.width } }
            .onEnded { v in
                if abs(v.translation.width) > 90 || abs(v.predictedEndTranslation.width) > 220 {
                    withAnimation(.easeOut(duration: 0.2)) { dx = v.translation.width > 0 ? 500 : -500 }
                    away()
                } else {
                    withAnimation(.snappy(duration: 0.25)) { dx = 0 }
                }
            })
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Next call, \(item.name): \(item.listTitle), \(left) left")
        .accessibilityHint("Opens that chat at its call")
        .accessibilityAction(named: "Leave it for later") { away() }
        .accessibilityIdentifier("nextCall")
    }
}

/// A3 4: the header's count (it replaced the "5 need you" chip): a violet dot and how many calls wait, red while the
/// memory warning is on, a grey pause with only parked projects. It opens every call.
struct CallsCount: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let deck = model.needsDeck
        if let c = deck.count {
            Button { model.openNeeds = CallsListView.listMode } label: {
                HStack(spacing: 6) {
                    if c.tone == .grey {
                        Image(systemName: "pause.circle").font(.system(size: 15)).foregroundStyle(Color(hex: 0x8E8E93))
                    } else {
                        Circle().fill(c.tone == .red ? NeedsLook.red : CallLook.label).frame(width: 8, height: 8)
                        Text("\(c.n)")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.rowTitle)
                            .contentTransition(.numericText())
                    }
                }
                .padding(.horizontal, 4)
            }
            .accessibilityLabel(c.tone == .grey ? "Parked projects" : c.n == 1 ? "1 call" : "\(c.n) calls")
            .accessibilityValue(c.tone == .red ? "Memory nearly full" : "")
            .accessibilityIdentifier("callsCount")
        }
    }
}

/// Every call (A3 4, the desktop's calls list): blocking first, then oldest, from every project and the chats that wait.
/// Each row's answers are one tap; Open reply goes to its chat at the call; a swipe: Later (an hour) or Let it decide.
/// Parked projects at the end, with Bring back.
struct CallsListView: View {
    static let listMode = "#list"

    /// Open reply: the list closes and the chat shows with the call in view
    let openChat: (NeedItem) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var memory = false

    var body: some View {
        let deck = model.needsDeck
        NavigationStack {
            List {
                if deck.waiting.isEmpty {
                    Text("Nothing waits on you.")
                        .font(.system(size: 16))
                        .foregroundStyle(ChatStyle.dim)
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("callsEmpty")
                }
                if !deck.waiting.isEmpty {
                    Section {
                        ForEach(deck.waiting) { item in
                            CallListRow(item: item, now: model.pcNow, memory: $memory) { open(item) }
                                .listRowBackground(NeedsLook.list)
                                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 14))
                                .swipeActions(edge: .leading) {
                                    if item.kind != "memory" {
                                        Button { Task { await model.snooze(need: item) } } label: {
                                            Label("Later", systemImage: "clock")
                                        }
                                        .tint(Color(hex: 0x4A4A55))
                                    }
                                }
                                .swipeActions(edge: .trailing) {
                                    Button { Task { await model.dismiss(need: item) } } label: {
                                        Label(item.source == "project" ? "Let it decide" : "Dismiss", systemImage: "hand.raised")
                                    }
                                    .tint(Color(hex: 0x5B4BB0))
                                }
                        }
                    } footer: {
                        Text("Blocking first, then oldest. Swipe right for later, left to let it decide.")
                            .font(.system(size: 13))
                            .foregroundStyle(ChatStyle.faint)
                    }
                }
                if !deck.parked.isEmpty {
                    Section {
                        ForEach(deck.parked, id: \.project.projectId) { p in
                            parkedRow(p.project, items: p.items).listRowBackground(NeedsLook.list)
                        }
                    } header: {
                        Text("Parked \u{00B7} \(deck.parked.count)").accessibilityIdentifier("callsParked")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(deck.waiting.isEmpty ? "Your calls" : "Your calls \u{00B7} \(deck.waiting.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("callsDone")
                }
            }
            .accessibilityIdentifier("callsList")
        }
        .sheet(isPresented: $memory) { MemorySheet() }
        .preferredColorScheme(.dark)
    }

    private func open(_ item: NeedItem) {
        if item.kind == "memory" {
            memory = true
            return
        }
        dismiss()
        openChat(item)
    }

    private func parkedRow(_ p: ParkedProject, items: Int) -> some View {
        HStack(spacing: 11) {
            VStack(alignment: .leading, spacing: 2) {
                Text(p.name).font(.system(size: 14)).foregroundStyle(NeedsLook.source).lineLimit(1)
                Text(items == 0 ? "Nothing waiting, off the list" : items == 1 ? "1 call, off the list" : "\(items) calls, off the list")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color(hex: 0x9A9AA0))
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Button {
                Task { await model.park(project: p.projectId, false) }
            } label: {
                Text("Bring back")
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(Color(hex: 0xE6E6E6))
                    .padding(.horizontal, 13)
                    .frame(height: 34)
                    .overlay(Capsule().stroke(Color(hex: 0x38383D), lineWidth: 1))
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("callsBringBack-\(p.projectId)")
        }
        .accessibilityElement(children: .contain)
    }
}

/// One row of the calls list: DECIDE · Home server · 12m, the question, its answers as chips (one tap answers), Open
/// reply.
private struct CallListRow: View {
    let item: NeedItem
    let now: Double
    @Binding var memory: Bool
    let open: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let card = NeedCard(item)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(item.callLabel)
                    .font(.system(size: 11.5, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(color)
                Text(item.kind == "memory" ? "The PC" : item.name)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Color(hex: 0xB9A3F5))
                    .lineLimit(1)
                Text("\u{00B7} \(NeedsDeck.wait(now - item.since))")
                    .font(.system(size: 13.5))
                    .foregroundStyle(ChatStyle.faint)
                    .fixedSize()
            }
            Text(card.text)
                .font(.system(size: 16.5, weight: .medium))
                .foregroundStyle(Color(hex: 0xEEEEEE))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("callsQuestion")
            if !card.openOnly && !card.answers.isEmpty {
                FlowLayout(spacing: 7) {
                    ForEach(Array(card.answers.enumerated()), id: \.offset) { k, a in
                        Button { answer(k) } label: {
                            HStack(spacing: 6) {
                                Text("\(k + 1)").font(.system(size: 11.5, weight: .semibold))
                                    .frame(width: 18, height: 18)
                                    .background(a.recommended ? CallLook.badge : CallLook.badgeGrey,
                                                in: RoundedRectangle(cornerRadius: 5))
                                Text(a.label).font(.system(size: 14.5)).lineLimit(1)
                            }
                            .foregroundStyle(Color(hex: 0xECECEC))
                            .padding(.leading, 6)
                            .padding(.trailing, 11)
                            .frame(height: 34)
                            .background(a.recommended ? CallLook.rec : CallLook.row, in: Capsule())
                            .overlay(Capsule().stroke(a.recommended ? CallLook.recEdge : CallLook.rowEdge, lineWidth: 1))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(k + 1), \(a.label)")
                        .accessibilityIdentifier("callsAnswer-\(item.key)-\(k)")
                    }
                }
            }
            if item.kind != "memory" {
                Button(action: open) {
                    HStack(spacing: 4) {
                        Text(card.openOnly ? "Open the chat" : "Open reply")
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(Color(hex: 0x9A9AA0))
                    .frame(height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("callsOpen-\(item.key)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("callsRow-\(item.key)")
    }

    private var color: Color {
        switch item.kind {
        case "memory": return NeedsLook.red
        case "next": return Theme.green
        case "permission": return NeedsLook.amber
        default: return item.move == true ? NeedsLook.amber : CallLook.label
        }
    }

    private func answer(_ k: Int) {
        if item.kind == "memory" {
            if k == 1 { memory = true; return }
            Task {
                await model.answer(need: item, option: k)
                memory = true  // as the desktop: Sleep idle chats, then the Memory page says what it did
            }
            return
        }
        Task { await model.answer(need: item, option: k) }
    }
}
