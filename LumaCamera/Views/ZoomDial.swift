import SwiftUI
import UIKit

struct ZoomDial: View {
    @ObservedObject var zoom: ZoomDriver
    let scale: ZoomScale
    @State private var origin: Double?
    @State private var expanded = false
    @State private var holdTask: Task<Void, Never>?
    @State private var previousStop: Int?
    @GestureState private var touching = false

    private let pitch: CGFloat = 54
    private var width: CGFloat { pitch * CGFloat(scale.stops.count) }

    private func nearestStop(_ value: Double) -> Int {
        scale.stops.indices.min { abs(log(value / scale.stops[$0])) < abs(log(value / scale.stops[$1])) } ?? 0
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            HStack(spacing: 0) {
                ForEach(scale.stops.indices, id: \.self) { index in
                    let selected = nearestStop(zoom.value) == index
                    let number = selected ? zoom.value : scale.stops[index]
                    Text(ZoomScale.label(number) + (selected ? "×" : ""))
                        .font(.system(size: selected ? 14 : 13, weight: .semibold, design: .rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.68)
                        .foregroundStyle(selected ? Color.lumaAccent : .white)
                        .frame(width: 44, height: 40)
                        .background(selected ? .white.opacity(0.16) : .clear, in: Capsule())
                        .frame(width: pitch, height: 48)
                }
            }
            .background(.black.opacity(0.52), in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.75) }
            .opacity(expanded ? 0 : 1)
        }
        .frame(width: width, height: 48)
        .overlay(alignment: .bottom) {
            if expanded {
                ZoomArc(scale: scale, zoom: zoom.value)
                    .frame(width: 340, height: 124)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.88, anchor: .bottom)))
            }
        }
        .contentShape(Rectangle())
        .gesture(drag)
        .onChange(of: touching) { _, pressed in if !pressed { endInteraction() } }
        .onDisappear { endInteraction() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("变焦")
        .accessibilityValue(ZoomScale.label(zoom.value) + " 倍")
        .accessibilityHint("轻点倍率，或按住左右滑动连续变焦")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: zoom.select(zoom.value * 1.1)
            case .decrement: zoom.select(zoom.value / 1.1)
            @unknown default: break
            }
        }
        .accessibilityRepresentation {
            HStack {
                ForEach(scale.stops, id: \.self) { preset in
                    Button(ZoomScale.label(preset) + " 倍") { zoom.select(preset) }
                }
            }
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { change in
                if origin == nil {
                    origin = zoom.value
                    previousStop = nil
                    holdTask = Task { @MainActor in
                        do { try await Task.sleep(for: .milliseconds(190)) } catch { return }
                        if origin != nil { revealDial() }
                    }
                }
                if abs(change.translation.width) > 3 { revealDial() }
                guard expanded, let origin else { return }
                let value = scale.dragged(from: origin, translation: Double(change.translation.width))
                zoom.track(value)
                let index = nearestStop(value)
                let near = abs(log(value / scale.stops[index])) < 0.035
                if near, previousStop != index {
                    UISelectionFeedbackGenerator().selectionChanged()
                    previousStop = index
                } else if !near { previousStop = nil }
            }
            .onEnded { change in
                if !expanded, abs(change.translation.width) < 4, abs(change.translation.height) < 12 {
                    let index = max(0, min(scale.stops.count - 1, Int(change.startLocation.x / pitch)))
                    zoom.select(scale.stops[index])
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                endInteraction()
            }
    }

    private func revealDial() {
        guard !expanded else { return }
        holdTask?.cancel()
        withAnimation(.easeOut(duration: 0.13)) { expanded = true }
    }

    private func endInteraction() {
        holdTask?.cancel()
        origin = nil
        withAnimation(.easeOut(duration: 0.18)) { expanded = false }
    }
}

private struct ZoomArc: View {
    let scale: ZoomScale
    let zoom: Double

    var body: some View {
        Canvas { context, size in
            let radius = size.width * 0.555
            let center = CGPoint(x: size.width / 2, y: radius + 3)
            let circle = CGRect(x: center.x - radius, y: 3, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: circle), with: .color(.black.opacity(0.78)))
            context.stroke(Path(ellipseIn: circle), with: .color(.white.opacity(0.2)), lineWidth: 0.75)
            func point(_ angle: Double, _ inset: CGFloat) -> CGPoint {
                CGPoint(x: center.x + (radius - inset) * CGFloat(sin(angle)),
                        y: center.y - (radius - inset) * CGFloat(cos(angle)))
            }
            let perOctave = ZoomScale.pointsPerOctave / Double(radius)
            let position = log2(zoom / scale.minimum)
            let steps = Int(ceil(log2(scale.maximum / scale.minimum) * 16))
            for i in 0...max(0, steps) {
                let tick = Double(i) / 16
                let angle = (tick - position) * perOctave
                guard abs(angle) < 1.03, scale.minimum * exp2(tick) <= scale.maximum + 0.001 else { continue }
                let major = i.isMultiple(of: 4)
                var line = Path()
                line.move(to: point(angle, 6))
                line.addLine(to: point(angle, major ? 22 : 14))
                context.stroke(line, with: .color(.white.opacity(major ? 0.9 : 0.48)), lineWidth: major ? 1.4 : 0.8)
            }
            let marks = scale.stops + [4.0, 8, 16, 32, 64].filter { tick in
                tick <= scale.maximum && tick >= scale.minimum && !scale.stops.contains { abs(log2(tick / $0)) < 0.42 }
            }
            for mark in marks {
                let angle = log2(mark / zoom) * perOctave
                guard abs(angle) < 1.04 else { continue }
                let label = Text(ZoomScale.label(mark)).font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                context.draw(label, at: point(angle, 35))
            }
            var marker = Path()
            marker.move(to: point(0, 0))
            marker.addLine(to: point(0, 25))
            context.stroke(marker, with: .color(.lumaAccent), lineWidth: 3)
        }
        .overlay(alignment: .bottom) {
            Text(ZoomScale.label(zoom) + "×")
                .font(.system(size: 28, weight: .medium, design: .rounded)).monospacedDigit()
                .foregroundStyle(Color.lumaAccent).padding(.bottom, 9)
        }
        .mask(LinearGradient(stops: [.init(color: .white, location: 0.85), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
    }
}
