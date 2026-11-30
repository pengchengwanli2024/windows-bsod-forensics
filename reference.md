# Windows 蓝屏速查（reference）

## 1. 常见 bugcheck 与含义

| 代码 | 名称 | 关键参数与解读 |
|---|---|---|
| 0x7A | KERNEL_DATA_INPAGE_ERROR | Arg2 = NTSTATUS。0xC000000E 设备不存在 / 0xC000009C 坏块 / 0xC0000185 I/O 错误 / 0xC000009D 控制器错误。**Arg2=0xC000000E 基本等于"盘掉了"** |
| 0x154 | UNEXPECTED_STORE_EXCEPTION | 内存压缩/存储组件异常。磁盘掉线、页文件不可读、内存故障都可能 |
| 0x3B | SYSTEM_SERVICE_EXCEPTION | Arg1 = 异常码。0xC0000006 = STATUS_IN_PAGE_ERROR（换页读盘失败） |
| 0xEF | CRITICAL_PROCESS_DIED | csrss/wininit/smss 等关键进程被杀，常因 I/O 失败 |
| 0x77 | KERNEL_STACK_INPAGE_ERROR | 内核栈换页失败，同 0x7A 家族 |
| 0x7B | INACCESSIBLE_BOOT_DEVICE | 启动盘驱动/模式错（VMD↔AHCI、RST 驱动不兼容） |
| 0x9F | DRIVER_POWER_STATE_FAILURE | 有驱动在电源转换中超时（睡眠/唤醒失败） |
| 0xD1 | DRIVER_IRQL_NOT_LESS_OR_EQUAL | 看 MODULE_NAME 指名道姓 |
| 0x1A / 0x50 / 0x4E | 内存管理类 | RAM / 页表 / PTE 损坏 |
| 0x124 | WHEA_UNCORRECTABLE_ERROR | 硬件报错，看 WHEA 事件区段 |

口诀：**先在 0x7A/0x154/0x3B/0xEF 里找"同一个故事"，别把四个不同代码当成四个故障。**

## 2. 事件 ID 速查（System 日志）

| 来源 | ID | 含义 |
|---|---|---|
| Kernel-Power | 41 | 未正常关机。**EventData.Data[0] = BugcheckCode，Data[1] = P1** |
| WER-SystemErrorReporting | 1001 | 重启后记录上一次 bugcheck（消息里带完整参数） |
| EventLog | 6008 | 上一次关机是意外的（时间戳是"最后一次成功写盘"的时间，不是崩溃时间） |
| disk | 51 | 传呼期间检测到 I/O 错误 |
| disk | 153 | 逻辑块地址处的 I/O 被重试 |
| disk | 157 | 磁盘被意外移除 |
| Ntfs | 55 | 文件系统结构损坏 |
| Ntfs | 50 | 延迟写入失败（数据已丢失） |
| Microsoft-Windows-Ntfs | 98 | 卷健康检查结果（"运行状况良好"也会记一条） |
| WHEA-Logger | 1/17/18/19/46/47 | 硬件错误（纠正/致命） |
| MemoryDiagnostics-Results | 1101/1201 | 内存诊断通过（1202 表示发现错误） |
| StorPort / stornvme | 129 等 | 控制器重置 |

## 3. NTSTATUS 速查

| 值 | 名称 | 含义 |
|---|---|---|
| 0xC0000006 | STATUS_IN_PAGE_ERROR | 换页读盘失败 |
| 0xC000000E | STATUS_NO_SUCH_DEVICE | 设备不存在（**掉盘的铁证**） |
| 0xC000009C | STATUS_DEVICE_DATA_ERROR | 坏块 |
| 0xC000009D | STATUS_DEVICE_NOT_CONNECTED | 设备未连接 |
| 0xC0000185 | STATUS_IO_DEVICE_ERROR | I/O 设备错误 |

## 4. 电源管理相关 GUID（powercfg）

| 用途 | 子组 | 设置 |
|---|---|---|
| 硬盘空闲关闭 | 0012ee47-9041-4b5d-9b77-535fba8b1442 | 6738e2c4-e8a5-4a42-b16a-e040e769756e（秒，0=永不） |
| PCIe 链路电源管理（ASPM） | 501a4d13-42af-4429-9fd1-a8218c268e20 | ee12f906-d277-404b-b6da-e5fa1a576df5（0 关 / 1 中等 / 2 最大节能） |
| USB 选择性暂停 | 2a737441-1930-4402-8d77-b2bebba308a3 | 48e6b7a6-50f5-4782-a5d4-53bb8f07e226（0 关） |
| USB3 链路电源管理 | 2a737441-1930-4402-8d77-b2bebba308a3 | d4e98f31-5ffe-4ce1-be31-1b38b384c009（0 关） |

