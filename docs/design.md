# LunaBox 设计文档

版本：v0.1.0  
目标平台：Android、Windows  
相关文档：[使用文档](usage.md) · [.pwb 格式规范](format-v1.md) · [Android 指纹设计](android-fingerprint.md) · [项目 README](../README.md)

产品显示名称为 **LunaBox**；Dart/Flutter 包名和工程目录为 `lunabox`，数据目录为 `LunaBox`，本地文件为 `lunabox.pwb`。Rust crate、FFI 符号、Android applicationId 和 `.pwb` 扩展名沿用 PWB 命名，避免破坏旧数据与升级路径。

## 1. 目标与范围

### 1.1 v0.1 目标

- 数据完全由本机掌握，云端只保存加密备份文件。
- 同一个 `.pwb` 文件同时用于：本地当前密码库、本地导出、本地导入、WebDAV 上传、WebDAV 恢复。
- 支持 Android、Windows；保留代码层面的跨平台空间。
- 产品层只呈现一份密码库；多设备通过恢复同一份密码库加入，内部用 `vault_id`/VK 保持同步身份，不把多密码库管理暴露给用户。
- 支持主密码解锁、恢复密钥重置、WebDAV 备份/恢复、Android 指纹、Windows Hello PIN 和分级自动锁定。
- 支持界面新增、修改、删除、最多三级分类、搜索、显示/隐藏、账号/密码分别复制、剪贴板清理。
- 支持外观主题切换和配色方案选择；外观偏好与密码库数据分离。

### 1.2 非目标

- 服务端推送式实时同步、服务端账号系统、云端数据库。
- 云端解密或客服找回。
- iOS、macOS、Linux 在 v0.1 的实际构建。
- 鸿蒙端。
- 分享密码库、附件、TOTP、浏览器自动填充、硬件密钥。

## 2. 关键设计决策

| 决策 | 选择 | 理由 |
|---|---|---|
| 云端角色 | 只存密文文件，无后端 | 避免服务器持有明文；本地优先 |
| 本地存储 | 单个加密 `.pwb` 文件，不引入 SQLCipher | 账号密码数据量小；本地、导出、云端格式完全一致 |
| 密钥体系 | 随机 VK + 主密码 KEK + 恢复密钥封装 | 改主密码只需重封装 VK；支持恢复但无后门 |
| 加密库 | Argon2id + XChaCha20-Poly1305 | 标准、可审阅；适合随机 nonce |
| FFI | C ABI JSON 命令桥，`dart:ffi` 调用 | 避免 Flutter 插件依赖和代码生成；Windows 无插件符号链接问题 |
| 平台能力 | Android 原生 MethodChannel；Windows 文件对话框放 Rust | 只实现必需能力，减少插件链 |
| WebDAV 密码 | Windows DPAPI、Android Keystore 加密后保存 | 避免明文落盘；绑定系统账户/设备 |
| 自动锁定 | 便捷/平衡/严格；默认平衡 30 分钟；设置只存本机 | 兼顾系统会话、离开应用后的宽限期和失焦即锁 |
| Windows Hello PIN | `UserConsentVerifierInterop` 验证后解封 DPAPI 保护的设备密钥 | 不引入 Flutter 插件，使用 Windows 自己的 PIN，并在解锁页与主密码二选一 |
| 密码库模型 | 一个本地当前文件、一套同步状态；`vault_id` 仅作内部身份 | 用户目标是密码同步，不是管理多份密码库；首次向云目录上传时检查目录归属，避免误混两份独立数据 |
| 分类层级 | 分类增加可选 `parent_id`，最多三级 | 满足目录组织；旧数据缺省为顶级分类 |
| 外观偏好 | 本地 `ui_settings.json`，不进入 `.pwb` | 锁屏前也要能读取主题，且不属于敏感密码库数据 |
| 备份语义 | 整文件快照备份/恢复；日常一致性由本地合并同步完成 | 云端始终只是密文快照，不引入在线数据库 |
| 指纹 | Keystore 保护随机设备密钥，设备密钥再包 VK | 插件不接触原始 VK；不支持跨设备恢复 |

## 3. 总体架构

```text
Flutter UI（Dart）
  ├─ VaultController（解锁状态、CRUD、恢复、备份）
  ├─ VaultApi（dart:ffi + Isolate.run）
  ├─ WebDavClient（http + xml，纯 Dart）
  ├─ BiometricService（Android MethodChannel）
  └─ AppPaths（Windows 环境目录 / Android getFilesDir）
        │
        │ JSON command/response over C ABI
        ▼
Rust 核心
  ├─ pwb-core
  │   ├─ format / crypto / recovery
  │   ├─ model / session / storage
  │   └─ 无平台相关 API
  └─ pwb-ffi
      ├─ pwb_call / pwb_free_string
      ├─ 内存会话表（VaultSession）
      ├─ 文件读写、原子替换
      └─ Windows 原生文件对话框（rfd）
        │
        ▼
本地文件系统：lunabox.pwb、lock_settings.json、windows_hello.json/biometric.json、webdav.json
云端：WebDAV 上的 .pwb 密文
```

### 3.1 平台能力边界

