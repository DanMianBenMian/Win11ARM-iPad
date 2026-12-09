# Win11ARM-iPad

iPadOS 27+ / A14+ 上**无 JIT**运行精简版 Windows 11 专业版 ARM64 的 iPad App。

引擎是 UTM SE（`iOS-SE` scheme，QEMU TCG 线程解释器 TCI），构建时注入一层 kiosk UI。触控、外接键鼠、SPICE 音频、NVMe/VirtIO、UEFI/TPM 全部复用 UTM 的成熟实现，不申请 JIT 权限，可直接侧载。

## 行为

- **首次启动**：配置界面（内存 2048–16384 MiB、CPU 核心、分辨率、桥接网络、音频、TPM/Secure Boot、镜像信息）。
- **已配置后启动**：黑底页面显示 `Press any volume button to configure.` + 5 秒倒计时。
  - 5 秒内按任意音量键 → 取消启动并打开配置页。
  - 不按 → 5 秒后自动 boot。
- **启动后**：右下角浮动键盘按钮，点击切换系统键盘。

## 两段式构建（镜像在 IPA 构建完成后才注入）

1. **Build Win11ARM iPad IPA (base, no image)**：Xcode 27 runner 上编译 UTM SE + kiosk 覆盖层，产出**不含镜像**的 base IPA（约 160 MB，走 Actions artifact）。
2. **Make slim image and inject into IPA**：
   - `scripts/fast_download.py` 后台 **16 段并发 + 断点续传** 下载 `tiny11_25H2_Oct25_arm64.iso`（5.2 GB，archive.org NTDEV 已精简镜像）+ virtio-win 驱动。
   - `image/autounattend.xml` 无人值守安装 Windows 11 Pro ARM64（本地账户、RDP、跳过 TPM/RAM 检查）。
   - `image/debloat.ps1` 再精简：VirtIO 驱动、Defender/遥测/Copilot/Widgets/Xbox、无用服务、CompactOS + ReTrim。
   - `qemu-img convert -pc -O qcow2` 压成可直接启动的系统盘镜像。
   - 下载第 1 步的 base IPA，**构建完成后**解包、塞入 `Win11ARM.qcow2`、重新打包。
   - 因成品远超 artifact 500 MB 限额，按 1800 MB 分片发布到仓库 GitHub Release（`slim-b<run number>`）。

合并：

```bash
cat Win11ARM-iPad.ipa.part-* > Win11ARM-iPad.ipa
shasum -a 256 Win11ARM-iPad.ipa
```

镜像是可直接启动的 qcow2 系统盘，不需要在 iPad 上重装 Windows。

## 安全

PAT 只存在 GitHub Actions Secret `GH_PAT`，仓库代码/workflow 中只有 `${{ secrets.GH_PAT }}` 引用，无任何明文密钥。

## 已知限制

- TCG 解释器比 JIT 慢一个数量级以上；即使 tiny11 已精简，Windows 11 ARM 首次进桌面仍需较长时间，Chromium/Electron 多进程栈基本带不动。这是「不 JIT」的固有代价。
- 内存别超过设备 RAM 的一半；UTM 会在超配时弹内存告警。
- 音量键检测基于 `AVAudioSession.outputVolume` KVO；音量已在 0% 或 100% 时单向按键不产生变化，先调到中间值。
- tiny11 是社区修改版，非微软官方，未激活；仅用于个人研究。
- 如已装 UTM SE 请先卸载（bundle id 相同）。覆盖层沿用 Apache-2.0，UTM 内含 LGPL/GPL（QEMU 等）组件。
