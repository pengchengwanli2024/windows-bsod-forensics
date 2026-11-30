---
name: windows-bsod-forensics
description: Diagnoses Windows blue screens (BSOD) on a live machine end to end. Collects and decodes kernel crash dumps with cdb, including the bugcheck code that is hidden inside Kernel-Power event 41; classifies storage / driver / RAM failure families; audits driver and firmware versions against the OEM catalogue; applies reversible storage power-management fixes; verifies with volume scans and event timelines. Use when the user reports 蓝屏, BSOD, 死机, 意外重启, 自动重启, asks why Windows keeps crashing, wants a minidump or MEMORY.DMP analysed, or asks for a driver / firmware health audit.
---

# Windows 蓝屏诊断与修复（BSOD forensics）

> 上游仓库：https://github.com/pengchengwanli2024/windows-bsod-forensics

把"蓝屏"当成一次可复现的故障来查：**先取证，再定位，只改根因，最后用证据验证**。
最忌讳的做法是看到 0x 代码就换驱动、加内存条、重装系统。

## 何时使用

- 用户说"蓝屏 / BSOD / 死机 / 自动重启 / 突然黑屏重启"
- 用户给了 dump 文件或想让分析 CoreDump 目录
- 用户要"查一下硬件驱动和固件有没有问题"
- 排障过程中发现 Kernel-Power 41、disk 51/153/157、Ntfs 55 之类的事件

## 流程

### 0. 先看现场（1 分钟，最容易被跳过）

要点：
- **Kernel-Power 41 的 Message 永远是同一句话，真正的 BugcheckCode 在 EventData.Data[0]**（Data[1] 是 P1）。不看这个会漏掉一半崩溃。
- 没有 dump 的崩溃不等于没崩：可能是硬冻结、断电、或转储没写成功。
- 看**时间分布**：连续多天在凌晨/空闲时段崩，强烈指向电源管理；干活时崩，指向负载/驱动。

### 1. 取证

```
pwsh -File scripts/collect-bsod.ps1        # 需要 cdb
pwsh -File scripts/install-debuggers.ps1   # 没装 cdb 时先跑这个
```

collect-bsod.ps1 会：找最新转储 → analyze -v + blackboxpnp + blackboxntfs →
只保留 bugcheck 参数、调用栈、blackbox → 追加 30 天崩溃清单 → 输出 txt。

### 2. 定位

先按 **bugcheck 家族**归类，不要按字节抠：

| 家族 | 代码 | 第一嫌疑 |
|---|---|---|
| 分页/存储掉线 | 0x7A (Arg2=0xC000000E/0xC000009C/0xC0000185)、0x154、0x3B (Arg1=0xC0000006)、0xEF、0x77 | 磁盘/控制器在 I/O 途中消失（断电、掉线、固件） |
| 启动盘 | 0x7B | 存储控制器驱动 / BIOS 模式（VMD/AHCI/RAID） |
| 内存 | 0x1A、0x50、0x4E、0x109、随机 bucket | RAM / 超频 / XMP |
| 驱动 | 0xD1、0x9F、0xA、0x133、0xC2 | 某个 .sys（看 MODULE_NAME / stack 里的第三方模块） |
| 电源/温度 | 0x9F、0x124 (WHEA) | 供电、VRM、散热 |

判断"磁盘掉线"的三条硬证据（有其一即可定性）：
1. 0x7A 的 Arg2 属于 {0xC000000E 设备不存在, 0xC000009C 坏块, 0xC0000185 I/O 错误}
2. disk 事件 157 意外移除 / 153 重试 / 51 传呼错误，或 Ntfs 55 损坏、50 延迟写入失败
3. 崩溃前系统处于 Modern Standby（blackboxbsd 里 Connected standby in progress: TRUE）

再补三张证据表：Repair-Volume -Scan（文件系统）、WHEA 事件（硬件）、
Get-PnpDevice 里 Status 不是 OK 的设备。

### 3. 修复（按根因，不按代码）

**A. 存储被电源管理关掉（最常见，先做这个）**

```
pwsh -File scripts/storage-power-fix.ps1          # 应用（重启后生效）
pwsh -File scripts/storage-power-fix.ps1 -Revert  # 回滚
pwsh -File scripts/storage-power-fix.ps1 -WhatIf  # 只看不改
```

一次改四件事：硬盘空闲关闭→永不、PCIe ASPM→关、USB 选择性暂停/USB3 LPM→关、
PnPCapabilities=0x18（等价于取消"允许计算机关闭此设备"）。

