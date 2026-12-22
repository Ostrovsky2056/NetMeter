import Charts
import SwiftUI

// MARK: - Shared Series Models & Native Chart Formatting

struct AIMultiLineChartSeries: Identifiable {
    let id: String
    let label: String
    let color: Color
    let values: [Double]
    let totalText: String
}

enum AIAnalyticsChartStyle {
    /// Apple HIG / macOS 暗亮双模式高区分度数据色板
    static let seriesColors: [Color] = [
        Color(red: 0.23, green: 0.56, blue: 0.98), // System Blue
        Color(red: 0.96, green: 0.54, blue: 0.22), // System Orange
        Color(red: 0.20, green: 0.78, blue: 0.52), // System Mint/Green
        Color(red: 0.92, green: 0.40, blue: 0.64), // System Pink
        Color(red: 0.62, green: 0.48, blue: 0.96), // System Indigo
        Color(red: 0.22, green: 0.74, blue: 0.86), // System Cyan
    ]

    static func color(at index: Int) -> Color {
        seriesColors[index % seriesColors.count]
    }

    static func formatTokenAxis(_ value: Double) -> String {
        if value <= 0 { return "0" }
        if value >= 100_000_000 {
            return String(format: "%.1f亿", value / 100_000_000.0)
        }
        if value >= 10_000 {
            let wan = value / 10_000.0
            return wan >= 100 || abs(wan - round(wan)) < 0.05
                ? String(format: "%.0f万", wan)
                : String(format: "%.1f万", wan)
        }
        if value >= 1_000 {
            return String(format: "%.0fK", value / 1_000.0)
        }
        return "\(Int(round(value)))"
    }

    static func formatIntegerGrouped(_ value: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        return f.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func formatIntegerAxis(_ value: Double) -> String {
        if value <= 0 { return "0" }
        if value >= 10_000 {
            return String(format: "%.1f万", value / 10_000.0)
        }
        return "\(Int(round(value)))"
    }

    static func formatUSDAxis(_ value: Double) -> String {
        if value <= 0 { return "$0" }
        if value >= 10 {
            if abs(value - round(value)) < 0.05 {
                return String(format: "$%.0f", value)
            }
            return String(format: "$%.1f", value)
        }
        if value >= 1 {
            return abs(value - round(value)) < 0.05
                ? String(format: "$%.0f", value)
                : String(format: "$%.1f", value)
        }
        return String(format: "$%.2f", value)
    }

    static func sparseXAxisIndices(count: Int) -> [Int] {
        guard count > 0 else { return [] }
        if count <= 5 { return Array(0..<count) }
        if count <= 10 { return [0, count / 2, count - 1] }
        return [0, count / 3, (count * 2) / 3, count - 1]
    }
}

// MARK: - Wrapping Flow Layout (Prevents Legend Clipping at Any Window Width)

struct AIFlowWrapLayout: Layout {
    var horizontalSpacing: CGFloat = 12
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var curX: CGFloat = 0
        var curY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let sz = subview.sizeThatFits(.unspecified)
            if curX > 0 && curX + sz.width > maxWidth {
                curX = 0
                curY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            usedWidth = max(usedWidth, curX + sz.width)
            curX += sz.width + horizontalSpacing
            rowHeight = max(rowHeight, sz.height)
        }
        return CGSize(width: min(maxWidth, usedWidth), height: curY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var curX = bounds.minX
        var curY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let sz = subview.sizeThatFits(.unspecified)
            if curX > bounds.minX && curX + sz.width > bounds.maxX {
                curX = bounds.minX
                curY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: curX, y: curY),
                anchor: .topLeading,
                proposal: ProposedViewSize(sz)
            )
            curX += sz.width + horizontalSpacing
            rowHeight = max(rowHeight, sz.height)
        }
    }
}

// MARK: - Native Swift Charts Multi-Series Line & Area Chart

struct AIMultiSeriesLineChartView: View {
    let series: [AIMultiLineChartSeries]
    let xLabels: [String]
    let yAxisFormatter: (Double) -> String
    let valueFormatter: (Double) -> String
    var chartHeight: CGFloat = 196
    @Binding var hoveredIndex: Int?
    @State private var focusedSeriesID: String? = nil

    @Environment(\.colorScheme) private var colorScheme

    private struct FlatPoint: Identifiable {
        let id: String
        let seriesID: String
        let seriesLabel: String
        let dayIndex: Int
        let value: Double
        let color: Color
    }

    private var visibleSeries: [AIMultiLineChartSeries] {
        if let focus = focusedSeriesID, series.contains(where: { $0.id == focus }) {
            return series.filter { $0.id == focus }
        }
        return series
    }

