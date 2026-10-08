# 打包与发布

本文覆盖两件事：

1. Android 一键打包 APK
2. iOS 签名与发包到 TestFlight（测试计划）

---

# 一、Android

## 1.1 一键打包

```bash
./scripts/build_apk.sh                 # 正式包（默认 release），打到 dist/
./scripts/build_apk.sh --split-per-abi # 按 ABI 拆包，体积更小
./scripts/build_apk.sh --debug         # 调试包
./scripts/build_apk.sh --open          # 打完自动打开产物目录（macOS）
```

全部参数：

| 参数 | 说明 |
|---|---|
| `--release` / `--debug` / `--profile` | 构建模式，默认 `release` |
| `--split-per-abi` | 按 ABI 分别打包（arm64-v8a / armeabi-v7a / x86_64） |
| `--out <目录>` | 产物输出目录，默认 `./dist` |
| `--version <x.y.z>` | 覆盖 versionName（默认取 `pubspec.yaml`） |
| `--build-number <n>` | 覆盖 versionCode（默认取 `pubspec.yaml`） |
| `--flavor <名称>` | 指定 flavor（需项目已配置 productFlavors） |
| `--clean` | 构建前先 `flutter clean` |
| `--open` | 完成后打开产物目录 |

产物命名：`dist/weaknet-<版本名>+<版本号>-<abi>.apk`，例如
`weaknet-1.0.0+1-arm64-v8a.apk`、`weaknet-1.0.0+1-universal.apk`。

脚本结束会打印每个包的**大小与 SHA256**，便于分发时核对。

## 1.2 首次配置正式签名

项目默认**没有**配置正式签名。未配置时 release 包会回退到 debug 签名（脚本会给出警告），
这种包**不能用于分发或上架**。

生成一次即可：

```bash
./scripts/gen_keystore.sh
```

它会：

- 生成 `android/weaknet-release.jks`（RSA 2048，有效期 10000 天）
- 写出 `android/key.properties`

也可以非交互执行：

```bash
KEY_STORE_PASSWORD=xxx KEY_PASSWORD=xxx ./scripts/gen_keystore.sh --alias weaknet
```

> ⚠️ **务必备份 `.jks` 与两个密码**。丢失后无法再对同一个应用发布更新，
> 只能更换包名重新上架。
>
> `android/key.properties`、`*.jks`、`*.keystore` 已在 `android/.gitignore` 中，
> 不会进入版本库。

配置完成后 `android/app/build.gradle` 会自动读取，重新执行 `./scripts/build_apk.sh` 即为正式签名包。

> **`storeFile` 的路径是相对 `android/app` 的**（Gradle 以该模块目录为基准解析）。
> keystore 放在 `android/` 下时，必须写成 `storeFile=../weaknet-release.jks`；
> 只写文件名会被解析成 `android/app/weaknet-release.jks` 从而报
> `Keystore file ... not found for signing config 'release'`。
> `gen_keystore.sh` 会自动写入正确路径，`build_apk.sh` 也会在构建前校验一次。

验证 APK 确实用了正式签名（而不是回退的 debug 签名）：

```bash
~/Library/Android/sdk/build-tools/*/apksigner verify --print-certs \
  dist/weaknet-1.0.0+1-universal.apk | grep "certificate DN"
# 应输出 CN=WeakNet, ...（debug 签名会显示 CN=Android Debug）
```

## 1.3 安装到测试机

```bash
adb install -r dist/weaknet-1.0.0+1-universal.apk
```

`adb` 若不在 PATH 中，macOS 默认位于
`~/Library/Android/sdk/platform-tools/adb`。

---

# 二、iOS：签名与 TestFlight 发包

## 2.0 前置条件

- **付费 Apple Developer Program 账号**（个人 $99/年或组织）。免费账号**不能**使用
  Network Extension，也无法上传 TestFlight。
- 本仓库当前的签名信息（已完成，无需改动）：

| 项 | 值 |
|---|---|
| Team ID | `WA2Z7LT7XX` |
| 主 App Bundle ID | `com.awu.weaknet` |
| 扩展 Bundle ID | `com.awu.weaknet.tunnel` |
| App Group | `group.com.awu.weaknet` |
| 签名方式 | `CODE_SIGN_STYLE = Automatic`（自动签名） |
| 部署目标 | iOS 15.0 |

## 2.1 在 Apple Developer 后台注册标识

打开 <https://developer.apple.com/account/resources/identifiers>，注册**两个** App ID：

| 注册项 | Identifier | 必须勾选的能力 |
|---|---|---|
| 主 App | `com.awu.weaknet` | **Network Extensions**、**App Groups** |
| 扩展 | `com.awu.weaknet.tunnel` | **Network Extensions**、**App Groups** |

