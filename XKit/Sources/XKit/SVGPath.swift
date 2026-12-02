import Foundation

public struct Point: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public enum PathCommand: Sendable, Equatable {
    case move(Point)
    case line(Point)
    case quad(Point, control: Point)
    case cubic(Point, c1: Point, c2: Point)
    case close
}

public enum SVGPath {
    public static func parse(_ d: String) -> [PathCommand] {
        var out: [PathCommand] = []
        var tokens = tokenize(d)[...]
        var cur = Point(x: 0, y: 0), start = cur
        var cmd: Character = "M"
        var lastC2: Point?
        func num() -> Double? {
            guard case .number(let v)? = tokens.first else { return nil }
            tokens.removeFirst()
            return v
        }
        func pt(_ rel: Bool) -> Point? {
            guard let x = num(), let y = num() else { return nil }
            return rel ? Point(x: cur.x + x, y: cur.y + y) : Point(x: x, y: y)
        }
        while let t = tokens.first {
            if case .command(let c) = t { cmd = c; tokens.removeFirst() }
            let rel = cmd.isLowercase
            let upper = cmd.uppercased().first
            if upper != "C" && upper != "S" { lastC2 = nil }
            switch upper {
            case "M":
                guard let p = pt(rel) else { return out }
                out.append(.move(p)); cur = p; start = p
                cmd = rel ? "l" : "L"
            case "L":
                guard let p = pt(rel) else { return out }
                out.append(.line(p)); cur = p
            case "H":
                guard let x = num() else { return out }
                cur = Point(x: rel ? cur.x + x : x, y: cur.y); out.append(.line(cur))
            case "V":
                guard let y = num() else { return out }
                cur = Point(x: cur.x, y: rel ? cur.y + y : y); out.append(.line(cur))
            case "Q":
                guard let c = pt(rel), let p = pt(rel) else { return out }
                out.append(.quad(p, control: c)); cur = p
            case "C":
                guard let c1 = pt(rel), let c2 = pt(rel), let p = pt(rel) else { return out }
                out.append(.cubic(p, c1: c1, c2: c2)); cur = p; lastC2 = c2
            case "S":
                let c1 = lastC2.map { Point(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                guard let c2 = pt(rel), let p = pt(rel) else { return out }
                out.append(.cubic(p, c1: c1, c2: c2)); cur = p; lastC2 = c2
            case "A":
                guard let rx = num(), let ry = num(), let rot = num(), let large = num(), let sweep = num(), let p = pt(rel) else { return out }
                out += arc(from: cur, to: p, rx: rx, ry: ry, rotation: rot, large: large != 0, sweep: sweep != 0)
                cur = p
            case "Z":
                out.append(.close); cur = start
                if case .number? = tokens.first { return out }
            default:
                return out
            }
        }
        return out
    }

    static func arc(from p0: Point, to p1: Point, rx rx0: Double, ry ry0: Double, rotation: Double, large: Bool, sweep: Bool) -> [PathCommand] {
        var rx = abs(rx0), ry = abs(ry0)
        guard rx > 0, ry > 0, p0 != p1 else { return [.line(p1)] }
        let phi = rotation * .pi / 180, cp = cos(phi), sp = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cp * dx + sp * dy, y1 = -sp * dx + cp * dy
        let lam = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
        if lam > 1 { rx *= lam.squareRoot(); ry *= lam.squareRoot() }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var co = (max(0, num) / den).squareRoot()
        if large == sweep { co = -co }
        let cxp = co * rx * y1 / ry, cyp = -co * ry * x1 / rx
        let cx = cp * cxp - sp * cyp + (p0.x + p1.x) / 2, cy = sp * cxp + cp * cyp + (p0.y + p1.y) / 2
        func ang(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            return a
        }
        let t1 = ang(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry)
        var dt = ang((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
        if !sweep && dt > 0 { dt -= 2 * .pi } else if sweep && dt < 0 { dt += 2 * .pi }
        let segs = max(1, Int((abs(dt) / (.pi / 2)).rounded(.up)))
        let d = dt / Double(segs), k = 4.0 / 3 * tan(d / 4)
        func at(_ t: Double) -> (Point, Point) {
            let c = cos(t), s = sin(t)
            let p = Point(x: cx + rx * c * cp - ry * s * sp, y: cy + rx * c * sp + ry * s * cp)
            let dv = Point(x: -rx * s * cp - ry * c * sp, y: -rx * s * sp + ry * c * cp)
            return (p, dv)
        }
        var out: [PathCommand] = []
        var t = t1
        for i in 0..<segs {
            let (a, da) = at(t), (b, db) = at(t + d)
            let end = i == segs - 1 ? p1 : b
            out.append(.cubic(end, c1: Point(x: a.x + k * da.x, y: a.y + k * da.y), c2: Point(x: b.x - k * db.x, y: b.y - k * db.y)))
            t += d
        }
        return out
    }

    enum Token: Equatable { case command(Character), number(Double) }

    static func tokenize(_ d: String) -> [Token] {
        var out: [Token] = []
        var buf = ""
        func flush() { if let v = Double(buf) { out.append(.number(v)) }; buf = "" }
        for ch in d {
            if ch.isLetter && ch != "e" && ch != "E" {
                flush(); out.append(.command(ch))
            } else if ch == "-" && !buf.isEmpty && buf.last != "e" && buf.last != "E" {
                flush(); buf = "-"
            } else if ch == "." && buf.contains(".") {
                flush(); buf = "."
            } else if ch == " " || ch == "," || ch == "\n" {
                flush()
            } else {
                buf.append(ch)
            }
        }
        flush()
        return out
    }
}