- **Rust 核心**：加密、恢复密钥、文件格式、锁定会话、CRUD、原子存储。
- **Dart**：UI、WebDAV、状态管理、平台通道调用、剪贴板。
- **Android Kotlin**：应用私有目录、SAF 文件选择、BiometricPrompt、Keystore。
- **Windows Rust FFI**：`rfd` 原生打开/保存文件对话框。
- **不存在**：应用服务器、账号注册、云端数据库、明文云端文件。

## 4. 源码结构

```text
crates/
  pwb-core/
    src/
      format.rs      文件头/二进制帧格式
      crypto.rs      Argon2id、HKDF、XChaCha20-Poly1305、密钥封装
      recovery.rs    恢复码编码/解码、校验
      model.rs       条目、分类、设置
      session.rs     密码库会话、解锁、CRUD、主密码重封装
      storage.rs     原子写入
      error.rs
  pwb-ffi/
    src/lib.rs        C ABI、命令分发、平台能力桥接
  app/
    lib/src/
      core/           模型、VaultApi、VaultController、路径、外观和自动锁定偏好
      backup/         WebDAV 客户端与配置
      biometric/      Android 指纹通道
      core/secret_protector.dart  WebDAV 凭据的平台安全存储
      core/appearance.dart        主题模式与配色预设
      ui/             Flutter 页面与主题
    android/           MainActivity.kt、jniLibs
    windows/           Flutter Windows runner、CMake
docs/
scripts/
```

## 5. 密钥与加密设计

详细文件格式见 [format-v1.md](format-v1.md)。这里列设计要点。

### 5.1 密钥层级

```text
主密码 + Argon2id salt
    └─ Argon2id ──> KEK（32 字节）

随机 VK（32 字节密码库密钥）
    VK ──AEAD(KEK)──> wrapped_vault_key

随机恢复密钥（30 字节熵 + 2 字节校验）
    └─ HKDF-SHA256 ──> recovery_wrap_key
    VK ──AEAD(recovery_wrap_key)──> wrapped_recovery_vault_key

payload_key = HKDF-SHA256(VK, salt=vault_id, info="pwb1:payload-key")
payload JSON ──AEAD(payload_key, nonce, AAD)──> 密文
```

- 生产默认 KDF：Argon2id，64 MiB，3 次迭代，并行度 1。
- 所有 AEAD 使用 24 字节随机 nonce。
- AAD 绑定 `vault_id`、用途或 `payload_schema_version`，避免密文在不同密码库/字段之间挪动。
- 主密码至少 12 个字符；KDF 参数做上限校验，防止恶意文件消耗过量内存。界面在新建、修改或重置主密码时只允许英文、数字和英文符号；
  解锁、恢复和验证当前主密码仍接受已有密码中的中文、全角字符等非 ASCII 字符，避免旧密码库无法打开。

### 5.2 恢复密钥

- 30 字节随机熵 + 2 字节 SHA-256 校验。
- Crockford Base32 编码为 52 个字符，按 4 字符分组显示。
- 解码接受小写、空格、短横线和 `I/L -> 1`、`O -> 0` 别名。
- 文件头只保存恢复封装后的 VK，不保存恢复密钥本身。
- 恢复密钥无法在应用内重新查看；丢失后只能重新生成（重封装）一个新的恢复密钥。

### 5.3 为什么不是直接用主密码加密数据

直接派生“主密码密钥”加密数据会导致改主密码必须重新加密所有条目，也无法优雅地同时支持恢复密钥。采用随机 VK 后：

- 改主密码只重新封装 VK。
- 恢复密钥独立封装同一个 VK。
- Android 指纹和 Windows Hello PIN 可以通过本机设备密钥单独封装同一个 VK。
- 数据密文不依赖主密码本身。

### 5.4 本地与云端一致性

- 本地当前文件、导出文件、WebDAV 备份都是 `.pwb` 容器。
- 导出/备份复制的是当前加密文件字节；不在云端另做格式转换。
- 备份是某一时刻的快照；不同时间的备份因随机 salt/nonce 不同，密文字节不同，但格式完全一致。

## 6. 本地存储与恢复

### 6.1 本地保存

- `VaultSession::to_bytes()` 序列化 JSON payload，重新加密生成完整 `.pwb` 字节。
- 写盘采用同目录临时文件、`sync_all`、原子 rename。
- 测试覆盖重复覆盖写、无残留临时文件、恢复后读取。

### 6.2 锁定时清理

- `VaultSession` 内部 VK 使用 `Zeroizing`。
- `VaultSession` 的 `Drop` 会对条目的标题、账号、密码、网址、备注、标签和分类名执行 `zeroize`。
- Dart 侧在锁定（包括自动锁定）时取消剪贴板计时器并清理由本应用复制的内容；复制成功 30 秒后也会按内容匹配自动清理。切换到其他应用或最小化不会立即清空剪贴板，以便把账号、密码或恢复密钥粘贴到其他应用。
- 复制操作会对写入失败或回读不一致进行有限次重试；全部失败时提示用户重试，而不是显示成功。
- 自动锁定策略触发时统一调用 `lock()`，移除 native session 并由 `Drop` 清理敏感内存。

### 6.3 恢复流程

