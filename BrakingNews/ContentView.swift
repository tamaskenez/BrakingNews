import SwiftUI

struct ContentView: View {
    @Bindable var model: MotionModel
    @State private var accelerationColorMax = 5.0
    @State private var joltColorMax = 5.0
    @State private var warp = 0.0
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        let layout = verticalSizeClass == .compact
            ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(spacing: 16))
        layout {
            VStack {
                if let message = model.errorMessage {
                    Text(message).foregroundStyle(.secondary)
                }
                MotionGraph(points: model.trace.points,
                            accelerationColorMax: accelerationColorMax,
                            joltColorMax: joltColorMax,
                            warp: warp)
            }
            controls
                .frame(maxWidth: verticalSizeClass == .compact ? 340 : nil)
        }
        .padding()
    }

    private var controls: some View {
        VStack(spacing: 10) {
            Toggle("Lock gravity", isOn: $model.trace.isGravityLocked)
            Toggle("Remove vertical component", isOn: $model.trace.horizontalOnly)
            Toggle("2nd order filter", isOn: isSecondOrder)
            SliderRow(name: isSecondOrder.wrappedValue ? "2nd order cutoff" : "1st order cutoff",
                      unit: "Hz", value: $model.trace.settings.activeCutoff, range: 0.2...20, logarithmic: true)
            SliderRow(name: "Jolt cutoff",
                      unit: "Hz", value: $model.trace.settings.joltCutoff, range: 0.2...20, logarithmic: true)
            SliderRow(name: "Accel. color max", unit: "m/s²", value: $accelerationColorMax, range: 1...10)
            SliderRow(name: "Jolt color max", unit: "m/s³", value: $joltColorMax, range: 1...10)
            SliderRow(name: "Y axis warp", unit: "", value: $warp, range: 0...4)
        }
        .font(.subheadline)
    }

    private var isSecondOrder: Binding<Bool> {
        Binding { model.trace.settings.order == .second } set: {
            model.trace.settings.order = $0 ? .second : .first
        }
    }
}

private struct SliderRow: View {
    var name: String
    var unit: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var logarithmic = false

    var body: some View {
        HStack {
            Text(name).frame(width: 118, alignment: .leading)
            slider.accessibilityValue("\(formatted) \(unit)")
            Text("\(formatted) \(unit)").monospacedDigit().frame(width: 76, alignment: .trailing)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private var formatted: String {
        value.formatted(.number.precision(value < 1 ? .fractionLength(2) : .fractionLength(1)))
    }

    private var slider: some View {
        let position = logarithmic
            ? Binding { log10(value) } set: { value = min(max(pow(10, $0), range.lowerBound), range.upperBound) }
            : $value
        let positions = logarithmic ? log10(range.lowerBound)...log10(range.upperBound) : range
        return Slider(value: position, in: positions) { Text(name) }
    }
}
