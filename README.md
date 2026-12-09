# Win11ARM-iPad

iPadOS 27+ / A14+ 上**无 JIT**运行精简版 Windows 11 专业版 ARM64 的 iPad App。

引擎是 UTM SE（`iOS-SE` scheme，QEMU TCG 线程解释器 TCI），构建时注入一层 kiosk UI。触控、外接键鼠、SPICE 音频、VirtIO/NVMe、UEFI/TPM 全部复用 UTM 的成熟实现，不申请 JIT 权限，可直接侧载。

## 行为

- **首次启动**：配置界面（内存 2048–16384 MiB、CPU 核心、分辨率、桥接网络、音频、TPM/Secure Boot、镜像信息）。
- **已配置后启动**：黑底页面显示 `Press any volume button to configure.` + 5 秒倒计时。
  - 5 秒内按任意音量键 → 取消启动并打开配置页。
  - 不按 → 5 秒后自动 boot。
- **启动后**：右下角浮动键盘按钮，点击切换系统键盘。

## 镜像（ slim ）

构建机上一次性完成：

1. `scripts/fast_download.py` 用 **16 段并发 + 断点续传 + SHA256 校验** 下载微软官方 Windows 11 ARM64 ISO 与 virtio-win 驱动。
2. `image/autounattend.xml` 无人值守安装 Windows 11 Pro ARM64（本地账户、RDP、跳过 TPM/RAM 检查）。
3. `image/debloat.ps1` 精简：移除大部分内置 App、Defender/遥测/Copilot/Widgets/Xbox、关无用服务、装 VirtIO 驱动、CompactOS + ReTrim。
4. `qemu-img convert -pc -O qcow2` 压缩后 **内嵌进 `.app`**，App 首次启动自动复制到沙盒。

最终镜像是可直接启动的系统盘，不需要在 iPad 上安装 Windows。

## 构建

GitHub → Actions → **Build Win11ARM iPad IPA (slim image embedded)** → Run workflow。

runner：`xcode-27`（Apple silicon + Xcode 27 / iOS 27 SDK）。UTM commit 与 TCI sysroot artifact 用 repository variables 钉死，PAT 只存在 Secret `GH_PAT`，**仓库内没有任何明文密钥**。

因为内嵌镜像的 IPA 远超 Actions artifact 的 500 MB 限额，产物按 1800 MB 分片发布到该仓库的 GitHub Release（标签 `slim-b<run number>`）。合并：

```bash
cat Win11ARM-iPad.ipa.part-* > Win11ARM-iPad.ipa
shasum -a 256 Win11ARM-iPad.ipa
```

未签名 IPA，用全能签 / AltStore 侧载。如已装 UTM SE 请先卸载（bundle id 相同）。

## 已知限制

- TCG 解释器比 JIT 慢一个数量级以上；即使精简，Windows 11 ARM 首次进桌面仍需较长时间，Chromium/Electron 多进程栈基本带不动。这是「不 JIT」的固有代价。
- 内存别超过设备 RAM 的一半；UTM 会在超配时弹内存告警。
- 音量键检测基于 `AVAudioSession.outputVolume` KVO；音量已在 0% 或 100% 时单向按键不产生变化，先调到中间值。
- Windows 未激活：使用 KMS 安装密钥，仅用于完成安装，需自行激活。
- 覆盖层沿用 Apache-2.0；UTM 内含 LGPL/GPL（QEMU 等）组件，再分发请遵守其条款。
