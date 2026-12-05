# 链锁账密（vault_chain）

Flutter 双端（Android / iOS）私密账密管理器。核心机制：**随机三因子解锁 + 哈希链式访问痕迹**，数据仅在本机加密存储。

## 一、它如何满足你的需求

| 你的要求 | 实现方式 |
|---|---|
| 管理私密账密 | 按组管理（工作 / 服务器 / 支付…），每组是一个独立加密的“账密层” |
| 5 种方式随机组合解锁 | 人脸、瞳孔、指纹、声音、密钥 5 种因子，每次打开**随机抽 3 种**，顺序通过 |
| 解锁后产生哈希作为使用痕迹 | `H_n = SHA-256( 上次哈希前16位 \| 组ID \| 时间戳 \| 随机数 \| 通过因子 \| 链盐 )` |
| 无法解锁时不产生哈希 | 任一因子连续 3 次失败 → 流程中止，不写任何记录 |
| 解锁后在该账密层留下痕迹 | 哈希写入该组的 `accessLog`，页面可查看 |
| 新哈希必须包含前一次哈希的某一段 | 生成时嵌入 `prevSegment`；验证时重算比对，缺失或不符即拒绝 |
| 哈希广播到其它被锁定的账密层 | 每次解锁后，所有组的 `chainHead` 更新为新哈希；打开前检查“本层链头 == 全局链头” |
| 链被破坏则无法打开 | 从创世哈希重放全部记录，任何删除/篡改都会导致 `ChainBrokenException` |

## 二、安全模型（三层）

1. **库文件层**：整个 `vault.enc` 用 AES-256-GCM 加密。密钥 = `PBKDF2(主口令 + 设备密钥, 120000 轮)`，设备密钥存于系统 Keystore / Keychain —— 库文件被拷到别的手机也解不开。
2. **账密组层**：每组再用 `HKDF(主密钥, 组ID)` 派生独立密钥加密，组与组之间互不可解。
3. **痕迹层**：哈希链（见上表）。“密钥输入”因子使用**独立的解锁密钥**（初始化时设置，与主口令不同）。

## 三、因子说明（瞳孔暂跳过；声音 = 苹果设备端识别 + 声纹；纯本地、无网络）

| 因子 | 状态 | 实现 |
|---|---|---|
| 人脸扫描 | 启用 | Face ID / Face Unlock（`local_auth`） |
| 指纹扫描 | 启用 | Touch ID / 屏下指纹（`local_auth`） |
| 声音扫描 | 启用（双重） | ① 苹果设备端语音识别（Speech 框架，`requiresOnDeviceRecognition`，离线）复述随机挑战短语；② 本地声纹比对（Mel 频谱余弦相似度，阈值 0.82）。两步都过才算通过 |
| 密钥输入 | 启用 | 独立解锁密钥，校验 `SHA-256(密钥 + 链盐)` |
| 瞳孔扫描 | **暂跳过** | 主流手机无虹膜 API，代码保留在 `VaultFactor.iris`，未加入启用集 |

**关于 Siri**：苹果不向第三方 App 开放 Siri 的个人声纹接口。iOS 上可用的官方能力是 Speech 框架的设备端识别，本应用用它做“挑战短语复述”（证明有人真的开口说了这句话），身份判定仍由本地声纹完成。Android 上对应离线语音识别（需系统已装离线语音包，否则该因子失败）。

启用集合在 `lib/core/app_config.dart` 的 `enabledFactors` 中统一切换。

因子数量：每次打开随机抽 **min(3, 本机可用启用因子数)** 种；Android 同时有人脸和指纹的机型，`local_auth` 无法指定用哪一种，系统弹窗由用户选择生物识别方式，两次验证计为两次独立通过。

**网络隔离**

- `pubspec.yaml` 不含任何网络库（http / dio / websocket / share 等）。
- `lib/` 中没有任何网络代码，`test/app_config_test.dart` 会扫描源码与依赖，一旦引入网络访问测试即失败。
- Android manifest 用 `tools:node="remove"` 在合并阶段强制移除 `INTERNET` / `ACCESS_NETWORK_STATE`，即使将来某个插件声明了网络权限也会被剔除。
- iOS 未引入任何需要联网的框架；语音识别强制设备端。

## 三点五、初始化门禁、备份转移与原机销毁

**初始化必须全部验证通过**：首次设置时，先设主口令与解锁密钥、完成 3 段声纹注册，然后人脸、指纹、声音、密钥逐一真实通过（`FactorFlowScreen`），任一因子连续 3 次失败则不能创建保险库。

**备份导出（原机）**，首页右上角“备份与转移”：

