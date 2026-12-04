import SwiftUI
import XKit

struct QuietHours: View {
    @Environment(AppModel.self) private var model
    @State private var drag: (from: Int, to: Int)?
    @State private var held: Handle?
    @State private var grab: CGFloat = 0
    @State private var steps = 0

    enum Handle { case from, to }
    static let inset: CGFloat = 22

    var twelveHour: Bool { DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? false }

    var body: some View {
        let s = model.alerts.settings, from = drag?.from ?? s.quietFrom, to = drag?.to ?? s.quietTo
        var shown = s
        shown.quietFrom = from; shown.quietTo = to
        return VStack(spacing: 0) {
            HStack {
                Text("Quiet hours").font(.x(.body, .regular))
                Spacer()
                Toggle("Quiet hours", isOn: Binding(get: { s.quietOn }, set: { v in withAnimation(X.fade) { model.alerts.update { $0.quietOn = v } } }))
                    .labelsHidden().tint(X.ink)
            }
            .frame(height: 44)
            HStack(alignment: .firstTextBaseline) {
                Text(s.quietOn ? shown.quietLabel(twelveHour: twelveHour) : "Off").font(.x(.title)).monospacedDigit()
                    .foregroundStyle(s.quietOn ? X.ink : X.muted).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                Text(s.quietOn ? shown.quietLength : " ").font(.x(.value, .regular)).foregroundStyle(X.muted).monospacedDigit().lineLimit(1).fixedSize()
            }
            .frame(height: 28).padding(.top, 2)
            GeometryReader { g in track(width: g.size.width, from: from, to: to) }
                .frame(height: 84)
                .opacity(s.quietOn ? 1 : 0.35)
                .allowsHitTesting(s.quietOn)
                .animation(X.fade, value: s.quietOn)
                .padding(.top, 12)
        }
        .foregroundStyle(X.ink)
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 18)
        .raised(20)
        .sensoryFeedback(.impact(weight: .light), trigger: steps)
    }

    func track(width w: CGFloat, from: Int, to: Int) -> some View {
        let x = { (m: Int) in CGFloat(QuietMath.position(m, width: w, inset: Self.inset)) }
        return ZStack(alignment: .topLeading) {
            Capsule().fill(Color(hex: 0xE6E3DA)).frame(width: Geo.length(w - 2 * Self.inset), height: 22).offset(x: Self.inset, y: 22)
            ForEach(Array(QuietMath.parts(from: from, to: to).enumerated()), id: \.offset) { _, r in
                Capsule().fill(X.ink).frame(width: max(22, x(r.upperBound) - x(r.lowerBound)), height: 22).offset(x: x(r.lowerBound), y: 22)
            }
            ForEach(0...24, id: \.self) { h in
                Rectangle().fill(h % 6 == 0 ? Color(hex: 0x9A978E) : Color(hex: 0xCFCCC3)).frame(width: 1, height: h % 6 == 0 ? 9 : 5).offset(x: x(h * 60) - 0.5, y: 50)
            }
            ForEach([0, 6, 12, 18, 24], id: \.self) { h in
                Text(QuietMath.tick(h, twelveHour: twelveHour)).font(.x(.caption)).foregroundStyle(X.muted).monospacedDigit().fixedSize()
                    .frame(width: 40).offset(x: x(h * 60) - 20, y: 62)
            }
            handle(.from, at: from, other: to, x: x, width: w)
            handle(.to, at: to, other: from, x: x, width: w)
        }
        .frame(width: w, height: 84, alignment: .topLeading)
        .coordinateSpace(name: "quiet")
    }

    func handle(_ h: Handle, at m: Int, other: Int, x: (Int) -> CGFloat, width w: CGFloat) -> some View {
        let label = (h == .from ? "Start " : "End ") + QuietMath.time(m, twelveHour: twelveHour), hx = x(m)
        return ZStack {
            Circle().fill(.white).frame(width: 30, height: 30)
                .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                .overlay(Circle().strokeBorder(.black.opacity(0.06), lineWidth: 1))
                .overlay { if h == .from { Moon() } else { Sun() } }
                .scaleEffect(held == h ? 1.12 : 1)
                .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.16), value: held == h)
        }
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .offset(x: hx - 22, y: 11)
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("quiet"))
            .onChanged { v in
                if held != h { held = h; grab = hx - v.startLocation.x }
                let s = model.alerts.settings, cur = drag ?? (s.quietFrom, s.quietTo)
                guard let n = QuietMath.drag(v.location.x + grab, width: w, inset: Self.inset, other: h == .from ? cur.to : cur.from), n != (h == .from ? cur.from : cur.to) else { return }
                drag = h == .from ? (n, cur.to) : (cur.from, n)
                steps += 1
            }
            .onEnded { _ in
                held = nil
                if let d = drag { model.alerts.update { $0.quietFrom = d.from; $0.quietTo = d.to } }
                drag = nil
            })
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityAdjustableAction { dir in
            let n = QuietMath.wrap(m + (dir == .increment ? QuietMath.step : -QuietMath.step))
            guard n != other else { return }
            model.alerts.update { if h == .from { $0.quietFrom = n } else { $0.quietTo = n } }
        }
    }
}

private struct Moon: View {
    var body: some View {
        ZStack {
            Circle().fill(X.ink).frame(width: 12, height: 12)
            Circle().fill(.white).frame(width: 10, height: 10).offset(x: -3)
        }
        .rotationEffect(.degrees(-30))
        .accessibilityHidden(true)
    }
}

private struct Sun: View {
    var body: some View {
        ZStack {
            Circle().strokeBorder(X.ink, lineWidth: 1.5).frame(width: 17, height: 17)
            Circle().fill(X.ink).frame(width: 8, height: 8)
        }
        .accessibilityHidden(true)
    }
}
