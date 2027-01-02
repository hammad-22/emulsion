import EmulsionKit
import EmulsionUI
import SwiftUI

struct CameraExposureControls<Content: View, CaptureControls: View, RailZoom: View>: View {
    let model: CameraModel
    @Binding var activeControl: ExposureControl?
    let isWide: Bool
    let usesVerticalControls: Bool
    let usesCompactVerticalRuler: Bool
    @ViewBuilder let content: Content
    @ViewBuilder let captureControls: CaptureControls
    @ViewBuilder let railZoom: RailZoom
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @GestureState private var dragTranslation: CGFloat?
    @State private var scrubStart: ScrubStart?
    @State private var scrubIndex: Int?
    @State private var meteredISO: Double?

    private var drag: ExposureDrag? {
        guard let scrubStart, let scrubIndex, let dragTranslation else { return nil }
        return scrubbedStop(scrubStart.control, from: scrubIndex, translation: dragTranslation, count: scrubStart.stops.count)
    }

    private var dialedExposure: CameraExposure.Change? {
        guard let drag, let stops = scrubStart?.stops,
            drag.index != appliedStop(drag.control, stops: stops, startedAt: drag.startIndex)
        else { return nil }
        return drag.control.change(to: stops[drag.index])
    }

    /// A hardware press during the drag may already have applied a stop. Auto keeps the metered stop the drag started from.
    private func appliedStop(_ control: ExposureControl, stops: [Double], startedAt start: Int) -> Int {
        guard let exposure = model.capabilities?.exposure, exposure.isManual else { return start }
        return control.nearestStopIndex(to: control.value(in: exposure), stops: stops) ?? start
    }

    private let minimumRailWidth: CGFloat = 216
    private let accessibleCaptureHeight: CGFloat = 104
    private let verticalRulerWidth: CGFloat = 132
    private let verticalActionWidth: CGFloat = 156
    private var rulerAxis: Axis { usesVerticalControls || usesCompactVerticalRuler ? .vertical : .horizontal }
    private var stopSpacing: CGFloat { usesCompactVerticalRuler ? ExposureScale.compactStopSpacing : ExposureScale.stopSpacing }
    private let maximumWidth: CGFloat = 360
    private var showsAutoISO: Bool { activeControl == .iso && model.capabilities?.exposure?.isManual == false && model.status == .running }

    var body: some View {
        VStack(spacing: isWide ? FilmLabLayout.compact : 0) {
            if !isHeaderBesideRail { viewfinderHeader }
            if isWide {
                GeometryReader { geometry in
                    // Partly open and turned to portrait, an iPhone Duo stands like a laptop: picture above, controls below.
                    let fold = usesVerticalControls ? geometry.activeFold(along: .horizontal) : nil
                    let layout =
                        fold.map { AnyLayout(VStackLayout(spacing: $0.height)) } ?? AnyLayout(HStackLayout(spacing: FilmLabLayout.inset))
                    let rail = cameraRail(isBelowFold: fold != nil)
                    layout {
                        VStack(spacing: FilmLabLayout.compact) {
                            if isHeaderBesideRail { viewfinderHeader }
                            content
                        }
                        .frame(height: fold?.minY)
                        ViewThatFits(in: .vertical) {
                            rail
                            ScrollView { rail }.scrollIndicators(.hidden)
                        }
                        .frame(minWidth: minimumRailWidth)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.vertical, FilmLabLayout.inset)
                        .padding(.trailing, FilmLabLayout.inset)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                content
                captureSlot()
                    .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? accessibleCaptureHeight : ShutterButton.diameter)
                    .padding(.horizontal, FilmLabLayout.inset)
            }
        }
        .modifier(CameraISOMeter(model: model, isVisible: showsAutoISO, iso: $meteredISO))
        .onChange(of: model.status) { _, _ in setActiveControl(nil) }
        .onChange(of: model.capabilities?.lens) { _, _ in setActiveControl(nil) }
        .onChange(of: model.capabilities?.camera) { _, _ in setActiveControl(nil) }
        .onChange(of: model.focusPoint) { _, point in
            if point != nil { setActiveControl(nil) }
        }
        .onChange(of: dragTranslation == nil) { _, ended in
            if ended { resetScrub() }
        }
        .onChange(of: drag?.index) { model.dialedExposure = dialedExposure }
        .sensoryFeedback(.selection, trigger: drag?.index) { previous, next in
            guard let next, let drag else { return false }
            return next != (previous ?? drag.startIndex)
        }
    }

    private func cameraRail(isBelowFold: Bool) -> some View {
        VStack(spacing: FilmLabLayout.gap) {
            HStack {
                CaptureFormatBar(model: model)
                CameraDirectionControls(model: model)
            }
            Spacer(minLength: 0)
            if usesVerticalControls {
                HStack(spacing: FilmLabLayout.compact) {
                    VStack(spacing: FilmLabLayout.gap) {
                        header
                        railZoom
                    }
                    captureSlot(rulerLength: isBelowFold ? ExposureScale.shortRulerLength : ExposureScale.fullRulerLength)
                        .frame(width: verticalActionWidth)
                }
            } else {
                railZoom
                captureSlot()
            }
            if activeControl != nil { Spacer(minLength: 0) }
        }
    }