1. 从所有“曾打开过”的账密组中随机抽一个（没有任何组被打开过则不允许备份）。
2. 对该组重新走完整随机因子验证，通过后生成一条新哈希 —— 这条哈希就是**导出凭证**，必须等于当前链头。
3. 输入主口令 + 解锁密钥，用 `PBKDF2(主口令 + 解锁密钥, 随机盐)` 派生的密钥加密备份（与设备无关），保存为 `.vcb` 文件。

**导入（新机）**，初始化页“从备份恢复”：

1. 选择 `.vcb` 文件，输入两把密钥解密；`BackupCodec.verifyProof` 校验凭证是链头、来自曾打开过的组、整条链可从创世哈希重放，任一不符拒绝导入。
2. 新机上再次逐一通过全部启用因子。
3. 用新机的设备绑定密钥重新加密落盘，哈希链在新机继续延伸（下一条记录嵌入导入时的链头片段）。

**原机销毁**：导出成功后，在“备份与转移”页点“备份已保存，销毁原机数据”并确认，原机删除加密库、设备密钥、声纹模板与全部痕迹，进入“原机数据已销毁”页；Android 可一键拉起系统卸载（iOS 不允许 App 自行卸载，需手动删除）。

## 四、目录结构

```
lib/
  core/                 # 纯 Dart，可单元测试
    factors.dart        #   5 种因子 + 随机抽取（Random.secure）
    app_config.dart     #   启用因子集合、每次因子数、禁网开关
    hash_chain.dart     #   哈希生成 / 单条验证 / 全链重放
    vault_crypto.dart   #   PBKDF2 / HKDF / AES-GCM
    backup_codec.dart   #   备份加解密、导出凭证校验、随机挑选已打开组
    models.dart         #   VaultState / CredentialGroup / ChainRecord
    vault_repository.dart # 落盘加解密、openGroup、广播链头、链校验、replaceState
    voice_features.dart #   WAV 解析、FFT、Mel 滤波器组、余弦相似度
    voice_text.dart     #   挑战短语、文本相似度
  services/             # 平台桥接
    biometric_service.dart
    voice_service.dart        # 录音 → 声纹
    speech_challenge_service.dart # 苹果设备端语音识别（离线）
    device_secret_store.dart
    wipe_service.dart → system_bridge.dart  # 原机销毁后卸载、离线安装 APK（Android）
  state/vault_controller.dart  # 状态机、门禁、导出/导入/销毁
  ui/                   # 初始化、主口令、首页、因子流程、声音验证、账密组、访问痕迹、备份转移、恢复、设置
test/                   # 32 个单元测试（hash_chain / vault_repository / voice_features / voice_text / backup_codec / app_config）
android/ ios/           # 权限：USE_BIOMETRIC、RECORD_AUDIO、REQUEST_DELETE_PACKAGE、REQUEST_INSTALL_PACKAGES、FaceID、麦克风、语音识别；INTERNET 强制移除
```

## 五、验证状态

| 项目 | 结果 |
|---|---|
| `flutter analyze` | 0 error / 0 warning（仅 2 条 info：Flutter 3.50 对 `material.dart` 的弃用提示、测试文件风格提示） |
| `flutter test` | **32 / 32 通过**：链生成与重放、删记录检测、广播一致性、组独立加密、错误密钥拒绝、声纹算法、挑战短语匹配、启用因子约束、源码无网络访问、备份加解密、凭证伪造/篡改拒绝、新机导入后链延续 |
| Android APK 编译 | **未验证**：本机未安装 Android SDK / Android Studio |
| iOS 编译 | **未验证**：需 macOS + Xcode |

## 六、离线升级（不联网）

- **Android**：首页右上角 ⚙ 设置 → 离线升级 → 选择本地 `.apk`。流程：计算并显示 APK 的 SHA-256 供你与发布说明核对 → 复制到应用缓存目录 → 原生层比对新旧 APK 的**签名证书**（不一致直接拒绝）→ 交给系统安装器。首次使用需在系统设置中允许本应用“安装未知应用”（权限 `REQUEST_INSTALL_PACKAGES`，不是网络权限）。
- 新版 APK 必须用同一个签名证书构建，系统才会覆盖安装并保留数据；换签名会被本 App 和系统同时拒绝。
- 发布时在 README 记录每个版本 APK 的 SHA-256（`Get-FileHash .\app-release.apk -Algorithm SHA256`）。
- **iOS**：通过 App Store / TestFlight 更新，由系统进程下载，本 App 依旧不联网。

## 七、构建步骤（Windows → Android APK）

环境：Flutter 3.50.1 已安装在 `C:\src\flutter`，国内镜像已验证可用。

