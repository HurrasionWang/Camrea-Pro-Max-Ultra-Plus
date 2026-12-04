import SwiftUI

enum AppIdentity {
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Camrea Pro Max Ultra Plus"
    static let developer = Bundle.main.object(forInfoDictionaryKey: "AppDeveloper") as? String ?? "Hurrasion Wang"
}

@main
struct LumaCameraApp: App {
    @StateObject private var camera = CameraModel()

    var body: some Scene {
        WindowGroup {
            CameraView(model: camera)
                .preferredColorScheme(.dark)
                .tint(.lumaAccent)
        }
    }
}

extension Color {
    static let lumaAccent = Color(red: 0.89, green: 0.75, blue: 0.48)
    static let lumaBackground = Color(red: 0.048, green: 0.045, blue: 0.041)
}
