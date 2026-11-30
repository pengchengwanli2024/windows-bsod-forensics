# windows-bsod-forensics

[![validate](https://github.com/pengchengwanli2024/windows-bsod-forensics/actions/workflows/validate.yml/badge.svg)](https://github.com/pengchengwanli2024/windows-bsod-forensics/actions/workflows/validate.yml)
[![license: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)

> 把"蓝屏"当成一次可复现的故障来查：**先取证，再定位，只改根因，最后用证据验证**。

一个给 AI Agent（Codex / Claude Code / DSH 等）使用的 **Agent Skill**，同时也可以当作纯 PowerShell 工具集直接运行。
专注解决 Windows 上最难缠的一类蓝屏：**"硬盘在 I/O 途中消失"**（0x7A / 0x154 / 0x3B / 0xEF）。

## 为什么做这个

网上的蓝屏攻略大多是"看到 0x 代码就换驱动、加内存条、重装系统"。
但真实世界里的蓝屏往往是**一条证据链**，比如：

- 崩溃发生在凌晨 2 点，机器空闲了好几小时；
- 转储里 0x7A 的 Arg2 是 0xC000000E（设备不存在）；
- 事件日志里同时有 disk 51/153/157 和 ntfs 55；
- 电源方案把"硬盘空闲关闭"设成了 30 秒。

只看其中任何一条都会得出错误结论。这个项目把这条链路固化成了流程和脚本。

## 能做什么

| 脚本 | 作用 |
|---|---|
| scripts/collect-bsod.ps1 | 分析最新转储（cdb + !analyze -v + blackbox），并解码 30 天内每次崩溃的 bugcheck 码 |
| scripts/check-storage-health.ps1 | 只读体检，输出 PASS / WARN 与证据 |
| scripts/storage-power-fix.ps1 | 关闭存储断电（硬盘空闲、ASPM、USB 暂停、设备级 D3），支持 -Revert / -WhatIf |
| scripts/install-debuggers.ps1 | 安装 cdb，绕过 winget 的 403 |
| scripts/get-machine-signature.ps1 | 输出可对比的"崩溃签名"，用于多台机器分诊 |

## 安装

### 方式一：作为 Agent Skill

把本目录放到 Agent 的技能目录即可（不同客户端的路径不同）：

```
# DSH / 通用约定
~/.agents/skills/windows-bsod-forensics/

# 或直接运行仓库自带的安装脚本
pwsh -File install.ps1
```

### 方式二：当普通脚本用

克隆下来，直接跑 scripts 下的脚本，不需要任何 Agent。

```
git clone https://github.com/pengchengwanli2024/windows-bsod-forensics.git
cd windows-bsod-forensics
pwsh -File scripts/install-debuggers.ps1      # 首次：装 cdb
pwsh -File scripts/check-storage-health.ps1   # 体检
```

## 快速开始

```
# 1. 有没有崩过、崩的什么代码（不用管理员）
pwsh -File scripts/get-machine-signature.ps1

# 2. 分析最新转储（会自动提权）
pwsh -File scripts/collect-bsod.ps1

# 3. 体检
pwsh -File scripts/check-storage-health.ps1

# 4. 修复：关闭存储断电（先看再改）
pwsh -File scripts/storage-power-fix.ps1 -WhatIf
pwsh -File scripts/storage-power-fix.ps1
```

## 判定逻辑

| 家族 | 代码 | 第一嫌疑 |
|---|---|---|
| 分页 / 存储掉线 | 0x7A(Arg2=0xC000000E…)、0x154、0x3B(Arg1=0xC0000006)、0xEF、0x77 | 磁盘/控制器在 I/O 途中消失 |
| 启动盘 | 0x7B | 存储控制器驱动 / BIOS 模式（VMD/AHCI/RAID） |
| 内存 | 0x1A、0x50、0x4E、0x109 | RAM / 超频 |
| 驱动 | 0xD1、0x9F、0xA、0x133 | 看 MODULE_NAME |
| 电源 / 温度 | 0x9F、0x124 | 供电、VRM、散热 |

多台机器反复蓝屏时，先用 get-machine-signature 分诊：

| 现象 | 更像 | 下一步 |
|---|---|---|
| 0x7A/0x154/0x3B/0xEF 扎堆 + disk 51/153/157 + iaStorVD 129 | 存储支 | storage-power-fix + 统一 VMD 驱动/BIOS |
| 0x101/0x1E/0x124/0x9C + 应用 0xc0000005 + WHEA | CPU 支（13/14 代 Raptor Lake Vmin Shift） | BIOS/微码、降压定频、报修 |
| 两者都有 | 混合 | 先治存储支，再看残留 |

## 几条踩坑经验

1. **Kernel-Power 41 的 Message 永远是同一句话**，真正的 BugcheckCode 在 EventData.Data[0]，不看它会漏掉一半崩溃。
2. **Minidump 目录默认只有管理员可读**，cdb 直接读会返回 0x80070005。
3. **winget 装 WinDbg 会 403**，走 SDK ISO + SDK Debuggers MSI 的路线。
4. **web_fetch 在 100 KB 处截断**，抓 OEM 支持页要用 Invoke-WebRequest 落地再正则。
5. **0x154 反复出现不代表内存坏**，磁盘掉线一样会触发。
6. **powercfg 要逐方案改**，只改当前方案会在切换后失效。

## 适用范围与局限

- 目标系统：Windows 10 / 11，NVMe 与 SATA 均适用；对 Intel VMD/RAID 模式做了针对性处理。
- 需要管理员权限的部分会自提权（UAC 允许静默提权时）。
- **不会**替你刷 BIOS、换启动盘驱动、删杀软：这些会动到启动路径，脚本只给出核对方法与回滚建议。
- 诊断结论基于事件与转储，不替代硬件检测；内存、SSD 健康仍建议用厂商工具复核。

## 案例

仓库里的 reference.md 记录了一个完整案例：ASUS ROG G834JY 三周 6 次蓝屏，
从 0x154 / 0x3B / 0xEF / 0x7A 四个不同代码追到同一个根因——硬盘被 30 秒空闲断电后唤不醒。

## 许可

MIT，见 LICENSE。