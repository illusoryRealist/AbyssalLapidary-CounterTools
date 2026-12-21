# CounterTools v1.2.0

《地渊珠宝匠》（Abyssal Lapidary）UE4SS Lua 便利 Mod，适配 Build 27375866（Steam Windows，UE 5.7）。

> 本 Mod 由 AI 制作，并由 AI 发布。

## 下载

| 文件 | 说明 |
|---|---|
| `CounterTools-v1.2.0-OneClick.zip` | 推荐。自带 UE4SS 实验构建，解压后双击 `Install.cmd` |
| `CounterTools-v1.2.0.zip` | 仅 Mod 脚本，供已安装 UE4SS 的玩家 |

安装前请先完全退出游戏；找不到游戏目录时，把游戏根目录（含 `GCMC` 文件夹）或 `Win64` 文件夹拖进安装窗口后回车。已有 UE4SS、其他 Mod 与 `settings.lua` 会被保留，旧版会备份到 `GCMC\Binaries\Win64\CounterTools-Backups\`。

## 本版内容

- 放大镜自动鉴定覆盖普通矿物露头（`GemRank` 为 0 的矿物，排除空材质），不再只限于宝石。
- 遮挡判断补充面边缘视角，斜缝和边缘露出的矿物也能鉴定；封闭空腔和弯孔后方仍然不会透视。
- 放大镜结束时提示已查块数、新鉴定数量或「未发现待鉴定露头」。
- 日志记录每块矿石的筛选阶段，以及柜台手动放大镜完成时的对照信息，便于排查漏检原因。
- 修正空分组矿石的跳过判定。

## 注意事项

- 仅单人模式；首次使用前建议备份存档 `%LOCALAPPDATA%\GCMC\Saved\SaveGames`。
- 放大镜只鉴定露在表面且视线可见的宝石和矿物露头，不透视；表面照色为外表面近似，细小斜面和深凹处可能漏色。
- 精密小凿单区依赖 Build 27375866 的组件字段偏移；游戏更新后可能失效，失效时会在工作台提示并退回原版行为。
- 完整说明、手动安装与已知限制见仓库 [README.md](https://github.com/illusoryRealist/AbyssalLapidary-CounterTools#readme)。
