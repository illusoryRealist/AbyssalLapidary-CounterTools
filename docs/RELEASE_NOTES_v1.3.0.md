# CounterTools v1.3.0

《地渊珠宝匠》（Abyssal Lapidary）UE4SS Lua 便利 Mod，适配 Build 27375866（Steam Windows，UE 5.7）。

> 本 Mod 由 AI 制作，并由 AI 发布。

## 下载

| 文件 | 说明 |
|---|---|
| `CounterTools-v1.3.0-OneClick.zip` | 推荐。自带 UE4SS 实验构建，解压后双击 `Install.cmd` |
| `CounterTools-v1.3.0.zip` | 仅 Mod 脚本，供已安装 UE4SS 的玩家 |

安装前请先完全退出游戏；找不到游戏目录时，把游戏根目录（含 `GCMC` 文件夹）或 `Win64` 文件夹拖进安装窗口后回车。已有 UE4SS、其他 Mod 与 `settings.lua` 会被保留，旧版会备份到 `GCMC\Binaries\Win64\CounterTools-Backups\`。

## 本版内容

- 缺少检测工具或手电时提示具体原因；检测完成提示本次使用的检测项。
- 表面照色进行中，柜台与工作台按钮显示「取消照色」。
- 矿石切割后，原有读数标记为「切割前读数，可重新检测」，重新检测后清除。
- 工作台开关「精密小凿单区」改名为「精密小凿自动停止」。
- 放大镜被阻挡时提示需要关闭的窗口；阶段诊断只在无新鉴定、跳过或出错时写日志，手动鉴定对照只在上次自动鉴定为零时记录。
- 抛光全抛完成日志只在确有新增修复后重新输出。

## 注意事项

- 仅单人模式；首次使用前建议备份存档 `%LOCALAPPDATA%\GCMC\Saved\SaveGames`。
- 放大镜只鉴定露在表面且视线可见的宝石和矿物露头，不透视；表面照色为外表面近似，细小斜面和深凹处可能漏色。
- 精密小凿自动停止依赖 Build 27375866 的组件字段偏移；游戏更新后可能失效，失效时会在工作台提示并退回原版行为。
- 完整说明、手动安装与已知限制见仓库 [README.md](https://github.com/illusoryRealist/AbyssalLapidary-CounterTools#readme)。
