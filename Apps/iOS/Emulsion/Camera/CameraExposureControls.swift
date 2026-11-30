import EmulsionKit
import EmulsionUI
import SwiftUI

struct CameraExposureControls<Content: View>: View {
    let model: CameraModel
    @Binding var activeControl: ExposureControl?
    let showsCaptureFormat: Bool
    @ViewBuilder let content: Content
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @GestureState private var dragTranslation: CGFloat?
    @State private var scrubStart: ScrubStart?
    @State private var scrubIndex: Int?

    private var drag: ExposureDrag? {
        guard let scrubStart, let scrubIndex, let dragTranslation else { return nil }
        return scrubbedStop(scrubStart.control, from: scrubIndex, translation: dragTranslation, count: scrubStart.stops.count)
    }

    private let maximumWidth: CGFloat = 360
    private let minimumReadoutWidth: CGFloat = 68

    var body: some View {
        VStack(spacing: FilmLabLayout.compact) {
            header
            if model.pressure >= .critical { CoolingNote() }
            content
            if let exposure = model.capabilities?.exposure, let activeControl, model.status == .running {
                adjustment(activeControl, exposure: exposure)
                    .id(activeControl)
                    .transition(.opacity)
            }
        }
        .onChange(of: model.status) { _, _ in setActiveControl(nil) }
        .onChange(of: model.capabilities?.lens) { _, _ in setActiveControl(nil) }
        .onChange(of: model.focusPoint) { _, point in
            if point != nil { setActiveControl(nil) }
        }
        .onChange(of: dragTranslation == nil) { _, ended in
            if ended { resetScrub() }
        }
        .sensoryFeedback(.selection, trigger: drag?.index) { previous, next in
            guard let next, let drag else { return false }
            return next != (previous ?? drag.startIndex)
        }
    }

    @ViewBuilder private var header: some View {
        if showsCaptureFormat {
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
        HStack(spacing: FilmLabLayout.compact) {
            ForEach(ExposureControl.allCases) { control in
                controlView(control, exposure: exposure)
            }
        }
        .dynamicTypeSize(...FilmLabLayout.largestCameraTextSize)
    }

    @ViewBuilder private func adjustment(_ control: ExposureControl, exposure: CameraExposure) -> some View {
        let stops = control.stops(in: exposure)
        if let currentIndex = control.nearestStopIndex(in: exposure, stops: stops) {
            let preview = drag?.control == control ? drag : nil
            ExposureScale(
                control: control, stops: stops, index: preview?.index ?? currentIndex,
                tickOffset: preview?.tickOffset ?? 0, isAutomatic: !exposure.isManual && preview == nil
            ) {
                apply(control.change(to: $0))
            }
            .gesture(scrub(control, stops: stops))
            .padding(.horizontal, FilmLabLayout.minimumControlHeight + FilmLabLayout.compact)
            .padding(.vertical, FilmLabLayout.compact)
            .overlay(alignment: .trailing) { autoButton(isManual: exposure.isManual) }
            .frame(maxWidth: maximumWidth)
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
        .padding(.trailing, FilmLabLayout.compact)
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
                readout(control, value: value)
                    .foregroundStyle(activeControl == control ? Color.yellow : Color.primary)
            }
            .buttonStyle(.plain)
            .disabled(!model.acceptsInput)
            .accessibilityLabel(control.title)
            .accessibilityValue(value)
            .accessibilityAddTraits(activeControl == control ? .isSelected : [])
            .accessibilityShowsLargeContentViewer()
            .highPriorityGesture(scrub(control, stops: stops))
        } else {
            let value = control.readout(in: exposure)
            readout(control, value: value)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(control.title)
                .accessibilityValue(value)
                .accessibilityAddTraits(.isStaticText)
        }
    }

    private func scrub(_ control: ExposureControl, stops: [Double]) -> some Gesture {
        DragGesture()
            .updating($dragTranslation) { value, translation, _ in
                guard model.acceptsInput, abs(value.translation.width) > abs(value.translation.height) else { return }
                translation = value.translation.width
            }
            .onChanged { value in
                guard model.acceptsInput, abs(value.translation.width) > abs(value.translation.height),
                    scrubStart == nil
                else { return }
                setActiveControl(control)
                let id = UUID()
                let read = Task<Int?, Never> {
                    let exposure = await model.readExposure()
                    guard !Task.isCancelled, let exposure, control.stops(in: exposure) == stops else { return nil }
                    let index = control.nearestStopIndex(in: exposure, stops: stops)
                    if scrubStart?.id == id { scrubIndex = index }
                    return index
                }
                scrubStart = ScrubStart(id: id, control: control, stops: stops, read: read)
            }
            .onEnded { value in
                guard model.acceptsInput, abs(value.translation.width) > abs(value.translation.height),
                    let start = scrubStart, start.control == control, activeControl == control
                else { return }
                scrubStart = nil
                scrubIndex = nil
                let capabilities = model.capabilities
                Task {
                    guard let index = await start.read.value, model.capabilities == capabilities, activeControl == control else { return }
                    let next = scrubbedStop(control, from: index, translation: value.translation.width, count: start.stops.count).index
                    if next != index { await model.changeExposure(control.change(to: start.stops[next])) }
                }
            }
    }

    private func resetScrub() {
        scrubStart?.read.cancel()
        scrubStart = nil
        scrubIndex = nil
    }

    private func scrubbedStop(_ control: ExposureControl, from index: Int, translation: CGFloat, count: Int) -> ExposureDrag {
        let direction: CGFloat = layoutDirection == .rightToLeft ? -1 : 1
        let position = min(max(CGFloat(index) - translation * direction / ExposureScale.stopSpacing, 0), CGFloat(count - 1))
        let nearest = Int(position.rounded())
        let offset = (CGFloat(nearest) - position) * ExposureScale.stopSpacing * direction
        return ExposureDrag(control: control, startIndex: index, index: nearest, tickOffset: offset)
    }

    private func apply(_ change: CameraExposure.Change) {
        Task { await model.changeExposure(change) }
    }

    private func setActiveControl(_ control: ExposureControl?) {
        guard activeControl != control else { return }
        withAnimation(FilmLabLayout.cameraControlFade) { activeControl = control }
    }

    private func readout(_ control: ExposureControl, value: Text) -> some View {
        VStack(spacing: FilmLabLayout.hairline) {
            value.font(.subheadline.weight(.semibold)).monospacedDigit()
            Text(control.shortTitle)
                .font(.caption2.weight(.medium))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(minWidth: minimumReadoutWidth, minHeight: FilmLabLayout.minimumControlHeight)
        .contentShape(.rect)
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
