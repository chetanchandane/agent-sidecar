import SwiftUI
import AppKit

enum Palette {
    static func hex(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
    static let blue = hex(0x85B7EB)
    static let amber = hex(0xEF9F27)
    static let amberText = hex(0xFAC775)
    static let green = hex(0x5DCAA5)
    static let greenDark = hex(0x04342C)
    static let coral = hex(0xF0997B)
    static let gray = hex(0x888780)
    static let text = Color.white.opacity(0.92)
    static let muted = Color.white.opacity(0.55)
}

extension RowState {
    var color: Color {
        switch self {
        case .working: return Palette.blue
        case .needsYou: return Palette.amber
        case .done: return Palette.green
        }
    }
}

/// Drag anywhere on the card or pill to move it. Uses the global mouse position (not the
/// gesture's translation) because the window itself moves under the cursor while dragging.
/// minimumDistance keeps clicks on rows and buttons working as clicks.
struct MoveGesture: ViewModifier {
    let store: Store
    func body(content: Content) -> some View {
        content.simultaneousGesture(
            DragGesture(minimumDistance: 3)
                .onChanged { _ in store.onDrag?(.changed) }
                .onEnded { _ in store.onDrag?(.ended) }
        )
    }
}

/// Real macOS frosted glass behind the panel.
struct Glass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct OverlayView: View {
    @ObservedObject var store: Store

    var body: some View {
        content
            .fixedSize()
            .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var content: some View {
        if store.collapsed {
            PillView(store: store)
        } else {
            PanelView(store: store)
        }
    }
}

struct Tile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 16

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.62, weight: .medium))
            .foregroundColor(color)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).fill(color.opacity(0.22)))
    }
}

struct PanelView: View {
    @ObservedObject var store: Store

    var body: some View {
        VStack(spacing: 3) {
            HeaderView(store: store)
            ForEach(store.displayRows) { row in
                RowView(row: row, store: store)
            }
        }
        .padding(4)
        .frame(width: 280)
        .background(Glass())
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(store.allDone ? Palette.green.opacity(0.6) : Color.white.opacity(0.12), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .modifier(MoveGesture(store: store))
    }
}

struct HeaderView: View {
    @ObservedObject var store: Store

    var body: some View {
        HStack(spacing: 5) {
            Tile(symbol: "sparkles", color: Palette.coral, size: 14)
            Text(store.headerText)
                .font(.system(size: 11))
                .foregroundColor(Palette.muted)
            Spacer(minLength: 4)
            Button { store.bellOn.toggle() } label: { bell }
                .buttonStyle(.plain)
                .help(store.bellOn ? "Bell on" : "Bell off")
            Button { store.collapsed = true } label: {
                Image(systemName: "minus")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Palette.muted)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Hide")
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 1)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { store.onResetPosition?() }
        .help("Drag to move · double-click to reset to top-right")
        .contextMenu {
            Button("Quit Claude Watcher") { NSApp.terminate(nil) }
        }
    }

    private var bell: some View {
        let ringing = store.bellOn && store.anyNeedsYou
        return ZStack(alignment: .topTrailing) {
            Image(systemName: store.bellOn ? "bell.fill" : "bell.slash")
                .font(.system(size: 9, weight: .medium))
                .foregroundColor(ringing ? Palette.amberText : (store.bellOn ? Palette.text : Palette.muted.opacity(0.6)))
                .frame(width: 16, height: 16)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(ringing ? Palette.amber.opacity(0.22) : Color.white.opacity(store.bellOn ? 0.08 : 0)))
            if ringing {
                Circle().fill(Palette.amber).frame(width: 5, height: 5).offset(x: 1, y: -1)
            }
        }
        .contentShape(Rectangle())
    }
}

struct RowView: View {
    let row: Row
    @ObservedObject var store: Store
    @State private var flash = false