1. **安装 Android Studio**（提供 SDK 与模拟器）
   1. 打开 https://developer.android.google.cn/studio ，下载 Windows 安装包并安装。
   2. 首次启动 → Standard 安装类型，勾选 Android SDK、SDK Platform、Android Virtual Device。
   3. 安装完成后，在 SDK Manager → SDK Tools 勾选 **Android SDK Command-line Tools** 和 **Google USB Driver**，点 Apply。
2. **接受许可**（PowerShell）
   ```powershell
   $env:ANDROID_HOME = "$env:LOCALAPPDATA\Android\Sdk"
   & "C:\src\flutter\bin\flutter.bat" doctor --android-licenses
   ```
   一路输入 `y`。
3. **把 Flutter 加进 PATH**（当前终端临时生效）
   ```powershell
   $env:PATH = "C:\src\flutter\bin;$env:PATH"
   $env:PUB_HOSTED_URL = "https://pub.flutter-io.cn"
   $env:FLUTTER_STORAGE_BASE_URL = "https://storage.flutter-io.cn"
   ```
   要永久生效：系统设置 → 环境变量 → 用户变量 `Path` 新增 `C:\src\flutter\bin`。
4. **检查环境**
   ```powershell
   flutter doctor
   ```
   Android toolchain 应显示 `[√]`。
5. **编译 APK**
   ```powershell
   cd "C:\Users\gaoji\Doubao\chats\2026-12-03\new-chat\vault_chain"
   flutter build apk --release
   ```
   产物：`build\app\outputs\flutter-apk\app-release.apk`。首次编译会下载 Gradle 与依赖，若卡住请在 `android\gradle\wrapper\gradle-wrapper.properties` 把 `services.gradle.org` 替换为腾讯镜像 `https://mirrors.cloud.tencent.com/gradle/`。
6. **装到手机**：手机开启“开发者选项 → USB 调试”，连接后执行
   ```powershell
   flutter install
   ```
   或直接把 APK 传到手机安装。

## 八、构建步骤（macOS → iOS）

1. 安装 Xcode（App Store），执行 `sudo xcodebuild -license accept`，打开一次 Xcode 安装附加组件。
2. 安装 CocoaPods：`sudo gem install cocoapods` 或 `brew install cocoapods`。
3. `flutter doctor` 确认 Xcode 与 CocoaPods 为 `[√]`。
4. 项目目录先补齐 Podfile（Windows 上生成的工程没有它）：`flutter create --platforms=ios .`，然后 `cd ios && pod install && cd ..`。
5. 真机：Xcode 打开 `ios/Runner.xcworkspace` → Signing & Capabilities 选择你的 Team；然后 `flutter run`。注意：真机需 Apple ID 登录并信任开发者证书。

## 九、使用流程

1. 首次打开 → 设置 **主口令**（≥6 位，启动 App 用）和 **解锁密钥**（≥4 位，作为“密钥输入”因子）→ 录 3 段声音注册声纹 → 逐一通过人脸 / 指纹 / 声音 / 密钥全部验证 → 创建保险库。
2. 之后每次启动 → 输入主口令解密保险库。
3. 首页点“新建账密组” → 创建后点进去 → 系统从启用因子中随机抽取 → 逐一通过 → 显示账密（可显示/隐藏/复制密码、随机生成强密码）。
4. 右上角“历史”查看所有痕迹哈希，并可点“校验链完整性”。
5. 右上角“备份与转移” → 随机抽一个曾打开过的组重新验证 → 加密导出 `.vcb` → 确认后销毁原机数据。
6. 新机安装 → 初始化页“从备份恢复” → 选文件、输两把密钥 → 全部因子验证 → 导入完成。
7. 2 分钟无操作或点右上角锁图标 → 立即锁定，内存中的明文账密清空。

## 十一、测试指南

### A. 自动化测试（本机已通过，无需手机）

```powershell
$env:PATH = "C:\src\flutter\bin;$env:PATH"
cd "C:\Users\gaoji\Doubao\chats\2026-12-03\new-chat\vault_chain"
flutter analyze     # 0 error / 0 warning
flutter test        # 32 个用例
```

### B. 模拟器测试（Android）

模拟器能测：界面流程、账密组管理、指纹/人脸弹窗、哈希链、备份导出与导入、离线升级弹窗。
模拟器不能测：声音因子（没有离线语音识别，也没有真实麦克风声纹），所以用调试开关跳过它。

1. 按第六节安装 Android Studio，Device Manager 新建一台 Pixel 7 / API 34 镜像并启动。
2. 模拟器开启指纹：Extended Controls（`...`）→ Fingerprint → Touch 1，随便录一个；Face 同理。
3. 运行（跳过声音因子，仅调试构建生效）：
   ```powershell
   flutter run --dart-define=VAULT_DEBUG_SKIP_VOICE=true
   ```
4. 按下面清单逐项操作。

### C. 真机测试（Android，正式验收）

