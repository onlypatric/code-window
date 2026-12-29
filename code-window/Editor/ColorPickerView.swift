import AppKit
import SwiftUI
import Syntax

/// A color picker for code: type or drag, in the format the file uses.
struct ColorPickerView: View {
    let others: [ColorLiteral.RGBA]
    let change: (ColorLiteral.RGBA, ColorLiteral.Format) -> Void

    // Kept as hue and friends, so the hue survives gray and black.
    @State private var hue: Double
    @State private var saturation: Double
    @State private var brightness: Double
    @State private var alpha: Double
    @State private var format: ColorLiteral.Format
    @State private var text = ""
    @State private var sampler = NSColorSampler()
    @FocusState private var isTyping: Bool

    init(color: ColorLiteral.RGBA, format: ColorLiteral.Format, others: [ColorLiteral.RGBA],
         change: @escaping (ColorLiteral.RGBA, ColorLiteral.Format) -> Void) {
        let hsb = color.hsb
        _hue = State(initialValue: hsb.hue)
        _saturation = State(initialValue: hsb.saturation)
        _brightness = State(initialValue: hsb.brightness)
        _alpha = State(initialValue: color.alpha)
        _format = State(initialValue: format)
        self.others = others
        self.change = change
    }

    private var color: ColorLiteral.RGBA { .init(hue: hue, saturation: saturation, brightness: brightness, alpha: alpha) }

    var body: some View {
        VStack(spacing: 10) {
            square
            slider(value: $hue, colors: (0...6).map { Color(hue: Double($0) / 6, saturation: 1, brightness: 1) }, label: "Hue")
            slider(value: $alpha, colors: [Color(color).opacity(0), Color(.init(hue: hue, saturation: saturation, brightness: brightness))], label: "Opacity")
            HStack(spacing: 6) {
                TextField("Color", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .focused($isTyping)
                    // Any format can be typed or pasted.
                    .onChange(of: text) { if isTyping, let typed = ColorLiteral.parse(text) { take(typed.color) } }
                Button("Pick from Screen", systemImage: "eyedropper") {
                    sampler.show { picked in
                        guard let picked = picked?.usingColorSpace(.sRGB) else { return }
                        take(.init(red: picked.redComponent, green: picked.greenComponent, blue: picked.blueComponent, alpha: alpha))
                        update()
                    }
                }
                .labelStyle(.iconOnly)
            }
            Picker("Format", selection: $format) {
                ForEach(ColorLiteral.Format.allCases, id: \.self) { Text(verbatim: $0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if !others.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(22), spacing: 5), count: 8), spacing: 5) {
                    ForEach(others, id: \.self) { other in
                        Button { take(other); update() } label: {
                            RoundedRectangle(cornerRadius: 5).fill(Color(other))
                                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.separator) }
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .help(ColorLiteral.write(other, as: format))
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 236)
        .onAppear { text = ColorLiteral.write(color, as: format) }
        .onChange(of: color) { update() }
        .onChange(of: format) { update() }
    }

    private func take(_ new: ColorLiteral.RGBA) {
        let hsb = new.hsb
        if hsb.saturation > 0 { hue = hsb.hue }
        saturation = hsb.saturation
        brightness = hsb.brightness
        alpha = new.alpha
    }

    private func update() {
        if !isTyping { text = ColorLiteral.write(color, as: format) }
        change(color, format)
    }

    private var square: some View {
        GeometryReader { space in
            ZStack {
                LinearGradient(colors: [.white, Color(hue: hue, saturation: 1, brightness: 1)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                Circle().strokeBorder(.white, lineWidth: 2)
                    .shadow(radius: 1)
                    .frame(width: 12, height: 12)
                    .position(x: saturation * space.size.width, y: (1 - brightness) * space.size.height)
            }
            .clipShape(.rect(cornerRadius: 7))
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                isTyping = false
                saturation = min(max(drag.location.x / space.size.width, 0), 1)
                brightness = 1 - min(max(drag.location.y / space.size.height, 0), 1)
            })
        }
        .frame(height: 140)
        .accessibilityLabel("Saturation and brightness")
    }

    private func slider(value: Binding<Double>, colors: [Color], label: LocalizedStringKey) -> some View {
        GeometryReader { space in
            ZStack {
                LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
                    .clipShape(.capsule)
                Circle().strokeBorder(.white, lineWidth: 2)
                    .shadow(radius: 1)
                    .frame(width: 14, height: 14)
                    .position(x: 7 + value.wrappedValue * (space.size.width - 14), y: space.size.height / 2)
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                isTyping = false
                value.wrappedValue = min(max((drag.location.x - 7) / (space.size.width - 14), 0), 1)
            })
        }
        .frame(height: 14)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(Text(value.wrappedValue, format: .percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { value.wrappedValue = min(max(value.wrappedValue + ($0 == .increment ? 0.05 : -0.05), 0), 1) }
    }
}
