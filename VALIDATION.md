# 验证记录

日期：2026-12-05（北京时间）。交付版本：0.1.0。

App 名称：Camrea Pro Max Ultra Plus。开发者：Hurrasion Wang。

已更新主界面、关于页、系统显示名称、权限文案、版权与设计示意图；命名按用户提供的 Camrea 拼写保留。

本次使用 Linux 环境，没有 Xcode、Swift 编译器或 iOS SDK。**下面的通过项属于静态检查，不等同于编译成功、单元测试通过或真机可用。**

| 检查 | 结果 | 范围 |
| --- | --- | --- |
| Swift 语法树解析 | 通过 | 11 个 App 源文件与 1 个 XCTest 文件，无语法树错误节点 |
| Xcode 工程格式 | 通过 | OpenStep 解析成功，59 个对象；引用完整且源文件存在 |
| target 源文件覆盖 | 通过 | App 和测试 target 均包含全部对应 Swift 文件 |
| Scheme / plist / JSON | 通过 | 共享 Scheme、Info.plist、隐私声明和资产目录格式可解析 |
| 最低系统配置 | 通过 | 工程最低版本设为 iOS 26.0，设备家族设为 iPhone |
| 权限配置 | 通过 | 相机、麦克风、仅添加照片的中文说明齐全；不申请读取相册 |
| 隐私 API 声明 | 已配置 | UserDefaults 的 CA92.1 与容器内文件元数据的 C617.1 |
| 图标 | 通过 | 1024 × 1024，不透明 RGB PNG |
| 构建脚本与 CI shell | 通过 | bash -n 语法检查；工作流 YAML 可解析 |
| 界面设计预览 | 已渲染 | 1480 × 1080 的设计示意图，非 SwiftUI 或真机截图 |
| 苹果 SDK 类型检查 | 未执行 | 需要含 iOS 26+ SDK 的 Xcode |
| 模拟器 / 真机编译 | 未完成 | 运行构建脚本后因缺少 Xcode 退出，退出码 69 |
| XCTest | 未执行 | 已提供 6 项曝光边界与数值转换测试，须在 Mac / macOS CI 中运行 |
| 相机与录像功能 | 待真机验证 | 拍摄、声音、方向、镜头、保存、权限、中断、防抖等 |
| 签名与安装包 | 未配置 | 没有使用个人 Apple 账户或证书，也没有生成可安装 IPA |
| GitHub Actions | 未运行 | 工程内附有可选工作流，没有创建远程仓库或启动构建 |

下一步在 Mac 或具有合适 Xcode 的 macOS 构建环境中执行 `bash scripts/build.sh build` 与 `bash scripts/build.sh test`，处理任何 SDK 类型或链接错误，再按 DEVICE_TEST_CHECKLIST.md 验证实机。

Swift 5 语言兼容模式与 iOS 26 最低部署版本是不同设置；本工程使用 Xcode 26 的 Swift 编译器即可识别所用语言特性。
