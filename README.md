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
| 补丁 | 一键汉化游戏 / 还原英文 / 重装补丁（见下） |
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

## 游戏补丁：联动 + 汉化

![游戏补丁](docs/patch.png)

面板最下方的「游戏补丁」一栏，状态会实时显示当前是 `汉化 · 联动正常` /
`英文 · 联动正常` / `原版 · 未启用联动`。

| 按钮 | 作用 |
| --- | --- |
| 汉化游戏 | 写入**联动**（CDP 调试端口）+ **简体中文**，一次性完成 |
| 还原英文 | 只保留联动，界面切回英文（面板照常可用） |
| 重装补丁 | 用当前语言重写一次，Steam 更新后点它修复 |

点击后如果游戏正在运行，面板会问是否自动退出（游戏关闭时会自己存档），
写完询问是否立刻重启游戏，一条链路做完。

**做了什么**：只改 `resources/app.asar` 这一个文件——

1. `main.js` 顶部加一行开关，打开 `127.0.0.1:9333` 调试端口（面板靠它读写游戏状态）
2. `AppFiles/js/zh.js` 放一份汉化脚本，`index.html` 里 `</head>` 前挂一个
   `<script defer src="js/zh.js">`（`lang="zh-CN"`、标题也一起换掉）

**不会**动你的存档、不改游戏数值、不联网。

**原版快照**：第一次打补丁时会生成 `resources/app.asar.orig`（约 68MB）。
- 「还原英文」= 从快照重建 + 只加联动，所以随时能来回切
- 想要 100% 原版（连联动也不要）：命令行 `tools\enable-cdp.ps1 -Restore`
- 磁盘紧张时删掉 `app.asar.orig` 也能玩，但之后就**没法一键还原**了

**Steam 更新会覆盖 `app.asar`**，更新后汉化和联动都会失效，回来点一次「重装补丁」即可。
补丁会先看当前包是不是「没有汉化、也没有联动」的全新原版：是的话就**自动把快照换成新版本**
再打补丁，不会把游戏降级成旧版；不是的话沿用原快照。

命令行等价操作：

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\enable-cdp.ps1            # 只开联动（英文）
powershell -ExecutionPolicy Bypass -File .\tools\enable-cdp.ps1 -Chinese   # 联动 + 汉化
powershell -ExecutionPolicy Bypass -File .\tools\enable-cdp.ps1 -Restore   # 彻底还原
```

### 汉化说明

- 词典约 2000 条，来自社区中文版译文与游戏英文原文的对照，逐条校对后内置在
  `assets/zh.js`；游戏更新新增的词条会保持英文显示，不影响运行
- 翻译方式是**运行时文本层**：`MutationObserver` 监听 DOM 变化后替换文本与
  `title/placeholder/aria-label`，所以弹窗、通知、动态数字都能跟上
- 带变量的句子（「每秒 X 反物质」「需要 X」等）走规则匹配，数字原样保留
- 代码编辑器、输入框、脚本窗口不翻译（避免破坏功能）
- 不完美：少量长段落和成就描述仍是英文，属于已知限制

## 目录

```
panel.ps1              WinForms 面板（界面 / 吸附 / 控制 / 参数 / 资料 / 补丁）
agent-daemon.js        守护进程（CDP 读写 + 策略 + 备份 + 挑战/成就）
cdp.js                 极简 CDP 客户端
start.vbs              无窗口启动器
install-shortcut.ps1   桌面快捷方式（支持 -Remove）
assets/zh.js           汉化脚本（词典 + 运行时翻译引擎）
tools/game-patch.js    补丁核心：重打包 app.asar（联动 + 汉化 / 还原）
tools/enable-cdp.ps1   命令行包装（面板按钮之外的备用入口）
tools/asar-*.js        app.asar 解包 / 打补丁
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
- 打补丁会改写游戏的 `app.asar`（单机游戏，风险自担）；出问题用「重装补丁」或
  `enable-cdp.ps1 -Restore` 恢复

## 开发者注意

- `*.ps1` 必须带 UTF-8 BOM，否则 PowerShell 5.1 会按 GBK 读、中文全乱。
  用编辑器保存后如果面板起不来，跑一次：
  `powershell -ExecutionPolicy Bypass -File .\tools\fix-bom.ps1`
- `assets/zh.js` 是词典 + 运行时翻译引擎的合并脚本，改词条直接改这个文件
- `resources/app.asar.orig`（约 68MB）是原版快照，删掉后无法一键还原

## License

MIT
