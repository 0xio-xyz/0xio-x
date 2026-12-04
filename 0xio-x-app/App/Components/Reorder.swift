import SwiftUI
import UIKit
import XKit

enum DragFeel {
    static let spring = Animation.interpolatingSpring(mass: 1, stiffness: 380, damping: 39)
    static func release(_ v: Double) -> Animation { .interpolatingSpring(mass: 1, stiffness: 380, damping: 39, initialVelocity: v) }
    static let settle = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.18)
    static let glide = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.42)
    static let fade = Animation.easeInOut(duration: 0.16)
    static let lift: CGFloat = 1.04
    static let maxTilt = 4.0
    static let tiltPer = 4.0
    static let edge: CGFloat = 56
    static let scroll: CGFloat = 12

    static func rubber(_ x: CGFloat) -> CGFloat { (1 - 1 / (x * 0.55 / 120 + 1)) * 120 }
}

@MainActor
final class ScrollDriver {
    weak var view: UIScrollView?

    var visible: CGRect { view.map { $0.convert($0.bounds, to: nil) } ?? .zero }

    func by(_ dy: CGFloat) {
        guard let v = view else { return }
        let lo = -v.adjustedContentInset.top, hi = max(lo, v.contentSize.height - v.bounds.height + v.adjustedContentInset.bottom)
        let y = min(hi, max(lo, v.contentOffset.y + dy))
        if y != v.contentOffset.y { v.setContentOffset(CGPoint(x: v.contentOffset.x, y: y), animated: false) }
    }
}

struct ScrollFinder: UIViewRepresentable {
    let driver: ScrollDriver
    func makeUIView(context: Context) -> UIView { let v = UIView(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v: UIView, context: Context) {
        DispatchQueue.main.async {
            var s = v.superview
            while let x = s, !(x is UIScrollView) { s = x.superview }
            driver.view = s as? UIScrollView
        }
    }
}

private struct ScrollDriverKey: EnvironmentKey { static let defaultValue: ScrollDriver? = nil }
extension EnvironmentValues {
    var scrollDriver: ScrollDriver? {
        get { self[ScrollDriverKey.self] }
        set { self[ScrollDriverKey.self] = newValue }
    }
}

enum DragHandleMode { case handle, longPress }

struct ReorderStack<ID: Hashable & Sendable, Item: View, Footer: View>: View {
    let ids: [ID]
    var columns = 1
    var spacing: CGFloat = 10
    var enabled = true
    var mode: DragHandleMode = .longPress
    var demoName = ""
    var began: (() -> Void)? = nil
    let commit: ([ID]) -> Void
    @ViewBuilder let item: (ID, Bool, AnyGesture<Void>?) -> Item
    @ViewBuilder var footer: () -> Footer

    @Environment(\.scrollDriver) private var scroller
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var sizes: [ID: CGSize] = [:]
    @State private var footerSize: CGSize = .zero
    @State private var width: CGFloat = 0
    @State private var origin: CGPoint = .zero
    @State private var session = ReorderSession<ID>()
    @GestureState private var touching = false
    @State private var lifted: ID?
    @State private var finger: CGPoint = .zero
    @State private var grab: CGSize = .zero
    @State private var velocity: CGSize = .zero
    @State private var moved = Date.distantPast
    @State private var tilt = 0.0
    @State private var ticker: Task<Void, Never>?
    @State private var swaps = 0

    var dragged: ID? { session.dragged }
    var current: [ID] { session.active ? session.order : ids }
    var cell: CGFloat { columns > 1 ? (width - spacing * CGFloat(columns - 1)) / CGFloat(columns) : width }

    func height(_ id: ID) -> CGFloat { sizes[id]?.height ?? 0 }

    func slots(_ o: [ID]) -> (pos: [ID: CGPoint], footer: CGPoint, total: CGFloat) {
        var out: [ID: CGPoint] = [:]
        if columns == 1 {
            var y: CGFloat = 0
            for id in o { out[id] = CGPoint(x: 0, y: y); y += height(id) + spacing }
            let total = y + footerSize.height - (footerSize.height > 0 ? 0 : (o.isEmpty ? 0 : spacing))
            return (out, CGPoint(x: 0, y: y), total)
        }
        let h = o.map(height).max() ?? footerSize.height
        func at(_ i: Int) -> CGPoint { CGPoint(x: CGFloat(i % columns) * (cell + spacing), y: CGFloat(i / columns) * (h + spacing)) }
        for (i, id) in o.enumerated() { out[id] = at(i) }
        let n = o.count + (footerSize.height > 0 ? 1 : 0)
        let rows = (n + columns - 1) / columns
        return (out, at(o.count), rows == 0 ? 0 : CGFloat(rows) * h + CGFloat(rows - 1) * spacing)
    }

