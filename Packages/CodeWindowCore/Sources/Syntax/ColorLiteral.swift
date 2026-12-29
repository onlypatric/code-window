import Foundation

/// A color as written in code: `#7c3aed`, `rgb(…)`, `hsl(…)` or `oklch(…)`.
public struct ColorLiteral: Equatable, Sendable {
    public enum Format: String, CaseIterable, Sendable { case hex, rgb, hsl, oklch }

    /// Where it is, in UTF-16 units.
    public var range: NSRange
    public var color: RGBA
    public var format: Format

    public struct RGBA: Equatable, Hashable, Sendable {
        public var red, green, blue, alpha: Double

        public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
            self.red = red
            self.green = green
            self.blue = blue
            self.alpha = alpha
        }

        public init(hue: Double, saturation: Double, brightness: Double, alpha: Double = 1) {
            let h = (hue - floor(hue)) * 6, i = floor(h), f = h - i
            let p = brightness * (1 - saturation), q = brightness * (1 - saturation * f), t = brightness * (1 - saturation * (1 - f))
            let (r, g, b) = switch Int(i) % 6 {
            case 0: (brightness, t, p)
            case 1: (q, brightness, p)
            case 2: (p, brightness, t)
            case 3: (p, q, brightness)
            case 4: (t, p, brightness)
            default: (brightness, p, q)
            }
            self.init(red: r, green: g, blue: b, alpha: alpha)
        }

