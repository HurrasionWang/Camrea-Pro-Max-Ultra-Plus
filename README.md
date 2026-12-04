# Camrea Pro Max Ultra Plus

**开发者：Hurrasion Wang**

为 **iPhone / iOS 26.0 及以上**制作的原生相机首版，方向为「日常拍照 + 专业调节」。使用 SwiftUI、AVFoundation 和 PhotoKit，无第三方运行时依赖。

**交付的是完整 Xcode 源码工程，尚未经过 Xcode 编译和真机验证，也不是已签名、可直接安装的 IPA。** 当前制作环境为 Linux，没有苹果 SDK。

## 首版已实现的功能

| 功能 | 实现范围 |
| --- | --- |
| 原生拍照 | 根据设备能力选择 HEIF 或 JPEG，保留原始照片文件 |
| 视频录制 | 优先 30 fps；1080p / 4K 偏好；界面显示实际规格 |
| 镜头 | 前后切换；动态发现超广角、主摄、长焦，不虚构不存在的镜头 |
| 缩放与对焦 | 双指数字变焦；轻点对焦；长按锁定对焦及自动曝光 |
| 专业曝光 | ISO、快门时间、曝光补偿；ISO 与快门进入手动后一起锁定 |
| 白平衡 | 自动或 2500–9000 K，转换并限制为硬件允许的增益 |
| 拍摄辅助 | 闪光灯、3 / 10 秒定时、九宫格、前置镜像保存选项 |
| 防抖 | 在支持的录像配置下启用系统标准视频防抖 |
| 作品 | 查看本 App 拍摄的照片、播放视频、保存、分享、删除 App 内副本 |
| 保存容错 | 先写入 App 文档目录，再申请添加到系统照片；拒绝相册权限仍保留作品 |
| 界面 | 中文、深色主题、浅绿色点缀，iOS 26 Liquid Glass 控件 |

照片优先选择当前格式支持的、不超过约 24 MP 的尺寸；无合适尺寸时使用该格式最小支持尺寸。4K、手动曝光、闪光灯、防抖及慢快门上限均受具体手机、镜头和格式限制。变焦倍数相对于当前选中镜头计算，属于数字变焦。

## 你只有 iPhone / iPad 时

可以先下载并解压工程，查看设计预览和说明，源码可以继续在后续对话中修改。**在「文件」App 点开 `.xcodeproj` 或源码不能安装原生 App。**

安装路径有两种：

1. 能使用 Mac 时，在 Xcode 中编译、选择自己的签名账户并连接 iPhone 测试，具体步骤见下。
2. 暂时没有 Mac 时，后续可以使用远程 Mac 或云端 macOS 构建环境，再配置开发者签名与分发。若采用 TestFlight，还需要 Apple Developer Program、App Store Connect 及上传构建；本工程未配置这些账户和证书。

工程附带 GitHub Actions 的 macOS 构建与测试流程，以及可手动运行的签名 IPA 构建流程。签名构建要求私有仓库、匹配的 Apple 签名证书和包含目标 iPhone 的描述文件。见 [GitHub Actions 打包说明](GITHUB-IPA.md)。

## 有 Mac 后：第一次装到 iPhone

1. 在 Mac 安装包含 **iOS 26 或更高 SDK** 的 Xcode；具体 macOS 要求以该版 Xcode 为准。
2. 解压整个文件夹，双击 **`LumaCamera.xcodeproj`**。无需安装 CocoaPods、XcodeGen 或第三方依赖。
3. 在 Xcode → Settings → Accounts 中添加你的 Apple 账户。
4. 左边点击蓝色工程图标，选择 **TARGETS → LumaCamera → Signing & Capabilities**。
5. 勾选 **Automatically manage signing**；Team 选你自己的账户。将 Bundle Identifier 从 `com.example.LumaCamera` 改为你自己的唯一标识，例如 `com.yourname.LumaCamera`。测试 target 也选择对应 Team。
6. 用数据线连接 iPhone，在手机确认信任，按 Xcode 提示完成设备准备；若要求开发者模式，在手机的「设置 → 隐私与安全性 → 开发者模式」中启用。
7. Xcode 顶部运行目标选这部 iPhone，点击 ▶︎。若首次构建报错，把完整错误文字发来继续处理。
8. 首次启动允许相机权限。进入视频时再决定是否允许麦克风；首次保存到系统照片时再决定是否允许添加照片。

