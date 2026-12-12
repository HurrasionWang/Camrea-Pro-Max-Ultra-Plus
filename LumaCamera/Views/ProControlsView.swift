import SwiftUI

struct ProControlsView: View {
    @ObservedObject var model: CameraModel

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(ProControl.allCases) { control in
                    Button {
                        model.selectedControl = model.selectedControl == control ? nil : control
                    } label: {
                        VStack(spacing: 5) {
                            Text(control.title).font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.45))
                            Text(value(for: control)).font(.system(size: 12, weight: .medium, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.7)
                                .foregroundStyle(model.selectedControl == control ? Color.lumaAccent : .white)
                        }
                        .frame(maxWidth: .infinity).frame(height: 49)
                        .background(model.selectedControl == control ? Color.lumaAccent.opacity(0.1) : .white.opacity(0.04), in: RoundedRectangle(cornerRadius: 13))
                    }
                    .disabled(!available(control) || model.controlsLocked || !model.isRunning)
                    .opacity(available(control) ? 1 : 0.35)
                    .accessibilityLabel("\(control.title)，\(value(for: control))")
                }
            }
            if (!model.capabilities.canUseManualExposure || !model.capabilities.canUseManualWhiteBalance),
               let main = model.capabilities.lenses.first(where: { $0.title == "主摄" }),
               main.id != model.capabilities.deviceID {
                Button("切换至主摄以使用更多手动参数") { model.selectLens(main) }
                    .font(.footnote).foregroundStyle(Color.lumaAccent)
                    .disabled(model.controlsLocked)
            }
            if let control = model.selectedControl {
                VStack(spacing: 8) {
                    HStack {
                        Text(description(for: control)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                        Spacer(minLength: 5)
                        Button("自动") { model.automaticSelectedControl() }
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.lumaAccent)
                            .frame(minWidth: 44, minHeight: 28)
                    }
                    slider(for: control)
                }
                .padding(.horizontal, 10)
                .disabled(model.controlsLocked)
            }
        }
    }

    private func available(_ control: ProControl) -> Bool {
        switch control {
        case .ev: !model.manualExposure
        case .iso, .shutter: model.capabilities.canUseManualExposure
        case .whiteBalance: model.capabilities.canUseManualWhiteBalance
        }
    }

    private func value(for control: ProControl) -> String {
        switch control {
        case .ev: return String(format: "%+.1f", model.ev)
        case .iso: return "\(Int(model.manualExposure ? model.manualISO : model.metering.iso))" + (model.manualExposure ? "" : " A")
        case .shutter: return CameraMath.shutterLabel(model.manualExposure ? model.manualShutter : model.metering.shutter) + (model.manualExposure ? "" : " A")
        case .whiteBalance: return model.manualWhiteBalance ? "\(Int(model.whiteBalance))K" : "AUTO"
        }
    }

    private func description(for control: ProControl) -> String {
        switch control {
        case .ev: "曝光补偿 · 自动曝光下可用"
        case .iso: "调节后同时锁定 ISO 和快门"
        case .shutter: "快门时间 · 上限由当前硬件决定"
        case .whiteBalance: "色温 · 左冷右暖"
        }
    }

    @ViewBuilder private func slider(for control: ProControl) -> some View {
        switch control {
        case .ev:
            Slider(value: Binding(get: { model.ev }, set: { model.setEV($0) }), in: model.capabilities.minEV...max(model.capabilities.minEV + 0.01, model.capabilities.maxEV), step: 0.1)
                .disabled(model.manualExposure).accessibilityLabel("曝光补偿")
        case .iso:
            Slider(value: Binding(get: {
                CameraMath.clamp(model.manualExposure ? model.manualISO : model.metering.iso, lower: model.capabilities.minISO, upper: model.capabilities.maxISO)
            }, set: { model.setISO($0) }), in: model.capabilities.minISO...max(model.capabilities.minISO + 1, model.capabilities.maxISO))
                .accessibilityLabel("ISO 感光度")
        case .shutter:
            Slider(value: Binding(get: {
                CameraMath.logarithmicProgress(model.manualExposure ? model.manualShutter : model.metering.shutter, minimum: model.capabilities.minShutter, maximum: model.capabilities.maxShutter)
            }, set: { model.setShutter(progress: $0) }), in: 0...1)
                .accessibilityLabel("快门时间")
        case .whiteBalance:
            Slider(value: Binding(get: { model.manualWhiteBalance ? model.whiteBalance : CameraMath.clamp(model.metering.kelvin, lower: 2500, upper: 9000) }, set: { model.setWhiteBalance($0) }), in: 2500...9000, step: 50)
                .accessibilityLabel("白平衡色温")
        }
    }
}