- 密码恢复：用主密码打开备份，写入本地 `.pwb`。
- 恢复密钥恢复：解出 VK，替换本地文件，并要求设置新的主密码。
- 恢复前将当前本地文件保存为 `lunabox.pwb.pre-restore`。
- 恢复页在要求输入主密码/恢复密钥之前，先通过 FFI `inspect_vault` 读取备份文件头的 `vault_id`，并与当前本地文件头比较。属于另一个密码库时显示“替换另一个密码库”警告，确认框也改成替换语义，明确当前数据不合并、只保留为 `pre-restore`。
- 恢复会清除旧本地指纹和 Windows Hello 绑定。
- 恢复完成后会重置同步基线：先把恢复出的本机数据作为一个新的同步快照上传，同时把当前云端已存在的同步快照标记为已见，避免恢复结果立刻被旧快照合并回来。

目前没有实现“自动把旧备份重新加密成新主密码”的流程；旧备份按其生成时的密码封装。

### 6.4 分类树与旧数据兼容

- `Category` 增加可选 `parent_id: Option<Uuid>`；`parent_id` 为空表示顶级分类。
- 根分类深度为 1，最多到深度 3（顶级 → 子分类 → 孙分类）。
- 新增只允许挂在深度 1 或 2 的分类下；深度 3 下再建子分类会被核心拒绝。
- 移动分类时检查目标深度、后代子树高度、循环引用和同级重名；移动一个带子树的分类不能把后代推到第四级。
- 同一父分类下不允许重名；不同父分类下允许同名。
- 删除分类时，直接子分类提升到被删分类的父级，条目直接归属被删分类的条目变成未分类；不会删除条目或子分类。
- 旧 payload 没有 `parent_id` 时由 `#[serde(default)]` 读成 `None`，不需要提升 `payload_schema_version`。旧版客户端可能忽略新字段；升级后的客户端应避免让旧客户端回写包含层级的数据。
- Windows UI 以深度优先显示宝盒、格、子格树；点击父宝盒或格筛选整棵子树，签卡片和详情显示完整路径如 `工作 / 项目 / 后端`。Windows 使用与 Android 相同的「宝盒 / 格 / 签」称呼。
- Windows 侧边栏折叠状态由 `VaultController` 保存并写入 `ui_settings.json`：桌面端点击带下级的整行会同时选中并折叠/展开，窄窗口抽屉中点击左侧箭头折叠/展开且不关闭抽屉；标题栏提供「折叠全部宝盒/展开全部宝盒」。折叠父级时隐藏全部后代（`VaultSnapshot.categoriesVisibleWhenCollapsed`），计数徽标继续聚合子树签数；删除宝盒/格或恢复其他密码库后会清理失效的折叠 ID。
- Android 不使用侧边栏：`VaultHome` 在 Android 平台渲染 `MobileVaultHome`，按「宝盒 / 格 / 签」组织：搜索框在 Tab 条上方；顶部可横向滚动的 Tab 切换一级宝盒（含「全部」「未分类」），内容区是 `PageView`，左右拖动时页面跟随手指滑动并在松手后平滑吸附到相邻 Tab；点击 Tab 通过 `PageController.animateToPage` 过渡。Tab 条右侧三横线按钮弹出底部滑出面板（圆角、拖拽柄、遮罩），列出全部 Tab，并把「管理宝盒与格」放在列表最底部；`+` 按钮仍用于新建宝盒。宝盒页用卡片展示二级格，点击格进入三级签列表；存在三级时先以子格列表显示。搜索覆盖全部宝盒；系统返回键先清空搜索、再逐级返回。两端的创建对话框、管理对话框（`CategoryNaming` 的默认与 Android 构造器行为一致）、签详情页和签编辑器都使用宝盒/格/签文案；Windows 端保持侧边栏布局。

### 6.5 外观偏好

- `VaultController` 保存 `themeMode`（跟随系统/浅色/深色）和 `accentId`（十二种配色之一），写入应用数据目录的 `ui_settings.json`。
- 外观偏好不加密、不影响密钥体系，也不进入 `.pwb` 或云备份。
- 默认配色为 `lunabox`「月光宝盒」，它是品牌主题而不是普通色相：深色主背景 `#0B1026`、月白文字 `#F4F6F8`、流光金按钮 `#D4AF37`、幽灵紫交互 `#6C5CE7`、绯红错误 `#FF7675`。
- 品牌主题在浅色模式下使用月白背景、深空蓝主文字/选择色和金色关键按钮；深色模式使用深空蓝背景和金色主要操作。两者共用同一套品牌语义。
- 普通配色通过 `ColorScheme.fromSeed(..., dynamicSchemeVariant: DynamicSchemeVariant.fidelity)` 生成；品牌主题在种子方案上显式覆盖 surface、surfaceContainer、primary、secondary、error 等字段。
- 品牌主题的 FilledButton 使用流光金背景和深空蓝文字；侧栏/条目选中背景混入幽灵紫，选中文字和图标仍使用主强调色。
- `LunaBoxApp` 用控制器驱动的 `AnimatedBuilder` 包裹整个 `MaterialApp`；主题/配色通知会重建 `theme`、`darkTheme` 和 `themeMode`，因此切换立即生效，不需要重启。
- `MaterialApp` 的主题过渡动画约 200ms；普通配色包含五个自然色和六个亮色，再加上品牌主题。

