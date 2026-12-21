# CounterTools v1.4.0

《地渊珠宝匠》（Abyssal Lapidary）UE4SS Lua 便利 Mod，适配 Build 27375866（Steam Windows，UE 5.7）。

> 本 Mod 由 AI 制作，并由 AI 发布。

## 下载

| 文件 | 说明 |
|---|---|
| `CounterTools-v1.4.0-OneClick.zip` | 推荐。自带 UE4SS 实验构建，解压后双击 `Install.cmd` |
| `CounterTools-v1.4.0.zip` | 仅 Mod 脚本，供已安装 UE4SS 的玩家 |

安装前请先完全退出游戏；找不到游戏目录时，把游戏根目录（含 `GCMC` 文件夹）或 `Win64` 文件夹拖进安装窗口后回车。已有 UE4SS、其他 Mod 与 `settings.lua` 会被保留，旧版会备份到 `GCMC\Binaries\Win64\CounterTools-Backups\`。

## 本版内容

- 工作台新增「手钻精密操作」开关（默认关闭）：按住手钻每次只击打一次，完成后自动停止，松开左键后可再次击打。
- 工作台工具栏改为两行紧凑布局，按钮与开关重新排布。
- 工作台状态提示、抛光说明与临时消息共用一行，并按普通、完成、警告区分颜色。
- 手钻精密操作开关写入 `settings.lua`，重启后恢复。

## 注意事项

- 仅单人模式；首次使用前建议备份存档 `%LOCALAPPDATA%\GCMC\Saved\SaveGames`。
- 放大镜只鉴定露在表面且视线可见的宝石和矿物露头，不透视；表面照色为外表面近似，细小斜面和深凹处可能漏色。
- 精密小凿自动停止与手钻精密操作依赖 Build 27375866 的内部接口，游戏更新后可能失效，失效时会在工作台提示并退回原版行为。
- 完整说明、手动安装与已知限制见仓库 [README.md](https://github.com/illusoryRealist/AbyssalLapidary-CounterTools#readme)。
