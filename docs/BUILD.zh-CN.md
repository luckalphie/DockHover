# 构建、测试与发布

## 环境要求

- macOS 14 或更高版本。主要面向 macOS 27 进行开发，尚未在所有 macOS 14+ 系统上完成兼容性验收。
- Apple Silicon（arm64）。`build-app.sh` 使用当前 `xcode-select` 指定的工具链构建 arm64 应用，不自动更换 SDK。
- 通过 `xcode-select` 选择包含 Swift 6.2 或更高版本的 Xcode 工具链。四个 Target 均使用 Swift 6 语言模式。
- 首次构建需要联网，以便 SwiftPM 拉取 Sparkle 2.9.6 依赖；使用 `gh` 发布时也需要联网。
- 发布更新需要 Keychain 中已有的本机 Sparkle 签名密钥 `cn.webhub.updates`，请妥善备份：丢失后将无法为已安装版本签发更新。

## 构建应用

在项目目录执行 `sh scripts/build-app.sh`，生成 `dist/DockHover.app`。打包完成后，如果 DockHover 正在运行，脚本会正常退出旧实例并自动重启新包。

构建默认读取 `Resources/Info.plist` 中的 `CFBundleShortVersionString`。可用 `DOCKHOVER_VERSION` 临时覆盖。新功能增加第 2 段版本号，修复增加第 3 段。打包时检查 SwiftPM 资源包内的中英文文案和格式占位符。

## 安装与启动

双击应用启动，也可以将其移动至 Applications。应用不占用 Dock 图标，入口在菜单栏。首次启动显示权限设置；完成授权后，把鼠标停在 Dock 中有窗口的应用图标上即可预览。设置窗口保持打开时也能预览。屏幕录制授权如需重启，请正常退出并重新打开应用。

## 测试

执行 `sh scripts/test.sh` 运行 Swift Testing。测试不申请权限、不操作其他应用、不捕获屏幕。

## 诊断

诊断入口：`dist/DockHover.app/Contents/MacOS/DockHover --diagnose`。命令输出系统版本与权限状态，不输出窗口标题、截图或用户数据。

## 签名与分发

构建产物使用固定的 ad hoc designated requirement，使升级后保持同一个 macOS 应用身份；尚未经过 Developer ID 签名和 Apple 公证，当前适合本机开发验收。

## 发布清单

1. 将 `Resources/Info.plist` 中的 `CFBundleShortVersionString` 和 `CFBundleVersion` 同时改为 `X.Y.Z`。
2. 运行 `sh scripts/test.sh`，确认全部测试通过。
3. 运行 `sh scripts/build-app.sh`，确认 `dist/DockHover.app/Contents/Info.plist` 中的版本号为 `X.Y.Z`。
4. 提交版本改动，提交说明为 `Release DockHover X.Y.Z`。
5. 创建附注标签：`git tag -a vX.Y.Z -m "Release DockHover X.Y.Z"`。
6. 推送提交与标签：`git push origin main`、`git push origin vX.Y.Z`。
7. 将更新说明写入 `release-notes/X.Y.Z.md`，中英文段落分别用 `【English】`、`【简体中文】` 标记（英文在前）。需要指向该版本发布页的链接位置写成 `{{RELEASE_URL}}`，脚本会替换为 `https://github.com/luckalphie/DockHover/releases/tag/vX.Y.Z`。运行 `sh scripts/prepare-update.sh`。若 `dist/update-X.Y.Z` 已存在，脚本会直接失败。脚本会在该目录生成 `DockHover-X.Y.Z.zip` 与已签名的 `appcast.xml`，并把 Markdown 更新说明嵌入 appcast，Sparkle 更新弹窗会直接显示，App 会按当前语言只展示对应段落。应用从最新的 GitHub Release 读取 `appcast.xml`；自动检查更新保持关闭，用户从菜单栏点击「检查更新…」发起手动检查。
8. 创建 GitHub Release 并上传两个附件：

   ```sh
   gh release create vX.Y.Z \
     --title "DockHover X.Y.Z" \
     --notes-file <release-notes.md> \
     dist/update-X.Y.Z/DockHover-X.Y.Z.zip \
     dist/update-X.Y.Z/appcast.xml
   ```

   `<release-notes.md>` 使用同一份文件。
9. 确认 Release 页面已列出 `DockHover-X.Y.Z.zip` 与 `appcast.xml`，且 `appcast.xml` 中的 `enclosure` 地址指向 `https://github.com/luckalphie/DockHover/releases/download/vX.Y.Z/DockHover-X.Y.Z.zip`，并带有 `sparkle:edSignature`；同时 `description sparkle:format="markdown"` 中包含更新说明。
