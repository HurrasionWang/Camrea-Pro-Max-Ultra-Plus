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
    static let lumaAccent = Color(red: 0.83, green: 0.97, blue: 0.51)
    static let lumaBackground = Color(red: 0.035, green: 0.045, blue: 0.045)
}
