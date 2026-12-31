# LunaBox

**本地优先的加密密码库 · Local-first encrypted password vault**

LunaBox 是一个本地优先的加密密码库，支持 **Windows 10/11 x64** 和 **Android 10+**。账号、密码、备注等信息保存在本机加密的 `.pwb` 文件中；WebDAV 只保存加密快照，主密码和恢复密钥不会离开设备。

> 当前为 v0.1.0 早期开发版本。尚未经过独立安全审计，发布签名尚未配置；请保留其他可用的密码备份，不要把它作为唯一的数据副本。

## 截图

| Android 解锁 | Android 首页 |
| --- | --- |
| ![Android unlock screen](docs/screenshots/android-unlock.png) | ![Android home](docs/screenshots/android-home.png) |

## 功能

- **本地加密**：Argon2id 派生主密钥，XChaCha20-Poly1305 加密数据；主密码不上传。
- **恢复密钥**：创建时生成一次性恢复密钥，忘记主密码时可用于重置主密码。
- **修改主密码**：验证当前主密码后重新封装密码库密钥；恢复密钥保持不变，旧备份仍需要旧主密码或恢复密钥。
- **宝盒 / 格 / 签**：Windows 和 Android 使用同一套称呼。宝盒、格、子格最多三级，签是具体记录。
- **签管理**：新增、修改、删除、搜索、收藏、显示/隐藏密码、账号和密码分别复制。
- **本地备份与恢复**：导入/导出与云端备份使用同一个 `.pwb` 容器；恢复前会保存 `lunabox.pwb.pre-restore`。
- **WebDAV 备份与同步**：云端只保存官方 `.pwb` 密文快照；支持自动同步、墓碑删除、冲突副本和多设备合并。
- **单密码库模型**：面向用户只展示一份密码库，新设备通过恢复已有密码库加入。独立创建的两份密码库不会自动合并；恢复另一个密码库前会明确警告。
- **目录归属保护**：首次向一个 WebDAV 目录上传前，如果目录已有另一个密码库的快照，会拒绝混入。
- **分级自动锁定**：便捷、平衡、严格三种策略，默认「平衡」并在离开应用 30 分钟后锁定；间隔可选 1/5/10/30 分钟或 1 小时。
- **快捷解锁**：Android 使用指纹，启用后解锁页会自动弹出系统指纹验证；Windows 使用 Windows Hello PIN，在解锁页可与主密码二选一。
- **外观**：系统/浅色/深色主题、十二种配色、Windows 原生主题标题栏和图标。

## 安全模型

- 主密码不会离开设备；忘记主密码且丢失恢复密钥后，数据无法解密。
- 随机 32 字节密码库密钥（VK）用于加密 payload；主密码和恢复密钥分别封装 VK。
- 本地当前文件、本地导出文件和 WebDAV 备份使用相同的 `.pwb` 格式。
- WebDAV 只接收密文，不参与加密或解密；服务器可以看到文件名、大小、时间等元数据。
- WebDAV 密码通过 Windows DPAPI 或 Android Keystore 加密后保存在本机，不以明文写入配置文件。
- 指纹和 Windows Hello PIN 只能用于本机快捷解锁，不能跨设备恢复；恢复备份、清除 Keystore/Windows Hello 绑定文件或停用功能后需要重新启用。
- Windows 解锁时先通过 Windows Hello 验证用户，再解封本机由 DPAPI 保护的设备密钥；设备密钥和封装后的密码库密钥都不会进入 `.pwb` 或 WebDAV。
- Windows Hello PIN 需要在 Windows 中配置；如果系统未设置 PIN、PIN 被移除或被策略禁用，只能使用主密码解锁。
- Android 已关闭系统自动备份；指纹、Windows Hello 材料和 WebDAV 凭据不进入 `.pwb` 或云端备份。

详细设计见 [设计文档](docs/design.md)、[.pwb 格式规范](docs/format-v1.md) 和 [Android 指纹设计](docs/android-fingerprint.md)。

## 安装与下载

仓库只保存源码，不提交 APK、Windows 构建或 `.dll`/`.so` 产物。发布版本可从项目的 **GitHub Releases** 获取；也可以按下方说明自行构建。

- **Windows**：发布包是便携目录，不是安装程序；解压后运行 `LunaBox.exe`。
- **Android**：APK 最低支持 Android 10（API 29），包含 `arm64-v8a`、`armeabi-v7a` 和 `x86_64` 原生库。
- 当前仓库的 Android release 构建使用调试签名；正式分发前必须配置正式签名。自行构建的包仅适合测试。

## 从源码构建

依赖：

- Rust
- Flutter
- Visual Studio（Windows 桌面构建）
- Android SDK + NDK `28.2.13676358`（构建 Android 时）
- Windows PowerShell 5+ 或 PowerShell 7

在仓库根目录执行：

```powershell
# 构建 Windows 原生 DLL 和 Windows 应用
powershell -ExecutionPolicy Bypass -File .\scripts\build-windows.ps1

# 构建四种 ABI 的 Android 原生库和 release APK
powershell -ExecutionPolicy Bypass -File .\scripts\build-android.ps1
```

构建输出：

```text
app\build\windows\x64\runner\Release\LunaBox.exe
app\build\app\outputs\flutter-apk\app-release.apk
```

