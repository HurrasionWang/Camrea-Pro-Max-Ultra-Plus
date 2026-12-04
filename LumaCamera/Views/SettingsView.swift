import SwiftUI
import UIKit

struct SettingsView: View {
    @ObservedObject var model: CameraModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Form {
                Section("拍摄") {
                    Toggle("九宫格参考线", isOn: $model.gridEnabled)
                    Toggle("镜像保存前置照片与视频", isOn: $model.mirrorSelfies)
                    Button("恢复自动曝光、白平衡与对焦") { model.resetControls() }
                }
                Section {
                    Picker("分辨率偏好", selection: $model.videoQuality) {
                        ForEach(VideoQuality.allCases) { quality in Text(quality.title).tag(quality) }
                    }
                    Toggle("视频防抖", isOn: $model.videoStabilization)
                    if model.mode == .video {
                        LabeledContent("当前实际规格", value: model.capabilities.formatLabel)
                        LabeledContent("音频", value: model.capabilities.hasAudio ? "有声" : "无声")
                        LabeledContent("防抖能力", value: model.capabilities.canStabilizeVideo ? "支持" : "当前配置不支持")
                    }
                } header: { Text("录像") } footer: {
                    Text("按当前镜头能力选择分辨率，优先 30 fps。视频防抖仅在硬件支持时启用，可能裁切画面。慢快门会增加运动模糊，拍照时需保持稳定。")
                }
                Section {
                    Toggle("拍摄后自动保存到系统照片", isOn: $model.autoSaveToPhotos)
                    Text("每次拍摄都会先在 App 内保存原文件。即使拒绝照片权限，也可以在作品中查看和分享。卸载 App 会删除尚未导出的作品。")
                        .font(.footnote).foregroundStyle(.secondary)
                } header: { Text("保存") }
                Section("权限") {
                    Button("打开系统权限设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    Text("相机用于拍摄；麦克风仅在切换到录像时申请；系统照片仅申请添加权限。App 不读取系统相册，不上传拍摄内容。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("关于") {
                    LabeledContent("App 名称", value: AppIdentity.name)
                    LabeledContent("开发者", value: AppIdentity.developer)
                    LabeledContent("版本", value: "0.1.0")
                    LabeledContent("系统要求", value: "iOS 26.0 及以上")
                    Text("拍摄界面保持竖屏，保存方向根据持机姿态调整。首版提供原生拍照与录像、专业曝光及白平衡调节。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .disabled(model.controlsLocked)
            .navigationTitle("相机设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .onChange(of: model.mirrorSelfies) { _, _ in model.applyPreferences() }
            .onChange(of: model.videoStabilization) { _, _ in model.applyPreferences() }
            .onChange(of: model.videoQuality) { _, _ in model.applyPreferences() }
        }
        .presentationDragIndicator(.visible)
        .alert(item: $model.alert) { alert in Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("知道了"))) }
    }
}