要点：

- **Network Extensions** 里勾 `Packet Tunnel Provider`（与两个 target 的
  `PacketTunnel.entitlements` / `Runner.entitlements` 中声明的
  `com.apple.developer.networking.networkextension = packet-tunnel-provider` 对应）。
- 在 <https://developer.apple.com/account/resources/identifiers/list/applicationGroup>
  创建 App Group `group.com.awu.weaknet`，并**同时绑定到上面两个 App ID**。
- 扩展的 Bundle ID 必须以主 App 的 Bundle ID 为前缀（这里是 `com.awu.weaknet.tunnel`，
  以 `com.awu.weaknet` 开头 ✓）。这是扩展能被正确签名的硬性要求。

## 2.2 证书与描述文件

**推荐做法：交给 Xcode 自动签名。** 项目已是 `CODE_SIGN_STYLE = Automatic` +
固定 `DEVELOPMENT_TEAM`，用 Xcode 打开一次工程即可自动创建证书与描述文件：

```bash
open ios/Runner.xcworkspace
```

Xcode → 选中 `Runner` target → Signing & Capabilities：

- 确认 Team 正确
- 确认 `PacketTunnel` target 的 Signing 也已选中同一 Team
- 若报 capability 缺失，先完成 2.1 的注册

**手动做法**（不推荐，但需要时）：

1. 创建 `Apple Distribution` 证书
2. 为上表两个 Bundle ID 各创建一份 **App Store** 类型描述文件
3. 描述文件必须包含 Network Extensions 与 App Groups 两项能力

> 描述文件是**按 Bundle ID 各一份**的。只配主 App 的描述文件，扩展会签名失败。

## 2.3 在 App Store Connect 建立 App 记录

<https://appstoreconnect.apple.com> → 我的 App → 新建 App：

- 平台 iOS
- 名称、主要语言、Bundle ID 选 `com.awu.weaknet`
- SKU 自定义（如 `weaknet-ios`）

**首次上传前必须先建好这条记录**，否则上传会因找不到对应 App 而失败。

## 2.4 打 ipa

```bash
fvm flutter build ipa --release
```

产物：

- `build/ios/ipa/*.ipa`
- `build/ios/archive/Runner.xcarchive`

默认 `--export-method app-store`（用于 TestFlight / 上架）。其他可选值：

| 取值 | 用途 |
|---|---|
| `app-store` | 上传 App Store Connect（**TestFlight 用这个**） |
| `ad-hoc` | 装到已注册 UDID 的设备（需 Distribution 证书） |
| `development` | 只装到开发设备 |

覆盖版本号：

```bash
fvm flutter build ipa --build-name 1.1.0 --build-number 2
```

> 每次上传的 `--build-number` 必须**递增且唯一**，否则 App Store Connect 会拒绝。

## 2.5 上传到 App Store Connect

三种方式，任选：

**方式 A：Xcode Organizer（最稳，推荐首次使用）**

Xcode → Window → Organizer → 选中刚生成的归档 → Distribute App →
App Store Connect → Upload。

**方式 B：Transporter（Apple 现在主推的方式）**

从 Mac App Store 安装 Transporter，把 `build/ios/ipa/*.ipa` 拖进去 → Deliver。

**方式 C：命令行 altool**

```bash
IPA=build/ios/ipa/*.ipa

xcrun altool --validate-app -f $IPA \
  -t ios --apiKey <KEY_ID> --apiIssuer <ISSUER_ID>

xcrun altool --upload-app -f $IPA \
  -t ios --apiKey <KEY_ID> --apiIssuer <ISSUER_ID>
```

`--apiKey` / `--apiIssuer` 来自 App Store Connect → 用户与访问 → 集成 → App Store Connect API 密钥。
也可用 `-u <Apple ID> -p <App 专用密码>`（在 appleid.apple.com 生成）。

> 上传工具对 Xcode 版本有要求（2026 年起需 Xcode 14 以上；iOS App 与扩展需用
> Xcode 26 以上构建）。本项目实测 Xcode 26.3，满足要求。

## 2.6 让测试员测起来（TestFlight）

上传成功后，构建需要 **Apple 处理数分钟到一小时**（处理完会收到邮件），
之后才会出现在 App Store Connect 的 TestFlight 页。

| 测试员类型 | 人数上限 | 是否需要审核 | 说明 |
|---|---|---|---|
| 内部测试员 | 100 | 否 | 需是 App Store Connect 用户；处理完即可安装 |
| 外部测试员 | 10000 | **是**（Beta App Review） | 通过邮件/公开链接邀请 |

