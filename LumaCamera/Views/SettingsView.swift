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
                    Text("全屏取景会裁切预览边缘，保存时保留原画幅。按住倍率左右滑动可连续变焦。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Toggle("九宫格参考线", isOn: $model.gridEnabled)
                    Toggle("镜像保存前置照片与视频", isOn: $model.mirrorSelfies)
                    Button("恢复自动曝光、白平衡与对焦") { model.resetControls() }
                }
                Section {
                    Toggle("视频防抖", isOn: $model.videoStabilization)
                    if model.mode == .video {
                        LabeledContent("当前实际规格", value: model.capabilities.formatLabel)
                        LabeledContent("音频", value: model.capabilities.hasAudio ? "有声" : "无声")
                        LabeledContent("防抖能力", value: model.capabilities.canStabilizeVideo ? "支持" : "当前配置不支持")
                    }
                } header: { Text("录像") } footer: {
                    Text("轻点取景器右上角的规格按钮，可选当前镜头可用的编码、分辨率与帧率。ProRes 文件较大。")
                }
                Section {
                    Toggle("拍摄后自动保存到系统照片", isOn: $model.autoSaveToPhotos)
                    Text("每次拍摄都会先在 App 内保存原文件。即使拒绝照片权限，也可以在作品中查看和分享。卸载 App 会删除尚未导出的作品。")
                        .font(.footnote).foregroundStyle(.secondary)
                } header: { Text("保存") }
                Section("自动夜景") {
                    Text("在照片模式下保持自动曝光，关闭闪光灯，选用 JPEG 或 HEIF。出现月亮时，按快门即可。手机会根据光线和晃动自动选择时长，极暗且放稳时最长 30 秒。")
                    Text("多帧合成保留所选格式，最长边 3072 像素。RAW 与手动曝光使用单次拍摄。")
                    Text("拍照时在本机临时检测晃动，切换到录像或退出相机时停止。")
                }.font(.footnote).foregroundStyle(.secondary)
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
                    LabeledContent("版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                    LabeledContent("系统要求", value: "iOS 26.0 及以上")
                    Text("拍摄界面保持竖屏，保存方向根据持机姿态调整。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .disabled(model.controlsLocked)
            .navigationTitle("相机设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .onChange(of: model.mirrorSelfies) { _, _ in model.applyPreferences() }
            .onChange(of: model.videoStabilization) { _, _ in model.applyPreferences() }
        }
        .presentationDragIndicator(.visible)
        .alert(item: $model.alert) { alert in Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("知道了"))) }
    }
}
