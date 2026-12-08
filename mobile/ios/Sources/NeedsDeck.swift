import SwiftUI
import UIKit

// The needs-you colours and the Memory sheet (a230). a342 replaced a230's chip and card deck with calls in the reply,
// the header's count and the calls list (Calls.swift); the rules are GupKit's (Needs.swift, Calls.swift).

enum NeedsLook {
    static let violet = Color(hex: 0xA78BFA)
    static let amber = Color(hex: 0xE0B060)
    static let red = Color(hex: 0xFF7B7B)
    static let card = Color(hex: 0x121118)
    static let cardEdge = Color(hex: 0x3A3456)
    static let box = Color(hex: 0x1A1A1D)
    static let boxEdge = Color(hex: 0x2F2F34)
    static let recBox = Color(hex: 0x16213A)
    static let recEdge = Color(hex: 0x3D66B8)
    static let recText = Color(hex: 0x8FB8FF)
    static let source = Color(hex: 0x9A9AA0)
    static let dimmer = Color(hex: 0x6F6F75)
    static let summary = Color(hex: 0xA3A3A8)
    static let detail = Color(hex: 0x8E8E93)
    static let list = Color(hex: 0x121214)
    static let listEdge = Color(hex: 0x232327)

    static func color(_ tone: NeedTone) -> Color {
        switch tone {
        case .violet: return violet
        case .amber: return amber
        case .red: return red
        case .grey: return Color(hex: 0x8E8E93)
        }
    }

    /// the "!" mark's own text colour on each fill
    static func ink(_ tone: NeedTone) -> Color {
        switch tone {
        case .violet: return Color(hex: 0x151021)
        case .amber: return Color(hex: 0x21180A)
        case .red: return Color(hex: 0x2A0F0F)
        case .grey: return Color(hex: 0x151515)
        }
    }
}

/// The round "!" (a memory chip for the memory warning) in the item's colour.
struct NeedsMark: View {
    let tone: NeedTone
    var size: CGFloat = 26

    var body: some View {
        Circle()
            .fill(NeedsLook.color(tone))
            .frame(width: size, height: size)
            .overlay {
                if tone == .red {
                    LucideIcon(name: "memory-stick", size: size * 0.6).foregroundStyle(NeedsLook.ink(tone))
                } else {
                    Text("!").font(.system(size: size * 0.58, weight: .bold)).foregroundStyle(NeedsLook.ink(tone))
                }
            }
            .accessibilityHidden(true)
    }
}