1. 手机开启开发者选项 → USB 调试，连接电脑，`flutter devices` 能看到手机。
2. 正式安装：`flutter run --release`（不要带跳过开关）。
3. 手机需已录入指纹或人脸，并装有系统离线语音包（设置 → 系统 → 语言和输入法 → 语音 → 离线识别，下载中文）。
4. 按下面清单逐项操作，声音因子要真实测试。

### D. 测试清单

| # | 操作 | 预期 |
|---|---|---|
| 1 | 首次打开，主口令 < 6 位 | 提示“至少 6 位”，不能继续 |
| 2 | 跳过声音注册直接“开始验证”（真机） | 提示先完成声音注册 |
| 3 | 录 3 段声音 → 开始验证 → 人脸/指纹故意取消 3 次 | 显示“连续 3 次失败”，不能创建保险库 |
| 4 | 全部因子通过 → 创建保险库 | 进入首页，链头显示创世哈希 |
| 5 | 新建两个组，打开组 A（通过全部因子），组 B 不打开 | 首页组 A 显示“上次打开…”，组 B“尚未被打开” |
| 6 | 在组 A 添加账密、显示/隐藏密码、复制 | 正常；锁定再打开后仍需因子验证 |
| 7 | 打开组 A 时在“密钥输入”步骤输错 2 次、第 3 次输对 | 前两次提示可重试，第三次通过 |
| 8 | 打开组 B，查看“访问痕迹”页 | 两条记录，第二条的“← 上次哈希片段”等于第一条哈希前 16 位 |
| 9 | 点“校验链完整性” | ✓ 链完整 |
| 10 | 备份与转移：未打开任何组时点“开始” | 提示无可用的已打开组 |
| 11 | 打开过组后备份：验证阶段故意失败 | 提示未生成凭证，备份中止 |
| 12 | 备份验证通过 → 输密钥 → 保存 .vcb | 文件生成；用文本编辑器打开看不到任何账密明文 |
| 13 | 第二台设备（或模拟器）安装 → 从备份恢复 → 输错密钥 | 拒绝，提示密钥不正确 |
| 14 | 输对密钥 → 全部因子验证 → 导入 | 组与痕迹完整，再打开一组后新记录嵌入导入前的链头 |
| 15 | 原机点“销毁原机数据” → 确认 | 进入“原机数据已销毁”页；Android 弹出卸载确认；重装后数据为空 |
| 16 | 设置 → 离线升级 → 选一个其它 App 的 APK | 提示“签名不一致，已拒绝安装” |
| 17 | 选本 App 旧版/新版同签名 APK | 系统安装器弹出，安装后数据保留 |
| 18 | 真机：用他人声音复述挑战短语 | 设备端识别可能通过，但声纹比对不通过 → 整体失败 |
| 19 | 手机开飞行模式重复 1~17 | 行为完全一致（本 App 不依赖网络） |
| 20 | 停留 2 分钟不操作 | 自动回到主口令页，明文账密清空 |

### E. iOS 真机

需 Mac + Xcode（第七节）。在 Mac 上先执行一次 `flutter create --platforms=ios .` 补齐 Podfile，再 `cd ios && pod install`。重点验证 Face ID、设备端语音识别（设置 → 隐私 → 语音识别 需授权）、备份文件通过“文件”App 保存与选取。

## 十二、已知限制与后续建议

- 瞳孔因子暂未启用。声音因子的“身份”部分仍是 MVP 级声纹，正式版建议换成端侧 ONNX 声纹模型；Android 设备端识别依赖系统离线语音包，缺失时该因子会失败。
- 声音注册模板会随备份一起带到新机；若新机麦克风/语音包差异导致通过率低，可在新机重新注册（当前版本需重新初始化，后续可加“重新注册声纹”入口）。
- 无云同步、无网络；换机只能走“备份与转移”，原机数据销毁后不可恢复。
- 丢掉主口令 = 数据不可恢复，无后门。
- 可加：导出加密备份、自动锁定时长设置、Secure Enclave 保管组密钥。

## 十三、从 GitHub 克隆后必做

仓库里没有二进制文件（图标 PNG、`gradle-wrapper.jar`）和 Xcode 工程模板文件（`project.pbxproj`、`Main.storyboard`、`*.xcconfig`、`*.xcscheme`），它们都可以由 Flutter 工具自动重新生成：

```powershell
git clone https://github.com/wesr99/vault_chain_Biometric-multi-function-management.git vault_chain
cd vault_chain
flutter create --platforms=android,ios --project-name vault_chain .
flutter pub get
flutter analyze
flutter test
```

`flutter create .` 只补缺失文件，不会覆盖本仓库里的 `lib/`、`test/`、`AndroidManifest.xml`、`MainActivity.kt`、`Info.plist` 等已有文件。
