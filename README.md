# Camrea Pro Max Ultra Plus

**开发者：Hurrasion Wang**

为 **iPhone / iOS 26.0 及以上**制作的原生相机，方向为「日常拍照 + 专业调节」。使用 SwiftUI、AVFoundation 和 PhotoKit，无第三方运行时依赖。

在仓库 Actions 下载未签名 IPA，可用全能签在 iPhone 上签名安装。见 [打包说明](GITHUB-IPA.md)。

## 拍摄功能

| 功能 | 实现范围 |
| --- | --- |
| 原生拍照 | JPEG、HEIF 与受支持镜头的 RAW / ProRAW（DNG），可选输出尺寸 |
| 视频录制 | 最高 4K 120 fps，可选 HEVC、H.264 及系统提供的 ProRes 422 系列编码 |
| 镜头 | 优先使用系统多摄组合自动切换，也可单独选择物理镜头 |
| 缩放与对焦 | 点按倍率平滑变焦，按住左右滑动展开刻度盘，支持双指缩放和录像中变焦 |
| 专业曝光 | ISO、快门时间、曝光补偿；ISO 与快门进入手动后一起锁定 |
| 白平衡 | 自动或 2500–9000 K，转换并限制为硬件允许的增益 |
| 拍摄辅助 | 闪光灯、3 / 10 秒定时、九宫格、前置镜像保存选项 |
| 防抖 | 在支持的录像配置下启用系统标准视频防抖 |
| 作品 | 查看本 App 拍摄的照片、播放视频、保存、分享、删除 App 内副本 |
| 保存容错 | 先写入 App 文档目录，再申请添加到系统照片；拒绝相册权限仍保留作品 |
| 界面 | 全屏取景、浮动黑金控件，专业参数在底部展开 |

取景预览铺满屏幕，保存时保留原始画幅，照片边缘可能比预览更宽。取景器右上角可切换格式、像素和镜头。选择「自动切换」后，日常变焦在同一摄像头输入中完成。倍率采用系统提供的显示比例。需要特定 RAW、手动参数或高帧率录像规格时，可在「镜头选择」中切到主摄查看设备支持的选项。

自动夜景根据感光度、快门、光圈和测光偏差估计亮度，并使用本机运动数据评估稳定性。自动曝光、闪光灯关闭的 JPEG / HEIF 拍摄在暗处会显示月亮和预计秒数。手持通常为 1–3 秒，极暗且稳定时最长 30 秒。持续晃动或多帧无法对齐时会提前结束。再次点快门可取消拍摄。

夜景使用短曝光序列、图像对齐、运动遮罩及多帧降噪，最长边 3072 像素，按所选 JPEG 或 HEIF 格式保存。此功能使用自有时长策略和公开系统接口。RAW 和手动曝光按用户参数单次拍摄。

## 规格选择和 LUT 调色（0.4.0）

轻点取景器上方的规格按钮，向上滑动列表查看全部分辨率、帧率、编码和镜头。当前项有金色勾，可以连续调整多个选项，再点「完成」。切换设备或规格时，列表仍可滚动。

- 点顶部三圆图标或「… → LUT 调色与导入」，从「文件」导入 .cube。支持 UTF-8 文本、2–65 阶 3D 表、DOMAIN_MIN / DOMAIN_MAX 和 LUT_3D_INPUT_RANGE，最大 24 MB。1D 和混合表暂不支持。文件仅复制到 App 内，同名会自动编号。向左滑动可移除本机副本。
- 使用最近的作品或色卡比较原色和调色效果，调整强度，点「完成」记住设置。选择「原色」即可关闭。取景预览保持原色。请使用面向标准 sRGB 的 LUT，不会自动转换 Log 或 HDR。
- 开启后，新拍的 JPEG 和 HEIF（含夜景）按调色后效果保存，使用 8 位 sRGB 重新编码。如需保留原始照片，可先用原色拍摄，在「作品」中打开照片并点 LUT 另存副本。DNG 保留原始数据，不作调色处理。
- 录像保留原始编码。在「作品」打开视频，点 LUT 预览首帧，再选「保存调色副本」。App 在本机通过系统高质量预设重新编码 MOV，输出的帧率、色域和编码可能变化。导出期间请保持 App 在前台。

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
- 切换模式时尽量保留当前倍率。手动更换相机输入时恢复自动曝光、对焦与白平衡。
- 左下角进入「作品」，可保存到系统照片或通过系统分享导出原文件。
- 本地原文件保存在「文件 → 我的 iPhone → Camrea Pro Max Ultra Plus → Captures」。卸载 App 会删除 App 内尚未导出的作品。
- 删除「作品」中的文件只删除 App 内原文件，系统照片中已保存的副本会保留。

拍摄界面锁定竖屏，保存媒体的方向由设备旋转协调器处理。录像方向在开始录制时固定。切到后台时停止录像并尽力完成保存，返回后恢复取景。长曝光期间进入后台或相机被占用时会取消采集。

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

可继续扩展直方图、锁屏相机和 Camera Control。

## Apple 官方参考

- [AVCam：构建原生相机](https://developer.apple.com/documentation/avfoundation/avcam-building-a-camera-app)
- [Xcode 26 发行说明](https://developer.apple.com/documentation/xcode-release-notes/xcode-26-release-notes)
- [设备旋转协调器](https://developer.apple.com/documentation/avfoundation/avcapturedevice/rotationcoordinator)
- [Liquid Glass 自定义视图](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)
- [运行与配置真机签名](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)

design-preview.png 为 0.1 版界面草图。