改值必须遍历所有方案：

```
$schemes = (powercfg /list) | % { if ($_ -match '([0-9a-f-]{36})') { $Matches[1] } }
foreach ($s in $schemes) {
  powercfg /setacvalueindex $s 0012ee47-... 6738e2c4-... 0
  powercfg /setdcvalueindex $s 0012ee47-... 6738e2c4-... 0
}
powercfg /setactive SCHEME_CURRENT
```

## 5. 设备级断电开关

注册表：HKLM\SYSTEM\CurrentControlSet\Enum\<InstanceID>\Device Parameters

- PnPCapabilities = 24 (0x18) → 不允许系统关闭该设备（= 设备管理器里取消勾选）
- RemovalPolicy = 1 → 快速删除（写直达，掉线不产生延迟写入损坏）

InstanceID 取自 Win32_DiskDrive.PNPDeviceID，控制器 ID 用
Get-PnpDeviceProperty -KeyName DEVPKEY_Device_Parent 拿。

## 6. cdb 常用命令

```
cdb -z <dump> -c ".symfix C:\symbols; .reload; !analyze -v; q"
!blackboxpnp      PnP 黑匣子（最后一次设备事件、problem code）
!blackboxntfs     NTFS 黑匣子（慢 I/O、oplock 超时）
!blackboxbsd      电源/关机状态（是否在 Modern Standby 里崩的）
!thread           当前线程与完整栈
!pte <va>         页表项（判断页面来自页文件还是映射文件）
ln <模块>+<偏移>  把偏移解析成函数名
```

注意：!blackbox* 在"小内存转储"里通常为空，别据此否定结论。

## 7. OEM 驱动/固件版本核对法（以 ASUS 为例）

```
$ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36'
$r = Invoke-WebRequest 'https://www.asus.com/supportonly/<MODEL>/HelpDesk_Download/' -UserAgent $ua -UseBasicParsing
[regex]::Matches($r.Content, '[A-Za-z0-9_\-\.]+\.(exe|zip)') | % { $_.Value } | Sort-Object -Unique
```

版本号就在文件名里，例如 VMD_ROG_Intel_J_V19.5.1.1040_30499_1.exe → 19.5.1.1040。
BIOS 页同理：/HelpDesk_BIOS/ 里能拿到 G834JY_333 这类版本列表。

对比本机版本：
```
Get-CimInstance Win32_PnPSignedDriver | ? DeviceName -match '关键字' | Select DeviceName,DriverVersion
Get-Disk | Select Number,FriendlyName,FirmwareVersion
Get-PnpDeviceProperty -InstanceId <id> -KeyName DEVPKEY_Device_FirmwareVersion
Get-PnpDeviceProperty -InstanceId <id> -KeyName DEVPKEY_PciDevice_CurrentLinkSpeed  # 3=Gen3, 4=Gen4
```

## 8. 真实案例：ASUS G834JY 连续 6 次蓝屏（2026-11）

**症状**：3 周 6 次崩溃，代码 0x154 x3、0x3B(0xC0000006)、0xEF、0x7A(0xC000000E)，
集中在夜间/清晨空闲后。

**取证**：0x7A 的栈为 NTFS 写日志 → 加载资源 → 映射文件换页 → 设备返回
STATUS_NO_SUCH_DEVICE；blackboxbsd 显示崩溃时处于 Connected Standby。

**定位**：电源方案里"硬盘空闲关闭"被设成 **30 秒**（默认 20 分钟），
电池下 ASPM = 最大节能；硬盘盒（USB4 转 NVMe）在同时段有 74 次 disk 51、
3 次意外移除、94 条 NTFS 55。

**修复**：硬盘空闲→永不、ASPM→关、USB 暂停→关、存储设备 PnPCapabilities=0x18、
E: 改快速删除；三卷 Repair-Volume -Scan 全部无错。

**排除**：内存（mdsched 通过）、C:/D: 文件系统、第三方存储过滤驱动、
BIOS 与 IRST 驱动（官方清单显示已是最新，见下）。

**教训**：一开始凭"驱动是 2022 年的"就建议升级 BIOS/驱动，抓了 OEM 清单才发现
BIOS 333 与 IRST 19.5.1.1040 就是该机型最新——**先核对官方清单，再谈升级**。
