# 指尖记忆 · SR116 Flutter App（iPhone 17 Pro 本地真机安装指南）

本项目位于仓库下的 `ringmind_app/` 目录，**无需购买 $99/年苹果开发者账号**，用 macOS 上的 **Xcode + 免费个人 Apple ID** 即可直接 USB 线安装到你的 iPhone 上运行（免费自签证书有效期 7 天，到期插线点一次运行即可无损续签，本地 SQLite 日历与音频数据完整保留）。

---

## 第一步：切换 Xcode 开发者路径并安装 CocoaPods（只需执行一次）

打开 Mac「终端」，执行：

```bash
# 1. 把系统默认开发者目录指向已安装的 Xcode.app（需要输入 Mac 开机密码）
sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
sudo xcodebuild -runFirstLaunch

# 2. 安装 CocoaPods（iOS 原生插件链接工具）
brew install cocoapods
```

> 注：请确保本机已安装 Flutter 3.x SDK 并将其加入 `PATH`。

---

## 第二步：用 Xcode 自动签名并装进 iPhone 17 Pro

1. 用数据线将 **iPhone 17 Pro** 连接到这台 Mac，在手机上点「信任此电脑」，并在 iPhone 的「设置 → 隐私与安全性 → 开发者模式」中开启**开发者模式**。
2. 在终端运行：
   ```bash
   cd ringmind_app
   flutter pub get
   cd ios && pod install && cd ..
   open ios/Runner.xcworkspace
   ```
3. 在打开的 Xcode 中：
   - 左侧点选 `Runner` → `Signing & Capabilities`；
   - 勾选 `Automatically manage signing`；
   - `Team` 下拉框选择你已登录的个人 Apple ID（Personal Team）；
   - 将 `Bundle Identifier` 改为唯一值（例如 `com.yourname.sr116.ringmind`）；
   - 顶部设备下拉菜单选中你的 **iPhone 17 Pro**，点击左上角 **▶ Run**（或直接在终端跑 `flutter run`）。
4. 首次安装后，在 iPhone 上前往「设置 → 通用 → VPN 与设备管理」信任你的个人开发者证书即可直接打开使用。

---

## 第三步：零联网导入纯离线 AI 模型（可选，不导入也能直接跑演示与规则引擎）

因为 `Info.plist` 已开启 `UIFileSharingEnabled`，你可以直接用 **Mac 访达（Finder）→ 你的 iPhone → 文件 → 指尖记忆 SR116**，或在 App 内「设置 → 纯离线端侧模型管理 → 导入文件」导入以下开源离线权重：

1. **离线语音转文字（SenseVoice-Small INT8，约 240 MB）**：
   - 将 `model.int8.onnx` 与 `tokens.txt` 放入 App 文档目录的 `models/asr/`（或在设置页点击「导入文件」分别选择这两个文件）。
2. **离线轻量归纳模型（Qwen2.5-0.5B / 1.5B GGUF，约 380–980 MB）**：
   - 将 `.gguf` 权重文件放入 `models/slm/`（或在设置页点「导入 GGUF」）。

---

## 第四步：语音遥控电脑端 T3 Code Server（可选）

1. 在电脑端启动你的 `t3code` Server（局域网 IP、Tailscale 私有 IP 或 Cloudflare Tunnel 域名均可）。
2. 打开 App 底部 **「戒指」Tab → 「T3 Code 电脑端语音遥控」**，填入 Server 地址与配对 Token 点击连接（没有启动 Server 也可以直接点「演示模式连接」先体验完整工作流）。
3. 对着 SR116 戒指说出固定口令：
   - `指令，电脑：用 Codex 跑一遍协议单元测试`
   - `指令，创建任务：维生素D3，每两天中午12点半`
   - `打卡，降压药1片`
