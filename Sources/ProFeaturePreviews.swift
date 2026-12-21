import SwiftUI

/// Non-interactive artwork depicting output formats with fictional sample data.
/// This does not read user entries, invoke Pro export, or confer StoreKit access.
struct ProFeaturePreviews: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Feature: String, CaseIterable, Identifiable {
        case video, report, photo, analytics
        var id: Self { self }
        var label: LocalizedStringKey {
            switch self {
            case .video: return "preview.video"
            case .report: return "preview.report"
            case .photo: return "preview.photo"
            case .analytics: return "preview.analytics"
            }
        }
    }

    var body: some View {
        let columns = typeSize.isAccessibilitySize ? 1 : 2
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: columns),
                  alignment: .leading, spacing: 8) {
            ForEach(Feature.allCases) { feature in
                HStack(alignment: .center, spacing: 7) {
                    if !typeSize.isAccessibilitySize {
                        artwork(feature)
                            .frame(width: 47, height: 38)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(feature.label, tableName: "Commercial")
                            .font(.caption.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        if typeSize.isAccessibilitySize {
                            artwork(feature)
                                .frame(width: 92, height: 60)
                                .accessibilityHidden(true)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(6)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 9))
                .accessibilityElement(children: .combine)
            }
        }
        .accessibilityIdentifier("pro-feature-previews")
    }

    private func artwork(_ feature: Feature) -> some View {
        Canvas { original, size in
            guard size.width > 0 && size.height > 0 else { return }
            var context = original
            context.scaleBy(x: size.width / 56, y: size.height / 44)
            rounded(context, 0, 0, 56, 44, radius: 7, color: Color(red: 0.07, green: 0.13, blue: 0.16))
            switch feature {
            case .video:
                // Three fictional progress frames and the playback/timeline controls.
                figure(context, x: 5, y: 5, width: 13, height: 23, fill: .teal.opacity(0.38))
                figure(context, x: 21, y: 5, width: 14, height: 23, fill: .teal.opacity(0.67))
                figure(context, x: 38, y: 5, width: 13, height: 23, fill: .mint.opacity(0.58))
                var play = Path()
                play.move(to: CGPoint(x: 9, y: 32))
                play.addLine(to: CGPoint(x: 15, y: 35.5))
                play.addLine(to: CGPoint(x: 9, y: 39))
                play.closeSubpath()
                context.fill(play, with: .color(.white))
                rounded(context, 19, 34, 30, 3, radius: 1.5, color: .gray.opacity(0.65))
                rounded(context, 19, 34, 17, 3, radius: 1.5, color: .mint)

            case .report:
                // Page layout: two thumbnails, several lines of metrics, and a chart.
                rounded(context, 12, 3, 32, 38, radius: 2, color: .white)
                rounded(context, 16, 7, 17, 2, radius: 0.5, color: .teal)
                figure(context, x: 16, y: 12, width: 10, height: 13, fill: .teal)
                figure(context, x: 29, y: 12, width: 10, height: 13, fill: .blue.opacity(0.82))
                rounded(context, 16, 28, 10, 1.2, radius: 0.5, color: .gray)
                rounded(context, 16, 31, 13, 1.2, radius: 0.5, color: .gray)
                line(context, [(30, 36), (33, 32), (35, 34), (39, 29)], color: .teal, width: 1.3)

            case .photo:
                // Sample comparison card with equal-size same-angle panels and labels.
                figure(context, x: 4, y: 4, width: 23, height: 29, fill: .blue.opacity(0.50))
                figure(context, x: 29, y: 4, width: 23, height: 29, fill: .teal.opacity(0.72))
                rounded(context, 9, 36, 13, 2, radius: 1, color: .white.opacity(0.75))
                rounded(context, 34, 36, 13, 2, radius: 1, color: .mint)
                line(context, [(28, 6), (28, 31)], color: .white.opacity(0.4), width: 0.7)

            case .analytics:
                // Sample Swift Charts visual language: grid, observed points and connecting line.
                for y in [10.0, 19.0, 28.0, 37.0] {
                    line(context, [(7, y), (50, y)], color: .white.opacity(0.20), width: 0.7)
                }
                let points: [(Double, Double)] = [(8, 25), (16, 18), (24, 21), (32, 13), (40, 19), (49, 14)]
                line(context, points, color: .mint, width: 2)
                for (x, y) in points {
                    context.fill(Path(ellipseIn: CGRect(x: x - 1.4, y: y - 1.4, width: 2.8, height: 2.8)),
                                 with: .color(.white))
                }
            }
        }
    }

    private func rounded(_ context: GraphicsContext, _ x: Double, _ y: Double, _ width: Double,
                         _ height: Double, radius: Double, color: Color) {
        let rect = CGRect(x: x, y: y, width: width, height: height)
        context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(color))
    }

    private func line(_ context: GraphicsContext, _ points: [(Double, Double)], color: Color, width: Double) {
        guard let first = points.first else { return }
        var path = Path()
        path.move(to: CGPoint(x: first.0, y: first.1))
        for (x, y) in points.dropFirst() {
            path.addLine(to: CGPoint(x: x, y: y))
        }
        context.stroke(path, with: .color(color),
                       style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    private func figure(_ context: GraphicsContext, x: Double, y: Double, width: Double, height: Double, fill: Color) {
        rounded(context, x, y, width, height, radius: 2, color: fill)
        let middle = x + width * 0.5
        let head = min(width, height) * 0.24
        context.fill(Path(ellipseIn: CGRect(x: middle - head / 2, y: y + height * 0.13, width: head, height: head)),
                     with: .color(.white.opacity(0.9)))
        var body = Path()
        body.move(to: CGPoint(x: middle, y: y + height * 0.36))
        body.addLine(to: CGPoint(x: middle - width * 0.23, y: y + height * 0.44))
        body.addLine(to: CGPoint(x: middle - width * 0.26, y: y + height * 0.67))
        body.addLine(to: CGPoint(x: middle - width * 0.14, y: y + height * 0.69))
        body.addLine(to: CGPoint(x: middle - width * 0.12, y: y + height * 0.90))
        body.addLine(to: CGPoint(x: middle - width * 0.03, y: y + height * 0.90))
        body.addLine(to: CGPoint(x: middle, y: y + height * 0.70))
        body.addLine(to: CGPoint(x: middle + width * 0.03, y: y + height * 0.90))
        body.addLine(to: CGPoint(x: middle + width * 0.12, y: y + height * 0.90))
        body.addLine(to: CGPoint(x: middle + width * 0.14, y: y + height * 0.69))
        body.addLine(to: CGPoint(x: middle + width * 0.26, y: y + height * 0.67))
        body.addLine(to: CGPoint(x: middle + width * 0.23, y: y + height * 0.44))
        body.closeSubpath()
        context.fill(body, with: .color(.white.opacity(0.9)))
    }
}
