import EmulsionCore
import EmulsionKit
import EmulsionUI
import SwiftUI

struct GradeInspector: View {
    @Bindable var session: EditSession
    @Binding var audition: Audition?
    @Binding var scopePanel: ScopeDisplay.Panel
    /// False while only the original is shown, so nothing changes out of sight.
    let isEditable: Bool
    @State private var filmLab = false

    var body: some View {
        VStack(spacing: 0) {
            ScopePanel(panel: $scopePanel).padding(16)
            Divider()
            ScrollView {
                VStack(spacing: 14) {
                    StockShelf(session: session, audition: $audition)
                    LookShelf(session: session, audition: $audition)
                    ForEach(AdjustmentGroup.available(whiteBalanceAsShot: session.asShotWhiteBalance)) { group in
                        Divider()
                        AdjustmentSection(session: session, group: group)
                        if group == .color {
                            Divider()
                            ColorMixerSection(mixer: $session.adjustments.colorMixer)
                        }
                    }
                    if session.adjustments.process == .film {
                        Divider()
                        DisclosureGroup(isExpanded: $filmLab) {
                            VStack(spacing: 10) {
                                PaperPrintToggle(adjustments: $session.adjustments).toggleStyle(.checkbox)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Picker("Backing", selection: $session.adjustments.backing) {
                                    Text("Remjet").tag(AntihalationBacking.remJet)
                                    Text("Undercoat").tag(AntihalationBacking.undercoat)
                                    Text("None").tag(AntihalationBacking.unbacked)
                                }
                                ValueRow(title: String(localized: "Rating (EV)"), value: $session.adjustments.ratingStops, range: -2...2)
                                ValueRow(
                                    title: String(localized: "Energy (EV)"), value: $session.adjustments.highlightEnergyStops,
                                    range: Adjustments.highlightEnergyRange)
                                ValueRow(
                                    title: String(localized: "Scan tone"), value: $session.adjustments.scanToning,
                                    range: Adjustments.amountRange)
                            }.padding(.top, 8)
                        } label: {
                            Label("Film Lab", systemImage: "film").font(.headline)
                        }
                    }
                }.padding(16)
            }.disabled(!isEditable)
        }.controlSize(.small).glassEffect(.regular, in: .rect(cornerRadius: 20)).padding(8)
    }
}

private struct AdjustmentSection: View {
    @Bindable var session: EditSession
    let group: AdjustmentGroup
    @State private var expanded = true

    private func track(_ control: AdjustmentControl) -> [Color] {
        if control.keyPath == \Adjustments.warmth { return [.blue, .gray, .orange] }
        if control.keyPath == \Adjustments.tint { return [.green, .gray, .pink] }
        if control.keyPath == \Adjustments.color { return [.red, .yellow, .green, .cyan, .blue, .purple, .pink] }
        if group == .light { return [.black, .gray, .white] }
        return [.gray.opacity(0.35), .gray]
    }

    private var symbol: String {
        switch group {
        case .light: "sun.max"
        case .color: "paintpalette"
        case .texture: "circle.dotted"
        case .whiteBalance: "thermometer.medium"
        }
    }

    var body: some View {
        let process = session.adjustments.process
        DisclosureGroup(isExpanded: $expanded) {
            VStack(spacing: 9) {
                ForEach(group.controls(whiteBalanceAsShot: session.asShotWhiteBalance, process: process)) { control in
                    let value = $session.adjustments[dynamicMember: control.keyPath]
                    ValueRow(
                        title: control.title(for: process), spokenTitle: control.accessibilityLabel(for: process),
                        spokenValue: group == .whiteBalance ? control.accessibilityValue(value.wrappedValue) : nil, value: value,
                        range: control.range,
                        neutral: control.neutral(in: session.adjustments),
                        display: group == .whiteBalance ? control.formatted(value.wrappedValue) : nil, colors: track(control))
                    if let label = control.shuffleAccessibilityLabel, control.canShuffle(session.adjustments) {
                        Button(label, systemImage: "shuffle") { session.adjustments = control.shuffled(session.adjustments) }
                    }
                }
            }.padding(.top, 8)
        } label: {
            Label(group.title, systemImage: symbol).font(.headline)
        }
    }
}

/// One of the three settings at a time for all eight color bands, so neighboring colors can be balanced together.
private struct ColorMixerSection: View {
    @Binding var mixer: ColorMixer
    @State private var expanded = false
    @State private var setting = Setting.hue

    private enum Setting: CaseIterable {
        case hue, saturation, luminance