**B. 文件系统损坏** → Repair-Volume <盘> -Scan，必要时 chkdsk <盘> /f（需卸载卷）。
注意：卷刚重建/格式化过时，历史损坏事件会自动消失，不要拿旧事件判现在的状态。

**C. 驱动 / 固件** → 别凭"版本号看起来旧"下结论，去 OEM 支持页拉官方清单比对
（方法见 reference.md）。OEM 没有更新版时，通用版驱动属于非验证组合：
收益不明，风险却落在启动路径上，不要动。

**D. 内存** → 先查有没有跑过 mdsched（结果事件 1101/1201）。
跑过且通过就别再怀疑内存；没跑过再谈加测。

**E. 第三方过滤驱动**（杀软、沙箱、USB 重定向、反作弊）→
列出正在加载的非微软驱动，对照崩溃栈；有嫌疑再让用户决定是否卸载。
不要替用户删杀软。

### 4. 验证

```
pwsh -File scripts/check-storage-health.ps1     # PASS / WARN + 证据
```

通过标准：各卷 NoErrorsFound、最近 24 小时无新增 disk 51/153/157、无新 1001、
空闲过夜（8 小时以上）不再崩。**观察期没跑满就不要宣布"修好了"。**

## 关键经验（都是踩过的坑）

1. **winget 装 WinDbg 会 403**（CDN 拒绝下载）。改用 scripts/install-debuggers.ps1：
   SDK ISO → 挂载 → Installers 里的 SDK Debuggers MSI。
2. **Minidump 目录默认只有管理员可读**，cdb 直接读会返回 0x80070005（拒绝访问）。
3. **UAC 静默提权可行**：ConsentPromptBehaviorAdmin=0 时，
   Start-Process pwsh -Verb RunAs -Wait 不会弹窗。先做一次探针再依赖它。
4. **web_fetch 在 100 KB 处截断**，抓 OEM 支持页这种大页面要用
   Invoke-WebRequest -UseBasicParsing 落地成文件再正则。
5. **ASUS 支持页的数据就在 HTML 里**（Vue 序列化 store），形如
   VMD_ROG_Intel_J_V19.5.1.1040_30499_1.exe，版本号可以从文件名直接抠出来。
6. **0x154 反复出现不代表内存坏**：它是"存储/内存压缩组件异常"，磁盘掉线一样触发。
   先排存储，再谈内存。
7. **powercfg 改值要逐方案改**：只改当前方案，切换电源方案后设置就失效。
8. **新系统版本（如 26H2）+ 老 OEM 驱动**是高频组合，但也别急着换：
   先证明它与故障有关，并且必须准备好回滚路径（还原点 + BitLocker 状态确认）。

## 脚本清单

| 脚本 | 作用 | 管理员 |
|---|---|---|
| scripts/collect-bsod.ps1 | 分析最新转储 + 30 天崩溃清单 | 自提权 |
| scripts/check-storage-health.ps1 | 只读体检，PASS/WARN | 自提权 |
| scripts/storage-power-fix.ps1 | 关掉存储断电（可 Revert / WhatIf） | 自提权 |
| scripts/install-debuggers.ps1 | 安装 cdb（绕过 winget 403） | 自提权 |
| scripts/get-machine-signature.ps1 | 输出可对比的崩溃签名（多机分诊） | 否 |

## 多台机器对比（fleet triage）

同一批机器反复蓝屏时，先分清是**平台级共性**还是**单机硬件故障**：

```
pwsh -File scripts/get-machine-signature.ps1 -Json
```

输出里重点看两项：

- Bugchecks 分布：0x7A / 0x154 / 0x3B(C0000006) / 0xEF 扎堆 → 存储支（VMD / NVMe 掉线）
- Verdict：STORAGE-FAMILY / CPU-FAMILY / MIXED

判据：

| 现象 | 更像 | 下一步 |
|---|---|---|
| 0x7A(Arg2=C000000E)、0x154、0x3B(C0000006)、0xEF；disk 51/153/157；iaStorVD 129 | 存储支 | storage-power-fix + 统一 VMD 驱动/BIOS |
| 0x101/0x1E/0x124/0x9C；应用 0xc0000005 崩溃；WHEA；MemTest 反而通过 | CPU 支（13/14 代 Raptor Lake Vmin Shift） | BIOS/微码更新、降压定频、报修 |
| 两者都有 | 混合 | 先按存储支处理，再用签名看残留 |

多台机器签名一致 = 平台级问题，值得批量套同一套修复；签名各不相同 = 分别查。

判定表、GUID、命令速查、真实案例见 reference.md。