### 6.6 品牌 Logo 与界面优化

- BrandMark 使用自定义绘制：圆角方形盒子、盒中月牙（由叠压圆形形成）和一个星点，对应“月亮 + 盒子”的品牌意象。
- Windows 可执行文件图标使用深空蓝盒、月白月牙、流光金星的静态 ICO；Android launcher 图标由同一 1024px 源图生成各密度资源。
- Windows 运行期根据当前主题的 primary/onPrimary/tertiary 重新生成盒子、月牙、星点图标；标题栏 caption 颜色使用背景色与主强调色的低比例混合。
- 深色主题增加静态夜星背景；启动页用 CustomPainter 的月相/月牙旋转加载替代普通 CircularProgressIndicator。
- 卡片在深色主题使用半透明 surfaceContainer 和 1px 白色低透明度边线，浅色主题使用 surfaceContainer 和描边，形成轻量“月光玻璃”效果。
- 字体通过系统 fallback 优先尝试 Microsoft YaHei UI、Segoe UI、Noto Sans SC；不额外捆绑字体文件。

### 6.7 数据目录与文件迁移

- 新版本使用 `LunaBox` 数据目录和 `lunabox.pwb` 当前文件；`AppPaths` 在打开密码库前处理旧目录迁移。
- 如果 `LunaBox` 目录不存在而旧的 `PWB Vault` 存在，会优先原子重命名目录；失败时复制到新目录，旧目录保留作为回退。
- 如果两个目录都存在，只补充新目录缺少的旧文件，不覆盖新目录中已有文件。
- 目录迁移后，`vault.pwb` 自动变为 `lunabox.pwb`，`vault.pwb.pre-restore` 自动变为 `lunabox.pwb.pre-restore`。
- 新生成的备份文件名使用 `lunabox-YYYYMMDD-HHmmssmmm.pwb`；旧的 `vault-...pwb` 仍可通过文件选择或 WebDAV 恢复。
- `.pwb` 扩展名和格式头 `PWB1` 保留，避免改变已有加密容器格式。

### 6.8 自动锁定策略

- 锁定策略保存在本机 `lock_settings.json`，不写入 `.pwb`，也不随同步配置跨设备传播。
- `LockPolicy` 包含 `convenience`（便捷）、`balanced`（平衡）、`strict`（严格），默认 `balanced`，平衡模式默认离开 30 分钟后锁定。
- `balanced` 的可选锁定间隔为 1、5、10、30 分钟和 1 小时；启动离开计时和到期检查同时存在，应用恢复时会补查截止时间，避免后台定时器被系统暂停后漏锁。
- `strict` 在 Windows 上使用 `inactive`（窗口失焦），在 Android/通用路径上使用 `paused`/`hidden`，立即调用 `lock()`。
- `convenience` 不因窗口失焦/最小化自动锁定，跟随系统会话；手动锁定仍然有效。
- 文件选择/保存对话框和启用 Windows PIN 的 Windows Hello 验证流程会临时提高自动锁定抑制计数，避免系统对话框触发的生命周期事件误锁。

## 7. FFI 与状态层

### 7.1 C ABI

只导出两个 C 函数：

```c
char* pwb_call(const char* request_json);
void  pwb_free_string(char* pointer);
```

请求和响应均为 JSON：

```json
{ "op": "create_vault", "password": "..." }
```

```json
{ "ok": true, "data": { "...": "..." } }
```

```json
{ "ok": false, "error": "authentication_failed", "message": "..." }
```

错误码按核心错误映射，UI 只展示本地化的友好信息，不把内部细节作为认证结论。

### 7.2 会话

`pwb-ffi` 内有一个进程级 `Mutex<HashMap<u64, VaultSession>>`：

- `unlock` / `unlock_recovery` / `biometric_unlock` 创建会话并返回 `session_id`。
- `snapshot` 返回条目、分类、设置和元数据。
- `lock` 移除会话，随后 Rust 的 `Drop` 清理敏感内存。
- 会话创建和后续操作由 Dart 的 `Isolate.run` 调用；DLL/SO 的模块级静态存储在进程内共享，因此会话 ID 可跨 isolate 使用。Windows 上已验证。

### 7.3 主要命令

- `create_vault`、`unlock`、`unlock_recovery`、`biometric_unlock`
- `lock`、`snapshot`、`to_bytes`
- `save_file`、`write_file`
- `change_password`
- `merge_snapshot`（用本地 VK 解密同谱系远端快照并与当前 payload 合并）
- `add_item`、`update_item`、`delete_item`
- `add_category`（可选 `parent_id`）、`update_category`、`move_category`、`delete_category`
- `set_settings`
- `biometric_prepare`
- `windows_hello_available`、`windows_hello_verify`（Windows Hello 可用性和用户验证；可用性同时返回状态）
- `inspect_vault`（读取公开文件头身份，用于跨密码库恢复提示）
- `pick_open_file`、`pick_save_file`（Windows）
- `protect_secret`、`unprotect_secret`（Windows DPAPI）

