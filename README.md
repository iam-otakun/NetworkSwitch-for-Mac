> **This repository has moved / 本仓库已迁移** — development continues in [**NetworkSwitch**](https://github.com/iam-otakun/NetworkSwitch), where the macOS and Windows editions live together from v2.0.0 on. This repository is archived and kept for history only. / 后续开发已转到 [NetworkSwitch](https://github.com/iam-otakun/NetworkSwitch)：macOS 与 Windows 两端自 v2.0.0 起同住一个仓库。本仓库已归档，仅作历史留存。

---

# NetworkSwitch for Mac

A native macOS menu bar app for switching network profiles (manual gateway/DNS configurations) with one click — with live up/down speeds in the menu bar, per-profile Direct/Overseas exits, proxy toggles, and a traffic details window with a live bar chart.

一款原生 macOS 菜单栏应用：一键切换网络 Profile（手动网关/DNS 配置）。菜单栏实时上下行速率、每个 Profile 的直连/出海双出口、代理开关、带实时柱形图的流量明细窗。

## Features / 功能

- One-click profile switching (manual gateway + DNS via networksetup) / 一键切换 Profile（networksetup 写入网关与 DNS）
- Live speeds in the menu bar and in the open menu — both keep updating / 菜单栏与展开菜单里的速率都是实时的
- Settings toggles for what the menu bar shows: speed and profile name can each be switched off / 菜单栏显示可控：速率与 Profile 名各有开关
- Traffic Details window: live total speed plus top-10 processes by connections as a bar chart, auto-refreshing every second / 流量明细窗：实时总速 + 按连接数 Top 10 进程柱形图，每秒自动刷新
- Proxy toggles (HTTP/HTTPS/SOCKS) with the same mutual-exclusion rules as the original plugin / 代理三件套开关，互斥规则与插件版一致
- Restore Automatic (DHCP) / 恢复自动（DHCP）
- Shares its config with the SwiftBar plugin and the Windows version (`~/.network-switch.conf`) / 与 SwiftBar 插件版、Windows 版共用配置
- English / 简体中文 interface
- Built-in update check against this repository's releases / 内置更新检查（对本仓库 Release）

## Install / 安装

Download the `.pkg` from the latest release and install it, or build from source with `build.sh` (requires Xcode). The app is ad-hoc signed and not sandboxed; switching profiles asks for an administrator password, exactly like the original plugin.

从最新 Release 下载 .pkg 安装，或用 `build.sh` 自行构建（需 Xcode）。本应用为 ad-hoc 签名、未沙盒；切换 Profile 时会要求管理员密码，与插件版一致。

## Changelog / 更新记录

### v1.1.0 — 2026-11-26
- Traffic Details: the process list is now a bar chart instead of plain text / 流量明细：进程榜改为柱形图呈现

### v1.0.5 — 2026-11-26
- Traffic Details refreshes every second on a dedicated queue / 流量明细改为每秒刷新、走专属队列

### v1.0.4 — 2026-11-26
- Speeds are live while the menu is open and in the Traffic window / 菜单展开时速率与明细窗改为实时

### v1.0.3 — 2026-11-26
- Check for Updates now always answers a manual check / 手动检查更新必有回执

### v1.0.2 — 2026-11-26
- Settings toggle: show profile name in menu bar / 设置新增「在 Menubar 显示 Profile 名」开关

### v1.0.1 — 2026-11-26
- Settings window narrowed, note text wrapped to two lines / 设置窗收窄、说明文字拆两行

### v1.0.0 — 2026-11-26
- First standalone release, ported from the SwiftBar plugin v2.6 / 独立版首发，自 SwiftBar 插件 v2.6 移植
