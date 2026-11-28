# Google Antigravity Token HUD by DQ

一款面向 **Google Antigravity** 的实时 Token 消耗监控插件，包含 **Windows 置顶圆角悬浮 HUD** 与 **Antigravity 原生右侧监控面板**。直接增量读取本地会话日志（`transcript.jsonl`），**零额外 Token 消耗**。

A lightweight real-time Token usage HUD plugin for **Google Antigravity** on Windows, featuring a rounded always-on-top desktop overlay and a native Antigravity Sidecar panel with **zero extra LLM token cost**.

---

## 核心特性 / Features

- **多维度实时监控**：独立展示 **本小时（1h）/ 近 5 小时（5h）/ 近 24 小时（24h）/ 近 7 天（7d）** 消耗与今日分小时柱状分布。
- **自动任务分类**：自动识别并统计 **程序代码 / 策划文档 / 美术图像 / 3D模型 / 视频制作 / 音乐音效 / 其他综合** 各自消耗占比与具体任务 Top 排行。
- **5 种圆角布局一键切换（`▤` 按钮）**：
  - 标准卡片模式（支持展开详情）
  - 顶部单条极简模式
  - 左侧单条极简模式
  - 右侧单条极简模式
  - Q版角色极简收纳模式（点击左上角看板娘秒切）
- **自由缩放与拉宽**：
  - 拖动 **左上角小三角（`◤`）** 等比缩放整个面板大小（`0.65x ~ 1.80x`）
  - 拖动 **右下角小三角（`◢`）** 或 **右边框** 自由拉宽/拉窄
- **4 色实时网络状态 & 立即刷新（`↻`）**：
  - 🟢 绿（网络极佳 `< 120ms`） / 🟡 黄（网络稍次） / 🔴 红（网络拥堵） / ⚪ 灰（断网未连线，自动暂停活跃计数）
- **多语言自动识别**：自动匹配系统语言（简体中文 / 繁體中文 / English / 日本語 / 한국어），支持在 **`⚙` 设置** 中手动切换。
- **双看板娘可切换 / 可隐藏**：内置 **Q版彩虹猫耳娘** 与 **小恶魔史莱姆** 两种透明去底形象，可在设置中自由切换或隐藏。
- **自定义额度预警线 & 开机自启动**：支持自定义 5h/7d 预警线与开机静默自启动，自动追踪 7 日滚动窗口刷新倒计时。

---

## 快速安装 / Quick Install (Windows)

### 环境要求 / Requirements
- Windows 10 / 11
- Node.js 22+（支持 `node:sqlite`）
- Google Antigravity

### 一键安装 / One-Click Install
1. 从 [Releases](../../releases) 下载最新 ZIP 并解压（或 `git clone` 本仓库）。
2. 双击运行 **`install.bat`**（或在 PowerShell 中运行 `.\install.ps1`）。
3. 插件会自动安装到 `%USERPROFILE%\.gemini\config\plugins\token-hud`，注册开机自启动并立即弹出左下角悬浮 HUD。

---

## 目录结构 / Project Structure

```text
antigravity-token-hud/
├── plugin.json                 # Antigravity 插件清单
├── install.bat / install.ps1   # Windows 一键安装脚本
├── assets/
│   ├── mascot_chibi.png        # Q版彩虹猫耳娘看板娘
│   ├── mascot.png              # 小恶魔史莱姆看板娘
│   └── logo.png                # 插件图标
├── lib/
│   ├── collector.mjs           # 本地日志增量采集、任务分类与网络探测
│   └── locales.json            # 5 语言本地化词典
├── hud/
│   ├── hud_overlay.ps1         # Windows WPF 置顶圆角悬浮 HUD
│   └── launch_hud.vbs          # 无黑框静默启动器
├── sidecars/hud_panel/
│   ├── sidecar.json            # Antigravity 右侧 Sidecar 声明
│   └── main.mjs                # 右侧监控面板服务
└── skills/token-hud/
    └── SKILL.md                # Antigravity 内置技能说明
```

---

## License

[MIT](./LICENSE) © 2026 DQ
