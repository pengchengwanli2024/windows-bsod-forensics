# Changelog

## v1.0.0 - 2026-11-30

首个公开版本。

- SKILL.md：四阶段流程（取证 / 定位 / 修复 / 验证）、bugcheck 家族判定表、8 条踩坑经验
- reference.md：bugcheck、事件 ID、NTSTATUS、电源 GUID、cdb 命令速查 + 完整案例
- scripts/collect-bsod.ps1：转储分析 + Kernel-Power 41 的 bugcheck 解码
- scripts/check-storage-health.ps1：只读体检，PASS/WARN
- scripts/storage-power-fix.ps1：关闭存储断电，支持 -Revert / -WhatIf
- scripts/install-debuggers.ps1：绕过 winget 403 安装 cdb
- scripts/get-machine-signature.ps1：多机"崩溃签名"对比