### 7.4 Dart 状态层

`VaultController` 负责：

- 初始化 `VaultApi`、应用数据目录和本地文件状态。
- 管理 `loading / welcome / locked / unlocked / error` 状态。
- 创建、解锁、恢复密钥解锁、Android 指纹/Windows Hello PIN 解锁、锁定。
- 加载/保存本机自动锁定策略，处理应用生命周期、离开计时和恢复时补查。
- 正常修改主密码：界面要求输入当前主密码，核心验证后重封装 VK；恢复密钥保持不变，旧备份仍需要旧主密码或恢复密钥。
- CRUD 后保存并刷新快照。
- 本地导出/导入、WebDAV 恢复、恢复前安全副本。
- 加载/清理本地 Android 指纹和 Windows Hello 绑定状态，并在应用恢复时重新检查 Windows Hello 可用性。

Flutter 页面通过根 `AnimatedBuilder` 订阅控制器。部分页面（备份页、快捷解锁设置、签详情）自行订阅控制器。

## 8. WebDAV 设计

### 8.1 实现

- Dart 侧使用 `http` 发请求，`xml` 解析 `PROPFIND` 多状态响应。
- 只允许 `https`；默认使用系统 TLS 信任链。
- Basic Auth；使用应用专用密码。
- 操作：
  - 先 `PROPFIND Depth: 0` 探测目录；不存在再 `MKCOL`；不同服务商对“已存在”返回 405/400/301/302，会再次探测确认，避免误判。
  - `PROPFIND Depth: 1`：列出 `.pwb` 文件，解析 `href`、`getcontentlength`、`getlastmodified`。
  - `PUT`：上传唯一时间戳文件名，不覆盖已有备份。
  - `GET`：下载所选备份。
  - `DELETE`：删除所选备份；发送前重新执行在线列表校验。
- 远程列表按修改时间倒序；只显示 `.pwb` 文件。
- WebDAV 时间按 HTTP 日期解析（UTC）；界面统一转换为本机时区后显示。
- 同步快照超过 30 份时自动清理到约 20 份；手动删除由客户端校验至少保留 1 份备份，手动备份不自动清理。

### 8.2 凭证

- `webdav.json` 只保存 `server_url`、`username`、`directory` 和 `password_protected`。
- Windows 使用当前用户 DPAPI 保护密码；Android 使用应用专属 Android Keystore AES-GCM 密钥保护密码。
- 明文密码只在输入、上传或恢复流程的内存中使用，不写入配置文件。
- 更换 Windows 用户、清除 Android Keystore 或迁移数据到另一台机器后，受保护密码无法解开，需要重新输入。

### 8.3 测试

`WebDavClient` 支持注入 `http.Client`，测试中启动一个本地 HTTPS 自签名 WebDAV mock 服务，验证：

- 认证；
- 目录创建；
- 上传；
- PROPFIND 列表；
- 下载字节一致。
- 服务器地址中的空 query/fragment 后缀（`/?#`）必须被清除；部分服务端会因此返回 400。

已使用真实 WebDAV 服务联调：目录创建、上传、列表、下载和清理均通过。Nextcloud、自签名证书服务仍需按各自环境验证。

### 8.5 云端删除校验

- 删除入口位于解锁后的云端备份列表，以及欢迎页/解锁页的“从云端恢复”列表；两者都只允许删除 `.pwb` 文件。
- `WebDavClient.deleteBackup()` 不信任界面缓存的列表，而是先重新 `PROPFIND` 获取最新云端列表。
- 若最新列表少于 2 份，直接拒绝删除，保证至少留下 1 份云备份。
- 若目标文件名不在最新列表中，拒绝删除，避免误删同名变化或已被其他客户端删除的对象。
- 校验通过后才发送 `DELETE`，成功状态为 `200/204`；删除后重新拉取列表刷新界面。
- 界面在缓存列表少于 2 条时禁用删除按钮；客户端校验作为最终防线。并发删除导致目标消失时，校验会失败并刷新在线列表。

### 8.4 直接云端恢复

- 欢迎页和解锁页都提供“从云端恢复”入口，打开独立的 `CloudRestorePage`。
- 该页面用于锁定/全新状态，不读取已保存的 WebDAV 配置；用户需要手动输入地址、用户名、应用专用密码和目录。
- 连接成功后读取远程 `.pwb` 列表，用户选择备份后下载字节，再带着 `initialName` / `initialBytes` 进入统一的 `RestorePage`。
- `RestorePage` 会先检查备份文件头和当前本地文件的 `vault_id`；属于另一个密码库时显示明确警告，云端恢复列表本身不做静默过滤，因为新设备必须能选择另一台设备上传的备份加入。
- 主密码/恢复密钥验证、替换本地数据和自动生成 `lunabox.pwb.pre-restore` 的逻辑与本地导入完全一致。
- 在全新设备上，DPAPI/Keystore 中没有旧凭据，因此 WebDAV 密码需要重新输入；连接配置保存后，后续启动可直接使用。
- 锁定/欢迎状态下不读取、不显示已保存的 WebDAV 配置；即使用户之前保存过连接，直接云端恢复也要手动重输。
- 锁定状态切换时，根导航器会关闭所有已压栈的页面/对话框，防止锁定前打开的 WebDAV 设置页停留在解锁页之上。