        /// Each from 0 to 1.
        public var hsb: (hue: Double, saturation: Double, brightness: Double) {
            let high = max(red, green, blue), low = min(red, green, blue), spread = high - low
            var hue = 0.0
            if spread > 0 {
                hue = high == red ? (green - blue) / spread : high == green ? (blue - red) / spread + 2 : (red - green) / spread + 4
                hue /= 6
                if hue < 0 { hue += 1 }
            }
            return (hue, high == 0 ? 0 : spread / high, high)
        }
    }

    private static var pattern: NSRegularExpression {
        try! NSRegularExpression(pattern:
            #"(?<![\w&])#(?:[0-9a-fA-F]{8}|[0-9a-fA-F]{6}|[0-9a-fA-F]{3,4})(?![\w-])|\b(?:rgba?|hsla?|oklch)\([^()\n]*\)"#)
    }

    public static func find(in text: String) -> [ColorLiteral] {
        let string = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: string.length)).compactMap { match in
            parse(string.substring(with: match.range)).map { ColorLiteral(range: match.range, color: $0.color, format: $0.format) }
        }
    }

    public static func parse(_ text: String) -> (color: RGBA, format: Format)? {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        if text.hasPrefix("#") {
            var digits = String(text.dropFirst())
            if digits.count == 3 || digits.count == 4 { digits = digits.map { "\($0)\($0)" }.joined() }
            guard digits.count == 6 || digits.count == 8, let value = UInt64(digits, radix: 16) else { return nil }
            let shift = digits.count == 8 ? 8 : 0
            return (RGBA(red: Double((value >> (16 + shift)) & 255) / 255, green: Double((value >> (8 + shift)) & 255) / 255,
                         blue: Double((value >> shift) & 255) / 255, alpha: shift == 8 ? Double(value & 255) / 255 : 1), .hex)
        }
        guard let open = text.firstIndex(of: "("), text.hasSuffix(")") else { return nil }
        let name = text[..<open]
        let parts = text[text.index(after: open)...].dropLast().split(whereSeparator: { " ,/".contains($0) }).map(String.init)
        guard parts.count == 3 || parts.count == 4 else { return nil }
        /// A number, or a percentage of `full`.
        func number(_ text: String, full: Double) -> Double? {
            text.hasSuffix("%") ? Double(text.dropLast()).map { $0 / 100 * full } : Double(text.hasSuffix("deg") ? String(text.dropLast(3)) : text)
        }
        let alpha = parts.count == 4 ? number(parts[3], full: 1) : 1
        guard let alpha else { return nil }
        if name.hasPrefix("rgb") {
            guard let r = number(parts[0], full: 255), let g = number(parts[1], full: 255), let b = number(parts[2], full: 255) else { return nil }
            return (RGBA(red: clamp(r / 255), green: clamp(g / 255), blue: clamp(b / 255), alpha: clamp(alpha)), .rgb)
        }
        if name.hasPrefix("hsl") {
            guard let h = number(parts[0], full: 360), let s = number(parts[1], full: 1), let l = number(parts[2], full: 1) else { return nil }
            let brightness = l + clamp(s) * min(l, 1 - l)
            let saturation = brightness == 0 ? 0 : 2 * (1 - l / brightness)
            return (RGBA(hue: h / 360, saturation: clamp(saturation), brightness: clamp(brightness), alpha: clamp(alpha)), .hsl)
        }
        guard name == "oklch", let l = number(parts[0], full: 1), let c = number(parts[1], full: 0.4), let h = number(parts[2], full: 360)
        else { return nil }
        let a = c * cos(h * .pi / 180), b = c * sin(h * .pi / 180)
        let x = pow(l + 0.3963377774 * a + 0.2158037573 * b, 3)
        let y = pow(l - 0.1055613458 * a - 0.0638541728 * b, 3)
        let z = pow(l - 0.0894841775 * a - 1.2914855480 * b, 3)
        return (RGBA(red: clamp(gamma(4.0767416621 * x - 3.3077115913 * y + 0.2309699292 * z)),
                     green: clamp(gamma(-1.2684380046 * x + 2.6097574011 * y - 0.3413193965 * z)),
                     blue: clamp(gamma(-0.0041960863 * x - 0.7034186147 * y + 1.7076147010 * z)), alpha: clamp(alpha)), .oklch)
    }

    /// The color as text in one of the formats.
    public static func write(_ color: RGBA, as format: Format) -> String {
        func byte(_ value: Double) -> Int { Int((clamp(value) * 255).rounded()) }
        func short(_ value: Double, _ places: Int) -> String {
            var text = String(format: "%.\(places)f", value)
            while text.contains("."), text.hasSuffix("0") || text.hasSuffix(".") { text.removeLast() }
            return text == "-0" ? "0" : text
        }
        let alpha = color.alpha < 0.999 ? short(color.alpha, 2) : nil
        switch format {
        case .hex:
            let base = String(format: "#%02x%02x%02x", byte(color.red), byte(color.green), byte(color.blue))
            return alpha == nil ? base : base + String(format: "%02x", byte(color.alpha))
        case .rgb:
            let values = "\(byte(color.red)) \(byte(color.green)) \(byte(color.blue))"
            return alpha.map { "rgb(\(values) / \($0))" } ?? "rgb(\(values))"
        case .hsl:
            let (hue, saturation, brightness) = color.hsb
            let l = brightness * (1 - saturation / 2)
            let s = l == 0 || l == 1 ? 0 : (brightness - l) / min(l, 1 - l)
            let values = "\(short(hue * 360, 0)) \(short(s * 100, 0))% \(short(l * 100, 0))%"
            return alpha.map { "hsl(\(values) / \($0))" } ?? "hsl(\(values))"
        case .oklch:
            let r = linear(color.red), g = linear(color.green), b = linear(color.blue)
            let x = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
            let y = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
            let z = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
            let l = 0.2104542553 * x + 0.7936177850 * y - 0.0040720468 * z
            let a = 1.9779984951 * x - 2.4285922050 * y + 0.4505937099 * z
            let bb = 0.0259040371 * x + 0.7827717662 * y - 0.8086757660 * z
            let c = (a * a + bb * bb).squareRoot()
            var h = atan2(bb, a) * 180 / .pi
            if h < 0 { h += 360 }
            let values = "\(short(l, 3)) \(short(c, 3)) \(short(c < 0.0005 ? 0 : h, 1))"
            return alpha.map { "oklch(\(values) / \($0))" } ?? "oklch(\(values))"
        }
    }

    private static func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }
    private static func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    private static func gamma(_ v: Double) -> Double { v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055 }
}
