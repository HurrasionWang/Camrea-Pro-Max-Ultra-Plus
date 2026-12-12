import CoreMotion
import Foundation

/// Motion samples stay on-device and are discarded when the photo session stops.
final class MotionMonitor: @unchecked Sendable {
    private let manager = CMMotionManager()
    private let updates = OperationQueue()
    private let lock = NSLock()
    private var window = MotionWindow()
    private var generation = 0

    init() {
        updates.maxConcurrentOperationCount = 1
        updates.qualityOfService = .userInitiated
    }

    var stability: CameraStability {
        lock.withLock { window.stability(at: ProcessInfo.processInfo.systemUptime) }
    }

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        let current = lock.withLock { generation }
        manager.deviceMotionUpdateInterval = 1.0 / 20
        manager.startDeviceMotionUpdates(to: updates) { [weak self] sample, _ in
            guard let self, let sample else { return }
            let r = sample.rotationRate
            let a = sample.userAcceleration
            let rotation = sqrt(r.x * r.x + r.y * r.y + r.z * r.z)
            let acceleration = sqrt(a.x * a.x + a.y * a.y + a.z * a.z)
            self.lock.withLock {
                guard current == self.generation else { return }
                self.window.insert(time: ProcessInfo.processInfo.systemUptime, rotation: rotation, acceleration: acceleration)
            }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        lock.withLock {
            generation += 1
            window = MotionWindow()
        }
    }

    deinit { manager.stopDeviceMotionUpdates() }
}
