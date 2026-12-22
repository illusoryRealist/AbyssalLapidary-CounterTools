# CounterTools v1.6.1

《地渊珠宝匠》（Abyssal Lapidary）UE4SS Lua 便利 Mod，适配游戏 **v1.0.7**（Steam Windows，UE 5.7）。

> 本 Mod 由 AI 制作，并由 AI 发布。

本版为游戏 v1.0.7 适配更新，功能与 v1.6.0 一致。

## 下载

| 文件 | 说明 |
|---|---|
| `CounterTools-v1.6.1-OneClick.zip` | 推荐。自带 UE4SS 实验构建，解压后双击 `Install.cmd` |
| `CounterTools-v1.6.1.zip` | 仅 Mod 脚本，供已安装 UE4SS 的玩家 |

安装前请先完全退出游戏；找不到游戏目录时，把游戏根目录（含 `GCMC` 文件夹）或 `Win64` 文件夹拖进安装窗口后回车。已有 UE4SS、其他 Mod 与 `settings.lua` 会被保留，旧版会备份到 `GCMC\Binaries\Win64\CounterTools-Backups\`。

## 主要功能

- 柜台与工作台工具栏、一键检测、表面照色、抛光石全抛、精密小凿自动停止与同矿续凿、手钻精密操作。
- 商人购买工具栏：最大数量购买与购买全部确认。
- 放大镜自动鉴定：覆盖宝石与矿物露头，保留原版观察时长与技能加速。

## 注意事项

- 仅单人模式；首次使用前建议备份存档 `%LOCALAPPDATA%\GCMC\Saved\SaveGames`。
- 同矿续凿在无法确认下一选区矿种时会暂停，不会继续凿击。
- 放大镜只鉴定露在表面且视线可见的宝石和矿物露头，不透视；表面照色为外表面近似，细小斜面和深凹处可能漏色。
- 精密小凿自动停止、同矿续凿与手钻精密操作依赖游戏 v1.0.7 的内部接口，游戏更新后可能失效，失效时会在工作台提示并退回原版行为。
- 完整说明、手动安装与已知限制见仓库 [README.md](https://github.com/illusoryRealist/AbyssalLapidary-CounterTools#readme)。