流程：TestFlight → 选择构建 → 填写「测试信息」（测试重点、联系邮箱）→ 添加测试员 → 分发。
外部测试首次分发需要走一次简版审核。

测试员在 iPhone 上装 **TestFlight** App，用邀请里的兑换码或公开链接安装。

## 2.7 本项目的特有注意事项

### 1. 扩展的版本号跟随 Flutter 版本（已修复）

`ios/PacketTunnel/Info.plist` 用的是 `$(MARKETING_VERSION)` / `$(CURRENT_PROJECT_VERSION)`。
这两个值原先在 `PacketTunnel` target 里是**硬编码**的（`1.0.0` / `1`），且该 target
没有 `baseConfigurationReference`，读不到 Flutter 生成的版本文件。

对比 `Runner` target 用的是 `$(FLUTTER_BUILD_NUMBER)`，会跟随 `pubspec.yaml`。
于是扩展的版本会**冻在 1.0.0(1)**，一旦 `pubspec.yaml` 的版本改成比如 `1.1.0+2`，
主 App 是 1.1.0(2) 而扩展仍是 1.0.0(1)，App Store Connect 会以版本不匹配直接拒绝上传
（`ITMS-90473` 一类）。

**现已修复**：新增 `ios/PacketTunnel/Tunnel.xcconfig`（内容为
`#include "../Flutter/Generated.xcconfig"`），并把它设为 PacketTunnel 三个构建配置
（Debug / Release / Profile）的 base configuration，同时把两处改为
`$(FLUTTER_BUILD_NAME)` / `$(FLUTTER_BUILD_NUMBER)`，与 Runner 完全一致。

验证方式（覆盖版本号后比对两端产物）：

```bash
fvm flutter build ios --debug --no-codesign --build-name 9.9.9 --build-number 42
plutil -extract CFBundleShortVersionString raw build/ios/iphoneos/Runner.app/Info.plist
plutil -extract CFBundleVersion raw build/ios/iphoneos/Runner.app/Info.plist
plutil -extract CFBundleShortVersionString raw \
  build/ios/iphoneos/Runner.app/PlugIns/PacketTunnel.appex/Info.plist
plutil -extract CFBundleVersion raw \
  build/ios/iphoneos/Runner.app/PlugIns/PacketTunnel.appex/Info.plist
```

实测两端均为 `9.9.9` / `42`。**今后改版本只需改 `pubspec.yaml` 一处。**

### 2. 未声明加密合规，每次上传都会被问

`Runner/Info.plist` 没有 `ITSAppUsesNonExemptEncryption`。本项目仅使用系统 HTTPS，
属于豁免情形，建议加上：

```xml
<key>ITSAppUsesNonExemptEncryption</key>
<false/>
```

加上后上传时不再需要逐个构建回答加密问题。

### 3. 扩展与主 App 的关系

- 两个 target 都必须签名，且**各需一份描述文件**。
- 两边的 App Group 必须写同一个 `group.com.awu.weaknet`，否则 App 与扩展之间
  的统计回传会读不到数据（表现为界面一直在「未运行」）。
- 扩展的 `NSExtensionPointIdentifier` 必须是 `com.apple.networkextension.packet-tunnel`（已配置）。

### 4. 卸载重装会清空 VPN 授权

iOS 会随 App 卸载一并删除其 VPN 配置。**重装后首次启动隧道，必须由用户在
设备上点一次「允许」**，否则 `NETunnelProviderManager.saveToPreferences` 会一直等待、
表现为启动隧道卡住。自动化测试时不要用卸载重装来「清理环境」。

### 5. 首次启动会弹系统授权框

正常行为。用户点「允许」后，配置会持久保存，后续启动不再询问。

## 2.8 其他分发方式

| 方式 | 适用 | 限制 |
|---|---|---|
| TestFlight | 内部/外部测试（**本文推荐**） | 外部测试需过 Beta 审核；构建 90 天有效 |
| Ad Hoc | 小范围内测 | 需收集设备 UDID 并注册（每年 100 台）；证书一年一换 |
| 企业分发（In-House） | 公司内部大规模 | 需 **Apple Developer Enterprise Program**（$299/年，且审核严格） |

---

# 三、版本号约定

Android 与 iOS 的版本都来自 `pubspec.yaml` 的 `version:` 字段（`x.y.z+build`）：

- `x.y.z` → Android `versionName` / iOS `CFBundleShortVersionString`
- `build` → Android `versionCode` / iOS `CFBundleVersion`

发布新构建时：

1. 修改 `pubspec.yaml` 的 `version`（主 App 与扩展的版本号都会跟随，无需改别处）
2. Android：`./scripts/build_apk.sh`
3. iOS：`fvm flutter build ipa --release`，然后上传
