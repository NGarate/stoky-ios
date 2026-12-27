import SwiftUI

/// The web's `flex flex-wrap gap-2`: side by side while they fit, then on to
/// the next line. `stretch` shares what is left of each line, as the header's
/// buttons do on a phone; those buttons need `fullWidth: true` to fill it.
nonisolated struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var stretch = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let limit = proposal.width ?? .infinity
        let lines = lines(of: subviews, limit: limit)
        let height = lines.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, lines.count - 1))
        let widest = lines.map(\.width).max() ?? 0
        return CGSize(width: stretch && limit.isFinite ? limit : widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(of: subviews, limit: bounds.width) {
            var x = bounds.minX
            for (index, width) in zip(line.items, line.widths) {
                subviews[index].place(
                    at: CGPoint(x: x, y: y + line.height / 2), anchor: .leading,
                    proposal: ProposedViewSize(width: width, height: nil))
                x += width + spacing
            }
            y += line.height + spacing
        }
    }

    private struct Line {
        let items: Range<Int>
        let widths: [CGFloat]
        let width: CGFloat
        let height: CGFloat
    }

    private func lines(of subviews: Subviews, limit: CGFloat) -> [Line] {
        let ideal = subviews.map { min($0.sizeThatFits(.unspecified).width, limit) }
        return Self.breaks(widths: ideal, limit: limit, spacing: spacing).map { items in
            let gaps = spacing * CGFloat(items.count - 1)
            let used = ideal[items].reduce(0, +) + gaps
            let extra = stretch && limit.isFinite ? max(0, limit - used) / CGFloat(items.count) : 0
            let widths = ideal[items].map { $0 + extra }
            let heights = zip(items, widths).map { index, width in
                subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            }
            return Line(items: items, widths: widths, width: used + extra * CGFloat(items.count), height: heights.max() ?? 0)
        }
    }

    /// Which items share each line. One wider than the line gets its own.
    static func breaks(widths: [CGFloat], limit: CGFloat, spacing: CGFloat) -> [Range<Int>] {
        var lines: [Range<Int>] = []
        var start = 0
        var used: CGFloat = 0
        for (index, width) in widths.enumerated() {
            if index > start, used + spacing + width > limit {
                lines.append(start..<index)
                start = index
                used = width
            } else {
                used += (index > start ? spacing : 0) + width
            }
        }
        if start < widths.count { lines.append(start..<widths.count) }
        return lines
    }
}