/// "Show memory" (README feature 9): the desktop's Memory page as a sheet: how full the PC is, RAM and swap, GupWorks'
/// share, each running chat with Sleep, and Sleep all idle.
struct MemorySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var data: MemoryView?
    @State private var failed: String?
    @State private var busy: Set<String> = []
    @State private var result: [String: String] = [:]
    @State private var allBusy = false
    @State private var allResult: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("What is using the PC's memory, and what GupWorks can free.")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.secondary)
                    if let m = data {
                        content(m)
                    } else if let failed {
                        Text(failed).font(.system(size: 15)).foregroundStyle(Theme.secondary).padding(.top, 24)
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
            .navigationTitle("Memory")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("memoryDone")
                }
            }
            .background(Color(hex: 0x0E0E10))
        }
        .preferredColorScheme(.dark)
        .task { await load() }
        .accessibilityIdentifier("memorySheet")
    }

    private func load() async {
        do {
            data = try await model.memory()
        } catch {
            failed = "No numbers yet: the projects service writes them every 15 seconds (gw3-projects)."
        }
    }

    @ViewBuilder
    private func content(_ m: MemoryView) -> some View {
        let level = m.level ?? 0
        VStack(alignment: .leading, spacing: 4) {
            Text(MemoryText.state(m))
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(level >= 2 ? NeedsLook.red : level == 1 ? NeedsLook.amber : Theme.green)
            if let w = MemoryText.warning(m) {
                Text(w).font(.system(size: 14.5)).foregroundStyle(Color(hex: 0xC8C8CC))
            }
            if m.stale == true {
                Text("These numbers are old: is the projects service (gw3-projects) running?")
                    .font(.system(size: 14)).foregroundStyle(NeedsLook.amber)
            }
        }
        .padding(.top, 18)
        section("Now")
        let ram = MemoryText.ram(m)
        meter("RAM", ram.value, ram.hint, ram.pct, MemoryText.level(ram: m))
        let swap = MemoryText.swap(m)
        meter("Swap", swap.value, swap.hint, swap.pct, MemoryText.level(swap: m)).padding(.top, 10)
        section("GupWorks")
        let share = MemoryText.share(m)
        box {
            VStack(alignment: .leading, spacing: 3) {
                Text(share.total).font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.rowTitle)
                Text(share.parts).font(.system(size: 13.5)).foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        HStack {
            Text("Chats and threads").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.section)
            Spacer()
            small(allBusy ? "Sleeping\u{2026}" : "Sleep all idle", id: "memorySleepAll") { Task { await sleepAll() } }
                .disabled(allBusy)
        }
        .padding(.top, 22)
        .padding(.bottom, 8)
        if let allResult {
            Text(allResult).font(.system(size: 13.5)).foregroundStyle(Theme.secondary).padding(.bottom, 8)
        }
        box {
            let chats = m.chats ?? []
            if chats.isEmpty {
                Text("No chat is running.").font(.system(size: 15)).foregroundStyle(Theme.secondary).padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(Array(chats.enumerated()), id: \.element.id) { k, c in
                if k > 0 { Rectangle().fill(NeedsLook.listEdge).frame(height: 1).padding(.leading, 14) }
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.name).font(.system(size: 15.5, weight: .medium)).foregroundStyle(Theme.rowTitle).lineLimit(1)
                        Text(result[c.chat] ?? MemoryText.hint(c))
                            .font(.system(size: 13))
                            .foregroundStyle(c.nearLimit == true ? NeedsLook.amber : Theme.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 6)
                    Text(MemoryText.gb(c.used)).font(.system(size: 14)).foregroundStyle(Color(hex: 0xC8C8CC))
                    small(busy.contains(c.chat) ? "\u{2026}" : "Sleep", id: "memorySleep-\(c.chat)") {
                        Task { await sleep(c.chat) }
                    }
                    .disabled(busy.contains(c.chat) || result[c.chat] == "Asleep")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        if let others = m.others, !others.isEmpty {
            section("Other apps")
            box {
                ForEach(Array(others.enumerated()), id: \.offset) { k, o in
                    if k > 0 { Rectangle().fill(NeedsLook.listEdge).frame(height: 1).padding(.leading, 14) }
                    HStack {
                        Text(o.label).font(.system(size: 15)).foregroundStyle(Theme.rowTitle)
                        Spacer()
                        Text(MemoryText.gb(o.used)).font(.system(size: 14)).foregroundStyle(Color(hex: 0xC8C8CC))
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                }
            }
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.section)
            .padding(.top, 22).padding(.bottom, 8)
    }

    private func box(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) { content() }
            .background(NeedsLook.list, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(NeedsLook.listEdge, lineWidth: 1))
    }

    private func meter(_ name: String, _ value: String, _ hint: String, _ pct: Double, _ level: Int) -> some View {
        box {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(name).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.rowTitle)
                    Spacer()
                    Text(value).font(.system(size: 14)).foregroundStyle(Color(hex: 0xC8C8CC))
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color(hex: 0x26262A))
                        Capsule().fill(level >= 2 ? NeedsLook.red : level == 1 ? NeedsLook.amber : Theme.blue)
                            .frame(width: g.size.width * min(max(pct, 0), 100) / 100)
                    }
                }
                .frame(height: 8)
                if !hint.isEmpty {
                    Text(hint).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
            }
            .padding(14)
        }
        .accessibilityElement(children: .combine)
    }

    private func small(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color(hex: 0xE6E6E6))
                .padding(.horizontal, 12)
                .frame(height: 32)
                .overlay(Capsule().stroke(Color(hex: 0x38383D), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func sleep(_ chat: String) async {
        busy.insert(chat)
        defer { busy.remove(chat) }
        do {
            let r = try await model.sleep(SleepBody(chatId: chat))
            result[chat] = r.words
            if let m = r.memory { data = m }
        } catch {
            result[chat] = "The projects service isn't running"
        }
    }

    private func sleepAll() async {
        allBusy = true
        defer { allBusy = false }
        do {
            let r = try await model.sleep(SleepBody(all: true))
            allResult = r.words
            for c in r.sleptChats ?? [] { result[c] = "Asleep" }
            if let m = r.memory { data = m }
        } catch {
            allResult = "The projects service isn't running"
        }
    }
}
