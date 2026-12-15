import SwiftUI
import Charts

extension Binding where Value == Date? {
    /// Keep the chart's native gesture. Send only changes of sample to SwiftUI.
    func snapping(to sample: @escaping (Date) -> Date?) -> Binding<Date?> {
        Binding(get: { wrappedValue }, set: { raw in
            let snapped = raw.flatMap(sample)
            if wrappedValue != snapped { wrappedValue = snapped }
        })
    }
}

/// Moving the cursor never changes a mark or the plot's domain.
struct ChartCursor: View {
    let proxy: ChartProxy
    @Binding var selection: Date?
    let color: Color
    let value: (Date) -> Double?

    var body: some View {
        GeometryReader { geometry in
            if let selection, let number = value(selection), let frame = proxy.plotFrame,
               let x = proxy.position(forX: selection), let y = proxy.position(forY: number) {
                let plot = geometry[frame]
                Rectangle().fill(color.opacity(0.5)).frame(width: 1, height: plot.height)
                    .position(x: plot.minX + x, y: plot.midY)
                Circle().fill(color).frame(width: 10, height: 10)
                    .overlay(Circle().stroke(.background, lineWidth: 2))
                    .position(x: plot.minX + x, y: plot.minY + y)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