    var body: some View {
        HStack(spacing: 6) {
            Tile(symbol: row.icon, color: tileColor)
            VStack(alignment: .leading, spacing: 2) {
                label
                if !row.isChild {
                    Text("\(row.sourceLabel) · \(row.cwd.isEmpty ? "No project" : row.title)")
                        .font(.system(size: 9)).foregroundColor(Palette.muted).lineLimit(1)
                }
                if let pending = row.pending {
                    Text(pending.preview)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(Palette.amberText).lineLimit(2)
                } else if !row.detail.isEmpty, row.detail != row.displayTitle, row.state != .done {
                    Text(row.detail).font(.system(size: 9)).foregroundColor(Palette.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 2)
            trailing
        }
        .padding(.leading, row.isChild ? 14 : 6)
        .padding(.trailing, 5)
        .padding(.top, 3)
        .padding(.bottom, 5)
        .background(row.state.color.opacity(row.state == .needsYou ? 0.18 : 0.11))
        .overlay(alignment: .bottom) { ProgressBar(row: row) }
        .overlay(border)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { store.tap(row) }
        .help([row.displayTitle, row.cwd, row.pending?.preview ?? row.detail].filter { !$0.isEmpty }.joined(separator: "\n"))
        .onChange(of: row.state) { newState in
            guard newState == .done else { return }
            withAnimation(.easeIn(duration: 0.15)) { flash = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                withAnimation(.easeOut(duration: 1.0)) { flash = false }
            }
        }
    }

    private var tileColor: Color {
        switch row.state {
        case .working: return Palette.blue
        case .needsYou: return Palette.amberText
        case .done: return Palette.green
        }
    }

    private var label: some View {
        Text(row.displayTitle)
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(row.state == .needsYou ? Palette.amberText : Palette.text)
            .lineLimit(2)
            .truncationMode(.tail)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var trailing: some View {
        switch row.state {
        case .needsYou:
            if let p = row.pending, p.live {
                HStack(spacing: 3) {
                    SmallButton(symbol: "checkmark", fg: Palette.greenDark, bg: Palette.green) {
                        store.decide(row.id, allow: true)
                    }
                    SmallButton(symbol: "xmark", fg: Palette.text, bg: Color.white.opacity(0.12)) {
                        store.decide(row.id, allow: false)
                    }
                }
            } else {
                Image(systemName: row.pending == nil ? "questionmark.bubble" : "arrow.up.forward.app")
                    .font(.system(size: 10))
                    .foregroundColor(Palette.amberText)
            }
        case .working:
            if let d = row.done, let t = row.total, t > 0 {
                Text("\(d)/\(t)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundColor(Palette.blue)
            }
        case .done:
            TimelineView(.periodic(from: .now, by: 15)) { ctx in
                Text("done · " + RowView.ago(row.finishedAt, now: ctx.date))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundColor(Palette.green)
            }
        }
    }

    @ViewBuilder private var border: some View {
        if row.state == .needsYou {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                let alpha = 0.35 + 0.55 * (0.5 + 0.5 * sin(t * 3.9))
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Palette.amber.opacity(alpha), lineWidth: 1)
            }
        } else {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Palette.green.opacity(flash ? 0.95 : 0), lineWidth: 1.5)
        }
    }

    static func ago(_ date: Date?, now: Date) -> String {
        guard let date else { return "done" }
        let s = Int(now.timeIntervalSince(date))
        if s < 60 { return "now" }
        if s < 3600 { return "\(s / 60)m" }
        return "\(s / 3600)h"
    }
}

struct SmallButton: View {
    let symbol: String
    let fg: Color
    let bg: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(fg)
                .frame(width: 16, height: 16)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(bg))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Thin bar along the bottom edge of a row: task fraction, or a shimmer when there's no task list.
struct ProgressBar: View {
    let row: Row

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.08))
                if row.state == .working && row.fraction == nil {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                        let period = 1.6
                        let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
                        let w = g.size.width * 0.3
                        Rectangle()
                            .fill(Palette.blue)
                            .frame(width: w)
                            .offset(x: -w + (g.size.width + w) * t)
                    }
                } else {
                    Rectangle()
                        .fill(row.state.color)
                        .frame(width: g.size.width * fill)
                        .animation(.easeOut(duration: 0.4), value: fill)
                }
            }
        }
        .frame(height: 2)
    }

    private var fill: CGFloat {
        switch row.state {
        case .done: return 1
        case .needsYou: return CGFloat(row.fraction ?? 0.3)
        case .working: return CGFloat(row.fraction ?? 0)
        }
    }
}

struct PillView: View {
    @ObservedObject var store: Store

    var body: some View {
        HStack(spacing: 5) {
            Tile(symbol: "sparkles", color: Palette.coral, size: 14)
            ForEach(store.parents) { r in
                Circle()
                    .fill(store.effectiveState(r).color)
                    .frame(width: 7, height: 7)
            }
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .padding(.vertical, 3)
        .background(Glass())
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        .contentShape(Capsule())
        .onTapGesture { store.collapsed = false }
        .modifier(MoveGesture(store: store))
        .help("Show Claude Watcher")
    }
}