模拟器仅适合检查界面、编译和执行单元测试，真实拍照、音频、镜头和防抖必须使用真机。

## 使用方法

- 中间快门拍照；切换「视频」后，点一次开始、再点一次结束录制。
- 取景器轻点对焦，长按锁定；双指缩放。镜头选择按钮只显示本机实际拥有的摄像头。
- 点 **PRO** 展开专业参数，再点 EV、ISO、快门或 WB。调整 ISO 或快门会同时锁定这两个参数；点「自动」一起恢复自动曝光。
- 手动曝光时 EV 不参与调节。点击对焦不会退出手动曝光。
- 调整 WB 后锁定色温；点「自动」恢复自动白平衡。
- 切换模式或镜头会恢复自动曝光、对焦、白平衡并重置数字变焦。
- 左下角进入「作品」，可保存到系统照片或通过系统分享导出原文件。
- 本地原文件保存在「文件 → 我的 iPhone → Camrea Pro Max Ultra Plus → Captures」。卸载 App 会删除 App 内尚未导出的作品。
- 删除「作品」中的文件只删除 App 内原文件，系统照片中已保存的副本会保留。

拍摄界面锁定竖屏，保存媒体的方向由设备旋转协调器处理。录像方向在开始录制时固定。切到后台时停止录像并尽力完成保存，返回后恢复取景。长曝光会增加运动模糊，不能当作手持防抖功能；本首版不包含多帧夜景或堆栈长曝光。

## 验证与继续开发

本地静态检查结果见 **VALIDATION.md**；真机验收步骤见 **DEVICE_TEST_CHECKLIST.md**。

在已安装合适 Xcode 的 Mac 上：

```bash
bash scripts/build.sh build   # 构建模拟器版本
bash scripts/build.sh test    # 执行 XCTest
bash scripts/build.sh device  # 验证未签名真机版本编译
```

`device` 输出为未签名 `.app`，不能直接安装。运行测试需要本机安装 iOS 26 及以上的 iPhone 模拟器运行时。测试结果按时间戳保存在 `build/Tests-*.xcresult`。

新增 Swift 文件后可运行 `python3 scripts/generate_project.py` 更新工程引用；生成器会重建工程设置，所以应先把你对签名或构建设置的修改同步进生成器，或直接通过 Xcode 管理文件。

```text
LumaCamera.xcodeproj       原生工程与共享 Scheme
LumaCamera/App             App 入口与主题色
LumaCamera/Camera          串行相机会话、照片代理、预览与旋转
LumaCamera/Models          UI 状态、设备边界、持久化与照片写入
LumaCamera/Views           相机、专业参数、设置、作品与播放器
LumaCamera/Resources       权限配置、隐私声明、图标与启动色
LumaCameraTests            曝光边界和数值转换测试
.github/workflows/ios.yml  可选的 macOS 构建与测试流程
```

源码使用 Swift 5 语言兼容模式，便于在 Xcode 26 的 Swift 编译器中编译；最低系统依然为 iOS 26.0。相机会话和硬件锁集中在专用串行队列，UI 更新在主线程，媒体写入和缩略图处理使用独立 actor。

## 后续可增加

RAW / ProRAW、胶片滤镜、手动焦距、直方图、多帧降噪、夜景堆栈、锁屏相机扩展和 Camera Control 均未包含在这个首版中。

## Apple 官方参考

- [AVCam：构建原生相机](https://developer.apple.com/documentation/avfoundation/avcam-building-a-camera-app)
- [Xcode 26 发行说明](https://developer.apple.com/documentation/xcode-release-notes/xcode-26-release-notes)
- [设备旋转协调器](https://developer.apple.com/documentation/avfoundation/avcapturedevice/rotationcoordinator)
- [Liquid Glass 自定义视图](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)
- [运行与配置真机签名](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)

设计预览为根据界面代码制作的示意图，不是真机运行截图。
