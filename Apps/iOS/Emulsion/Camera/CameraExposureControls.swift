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
    @GestureState private var drag: ExposureDrag?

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
            .gesture(scrub(control, stops: stops, from: currentIndex))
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
        if let currentIndex = control.nearestStopIndex(in: exposure, stops: stops) {
            let value =
                drag?.control == control ? Text(control.formatted(stops[drag?.index ?? currentIndex])) : control.readout(in: exposure)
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
            .highPriorityGesture(scrub(control, stops: stops, from: currentIndex))
        } else {
            let value = control.readout(in: exposure)
            readout(control, value: value)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(control.title)
                .accessibilityValue(value)
                .accessibilityAddTraits(.isStaticText)
        }
    }

    private func scrub(_ control: ExposureControl, stops: [Double], from index: Int) -> some Gesture {
        DragGesture()
            .updating($drag) { value, drag, _ in
                guard model.acceptsInput, abs(value.translation.width) > abs(value.translation.height) else { return }
                drag = scrubbedStop(control, from: index, translation: value.translation.width, count: stops.count)
            }
            .onChanged { value in
                if model.acceptsInput, abs(value.translation.width) > abs(value.translation.height) { setActiveControl(control) }
            }
            .onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                let next = scrubbedStop(control, from: index, translation: value.translation.width, count: stops.count).index
                if next != index { apply(control.change(to: stops[next])) }
            }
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

    private struct ExposureDrag {
        let control: ExposureControl
        let startIndex: Int
        let index: Int
        let tickOffset: CGFloat
    }
}