    func free(_ s: [ID: CGPoint]) -> CGPoint {
        guard let d = dragged else { return .zero }
        var x = finger.x - grab.width - origin.x, y = finger.y - grab.height - origin.y
        let all = s.values, y0 = all.map(\.y).min() ?? 0, y1 = all.map(\.y).max() ?? 0, x0 = all.map(\.x).min() ?? 0, x1 = all.map(\.x).max() ?? 0
        let last = columns == 1 ? (s[current.last ?? d]?.y ?? 0) + height(current.last ?? d) - height(d) : y1
        if y < y0 { y = y0 - DragFeel.rubber(y0 - y) }
        if y > last { y = last + DragFeel.rubber(y - last) }
        if x < x0 { x = x0 - DragFeel.rubber(x0 - x) }
        if x > x1 { x = x1 + DragFeel.rubber(x - x1) }
        return CGPoint(x: x, y: y)
    }

    var body: some View {
        let l = slots(current)
        ZStack(alignment: .topLeading) {
            ForEach(ids, id: \.self) { id in
                let isDrag = dragged == id, up = lifted == id
                let p = isDrag ? free(l.pos) : (l.pos[id] ?? .zero)
                item(id, isDrag, enabled ? gesture(id) : nil)
                    .frame(width: columns > 1 ? max(0, cell) : (width > 0 ? width : nil), alignment: .topLeading)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { sizes[id] = $0 }
                    .scaleEffect(up ? DragFeel.lift : 1)
                    .rotationEffect(.degrees(isDrag ? tilt : 0))
                    .shadow(color: Color(hex: 0x0B0B0B).opacity(up ? 0.28 : 0), radius: 14, y: 12)
                    .shadow(color: Color(hex: 0x0B0B0B).opacity(up ? 0.08 : 0), radius: 3, y: 2)
                    .offset(x: p.x, y: p.y)
                    .zIndex(up ? 10 : 0)
                    .transaction { if isDrag { $0.animation = nil } }
            }
            footer()
                .frame(width: columns > 1 ? max(0, cell) : (width > 0 ? width : nil), alignment: .topLeading)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { footerSize = $0 }
                .offset(x: l.footer.x, y: l.footer.y)
        }
        .frame(maxWidth: .infinity, minHeight: l.total, maxHeight: l.total, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in width = w.isFinite ? max(0, w) : 0 }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in
            origin = r.origin
            if dragged != nil { reorder() }
        }
        .animation(reduce ? DragFeel.fade : DragFeel.glide, value: ids)
        .sensoryFeedback(.selection, trigger: swaps)
        .onChange(of: touching) { _, t in if !t { cancel() } }
        .onDisappear { cancel(); ticker?.cancel() }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: DragDemo.note)) { n in
            guard let s = n.object as? DragDemo.Step, s.stack == demoName, s.index < ids.count else { return }
            if dragged == nil, let q = slots(current).pos[ids[s.index]] { DragDemo.state.base = CGPoint(x: origin.x + q.x, y: origin.y + q.y) }
            let b = DragDemo.state.base
            let st = CGPoint(x: b.x + s.start.x, y: b.y + s.start.y), loc = CGPoint(x: st.x + s.location.x, y: st.y + s.location.y)
            DragDemo.state.point = s.end ? nil : loc
            if s.end { ended(ids[s.index]) } else { changed(ids[s.index], st, loc) }
        }
        #endif
    }

    func gesture(_ id: ID) -> AnyGesture<Void> {
        if mode == .handle {
            return AnyGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .updating($touching) { _, t, _ in t = true }
                .onChanged { v in changed(id, v.startLocation, v.location) }
                .onEnded { _ in ended(id) }
                .map { _ in () })
        }
        return AnyGesture(LongPressGesture(minimumDuration: 0.25).sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .updating($touching) { v, t, _ in if case .second(true, _) = v { t = true } }
            .onChanged { v in if case .second(true, let d?) = v { changed(id, d.startLocation, d.location) } }
            .onEnded { _ in ended(id) }
            .map { _ in () })
    }

    func changed(_ id: ID, _ start: CGPoint, _ location: CGPoint) {
        if !session.active {
            guard let p = slots(ids).pos[id] else { return }
            grab = CGSize(width: start.x - origin.x - p.x, height: start.y - origin.y - p.y)
            finger = location
            session.begin(id, in: ids)
            withAnimation(reduce ? DragFeel.fade : DragFeel.settle) { lifted = id }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            began?()
            startTicker()
            return
        }
        guard dragged == id else { return }
        let dt = max(0.001, Date().timeIntervalSince(moved))
        let vx = (location.x - finger.x) / dt, vy = (location.y - finger.y) / dt
        velocity = CGSize(width: 0.7 * velocity.width + 0.3 * vx, height: 0.7 * velocity.height + 0.3 * vy)
        moved = Date()
        finger = location
        if !reduce { tilt += (max(-DragFeel.maxTilt, min(DragFeel.maxTilt, velocity.width / 1000 * DragFeel.tiltPer)) - tilt) * 0.25 }
        reorder()
    }

    func reorder() {
        guard session.active else { return }
        let l = slots(current), p = free(l.pos)
        let k = columns == 1
            ? ReorderMath.row(others: session.others.map { Double(height($0)) }, spacing: Double(spacing), freeY: Double(p.y))
            : ReorderMath.grid(count: current.count, columns: columns, cell: Double(cell), rowHeight: Double(current.map(height).max() ?? 0), spacing: Double(spacing), freeX: Double(p.x), freeY: Double(p.y))
        var next = session
        guard next.place(at: k) else { return }
        swaps += 1
        withAnimation(reduce ? DragFeel.fade : DragFeel.spring) { session = next }
    }

    func startTicker() {
        ticker?.cancel()
        ticker = Task { @MainActor in
            while !Task.isCancelled, dragged != nil {
                try? await Task.sleep(for: .milliseconds(16))
                if Date().timeIntervalSince(moved) > 0.05 {
                    velocity = CGSize(width: velocity.width * 0.8, height: velocity.height * 0.8)
                    if !reduce { tilt *= 0.8 }
                }
                guard let s = scroller else { continue }
                let r = s.visible, z = DragFeel.edge
                if finger.y < r.minY + z { s.by(-DragFeel.scroll * min(1, 1 - (finger.y - r.minY) / z)) }
                else if finger.y > r.maxY - z { s.by(DragFeel.scroll * min(1, 1 - (r.maxY - finger.y) / z)) }
            }
        }
    }

    func cancel() {
        if let d = dragged { ended(d) }
    }

    func ended(_ id: ID) {
        guard dragged == id else { return }
        ticker?.cancel()
        let l = slots(session.order), from = free(l.pos), to = l.pos[id] ?? .zero
        let dist = hypot(to.x - from.x, to.y - from.y)
        let along = dist > 0.5 ? (velocity.width * (to.x - from.x) + velocity.height * (to.y - from.y)) / dist : 0
        let v0 = dist > 0.5 ? along / dist : 0
        var next = session
        let o = next.end()
        withAnimation(reduce ? DragFeel.fade : DragFeel.release(v0)) {
            session = next
            tilt = 0
            if let o, o != ids { commit(o) }
        }
        velocity = .zero
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduce ? 160 : 320))
            withAnimation(DragFeel.settle) { if lifted == id, dragged != id { lifted = nil } }
        }
    }
}

