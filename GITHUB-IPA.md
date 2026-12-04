# 用 GitHub Actions 生成 IPA

## 在 iPhone 上用全能签签名

1. 在仓库的 **Actions → Build unsigned iPhone IPA** 打开最新构建。也可以通过 **Run workflow** 手动构建。
2. 在运行页面的 **Artifacts** 下载 `Camrea-Pro-Max-Ultra-Plus-unsigned.ipa`，存到 iPhone 的「文件」。
3. 在全能签导入这个 IPA，选择你自己的有效签名证书和包含这台 iPhone 的描述文件，再签名并安装。

未签名流程无须配置 GitHub Secrets。App 的 Bundle ID 要与描述文件匹配，签名时请使用该描述文件允许的 Bundle ID。

## 在 GitHub Actions 内签名

Camrea Pro Max Ultra Plus 的签名构建在 GitHub 的 `macos-26` 运行器执行。最低系统为 iOS 26.0。

1. 在这个项目的 **私有仓库**中打开 **Settings → Secrets and variables → Actions → New repository secret**。
2. 添加下表列出的三个 Secrets。
3. 打开 **Actions → Build signed iPhone IPA → Run workflow**，选仓库默认分支。描述文件写明具体 App ID 时，`bundle_id` 留空即可。使用通配符描述文件时，填写符合通配符范围的 Bundle ID。
4. 构建通过后，在此运行的 **Artifacts** 下载 `Camrea-Pro-Max-Ultra-Plus.ipa`。

| Secret 名称 | 值 |
| --- | --- |
| `IOS_CERTIFICATE_BASE64` | 包含签名证书和私钥的 `.p12` 文件，转为 Base64 文本 |
| `IOS_CERTIFICATE_PASSWORD` | 导出 `.p12` 时设置的密码。无密码的 `.p12` 可省略此项 |
| `IOS_PROFILE_BASE64` | 已将目标 iPhone 加进设备列表的 iOS Ad Hoc 或 Development `.mobileprovision` 文件，转为 Base64 文本 |

在 iPhone 或 iPad 上，可用「快捷指令」依次添加「选择文件」「Base64 编码」「复制到剪贴板」，每次选一个文件，然后把剪贴板内容粘贴到对应的 GitHub Secret。证书、描述文件和密码请始终留在 GitHub Secrets。

签名流程会确认描述文件有效、证书和描述文件匹配、App ID 一致，再调用 Xcode 归档并验证 IPA 内签名。常见失败原因包括 P12 缺少私钥、证书不匹配、描述文件过期或选用了 App Store 分发描述文件。

这个 IPA 仅能装到描述文件列出的设备。苹果提供的安装方式包括 Mac 上的 Xcode Device Hub 或 Apple Configurator。需要在手机上通过链接安装时，还需另配适用的分发方式。iPhone 的「文件」App 只能保存和查看下载的 IPA。

- [GitHub Actions 的签名证书配置](https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications)
- [Apple 注册设备与安装说明](https://developer.apple.com/documentation/xcode/distributing-apps-to-your-development-devices)
