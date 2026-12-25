# CounterTools v1.12.0

《地渊珠宝匠》（Abyssal Lapidary）UE4SS Lua 便利 Mod，适配游戏 **v1.0.7**（Steam Windows，UE 5.7）。

> 本 Mod 由 AI 制作，并由 AI 发布。

## 下载

| 文件 | 说明 |
|---|---|
| `CounterTools-v1.12.0-OneClick.zip` | 推荐。自带 UE4SS 实验构建，解压后双击 `Install.cmd` |
| `CounterTools-v1.12.0.zip` | 仅 Mod 脚本，供已安装 UE4SS 的玩家 |

安装前请先完全退出游戏；找不到游戏目录时，把游戏根目录（含 `GCMC` 文件夹）或 `Win64` 文件夹拖进安装窗口后回车。已有 UE4SS、其他 Mod 与 `settings.lua` 会被保留，旧版会备份到 `GCMC\Binaries\Win64\CounterTools-Backups\`。

## 本版内容

- 工作台新增「预切宝石」：超重的可刻面宝石可预览 1–3 颗切法虚影，调整单颗重量上限，按能力、估价或留存量排序。
- 线锯可对准并锁定推荐分割面，显示安全间距、贴边和切中虚影的提示；不会自动下锯。
- 刻面套装在首刀参数计算前切换；清空饰品方案需二次确认，商店工具栏显示购买进度与结果。

## 注意事项

- 预切能力与价格为估算，实际结果以切割和刻面结果为准。
- 仅单人模式；首次使用前建议备份存档 `%LOCALAPPDATA%\GCMC\Saved\SaveGames`。
- 检测与来源记录保存在 `GCMC\Binaries\Win64\ue4ss\Mods\CounterTools\Scripts\detections.dat`，删除该文件可清空历史记录，不会修改游戏存档。
- 完整说明与已知限制见仓库 [README.md](https://github.com/illusoryRealist/AbyssalLapidary-CounterTools#readme)。
