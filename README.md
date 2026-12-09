# 维度伴星 · Antimatter Sidekick

一个给《反物质维度》(Antimatter Dimensions) 用的**外部辅助面板**：
贴在游戏窗口旁边，实时显示进度，自动买维度 / 提升 / 星系 / 献祭，
带策略参数、挑战助手、成就追踪、存档备份——通过 Chromium 调试协议（CDP）
直接调用游戏函数，不注入游戏、不改存档结构、不模拟鼠标。

> 绿色的 Windows 小工具：不解压安装、不写注册表，所有状态都在本文件夹里，
> 不想用了直接删文件夹即可。

![预览](docs/preview.png)

## 功能

| 模块 | 说明 |
| --- | --- |
| 状态 | 反物质、产量/秒、维度提升、星系、当前目标进度条 |
| 建议 | 根据状态给下一步动作，附「还需 X 反物质 / 预计 X 分钟」 |
| 自动 | 买维度、维度提升、星系、献祭、大坍缩（默认关） |
| 参数 | ⚙ 打开策略参数（见下） |
| 工具 | 备份存档 / 恢复备份 / 资料 / 清理缓存 |
| 吸附 | 点一次贴到游戏右边（0 缝隙），不置顶、不轮询 |

## 资料面板（挑战 / 成就 / 攻略）

![挑战](docs/challenge.png)

- **挑战**：C1–C12、IC1–IC8 一键进入（锁定项置灰，已完成的显示绿字），
  开始前弹窗确认，底部可「退出当前挑战」。
- **成就**：按进度列出接下来 8 个未完成成就的名称与条件。

![成就](docs/achievements.png)

- **攻略**：无限前 / 无限 / 永恒 / 通用技巧速查。

## 策略参数

![策略参数](docs/params.png)

| 参数 | 默认 | 说明 |
| --- | --- | --- |
| 优先目标 | 星系优先 | 星系会重置维度提升，所以先买星系；也可切成提升优先 |
| 献祭倍率阈值 | 2.0 | `Sacrifice.nextBoost ≥ 阈值` 才献祭，且不会在提升/星系可买时献祭 |
| 自动提升上限 | 0（不限） | 限制自动买提升的次数 |
| 星系上限 | 0（不限） | 限制自动买星系的数量 |
| 自动购买计数频率 | 开 | 关掉后只买维度 |
| 攒钱模式 | 关 | 还差成本 ≤ 当前反物质 × 倍数时，停止买低维、只买目标维度 |
| 攒钱触发倍数 | 3.0 | 攒钱模式触发条件 |
| 一键开启 | — | 打开 `player.auto.autobuyersOn` |
| 优化配置 | — | 8 个维度自动购买器设为「购买最大」，提升/星系解除数量限制，间隔压到 100ms |

参数写入 `control.json`，守护进程每轮读取，立即生效。

## 要求

- Windows 10 / 11、PowerShell 5.1、Node.js 16+
- **游戏开启 CDP 调试端口**（默认 `127.0.0.1:9333`）——见下文

## 快速开始

```powershell
powershell -ExecutionPolicy Bypass -File .\install-shortcut.ps1   # 可选：桌面快捷方式
wscript .\start.vbs                                               # 启动
```

首次运行自动探测游戏与 Node 路径，写入 `config.json`。

## 开启 CDP（必需）

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\enable-cdp.ps1
# 还原：
powershell -ExecutionPolicy Bypass -File .\tools\enable-cdp.ps1 -Restore
```

只改 `resources/app.asar` 里的 `main.js`（加一行 `--remote-debugging-port=9333`），
原文件备份为 `app.asar.bak`。Steam 更新游戏后需要重新执行一次。

## 目录

```
panel.ps1              WinForms 面板（界面 / 吸附 / 控制 / 参数 / 资料）
agent-daemon.js        守护进程（CDP 读写 + 策略 + 备份 + 挑战/成就）
cdp.js                 极简 CDP 客户端
start.vbs              无窗口启动器
install-shortcut.ps1   桌面快捷方式（支持 -Remove）
tools/                 给游戏开 CDP 端口的补丁工具
config.json            自动生成的路径配置
control.json           控制参数（含策略参数与一次性命令）
status.json            状态快照（原子写入）
logs/agent.log         日志（超过 512KB 轮转）
backups/               存档备份（最多保留 20 份）
```

## 稳定性 / 资源

- 单实例：面板命名互斥量，守护进程 `daemon.lock` + PID 校验
- 原子写 `status.json`；日志轮转；备份裁剪；`清理缓存` 一键回收
- 守护进程崩溃由面板看门狗 5s 拉起；断线重连 500ms→10s 退避
- 状态每 400ms 读一次，无图表渲染、无吸附轮询

## 说明

- 第三方工具，与游戏作者无关；自动化会改变游戏节奏与成就时间
- 备份的是游戏导出的存档字符串，等价于游戏内「导出存档」
- 不收集数据、不联网（除启动游戏时的 `steam://`）

## License

MIT
