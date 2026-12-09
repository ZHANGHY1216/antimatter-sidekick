# 维度伴星 · Antimatter Sidekick

一个给《反物质维度》(Antimatter Dimensions) 用的**外部辅助面板**：
贴在游戏窗口旁边，实时显示进度，自动买维度 / 提升 / 星系 / 献祭，
支持参数调节、存档备份与恢复——通过 Chromium 调试协议（CDP）直接调用游戏函数，
不注入游戏、不改存档结构、不模拟鼠标。

> 绿色的 Windows 小工具：不解压安装、不写注册表，所有状态都在本文件夹里，
> 不想用了直接删文件夹即可。

![预览](docs/preview.png)

## 功能

| 模块 | 说明 |
| --- | --- |
| 状态 | 反物质、产量/秒、维度提升、星系、当前目标进度条 |
| 建议 | 根据当前状态给下一步动作，附「还需 X 反物质 / 预计 X 分钟」 |
| 自动 | 买维度、维度提升、星系、献祭、大坍缩（默认关） |
| 参数 | ⚙ 按钮打开策略参数（优先目标/献祭阈值/提升与星系上限/攒钱模式/计数频率） |
| 工具 | 备份存档、恢复备份、攻略速查、清理缓存 |
| 吸附 | 点一次贴到游戏右边（0 缝隙），不置顶、不轮询 |

## 策略参数

点面板「购买顺序」右侧的 **⚙** 打开：

![策略参数](docs/params.png)

| 参数 | 默认 | 说明 |
| --- | --- | --- |
| 优先目标 | 星系优先 | 星系会重置维度提升，所以先买星系更划算；也可切成提升优先 |
| 献祭倍率阈值 | 2.0 | `Sacrifice.nextBoost ≥ 阈值` 才献祭；并且**不会**在提升/星系可买时献祭 |
| 自动提升上限 | 0（不限） | 超过该次数后不再自动买提升，适合某些挑战/刷 IP |
| 星系上限 | 0（不限） | 同上，限制自动买星系的数量 |
| 自动购买计数频率 | 开 | 关掉后只买维度，不碰 Tickspeed |
| 攒钱模式 | 关 | 当「还差的反物质成本 ≤ 当前反物质 × 倍数」时，停止买低维、只买目标维度，先攒够那一次提升/星系 |
| 攒钱触发倍数 | 3.0 | 攒钱模式的触发条件 |
| 开启全部自动购买器 | — | 一键把 `player.auto.autobuyersOn` 打开（无限后自动购买器解锁时用） |

参数保存在 `control.json`，守护进程每轮读取，改完立即生效，无需重启。

## 要求

- Windows 10 / 11
- PowerShell 5.1（系统自带）
- Node.js 16+（找不到会自动搜索常见安装位置）
- **游戏开启 CDP 调试端口**（默认 `127.0.0.1:9333`）——见下文

## 快速开始

```powershell
# 1) 生成桌面快捷方式（可选）
powershell -ExecutionPolicy Bypass -File .\install-shortcut.ps1

# 2) 双击桌面「反物质维度助手」，或直接运行
wscript .\start.vbs
```

第一次运行会自动探测游戏路径与 Node 路径，写入 `config.json`。

## 开启 CDP（必需）

本工具通过 CDP 与游戏通信。如果游戏版本没有开这个端口，用附带的脚本打一次补丁：

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\enable-cdp.ps1
# 还原：
powershell -ExecutionPolicy Bypass -File .\tools\enable-cdp.ps1 -Restore
```

脚本只改 `resources/app.asar` 里的 `main.js`（加一行 `--remote-debugging-port=9333`），
原文件备份为 `app.asar.bak`，随时可还原。Steam 更新游戏后需要重新执行一次。

## 目录

```
panel.ps1              WinForms 面板（界面 / 吸附 / 控制 / 参数对话框）
agent-daemon.js        守护进程（CDP 读写游戏 + 执行策略 + 备份）
cdp.js                 极简 CDP 客户端
start.vbs              无窗口启动器
install-shortcut.ps1   桌面快捷方式（支持 -Remove）
tools/                 给游戏开 CDP 端口的补丁工具
config.json            自动生成的路径配置
control.json           面板 -> 守护进程 的控制参数（含策略参数）
status.json            守护进程 -> 面板 的状态（原子写入）
logs/agent.log         运行日志（超过 512KB 自动轮转）
backups/               存档备份（最多保留 20 份）
```

## 稳定性 / 资源

- 单实例：面板用命名互斥量，守护进程用 `daemon.lock`（PID 校验）
- 原子写 `status.json`（tmp + rename），面板不会读到半个文件
- 守护进程崩溃由面板看门狗 5s 内拉起；断线重连采用 500ms→10s 退避
- 日志按大小轮转、备份按数量裁剪、`清理缓存` 一键回收
- 无图表渲染、无定时吸附轮询，空闲时只有一次 400ms 的状态读取

## 说明

- 这是第三方工具，与游戏作者无关；自动化会改变游戏节奏与成就时间
- 备份的是游戏导出的存档字符串，等价于游戏内「导出存档」
- 不收集任何数据，不联网（除了启动游戏时调用 `steam://`）

## License

MIT