    @ViewBuilder private func captureSlot(rulerLength: CGFloat = ExposureScale.fullRulerLength) -> some View {
        if let exposure = model.capabilities?.exposure, let activeControl, model.status == .running {
            adjustment(activeControl, exposure: exposure, rulerLength: rulerLength)
                .frame(width: isWide && !usesVerticalControls ? minimumRailWidth : nil)
                .id(activeControl)
                .transition(.opacity)
        } else {
            captureControls.transition(.opacity)
        }
    }

    /// A phone in landscape is too short for a header above its side rail.
    private var isHeaderBesideRail: Bool { isWide && !usesVerticalControls }

    @ViewBuilder private var viewfinderHeader: some View {
        if !usesVerticalControls { header }
        if model.pressure >= .critical { CoolingNote() }
    }

    @ViewBuilder private var header: some View {
        if !isWide {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    stackedHeader
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: FilmLabLayout.compact) {
                            CaptureFormatBar(model: model)
                            if let exposure = model.capabilities?.exposure { readouts(exposure) }
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        stackedHeader
                    }
                }
            }
            .padding(.horizontal, FilmLabLayout.compact)
        } else if let exposure = model.capabilities?.exposure {
            readouts(exposure)
        }
    }

    private var stackedHeader: some View {
        VStack(spacing: FilmLabLayout.hairline) {
            CaptureFormatBar(model: model)
            if let exposure = model.capabilities?.exposure { readouts(exposure) }
        }
    }

    private func readouts(_ exposure: CameraExposure) -> some View {
        let layout =
            usesVerticalControls
            ? AnyLayout(VStackLayout(spacing: FilmLabLayout.compact))
            : AnyLayout(HStackLayout(spacing: FilmLabLayout.compact))
        return layout {
            ForEach(ExposureControl.allCases) { control in
                controlView(control, exposure: exposure)
            }
        }
        .dynamicTypeSize(...FilmLabLayout.largestCameraTextSize)
    }

    @ViewBuilder private func adjustment(_ control: ExposureControl, exposure: CameraExposure, rulerLength: CGFloat) -> some View {
        let stops = control.stops(in: exposure)
        let automaticISO = control == .iso && !exposure.isManual ? meteredISO ?? Double(exposure.iso) : nil
        let currentValue = automaticISO ?? control.value(in: exposure)
        if let currentIndex = control.nearestStopIndex(to: currentValue, stops: stops) {
            let preview = drag?.control == control ? drag : nil
            ExposureScale(
                control: control, axis: rulerAxis, isCompactVertical: usesCompactVerticalRuler, verticalRulerLength: rulerLength,
                stops: stops,
                index: preview?.index ?? currentIndex,
                tickOffset: preview?.tickOffset ?? 0, isAutomatic: !exposure.isManual && preview == nil,
                automaticValue: automaticISO
            ) {
                apply(control.change(to: $0))
            }
            .gesture(scrub(control, stops: stops, axis: rulerAxis))
            .padding(.horizontal, usesVerticalControls ? FilmLabLayout.compact : FilmLabLayout.minimumControlHeight + FilmLabLayout.compact)
            .padding(.vertical, FilmLabLayout.compact)
            .padding(.bottom, usesVerticalControls ? FilmLabLayout.minimumControlHeight : 0)
            .overlay(alignment: usesVerticalControls ? .bottom : .trailing) { autoButton(isManual: exposure.isManual) }
            .frame(maxWidth: usesVerticalControls ? verticalRulerWidth : maximumWidth)
            .glassEffect(.regular, in: .rect(cornerRadius: FilmLabLayout.panelCorner))
            .dynamicTypeSize(...FilmLabLayout.largestCameraTextSize)
            .disabled(!model.acceptsInput)
            .accessibilityAction(.escape) { setActiveControl(nil) }
        }
    }

    private func autoButton(isManual: Bool) -> some View {
        Button {
            apply(.automatic)
        } label: {
            Text("Auto")
                .font(.caption.weight(.semibold))
                .foregroundStyle(isManual ? Color.primary : Color.yellow)
                .frame(minWidth: FilmLabLayout.minimumControlHeight, minHeight: FilmLabLayout.minimumControlHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Auto Exposure")
        .accessibilityAddTraits(isManual ? [] : .isSelected)
        .padding(.trailing, usesVerticalControls ? 0 : FilmLabLayout.compact)
    }

    @ViewBuilder private func controlView(_ control: ExposureControl, exposure: CameraExposure) -> some View {
        let stops = control.stops(in: exposure)
        if !stops.isEmpty {
            let value =
                if let drag, drag.control == control, stops.indices.contains(drag.index) {
                    Text(control.formatted(stops[drag.index]))
                } else {
                    control.readout(in: exposure)
                }
            Button {
                setActiveControl(activeControl == control ? nil : control)
            } label: {
                ExposureReadout(control: control, value: value, hasFixedWidth: usesVerticalControls)
                    .foregroundStyle(activeControl == control ? Color.yellow : Color.primary)
            }
            .buttonStyle(.plain)
            .disabled(!model.acceptsInput)
            .accessibilityLabel(control.title)
            .accessibilityValue(value)
            .accessibilityAddTraits(activeControl == control ? .isSelected : [])
            .accessibilityShowsLargeContentViewer()
            .highPriorityGesture(scrub(control, stops: stops, axis: rulerAxis))
        } else {
            let value = control.readout(in: exposure)
            ExposureReadout(control: control, value: value, hasFixedWidth: usesVerticalControls)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(control.title)
                .accessibilityValue(value)
                .accessibilityAddTraits(.isStaticText)
        }
    }

    private func scrub(_ control: ExposureControl, stops: [Double], axis: Axis) -> some Gesture {
        let direction: CGFloat = axis == .horizontal && layoutDirection == .rightToLeft ? -1 : 1
        // Opening the ruler can move the readout being dragged, so vertical drags are measured on the screen.
        return DragGesture(coordinateSpace: axis == .vertical ? .global : .local)
            .updating($dragTranslation) { value, translation, _ in
                guard model.acceptsInput, let distance = axis.cameraDragDistance(value.translation) else { return }
                translation = distance * direction
            }
            .onChanged { value in
                guard model.acceptsInput, axis.cameraDragDistance(value.translation) != nil,
                    scrubStart == nil
                else { return }
                setActiveControl(control)
                let id = UUID()
                let read = Task<Int?, Never> {
                    let exposure = await model.readExposure()
                    guard !Task.isCancelled, let exposure, control.stops(in: exposure) == stops else { return nil }
                    let index = control.nearestStopIndex(to: control.value(in: exposure), stops: stops)
                    if scrubStart?.id == id { scrubIndex = index }
                    return index
                }
                scrubStart = ScrubStart(id: id, control: control, stops: stops, read: read)
            }
            .onEnded { value in
                guard model.acceptsInput, let distance = axis.cameraDragDistance(value.translation),
                    let start = scrubStart, start.control == control, activeControl == control
                else { return }
                scrubStart = nil
                scrubIndex = nil
                let capabilities = model.capabilities
                Task {
                    guard let index = await start.read.value, model.capabilities == capabilities, activeControl == control else { return }
                    let next = scrubbedStop(control, from: index, translation: distance * direction, count: start.stops.count).index
                    guard next != appliedStop(control, stops: start.stops, startedAt: index) else { return }
                    await model.changeExposure(control.change(to: start.stops[next]))
                }
            }
    }

    private func resetScrub() {
        scrubStart?.read.cancel()
        scrubStart = nil
        scrubIndex = nil
    }

    private func scrubbedStop(_ control: ExposureControl, from index: Int, translation: CGFloat, count: Int) -> ExposureDrag {
        let direction: CGFloat = rulerAxis == .horizontal && layoutDirection == .rightToLeft ? -1 : 1
        let position = min(max(CGFloat(index) - translation / stopSpacing, 0), CGFloat(count - 1))
        let nearest = Int(position.rounded())
        let offset = (CGFloat(nearest) - position) * stopSpacing * direction
        return ExposureDrag(control: control, startIndex: index, index: nearest, tickOffset: offset)
    }

    private func apply(_ change: CameraExposure.Change) {
        Task { await model.changeExposure(change) }
    }

    private func setActiveControl(_ control: ExposureControl?) {
        guard activeControl != control else { return }
        withAnimation(FilmLabLayout.cameraControlFade) { activeControl = control }
    }

    private struct ScrubStart {
        let id: UUID
        let control: ExposureControl
        let stops: [Double]
        let read: Task<Int?, Never>
    }

    private struct ExposureDrag {
        let control: ExposureControl
        let startIndex: Int
        let index: Int
        let tickOffset: CGFloat
    }
}

private struct ExposureReadout: View {
    let control: ExposureControl
    let value: Text
    /// Beside the viewfinder, a readout as wide as its value would resize the image and the recipes during a drag.
    let hasFixedWidth: Bool

    /// About the width of "1/8000".
    @ScaledMetric(relativeTo: .subheadline) private var longestValueWidth = 52.0
    private static let minimumWidth = 68.0

    var body: some View {
        let width = max(Self.minimumWidth, longestValueWidth)
        VStack(spacing: FilmLabLayout.hairline) {
            value.font(.subheadline.weight(.semibold)).monospacedDigit()
            Text(control.shortTitle)
                .font(.caption2.weight(.medium))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(
            minWidth: hasFixedWidth ? width : Self.minimumWidth, maxWidth: hasFixedWidth ? width : nil,
            minHeight: FilmLabLayout.minimumControlHeight
        )
        .contentShape(.rect)
    }
}