### 8.6 准实时合并同步

- 同步快照使用 `sync-<vault_id 前 8 位>-<微秒时间戳>.pwb` 命名，与手动备份 `lunabox-…pwb` 分离；两类文件都会显示在云端备份列表和云端恢复列表中，行内标注为“同步快照”或“手动备份”，以便用户确认最新版本已经上传。
- 产品模型是“一个用户可见密码库、多台设备副本”：第一台设备创建，其他设备从云端恢复加入并继承同一个 `vault_id`；独立创建的是两份密码库，自动同步不会合并。
- 一个 WebDAV 目录默认只承载一份密码库。本机第一次向目录上传前（当前库还没有自己的同步快照），同步管理器会检查目录是否已有其他密码库的同步快照；如果没有，再下载目录中最新的手动备份并用 `inspect_vault` 校验 `vault_id`。发现其他密码库时抛出明确错误、拒绝上传，不改变本地数据。
- 同步状态保存在本机 `webdav_sync.json`，记录 `seen_remote`（已处理的同步快照名）、`last_sync_at`、`last_uploaded`、`dirty`、`rebase_pending`、`auto_sync` 和 `interval_seconds`；不包含明文内容或密钥。
- 修改主密码（或恢复密钥重置主密码）后会设置持久化的 `force_upload` 标记并触发自动同步（若已开启且有配置）。该标记不会因一次失败或离线丢失，下一次自动或手动同步会强制上传一份带新主密码封装的快照，成功后清除。
- 触发时机：解锁成功、应用回到前台（30 秒节流）、本机编辑后 5 秒防抖、手动「立即同步」以及前台解锁状态下的定时检查。定时检查默认 300 秒，可设为 0（仅事件触发）、60、300 或 900 秒；自动同步可整体关闭。
- 请求预算：每次定时检查只做一次 `PROPFIND` 列表请求；首次连接、目录失效或恢复基线时可能额外探测目录。列表里没有未见过的同步快照时不下载；上传后把本文件名写入 `seen_remote`，不重复下载。网络失败按 1/5/15 分钟退避，单飞执行；上传前只读本地文件，不上传任何密钥。
- 合并由 Rust `pwb-core::merge_payloads` 完成：条目/分类按 UUID 并集；同 ID 修改取 `updated_at` 较新者，同一秒内内容冲突时按确定性内容顺序裁决并为落败条目生成由内容哈希派生 UUID 的「冲突副本」；删除使用 `VaultPayload.deleted_items` / `deleted_categories` 墓碑，同一秒的删除优先于编辑；分类树合并后修复悬空父级、环、超过三级深度以及指向已删分类的条目；本机设置与文件头（主密码封装、恢复密钥封装）保持不变。
- 每次自动同步先拉取并合并未见的同步快照，再根据合并报告的 `local_newer`（合并后的本地数据是否包含远端没有的数据）决定是否上传；本地只是追平远端时不上传，避免无意义的 PUT。
- 手动「立即同步」在没有未见快照时还会下载最新一份已处理的同步快照再合并核对一次；若本地仍较新（`local_newer=true`）或本地有未上传修改，就上传一份新的同步快照。
- 同步完成（上传或合并）后，备份设置页会自动重新列出云端备份，最新同步快照显示在列表顶部。界面不再提供单独的「创建云端备份」按钮，云端上传统一由同步流程完成；历史上遗留的 `lunabox-…pwb` 手动备份仍会显示并支持恢复/删除。长期离线归档使用本地导出。
- 主密码修改成功提示显示在「主密码」区域内、设置标题上方，不再占用页面顶部提示。
- 远端快照必须与本地 `vault_id` 相同且能被本地 VK 解密；其他密码库的快照会跳过并记录错误。payload 新增墓碑字段使用 `serde(default)`，payload schema 版本保持 1；旧版客户端回写会丢弃未知字段，因此参与同步的设备需要升级到支持墓碑的版本。
- 自动同步快照超过 30 份时按文件名时间戳清理旧快照，保留约 20 份。手动云端备份的删除校验规则保持不变。
- 合并使用秒级 `updated_at` 做最后写入者裁决，尚未实现字段级合并或版本向量；WebDAV 没有推送，同步延迟取决于解锁/回前台/编辑触发或定时检查间隔。

## 9. Android 实现

### 9.1 平台通道

`MainActivity` 注册 `pwb/native` MethodChannel，支持：

- `getFilesDir`
- `pickOpenFile`
- `saveBackup`
- `biometricAvailable`
- `biometricEnroll`
- `biometricUnlock`
- `biometricDelete`
- `protectSecret`
- `unprotectSecret`

### 9.2 原生库加载

- APK 包含 Rust `libpwb_ffi.so`（arm64-v8a、armeabi-v7a、x86_64）。
- `MainActivity` 的静态初始化调用 `System.loadLibrary("pwb_ffi")`。
- Dart 侧用 `DynamicLibrary.open('libpwb_ffi.so')` 通过已加载的模块获取函数。
- Rust 核心构建脚本额外为 x86 构建了 `.so`，用于调试和模拟器路径。

