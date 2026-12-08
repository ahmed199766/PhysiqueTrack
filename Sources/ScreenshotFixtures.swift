import UIKit

// Only compiled on the unsigned simulator screenshot branch.
@MainActor
enum ScreenshotFixtures {
    static func seedIfRequested(_ store: DataStore) {
        guard UserDefaults.standard.bool(forKey: "ScreenshotSeed"), store.entries.isEmpty else { return }
        let weights: [Double] = [82.0, 81.7, 81.9, 81.3, 81.0, 80.6]
        let anchor = Calendar.current.startOfDay(for: Date())
        for (i, weight) in weights.enumerated() {
            guard let date = Calendar.current.date(byAdding: .day, value: (i - 5) * 7, to: anchor) else { continue }
            var images: [PhotoAngle: UIImage] = [:]
            if i == 0 || i == 5 {
                for angle in PhotoAngle.allCases {
                    images[angle] = illustration(angle: angle, newer: i == 5)
                }
            }
            _ = store.addEntry(date: date, weightKg: weight, bodyFatPercent: nil,
                measurementsCm: ["waist": 86.0 - Double(i) * 0.6], notes: "", images: images)
        }
    }

    private static func illustration(angle: PhotoAngle, newer: Bool) -> UIImage {
        let size = CGSize(width: 360, height: 480)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { output in
            let ctx = output.cgContext
            let palette: [CGColor] = [
                UIColor(red: 0.78, green: 0.85, blue: 0.82, alpha: 1).cgColor,
                UIColor(red: 0.38, green: 0.53, blue: 0.51, alpha: 1).cgColor
            ]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: palette as CFArray, locations: nil) {
                ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 290, y: 470), options: [])
            }
            func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) }
            func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: UIColor) {
                ctx.setFillColor(c.cgColor); ctx.fillEllipse(in: CGRect(x: x, y: y, width: w, height: h))
            }
            func line(_ points: [CGPoint], _ width: CGFloat, _ c: UIColor) {
                guard let first = points.first else { return }
                ctx.beginPath()
                ctx.move(to: first)
                for point in points.dropFirst() { ctx.addLine(to: point) }
                ctx.setStrokeColor(c.cgColor)
                ctx.setLineWidth(width)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.strokePath()
            }
            ctx.setFillColor(color(0.53, 0.65, 0.60).cgColor)
            ctx.fill(CGRect(x: 0, y: 409, width: 360, height: 71))
            oval(81, 423, 198, 22, UIColor(white: 0.16, alpha: 0.2))
            let skin = color(0.75, 0.57, 0.43)
            let charcoal = color(0.11, 0.20, 0.22)
            let shirt = newer ? color(0.14, 0.43, 0.42) : color(0.23, 0.32, 0.48)
            let width: CGFloat = angle == .side ? 28 : (newer ? 43 : 50)
            let spread: CGFloat = angle == .side ? 12 : 28
            for sign: CGFloat in [-1, 1] {
                let x: CGFloat = 180 + sign * spread
                line([CGPoint(x: x, y: 289), CGPoint(x: x + sign * 9, y: 398)], 27, skin)
                line([CGPoint(x: x, y: 260), CGPoint(x: x + sign * 4, y: 320)], 34, charcoal)
                line([CGPoint(x: x + sign * 9, y: 409), CGPoint(x: x + sign * 20, y: 416)], 18, charcoal)
                let shoulderX: CGFloat = 180 + sign * width
                line([CGPoint(x: shoulderX, y: 149), CGPoint(x: shoulderX + sign * 21, y: 216), CGPoint(x: shoulderX + sign * 23, y: 263)], 17, skin)
            }
            let torso = UIBezierPath()
            torso.move(to: CGPoint(x: 180 - width, y: 133))
            torso.addQuadCurve(to: CGPoint(x: 180 + width, y: 133), controlPoint: CGPoint(x: 180, y: 117))
            torso.addQuadCurve(to: CGPoint(x: 180 + width * 0.8, y: 263), controlPoint: CGPoint(x: 180 + width * 1.2, y: 178))
            torso.addQuadCurve(to: CGPoint(x: 180 - width * 0.8, y: 263), controlPoint: CGPoint(x: 180, y: 278))
            torso.addQuadCurve(to: CGPoint(x: 180 - width, y: 133), controlPoint: CGPoint(x: 180 - width * 1.2, y: 178))
            torso.close()
            shirt.setFill()
            torso.fill()
            line([CGPoint(x: 180, y: 114), CGPoint(x: 180, y: 136)], 19, skin)
            oval(155, 66, 50, 57, skin)
            oval(153, 62, 54, angle == .back ? 46 : 27, charcoal)
        }
    }
}