    private var flatPoints: [FlatPoint] {
        var out: [FlatPoint] = []
        for s in visibleSeries {
            for (idx, v) in s.values.enumerated() where idx < xLabels.count {
                out.append(FlatPoint(
                    id: "\(s.id)-\(idx)",
                    seriesID: s.id,
                    seriesLabel: s.label,
                    dayIndex: idx,
                    value: v,
                    color: s.color
                ))
            }
        }
        return out
    }

    private var xDomainUpper: Double {
        max(1.0, Double(xLabels.count - 1))
    }

    private var chartDataSignature: String {
        "\(xLabels.count)-\(visibleSeries.map(\.id).joined(separator: ","))-\(visibleSeries.first?.values.prefix(3).map { Int($0) } ?? [])"
    }

    var body: some View {
        let xTicks = AIAnalyticsChartStyle.sparseXAxisIndices(count: xLabels.count)

        VStack(alignment: .leading, spacing: 12) {
            Chart {
                ForEach(flatPoints) { pt in
                    if visibleSeries.count == 1 {
                        AreaMark(
                            x: .value("日期", pt.dayIndex),
                            y: .value("数值", pt.value)
                        )
                        .interpolationMethod(.monotone)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [pt.color.opacity(0.22), pt.color.opacity(0.01)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }

                    LineMark(
                        x: .value("日期", pt.dayIndex),
                        y: .value("数值", pt.value),
                        series: .value("系列", pt.seriesID)
                    )
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: focusedSeriesID == pt.seriesID ? 2.5 : 2.0, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(pt.color.opacity(hoveredIndex != nil && visibleSeries.count > 1 ? 0.92 : 1.0))

                    if let hi = hoveredIndex, hi == pt.dayIndex, pt.value > 0 {
                        PointMark(
                            x: .value("日期", pt.dayIndex),
                            y: .value("数值", pt.value)
                        )
                        .symbolSize(110)
                        .foregroundStyle(pt.color.opacity(0.24))

                        PointMark(
                            x: .value("日期", pt.dayIndex),
                            y: .value("数值", pt.value)
                        )
                        .symbolSize(44)
                        .foregroundStyle(pt.color)
                    }
                }

                if let hi = hoveredIndex, hi >= 0, hi < xLabels.count {
                    RuleMark(x: .value("悬停日期", hi))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .foregroundStyle(Color.primary.opacity(0.26))
                }
            }
            .animation(.spring(response: 0.36, dampingFraction: 0.84), value: chartDataSignature)
            .animation(.interactiveSpring(response: 0.20, dampingFraction: 0.86), value: hoveredIndex)
            .chartXScale(domain: -0.25...(xDomainUpper + 0.25))
            .chartXAxis {
                AxisMarks(values: xTicks) { val in
                    AxisValueLabel {
                        if let idx = val.as(Int.self), idx >= 0, idx < xLabels.count {
                            Text(verbatim: xLabels[idx])
                                .font(.system(size: 10.5, weight: hoveredIndex == idx ? .semibold : .regular))
                                .foregroundStyle(hoveredIndex == idx ? Color.primary : .secondary)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { val in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6))
                        .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08))
                    AxisValueLabel {
                        if let d = val.as(Double.self) {
                            Text(verbatim: yAxisFormatter(d))
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartLegend(.hidden)
            .chartOverlay { proxy in
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        Rectangle()
                            .fill(Color.clear)
                            .contentShape(Rectangle())
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let location):
                                    guard let plotFrame = proxy.plotFrame else { return }
                                    let origin = geo[plotFrame].origin
                                    let relX = location.x - origin.x
                                    if let rawIdx: Double = proxy.value(atX: relX) {
                                        let clamped = min(max(0, Int(round(rawIdx))), max(0, xLabels.count - 1))
                                        if hoveredIndex != clamped {
                                            withAnimation(.interactiveSpring(response: 0.20, dampingFraction: 0.86)) {
                                                hoveredIndex = clamped
                                            }
                                        }
                                    }
                                case .ended:
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        hoveredIndex = nil
                                    }
                                }
                            }

                        // 紧贴悬停准星的智能避边浮动卡片（自动左右翻转，绝不裁切，只列当日非零项）
                        if let hi = hoveredIndex,
                           hi >= 0, hi < xLabels.count,
                           let plotFrame = proxy.plotFrame,
                           let xPosInPlot = proxy.position(forX: hi) {
                            let plotRect = geo[plotFrame]
                            let cursorX = plotRect.minX + xPosInPlot
                            let cardWidth: CGFloat = 216
                            let showOnLeft = (cursorX + 14 + cardWidth) > plotRect.maxX
                            let rawX = showOnLeft ? (cursorX - 14 - cardWidth) : (cursorX + 14)
                            let clampedX = min(max(plotRect.minX + 4, rawX), max(plotRect.minX + 4, plotRect.maxX - cardWidth - 4))

                            hoverCalloutCard(dayIndex: hi)
                                .frame(width: cardWidth, alignment: .leading)
                                .offset(x: clampedX, y: plotRect.minY + 6)
                                .allowsHitTesting(false)
                                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                                .animation(.interactiveSpring(response: 0.22, dampingFraction: 0.86), value: hi)
                        }
                    }
                }
            }
            .frame(height: chartHeight)

