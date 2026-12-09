# Win11ARM-iPad

iPadOS 27+ / A14+ 上**无 JIT**运行精简版 Windows 11 专业版 ARM64 的 iPad App。

引擎是 UTM SE（`iOS-SE` scheme，QEMU TCG 线程解释器 TCI）：模拟器在构建期编译进 IPA（AOT），运行时解释客户机指令，不调用 `MAP_JIT`、不申请 JIT 权限。触控、外接键鼠、SPICE 音频、NVMe/USB、UEFI/TPM 复用 UTM 实现。

## 行为

- **首次启动**：配置界面（内存 2048–16384 MiB、CPU 核心、分辨率、桥接网络、音频、TPM/Secure Boot、镜像信息）。
- **已配置后启动**：黑底页面显示 `Press any volume button to configure.` + 5 秒倒计时。5 秒内按任意音量键打开配置页；不按则 5 秒后自动 boot。
- **启动后**：右下角浮动键盘按钮，点击切换系统键盘。

## 构建（两段式）

1. **Build Win11ARM iPad IPA (base, no image)**：Xcode 27 runner 编译 UTM SE + kiosk 覆盖层，产出不含镜像的 base IPA。只有这一步必须 macOS——Xcode 27 / iOS 27 SDK 只能在 Apple silicon Mac 上运行。
2. **Inject tiny11 ISO into base IPA**：Ubuntu runner 上 16 段并发+断点续传下载 `tiny11_25H2_Oct25_arm64.iso`（5.2 GB），把 `autounattend.xml` 烤进 ISO，**IPA 构建完成后**再注入 `.app`，重新打包并按 1800 MB 分片发布到 GitHub Release（`slim-b<run number>`）。

合并：

```bash
cat Win11ARM-iPad.ipa.part-* > Win11ARM-iPad.ipa
shasum -a 256 Win11ARM-iPad.ipa
```

镜像是可直接启动的 tiny11 ARM64 精简安装盘；首次启动由 guest 内的无人值守应答文件完成系统安装（TCG 下较慢，属于「不 JIT」的固有代价）。

## 安全

PAT 只存在 GitHub Actions Secret `GH_PAT`，仓库内无任何明文凭据，已全仓扫描确认。

## 已知限制

- TCG 解释器比 JIT 慢一个数量级以上；安装和首次进桌面都要较长时间。
- 内存别超过设备 RAM 的一半；UTM 会在超配时弹内存告警。
- 音量键检测基于 `AVAudioSession.outputVolume` KVO；音量已在 0% 或 100% 时单向按键不产生变化。
- tiny11 是社区修改版，非微软官方，未激活；仅用于个人研究。
- 如已装 UTM SE 请先卸载（bundle id 相同）。覆盖层沿用 Apache-2.0，UTM 内含 LGPL/GPL 组件。