应用不使用 Flutter 插件；Rust 核心通过 `dart:ffi` 调用，Android 平台能力位于 `MainActivity.kt`。

## 测试

Rust 测试：

```powershell
cargo test --workspace
```

Flutter 测试需要先构建 Windows 原生库。每个测试文件应使用独立的 `LUNABOX_APPDATA` 目录，避免共享真实用户数据目录：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\build-native.ps1 -SkipAndroid

cd app
$env:LUNABOX_FFI_PATH = (Resolve-Path 'native\windows\pwb_ffi.dll').Path
foreach ($file in Get-ChildItem test -Filter *.dart) {
  $env:LUNABOX_APPDATA = Join-Path $env:TEMP ('lunabox-test-' + [guid]::NewGuid().ToString('N'))
  flutter test ("test\" + $file.Name)
  if ($LASTEXITCODE -ne 0) { throw "Test failed: $($file.Name)" }
}
```

静态检查：

```powershell
flutter analyze
```

WebDAV 客户端测试使用本地 HTTPS mock 服务，不访问真实云端。真机/真实 WebDAV 多设备联调仍需要自行准备环境。

## 数据位置与兼容性

- Windows：`%APPDATA%\LunaBox\lunabox.pwb`
- Android：应用私有目录 `files/LunaBox/lunabox.pwb`
- 自动锁定策略：本机 `lock_settings.json`
- Android 指纹绑定：本机 `biometric.json`
- Windows Hello 绑定：本机 `windows_hello.json`
- WebDAV 配置：本机 `webdav.json`（密码为受保护 token）
- 外观设置：本机 `ui_settings.json`
- 恢复前安全副本：`lunabox.pwb.pre-restore`

首次启动时，旧的 `%APPDATA%\PWB Vault\vault.pwb` 会自动迁移到 `%APPDATA%\LunaBox\lunabox.pwb`（Android 同理）；WebDAV 配置、主题偏好和快捷解锁记录会随目录迁移。旧的 Rust crate、FFI 符号、Android applicationId 和 `.pwb` 扩展名保持 PWB 命名以兼容旧数据。

## 文档

- [使用文档](docs/usage.md)：安装、创建密码库、日常操作、本地备份、WebDAV、多设备同步、指纹和故障排查。
- [设计文档](docs/design.md)：架构、密钥体系、FFI、WebDAV、Android/Windows 实现和安全边界。
- [`.pwb v1` 格式规范](docs/format-v1.md)：文件布局、密钥层级、恢复码和指纹封装。
- [Android 指纹设计](docs/android-fingerprint.md)：Keystore、设备密钥和失效处理。

## 项目结构

```text
lunabox/
  crates/pwb-core/       加密格式、密钥、恢复码、合并、CRUD、原子存储
  crates/pwb-ffi/        C ABI JSON 桥和 Windows 文件对话框
  app/                   Flutter Android/Windows 客户端
  docs/                  使用文档、设计文档、格式规范和截图
  scripts/               原生库、Windows 和 Android 构建脚本
  dist/                  本地构建产物（不提交到仓库）
```

## 已知限制

- 尚未完成独立安全审计；尚未配置正式发布签名。
- Android 指纹启用/解锁已在实际设备上使用；新版自动弹出指纹提示的行为仍需在设备上确认。
- Windows PIN 解锁依赖 Windows Hello；系统未配置 PIN 或被策略禁用时，设置页会给出提示并保留主密码解锁。互操作工厂和可用性已通过测试，真实 PIN 弹窗与输入流程仍需在目标 Windows 机器上点验。
- 真实 WebDAV 服务上的多设备多轮同步、配额退避和恢复基线联调仍需自行验证。
- 云端不提供防回滚保护，WebDAV 服务方仍可能返回旧版本密文。
- 当前同步是解锁/前台触发加定时列表检查，不是服务端推送；业务数据按签和宝盒/格合并，字段级合并和版本向量尚未实现。
- 未实现浏览器自动填充、TOTP、附件、硬件密钥、分享密码库；iOS、macOS、Linux 尚未实现。
- 密码库面向用户只保留一份；独立创建的不同密码库不会自动合并。

## English overview

LunaBox is a local-first encrypted password vault for **Windows 10/11 x64** and **Android 10+**. Secrets are stored in an encrypted `.pwb` file on the device; WebDAV only stores encrypted snapshots. The master password and recovery code never leave the device.

Key points:

- Argon2id master key derivation and XChaCha20-Poly1305 authenticated encryption.
- One-time recovery code and master-password change that re-wraps the vault key.
- Three-level **宝盒 / 格 / 签** (box → grid → sign/item) hierarchy on both platforms.
- Local export/import, WebDAV snapshots, and quasi-real-time merge sync with tombstones and conflict copies.
- Single visible password library: a new device joins an existing library by restoring it; independently created libraries are not merged automatically.
- Configurable auto-lock policies: convenience, balanced (default 30 minutes, configurable), and strict (lock on focus loss).
- Quick unlock with Android Keystore biometrics (fingerprint prompt opens automatically) and Windows Hello PIN (master password remains available on both).

The detailed documentation is currently in Chinese: [usage](docs/usage.md), [design](docs/design.md), [format specification](docs/format-v1.md), and [Android fingerprint design](docs/android-fingerprint.md).

Build and test commands are listed above. The repository does not commit build artifacts or release packages.