struct DragHandle: View {
    var light = false
    var body: some View {
        VStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 1).fill(light ? Color.white.opacity(0.7) : Color(hex: 0xA3A19A)).frame(width: 18, height: 2.5) }
        }
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
}

#if DEBUG
@Observable final class DragDemoState {
    var point: CGPoint?
    var base: CGPoint = .zero
}

enum DragDemo {
    static let state = DragDemoState()
    static let note = Notification.Name("x.drag.demo")

    static func run(_ stack: String, index: Int, grab: CGPoint, path: [CGPoint], hold: Double) async {
        for (i, p) in path.enumerated() {
            NotificationCenter.default.post(name: note, object: Step(stack: stack, index: index, start: grab, location: p, end: false))
            try? await Task.sleep(for: .milliseconds(i == 0 ? 400 : 16))
        }
        try? await Task.sleep(for: .seconds(hold))
        NotificationCenter.default.post(name: note, object: Step(stack: stack, index: index, start: grab, location: path.last ?? .zero, end: true))
    }
    struct Step { let stack: String; let index: Int; let start: CGPoint; let location: CGPoint; let end: Bool }
}
#endif

extension ReorderStack where Footer == EmptyView {
    init(ids: [ID], columns: Int = 1, spacing: CGFloat = 10, enabled: Bool = true, mode: DragHandleMode = .longPress, demoName: String = "", began: (() -> Void)? = nil, commit: @escaping ([ID]) -> Void, @ViewBuilder item: @escaping (ID, Bool, AnyGesture<Void>?) -> Item) {
        self.init(ids: ids, columns: columns, spacing: spacing, enabled: enabled, mode: mode, demoName: demoName, began: began, commit: commit, item: item, footer: { EmptyView() })
    }
}
