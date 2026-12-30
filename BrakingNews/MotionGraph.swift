import SwiftUI

/// Acceleration (upwards) and jolt (downwards) on a shared time axis, newest on the right.
struct MotionGraph: View {
    var points: [MotionTrace.Point]
    /// The values that get the last color of the colormap.
    var accelerationColorMax: Double
    var joltColorMax: Double
    /// 0...4, see `height(of:warp:)`.
    var warp: Double
    /// Color by height, as if cut out from a sheet of the colormap, instead of one color per column.
    var cutout: Bool

    @Environment(\.displayScale) private var displayScale

    static let axisMax = 10.0
    private static let timeAxisHeight = 20.0

    /// Height of a value as a fraction of the graph: atan(y · 2^warp / 10), scaled so that 10 gives 1.
    static func height(of value: Double, warp: Double) -> Double {
        let gain = exp2(warp)
        return atan(min(value, axisMax) * gain / axisMax) / atan(gain)
    }

    /// The colormap along the y axis, from 0 to 10. Above `colorMax` the last color continues.
    static func colorStops(colorMax: Double, warp: Double) -> [Gradient.Stop] {
        (0...64).map { i in
            let fraction = Double(i) / 64
            return Gradient.Stop(color: Turbo.colors[Turbo.index(fraction)],
                                 location: height(of: fraction * colorMax, warp: warp))
        }
    }

    var body: some View {
        Canvas { context, size in
            let height = (size.height - Self.timeAxisHeight) / 2
            let top = CGRect(x: 0, y: 0, width: size.width, height: height)
            let bottom = CGRect(x: 0, y: size.height - height, width: size.width, height: height)

            let columns = Columns(points: points, width: size.width, pixel: 1 / displayScale)
            draw(columns, \.acceleration, colorMax: accelerationColorMax, in: top, up: true, &context)
            draw(columns, \.jolt, colorMax: joltColorMax, in: bottom, up: false, &context)
            drawAxis(unit: "m/s²", in: top, up: true, context)
            drawAxis(unit: "m/s³", in: bottom, up: false, context)
            drawTimeAxis(y: size.height / 2, width: size.width, context)
        }
        .accessibilityLabel("Graph of acceleration and jolt over the last 30 seconds")
    }

    private func draw(_ columns: Columns, _ value: KeyPath<MotionTrace.Point, Double>, colorMax: Double,
                      in plot: CGRect, up: Bool, _ context: inout GraphicsContext) {
        func column(_ x: Double, _ v: Double) -> CGRect {
            let length = Self.height(of: v, warp: warp) * plot.height
            return CGRect(x: x, y: up ? plot.maxY - length : plot.minY, width: columns.width, height: length)
        }
        if cutout {
            var path = Path()
            for (x, point) in columns.items { path.addRect(column(x, point[keyPath: value])) }
            let gradient = Gradient(stops: Self.colorStops(colorMax: colorMax, warp: warp))
            context.fill(path, with: .linearGradient(
                gradient,
                startPoint: CGPoint(x: 0, y: up ? plot.maxY : plot.minY),
                endPoint: CGPoint(x: 0, y: up ? plot.minY : plot.maxY)))
            return
        }
        // One path per color is much faster than one per line.
        var paths = [Path](repeating: Path(), count: Turbo.colors.count)
        for (x, point) in columns.items {
            let v = point[keyPath: value]
            paths[Turbo.index(v / colorMax)].addRect(column(x, v))
        }
        for (path, color) in zip(paths, Turbo.colors) where !path.isEmpty {
            context.fill(path, with: .color(color))
        }
    }

    private func drawAxis(unit: String, in plot: CGRect, up: Bool, _ context: GraphicsContext) {
        // Most important first: lines that warping moves too close to an earlier one are left out.
        var used: [Double] = []
        for value in [0, Self.axisMax, 2, 1, 4, 6, 8, 0.5] {
            let offset = Self.height(of: value, warp: warp) * plot.height
            guard used.allSatisfy({ abs($0 - offset) >= 15 }) else { continue }
            used.append(offset)
            let y = up ? plot.maxY - offset : plot.minY + offset
            context.fill(Path(CGRect(x: 0, y: y - 0.25, width: plot.width, height: 0.5)),
                         with: .color(.gray.opacity(0.6)))
            guard value > 0 else { continue }
            let number = value.formatted()
            let label = value == Self.axisMax ? "\(number) \(unit)" : number
            // Inside the plot, on the zero side of the line.
            context.draw(Text(label).font(.caption2).foregroundStyle(.primary),
                         at: CGPoint(x: 2, y: y), anchor: up ? .topLeading : .bottomLeading)
        }
    }

    private func drawTimeAxis(y: Double, width: Double, _ context: GraphicsContext) {
        for seconds in stride(from: 0, through: MotionTrace.span, by: 10) {
            let x = width * (1 - seconds / MotionTrace.span)
            let anchor: UnitPoint = seconds == 0 ? .trailing : seconds == MotionTrace.span ? .leading : .center
            context.draw(Text(seconds == 0 ? "now" : "−\(Int(seconds)) s").font(.caption2).foregroundStyle(.secondary),
                         at: CGPoint(x: x, y: y), anchor: anchor)
        }
    }
}

/// There are more samples than pixels, so each column shows its largest values.
/// Columns are fixed in time and whole pixels wide; otherwise the graph would shimmer.
private struct Columns {
    var items: [(x: Double, point: MotionTrace.Point)] = []
    var width: Double

    init(points: [MotionTrace.Point], width total: Double, pixel: Double) {
        let secondsPerPixel = MotionTrace.span / max(total / pixel, 1)
        // At least 15 ms, so that no column is left empty at 100 Hz.
        let pixels = (0.015 / secondsPerPixel).rounded(.up)
        width = pixels * pixel
        let duration = pixels * secondsPerPixel
        guard let last = points.last else { return }
        let lastColumn = (last.time / duration).rounded(.down)

        var column = -Double.infinity
        for point in points {
            let c = (point.time / duration).rounded(.down)
            if c == column {
                let i = items.count - 1
                items[i].point.acceleration = max(items[i].point.acceleration, point.acceleration)
                items[i].point.jolt = max(items[i].point.jolt, point.jolt)
            } else {
                column = c
                let x = total - (lastColumn - c + 1) * width
                if x > -width { items.append((x, point)) }
                else { column = -.infinity }
            }
        }
    }
}

/// The turbo colormap, by Google's published polynomial approximation.
enum Turbo {
    static let colors: [Color] = (0..<256).map {
        let c = rgb(Double($0) / 255)
        return Color(red: c.x, green: c.y, blue: c.z)
    }

    static func index(_ value: Double) -> Int {
        Int((min(max(value, 0), 1) * 255).rounded())
    }

    static func rgb(_ x: Double) -> SIMD3<Double> {
        let coefficients: [SIMD3<Double>] = [
            SIMD3(0.13572138, 0.09140261, 0.10667330),
            SIMD3(4.61539260, 2.19418839, 12.64194608),
            SIMD3(-42.66032258, 4.84296658, -60.58204836),
            SIMD3(132.13108234, -14.18503333, 110.36276771),
            SIMD3(-152.94239396, 4.27729857, -89.90310912),
            SIMD3(59.28637943, 2.82956604, 27.34824973),
        ]
        let color = coefficients.reversed().reduce(SIMD3<Double>.zero) { $0 * x + $1 }
        return color.clamped(lowerBound: .zero, upperBound: .one)
    }
}