            // 自动换行的交互式图例（永不裁切文字，点击聚焦/取消单条曲线）
            if !series.isEmpty {
                AIFlowWrapLayout(horizontalSpacing: 14, verticalSpacing: 6) {
                    ForEach(series) { item in
                        let isFocused = focusedSeriesID == item.id
                        let isDimmed = focusedSeriesID != nil && !isFocused

                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                focusedSeriesID = isFocused ? nil : item.id
                            }
                        } label: {
                            HStack(spacing: 5.5) {
                                Circle()
                                    .fill(item.color)
                                    .frame(width: 7, height: 7)
                                Text(verbatim: item.label)
                                    .font(.system(size: 11, weight: isFocused ? .semibold : .medium))
                                    .foregroundStyle(isDimmed ? Color.secondary.opacity(0.45) : Color.primary.opacity(0.9))
                                Text(verbatim: item.totalText)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(isDimmed ? Color.secondary.opacity(0.35) : .secondary)
                            }
                            .padding(.horizontal, isFocused ? 7 : 3)
                            .padding(.vertical, 2.5)
                            .background(
                                isFocused ? item.color.opacity(0.14) : Color.clear,
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                        .dsPointingHand()
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    private func hoverCalloutCard(dayIndex: Int) -> some View {
        let dayRows: [(label: String, color: Color, val: Double)] = visibleSeries
            .compactMap { s in
                guard dayIndex < s.values.count else { return nil }
                let v = s.values[dayIndex]
                return v > 0 ? (s.label, s.color, v) : nil
            }
            .sorted { $0.val > $1.val }

        let dayTotal = dayRows.reduce(0.0) { $0 + $1.val }

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(verbatim: xLabels[dayIndex])
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(verbatim: valueFormatter(dayTotal))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }

            if dayRows.isEmpty {
                Text("当日无消耗记录")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            } else {
                Divider().opacity(0.18)
                ForEach(Array(dayRows.prefix(5).enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(row.color)
                            .frame(width: 6, height: 6)
                        Text(verbatim: row.label)
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.primary.opacity(0.92))
                        Spacer(minLength: 4)
                        Text(verbatim: valueFormatter(row.val))
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(row.color)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(colorScheme == .dark ? Color(red: 0.11, green: 0.12, blue: 0.16).opacity(0.95) : Color.white.opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.12), radius: 10, y: 4)
    }
}

// MARK: - Native Swift Charts Rounded Bar Chart (Code Output / Activity)

struct AICodeActivityBarChartView: View {
    let labels: [String]
    let values: [Double]
    let barColor: Color
    let yAxisFormatter: (Double) -> String
    var valueUnitSuffix: String = ""
    var chartHeight: CGFloat = 196
    @Binding var hoveredIndex: Int?

    @Environment(\.colorScheme) private var colorScheme

    private struct BarDatum: Identifiable {
        let id: Int
        let dayIndex: Int
        let value: Double
    }

    private var data: [BarDatum] {
        (0..<labels.count).map { idx in
            BarDatum(id: idx, dayIndex: idx, value: idx < values.count ? values[idx] : 0)
        }
    }

    private func barStyle(isHovered: Bool, isDimmed: Bool) -> AnyShapeStyle {
        if isHovered {
            return AnyShapeStyle(barColor)
        }
        return AnyShapeStyle(
            LinearGradient(
                colors: [
                    barColor.opacity(isDimmed ? 0.42 : 0.92),
                    barColor.opacity(isDimmed ? 0.24 : 0.56)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    @ChartContentBuilder
    private func barChartContent(baseHalfWidth: Double) -> some ChartContent {
        ForEach(data) { item in
            let isHov = hoveredIndex == item.dayIndex
            let isDimmed = hoveredIndex != nil && !isHov
            let halfW = isHov ? min(0.42, baseHalfWidth * 1.18) : baseHalfWidth
            let center = Double(item.dayIndex)
            RectangleMark(
                xStart: .value("开始", center - halfW),
                xEnd: .value("结束", center + halfW),
                yStart: .value("基线", 0.0),
                yEnd: .value("数值", item.value)
            )
            .cornerRadius(5)
            .foregroundStyle(barStyle(isHovered: isHov, isDimmed: isDimmed))
        }

        if let hi = hoveredIndex, hi >= 0, hi < labels.count {
            RuleMark(x: .value("悬停日期", Double(hi)))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .foregroundStyle(Color.primary.opacity(0.24))
        }
    }

    private func hoverPill(dayIndex hi: Int) -> some View {
        let val = hi < values.count ? Int(round(values[hi])) : 0
        let fillColor = colorScheme == .dark
            ? Color(red: 0.11, green: 0.12, blue: 0.16).opacity(0.95)
            : Color.white.opacity(0.96)
        let borderColor = colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)
        let shadowColor = Color.black.opacity(colorScheme == .dark ? 0.40 : 0.12)

        return HStack(spacing: 6) {
            Text(verbatim: labels[hi])
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer()
            Text(verbatim: "\(AIAnalyticsChartStyle.formatIntegerGrouped(val))\(valueUnitSuffix)")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(barColor)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(width: 132)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fillColor))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(borderColor, lineWidth: 0.75))
        .shadow(color: shadowColor, radius: 8, y: 3)
    }

    private func barOverlayView(proxy: ChartProxy) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            guard let plotFrame = proxy.plotFrame else { return }
                            let origin = geo[plotFrame].origin
                            let relX = location.x - origin.x
                            if let rawIdx: Double = proxy.value(atX: relX) {
                                let clamped = min(max(0, Int(round(rawIdx))), max(0, labels.count - 1))
                                if hoveredIndex != clamped {
                                    withAnimation(.interactiveSpring(response: 0.20, dampingFraction: 0.86)) {
                                        hoveredIndex = clamped
                                    }
                                }
                            }
                        case .ended:
                            withAnimation(.easeOut(duration: 0.16)) {
                                hoveredIndex = nil
                            }
                        }
                    }

                if let hi = hoveredIndex,
                   hi >= 0, hi < labels.count,
                   let plotFrame = proxy.plotFrame,
                   let xPosInPlot = proxy.position(forX: Double(hi)) {
                    let plotRect = geo[plotFrame]
                    let cursorX = plotRect.minX + xPosInPlot
                    let cardWidth: CGFloat = 132
                    let showOnLeft = (cursorX + 12 + cardWidth) > plotRect.maxX
                    let rawX = showOnLeft ? (cursorX - 12 - cardWidth) : (cursorX + 12)
                    let clampedX = min(max(plotRect.minX + 4, rawX), max(plotRect.minX + 4, plotRect.maxX - cardWidth - 4))

                    hoverPill(dayIndex: hi)
                        .offset(x: clampedX, y: plotRect.minY + 6)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        .animation(.interactiveSpring(response: 0.22, dampingFraction: 0.86), value: hi)
                }
            }
        }
    }

    var body: some View {
        let xTicks = AIAnalyticsChartStyle.sparseXAxisIndices(count: labels.count).map(Double.init)
        let upper = max(1, labels.count - 1)
        let baseHalfWidth: Double = labels.count >= 24 ? 0.30 : (labels.count >= 12 ? 0.28 : 0.24)
        let gridColor = colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08)

        Chart {
            barChartContent(baseHalfWidth: baseHalfWidth)
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: values)
        .animation(.interactiveSpring(response: 0.20, dampingFraction: 0.86), value: hoveredIndex)
        .chartXScale(domain: -0.5...(Double(upper) + 0.5))
        .chartXAxis {
            AxisMarks(values: xTicks) { val in
                AxisValueLabel {
                    if let d = val.as(Double.self) {
                        let idx = Int(round(d))
                        if idx >= 0, idx < labels.count {
                            let isHov = hoveredIndex == idx
                            Text(verbatim: labels[idx])
                                .font(.system(size: 10.5, weight: isHov ? .semibold : .regular))
                                .foregroundStyle(isHov ? Color.primary : Color.secondary)
                        }
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { val in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6))
                    .foregroundStyle(gridColor)
                AxisValueLabel {
                    if let d = val.as(Double.self) {
                        Text(verbatim: yAxisFormatter(d))
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .chartOverlay { proxy in
            barOverlayView(proxy: proxy)
        }
        .frame(height: chartHeight)
    }
}