### 9.3 文件选择

- 导入：`ACTION_OPEN_DOCUMENT`，选中 URI 复制到应用 cache 的 `import-<timestamp>.pwb`，再交给 Dart 读取。
- 导出：`ACTION_CREATE_DOCUMENT`，Dart 传入 `ByteArray`，原生写入目标 URI。
- `android:allowBackup="false"`，避免系统自动备份密码库/指纹状态。
- 需要 `INTERNET` 与 `USE_BIOMETRIC` 权限。

### 9.4 WebDAV 密码存储

- 应用内生成/使用 `pwb_webdav_credentials_v1` Keystore 密钥，AES-GCM 加密 WebDAV 密码。
- token 格式为 `v1:<base64 iv>:<base64 ciphertext>`，写入 `webdav.json` 的 `password_protected`。
- Keystore 中没有对应密钥或解密失败时，返回空密码，要求用户重新输入并保存。
- 该密钥不要求每次使用都做生物识别，避免后台备份流程被指纹提示打断；生物识别密钥单独用于保护密码库。

### 9.5 指纹

详细流程见 [android-fingerprint.md](android-fingerprint.md)。核心点：

- `minSdk = 29`。
- Rust 生成 32 字节随机设备密钥 DK 并封装 VK。
- Android Keystore 生成不可导出的 AES-GCM 密钥，要求每次使用强生物识别，绑定 `setInvalidatedByBiometricEnrollment(true)`。
- BiometricPrompt + `CryptoObject` 加密/解密 DK。
- 本机 `biometric.json` 记录 Keystore 密文和 Rust 封装的 VK。
- 恢复备份、禁用功能、Keystore 失效、替换密码库时删除本地绑定。
- 指纹不进入 `.pwb`，不进入 WebDAV。
- 启用指纹后，Android 解锁页在首次出现以及应用从后台重新打开时会自动调用 BiometricPrompt；取消后不会在当前解锁页反复弹出，用户仍可点击按钮重试或输入主密码。

## 10. Windows 实现

- 不引入 Flutter 插件，避免 Windows 插件符号链接要求。
- Rust `pwb-ffi` 通过 `rfd` 提供本地打开/保存文件对话框。
- Flutter 通过 `pwb/window` MethodChannel 把当前主题传给 Windows runner：`setWindowTheme` 携带明暗标记、标题栏颜色、文字颜色、强调色、图标前景色和边框颜色。
- Runner 使用 DWM `DWMWA_USE_IMMERSIVE_DARK_MODE` 让标题栏跟随应用明暗主题；Windows 11 上同时设置 `DWMWA_CAPTION_COLOR`、`DWMWA_TEXT_COLOR`、`DWMWA_BORDER_COLOR`，使标题栏颜色跟随应用配色。Windows 10 只支持系统级标题栏明暗模式，不能任意指定标题栏颜色。
- 窗口图标和任务栏图标使用 LunaBox Logo（圆角盒子、月牙、星点）：可执行文件资源使用静态 ICO；运行时用 GDI+ 按当前主题的强调色、对比色和第三色重新生成 32/64px 图标，再通过 `WM_SETICON` 更新。
- `WindowThemeService` 在主题、配色或系统明暗变化时同步到原生层；更新失败不会影响应用主题本身。
- CMake 将 `app/native/windows/pwb_ffi.dll` 安装到 Windows 可执行文件同目录。
- 数据目录优先取 `LUNABOX_APPDATA`（测试/调试覆盖），其次 `APPDATA`、`LOCALAPPDATA`、`USERPROFILE`、当前目录，直到找到可写目录。
- Release 便携包为 `app/build/windows/x64/runner/Release` 的 zip。
- Windows PIN 快速解锁使用 Windows 自己的 PIN，通过桌面互操作接口 `UserConsentVerifierInterop.RequestVerificationForWindowAsync` 验证；应用不保存系统 PIN。
- 某些 Windows 构建的注册激活工厂只暴露静态 WinRT 接口，直接按 interop IID 请求会得到 `E_NOINTERFACE`。实现会在直接请求失败后加载 `Windows.Security.Credentials.UI.UserConsentVerifier.dll`，调用其 `DllGetActivationFactory`，再查询 `IUserConsentVerifierInterop`；该模块句柄在进程生命周期内保持加载。
- `windows_hello_available` 通过 `UserConsentVerifier.CheckAvailabilityAsync` 检查当前 Windows 用户是否可用，并返回 `available`、`device_not_present`、`not_configured`、`disabled_by_policy`、`device_busy` 或 `error`；设置页在不可用时显示系统设置指引，并允许重新检查。
- 启用时先由 Windows Hello 验证用户，再用 `biometric_prepare` 生成 32 字节随机设备密钥和 Rust 封装的 VK。设备密钥经 Windows DPAPI 保护后，与封装 VK 一起保存到本机 `windows_hello.json`。
- 解锁时先通过 Windows Hello 系统验证，再用 DPAPI 解出设备密钥，最后调用 `biometric_unlock` 解封密码库。设备密钥、封装 VK 和该文件都不进入 `.pwb` 或 WebDAV。
- 恢复备份、重新创建密码库或停用 Windows PIN 会清除绑定。应用回到前台时会重新检查 Windows Hello 可用性，方便用户在 Windows 设置中配置 PIN 后回到应用启用。

