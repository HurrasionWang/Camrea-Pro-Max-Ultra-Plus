@preconcurrency import AVFoundation
import SwiftUI
import UIKit

struct CameraPreview: UIViewRepresentable {
    let engine: CameraEngine
    let device: AVCaptureDevice?
    let zoom: Double
    let enabled: Bool
    let focus: (CGPoint, Bool) -> Void
    let setZoom: (Double) -> Void

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = engine.session
        updateUIView(view, context: context)
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        view.focus = focus
        view.setZoom = setZoom
        view.rotationChanged = { angle, deviceID in engine.updateCaptureRotation(angle, deviceID: deviceID) }
        view.currentZoom = zoom
        view.isUserInteractionEnabled = enabled
        view.use(device: device)
    }

    static func dismantleUIView(_ view: PreviewView, coordinator: ()) { view.disconnect() }
}

@MainActor
final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var focus: ((CGPoint, Bool) -> Void)?
    var setZoom: ((Double) -> Void)?
    var rotationChanged: ((CGFloat, String) -> Void)?
    var currentZoom: Double = 1
    private var pinchStart: Double = 1
    private var deviceID: String?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var previewObservation: NSKeyValueObservation?
    private var captureObservation: NSKeyValueObservation?
    private let focusBox = UIView()
    private var focusHide: DispatchWorkItem?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        previewLayer.videoGravity = .resizeAspectFill
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.minimumPressDuration = 0.65
        tap.require(toFail: hold)
        addGestureRecognizer(tap)
        addGestureRecognizer(hold)
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:))))
        focusBox.layer.borderColor = UIColor(red: 0.83, green: 0.97, blue: 0.51, alpha: 1).cgColor
        focusBox.layer.borderWidth = 1.5
        focusBox.layer.cornerRadius = 10
        focusBox.frame.size = CGSize(width: 66, height: 66)
        focusBox.alpha = 0
        focusBox.isUserInteractionEnabled = false
        addSubview(focusBox)
        isAccessibilityElement = true
        accessibilityLabel = "相机取景器"
        accessibilityHint = "轻点对焦，长按锁定对焦与自动曝光，双指缩放。"
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func use(device: AVCaptureDevice?) {
        guard let device, device.uniqueID != deviceID else { return }
        deviceID = device.uniqueID
        previewObservation = nil
        captureObservation = nil
        focusBox.alpha = 0
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        rotationCoordinator = coordinator
        let id = device.uniqueID
        previewObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            Task { @MainActor [weak self] in
                guard let self, self.deviceID == id, let connection = self.previewLayer.connection else { return }
                if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = device.position == .front
                }
            }
        }
        captureObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.initial, .new]) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            Task { @MainActor [weak self] in self?.rotationChanged?(angle, id) }
        }
    }

    func disconnect() {
        focusHide?.cancel()
        previewObservation = nil
        captureObservation = nil
        rotationCoordinator = nil
        previewLayer.session = nil
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) { handleFocus(gesture.location(in: self), locked: false) }
    @objc private func held(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began { handleFocus(gesture.location(in: self), locked: true) }
    }
    private func handleFocus(_ point: CGPoint, locked: Bool) {
        focus?(previewLayer.captureDevicePointConverted(fromLayerPoint: point), locked)
        focusHide?.cancel()
        focusBox.center = point
        focusBox.transform = CGAffineTransform(scaleX: 1.25, y: 1.25)
        focusBox.alpha = 1
        UIView.animate(withDuration: 0.2) { self.focusBox.transform = .identity }
        let work = DispatchWorkItem { [weak self] in
            UIView.animate(withDuration: 0.25) { self?.focusBox.alpha = 0 }
        }
        focusHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (locked ? 2.5 : 1), execute: work)
    }
    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .began { pinchStart = currentZoom }
        if gesture.state == .began || gesture.state == .changed { setZoom?(pinchStart * Double(gesture.scale)) }
    }
}
