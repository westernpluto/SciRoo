import Foundation

/// ASS's vector drawings (`{\p1}m 0 0 l 100 0 100 100 0 100`, and `\clip(m …)`): the commands
/// as shapes. `m`/`n` start a shape, `l` draws lines, `b` cubic Bézier curves, `s` a cubic
/// B-spline through what follows (`p` extends it, `c` closes it). Coordinates are halved for
/// each step of scale above 1 (`\p2`, `\clip(2, …)`).
nonisolated enum ASSDrawing {
    nonisolated struct Point: Hashable, Sendable {
        var x: Double, y: Double
    }

    nonisolated enum Element: Hashable, Sendable {
        case move(Point)
        case line(Point)
        case cubic(Point, Point, Point)
        case close
    }

    static func elements(_ commands: String, scale: Int = 1) -> [Element] {
        let factor = 1 / pow(2, Double(max(scale, 1) - 1))
        var elements: [Element] = []
        var command: Character = "m"
        var numbers: [Double] = []
        var current = Point(x: 0, y: 0)
        var shapeOpen = false
        var spline: [Point] = []

        func point(_ index: Int) -> Point { Point(x: numbers[index] * factor, y: numbers[index + 1] * factor) }
        func closeShape() {
            if shapeOpen { elements.append(.close) }
            shapeOpen = false
        }
        func moveTo(_ target: Point) {
            closeShape()
            elements.append(.move(target))
            current = target
            shapeOpen = true
        }
        func ensureShape() {
            if !shapeOpen {
                elements.append(.move(current))
                shapeOpen = true
            }
        }
        // a uniform cubic B-spline over the points, as Bézier segments
        func drawSpline(_ points: [Point], closed: Bool) {
            var points = points
            if closed, points.count >= 3 { points += points.prefix(3) }
            guard points.count >= 4 else {
                for point in points.dropFirst() { elements.append(.line(point)); current = point }
                return
            }
            for index in 0...(points.count - 4) {
                let p0 = points[index], p1 = points[index + 1], p2 = points[index + 2], p3 = points[index + 3]
                let start = Point(x: (p0.x + 4 * p1.x + p2.x) / 6, y: (p0.y + 4 * p1.y + p2.y) / 6)
                if index == 0 { elements.append(.line(start)) }
                let c1 = Point(x: (2 * p1.x + p2.x) / 3, y: (2 * p1.y + p2.y) / 3)
                let c2 = Point(x: (p1.x + 2 * p2.x) / 3, y: (p1.y + 2 * p2.y) / 3)
                let end = Point(x: (p1.x + 4 * p2.x + p3.x) / 6, y: (p1.y + 4 * p2.y + p3.y) / 6)
                elements.append(.cubic(c1, c2, end))
                current = end
            }
        }
        // what's gathered so far, for the command in force
        func consume(final: Bool) {
            switch command {
            case "m", "n":
                if numbers.count >= 2 {
                    moveTo(point(0))
                    numbers.removeFirst(2)
                    // more pairs after a move draw lines (as VSFilter reads them)
                    command = "l"
                }
            case "l":
                while numbers.count >= 2 {
                    ensureShape()
                    let target = point(0)
                    elements.append(.line(target))
                    current = target
                    numbers.removeFirst(2)
                }
            case "b":
                while numbers.count >= 6 {
                    ensureShape()
                    let c1 = point(0), c2 = point(2), end = point(4)
                    elements.append(.cubic(c1, c2, end))
                    current = end
                    numbers.removeFirst(6)
                }
            case "s", "p":
                while numbers.count >= 2 {
                    spline.append(point(0))
                    numbers.removeFirst(2)
                }
            default:
                numbers.removeAll()
            }
            if final { numbers.removeAll() }
        }
        func finishSpline(closed: Bool) {
            guard !spline.isEmpty else { return }
            ensureShape()
            drawSpline([current] + spline, closed: closed)
            spline = []
        }

        var index = commands.startIndex
        while index < commands.endIndex {
            let character = commands[index]
            if character.isLetter {
                let lower = Character(character.lowercased())
                if "mnlbspc".contains(lower) {
                    consume(final: true)
                    if lower != "p", command == "s" || command == "p" { finishSpline(closed: lower == "c") }
                    if lower == "c" {
                        closeShape()
                    } else {
                        command = lower
                    }
                }
                index = commands.index(after: index)
                continue
            }
            if character == "-" || character == "+" || character == "." || (character.isASCII && character.isNumber) {
                var end = commands.index(after: index)
                while end < commands.endIndex, commands[end] == "." || (commands[end].isASCII && commands[end].isNumber) {
                    end = commands.index(after: end)
                }
                if let value = Double(commands[index..<end]) { numbers.append(value) }
                index = end
                consume(final: false)
                continue
            }
            index = commands.index(after: index)
        }
        consume(final: true)
        if command == "s" || command == "p" { finishSpline(closed: false) }
        closeShape()
        return elements
    }

    /// The box around every point the shapes use (control points too).
    static func bounds(_ elements: [Element]) -> (minX: Double, minY: Double, maxX: Double, maxY: Double)? {
        var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
        func add(_ point: Point) {
            minX = min(minX, point.x)
            minY = min(minY, point.y)
            maxX = max(maxX, point.x)
            maxY = max(maxY, point.y)
        }
        for element in elements {
            switch element {
            case .move(let point), .line(let point): add(point)
            case .cubic(let a, let b, let c): add(a); add(b); add(c)
            case .close: break
            }
        }
        return minX <= maxX ? (minX, minY, maxX, maxY) : nil
    }
}