## 11. 安全模型与边界

### 11.1 防护目标

- 云存储/WebDAV 被攻破时无法读取账号密码。
- 本地文件泄露时，没有主密码或恢复密钥无法解密。
- 恢复密钥不依赖主密码，可用于主密码遗忘/换设备。
- Android 指纹和 Windows Hello PIN 只是本机解锁快捷方式，不能作为跨设备恢复凭据。
- WebDAV 不包含主密码、恢复密钥、指纹材料。
- WebDAV 密码不以明文落盘，Windows/Android 分别由 DPAPI/Keystore 保护。

### 11.2 不在防护范围内的风险

- 已解锁设备的恶意软件、键盘记录、截屏、无障碍服务、内存读取。
- 「便捷」模式不因失焦/最小化自动锁定，适合同一系统用户的个人设备，不适合共享或无人看管的设备。
- Windows Hello PIN 是应用本机解锁门禁，设备密钥仍由 Windows DPAPI 保护；拥有同一 Windows 用户完整会话和文件访问能力的人可能在应用外绕过 UI 门禁，应与系统锁屏、磁盘加密一起使用。Windows 未配置 PIN 或被策略禁用时，应用只能回退到主密码。
- 用户主密码过弱导致的离线猜测。
- 用户把密码/恢复密钥泄露给第三方。
- WebDAV 账号密码泄露导致云端文件被删除/覆盖（密文仍不可解）。
- 云端服务商拒绝服务或恶意删除文件。
- 云盘/WebDAV 服务商看到文件大小、数量、上传时间等元数据。
- 已泄露主密码后，旧备份仍可能被解密；改密码不等于轮换 VK。
- 当前没有防回滚/防云端返回旧版本机制。
- 当前没有安全删除云端历史版本的能力。
- 同步时旧版客户端可能回写不含墓碑的 payload，导致已删除条目被复活；参与同步的设备必须升级。
- 并发修改按秒级 `updated_at` 裁决，同一秒外的冲突不会保留双方内容（仅同秒条目冲突生成冲突副本）；分类冲突不保留副本。

### 11.3 需要审计的组件

- Argon2id / XChaCha20-Poly1305 / HKDF 调用参数和 AAD 绑定。
- FFI 字符串生命周期、panic 边界、会话并发。
- Kotlin Keystore/BiometricPrompt/WebDAV 凭据回调与错误处理。
- Windows DPAPI 保护和清理。
- WebDAV XML 解析和网络错误处理。
- Windows 文件对话框和原子文件替换。

## 12. 测试与验证

- Rust 测试位于 `crates/pwb-core` 和 `crates/pwb-ffi`，覆盖格式解析、恢复码、密钥封装、CRUD、主密码修改、合并/冲突/墓碑、跨库拒绝、FFI、DPAPI 和 Windows Hello 可用性。
- Flutter 测试位于 `app/test`，覆盖控制器、FFI 桥、WebDAV 客户端（本地 HTTPS mock）、同步状态、恢复身份检查、目录归属保护、锁定策略计时、Android 指纹自动弹出、Windows PIN 解锁入口、恢复密钥复制重试和 Android/Windows 布局。
- 测试命令、Windows 原生 DLL 准备和隔离 `LUNABOX_APPDATA` 的要求见 [README](../README.md)。
- 已使用真实 WebDAV 服务做过目录创建、上传、列表、下载和清理联调。
- 尚未完成：
  - 实体 Android 指纹自动弹出/取消/失效完整流程（启用与解锁已在实际设备上验证）；
  - 真实 Windows 设备上的 Windows Hello PIN 启用、系统弹窗、取消和失效 UI 人工点验；
  - 两台设备通过真实 WebDAV 的多轮自动/手动同步、配额退避和恢复基线联调；
  - Nextcloud/自签名证书 WebDAV 兼容性；
  - Android SAF 导入/导出的真机全流程；
  - 独立安全审计与正式发布签名。

## 13. 兼容性与后续工作

### 13.1 未来平台

- `.pwb` 格式、Rust 核心、FFI 命令协议、WebDAV 客户端均可复用。
- iOS/macOS/Linux 仍需要：
  - Flutter 平台构建；
  - 平台文件选择器；
  - 平台安全存储；
  - 平台生物识别适配；
  - 打包、签名和发布流程。
- 鸿蒙目前不在范围内。

### 13.2 优先改进项

1. 扩展现有 WebDAV 错误恢复测试和 Nextcloud/自定义 CA 兼容性。
2. Windows Hello PIN 实体机点验、未配置 PIN 时的设置引导和策略禁用场景。
3. Android 指纹实体机验证与失败场景测试。
4. 云端备份保留/清理策略。
5. VK 轮换与旧备份安全处理。
6. Release 签名、安装器、自动更新策略。
7. 独立安全评审与渗透测试。
8. 同步字段级合并、版本向量/防回滚和后台推送（当前仅前台准实时）。
