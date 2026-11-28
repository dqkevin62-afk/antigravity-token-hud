---
name: token-hud
description: 启动、关闭或查询 Antigravity 实时 Token 消耗 HUD（包含 Windows 左下角置顶小恶魔史莱姆悬浮窗与右侧监控面板）。当用户要求打开/关闭 Token HUD、置顶显示 token 消耗、或查询近 5 小时/7 天 token 用量时使用。
---

# Token HUD

本插件提供两套实时 Token 监控界面，均直接读取本地 `~/.gemini/antigravity/brain/*/logs/transcript.jsonl`（零额外 Token 消耗）：

1. **Windows 左下角置顶悬浮 HUD**（带小恶魔史莱姆形象）：
   - 启动命令：
     ```powershell
     wscript.exe "$env:USERPROFILE\.gemini\config\plugins\token-hud\hud\launch_hud.vbs"
     ```
   - 关闭命令：
     ```powershell
     $pidFile = "$env:USERPROFILE\.gemini\config\plugins\token-hud\hud\hud.pid"
     if (Test-Path $pidFile) { Stop-Process -Id (Get-Content $pidFile) -Force -ErrorAction SilentlyContinue; Remove-Item $pidFile -Force }
     ```
2. **Antigravity 右侧辅助面板**：
   - 在回复中输出 `[Token HUD](sidecar://token-hud/hud_panel/)` 即可一键打开/收起。
3. **CLI 快速查询实时数据**：
   ```powershell
   node "$env:USERPROFILE\.gemini\config\plugins\token-hud\lib\collector.mjs" --once
   ```