        var title: LocalizedStringKey {
            switch self {
            case .hue: "Hue"
            case .saturation: "Saturation"
            case .luminance: "Luminance"
            }
        }

        var keyPath: WritableKeyPath<ColorMixer.BandSettings, Double> {
            switch self {
            case .hue: \.hue
            case .saturation: \.saturation
            case .luminance: \.luminance
            }
        }

        func track(_ band: ColorMixer.Band) -> [Color] {
            switch self {
            case .hue: [band.neighbor(-1).swatch, band.swatch, band.neighbor(1).swatch]
            case .saturation: [.gray, band.swatch]
            case .luminance: [.black, band.swatch, .white]
            }
        }
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(spacing: 9) {
                Picker("Setting", selection: $setting) {
                    ForEach(Setting.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                VStack(spacing: 9) {
                    ForEach(ColorMixer.Band.allCases, id: \.self) { band in
                        ValueRow(
                            title: band.title, value: $mixer[band][dynamicMember: setting.keyPath], range: Adjustments.balanceRange,
                            colors: setting.track(band))
                    }
                }
                // New rows per setting, so a value still being typed can't land in the setting switched to.
                .id(setting)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text(setting.title))
                Button("Reset Color Mixer") { mixer = ColorMixer() }.disabled(mixer.isNeutral)
            }.padding(.top, 8)
        } label: {
            Label("Color Mixer", systemImage: "slider.horizontal.3").font(.headline)
        }
    }
}

extension ColorMixer.Band {
    fileprivate var title: String {
        switch self {
        case .red: String(localized: "Red")
        case .orange: String(localized: "Orange")
        case .yellow: String(localized: "Yellow")
        case .green: String(localized: "Green")
        case .aqua: String(localized: "Aqua")
        case .blue: String(localized: "Blue")
        case .purple: String(localized: "Purple")
        case .magenta: String(localized: "Magenta")
        }
    }

    fileprivate var swatch: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .aqua: .cyan
        case .blue: .blue
        case .purple: .purple
        case .magenta: .pink
        }
    }

    /// The band `steps` further around the hue circle.
    fileprivate func neighbor(_ steps: Int) -> ColorMixer.Band {
        let bands = Self.allCases
        let index = (bands.firstIndex(of: self) ?? 0) + steps
        return bands[(index + bands.count) % bands.count]
    }
}

private struct ValueRow: View {
    let title: String
    var spokenTitle: String?
    var spokenValue: String?
    @Binding var value: Double
    let range: ClosedRange<Double>
    var neutral = 0.0
    var display: String?
    var colors: [Color] = [.gray.opacity(0.35), .gray]

    var body: some View {
        HStack(spacing: 8) {
            Text(title).frame(width: 76, alignment: .leading)
            GeometryReader { proxy in
                let length = max(1, proxy.size.width - 12)
                let span = range.upperBound - range.lowerBound
                let fraction = (value - range.lowerBound) / span
                ZStack(alignment: .leading) {
                    Capsule().fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)).frame(height: 4)
                    Rectangle().fill(.white.opacity(0.6)).frame(width: 1, height: 9)
                        .offset(x: 6 + length * (neutral - range.lowerBound) / span)
                    Circle().fill(value == neutral ? Color.white : .printAmber)
                        .frame(width: 12, height: 12).shadow(radius: 2).offset(x: fraction * length)
                }
                .frame(height: proxy.size.height)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { drag in
                        let position = min(1, max(0, (drag.location.x - 6) / length))
                        let target = range.lowerBound + position * span
                        value = abs(target - neutral) * length < 2 * span ? neutral : target
                    }
                )
                // Simultaneous and after the drag, which sets the value on each press.
                .simultaneousGesture(TapGesture(count: 2).onEnded { value = neutral })
            }
            .frame(height: 20)
            .accessibilityRepresentation {
                Slider(value: $value, in: range) { Text(spokenTitle ?? title) }
                    .accessibilityValue(spokenValue ?? value.formatted(.number.precision(.fractionLength(2))))
            }
            if let display {
                Text(display).monospacedDigit().frame(width: 66, alignment: .trailing)
            } else {
                TextField(
                    title,
                    value: Binding(
                        get: { value },
                        set: { newValue in
                            if newValue.isFinite { value = min(range.upperBound, max(range.lowerBound, newValue)) }
                        }), format: .number.precision(.fractionLength(2))
                )
                .multilineTextAlignment(.trailing).monospacedDigit().frame(width: 48).foregroundStyle(
                    value == neutral ? Color.secondary : .printAmber)
            }
        }
        .contextMenu { Button("Reset \(title)") { value = neutral } }
    }
}
