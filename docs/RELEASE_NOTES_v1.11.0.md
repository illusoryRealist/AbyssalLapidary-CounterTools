# CounterTools v1.11.0

《地渊珠宝匠》（Abyssal Lapidary）UE4SS Lua 便利 Mod，适配游戏 **v1.0.7**（Steam Windows，UE 5.7）。

> 本 Mod 由 AI 制作，并由 AI 发布。

## 下载

| 文件 | 说明 |
|---|---|
| `CounterTools-v1.11.0-OneClick.zip` | 推荐。自带 UE4SS 实验构建，解压后双击 `Install.cmd` |
| `CounterTools-v1.11.0.zip` | 仅 Mod 脚本，供已安装 UE4SS 的玩家 |

安装前请先完全退出游戏；找不到游戏目录时，把游戏根目录（含 `GCMC` 文件夹）或 `Win64` 文件夹拖进安装窗口后回车。已有 UE4SS、其他 Mod 与 `settings.lua` 会被保留，旧版会备份到 `GCMC\Binaries\Win64\CounterTools-Backups\`。

## 本版内容

- 饰品售卖方案在角色出售页与交付委托页（含物流与柜台委托交付）也会触发，售卖场景下不再同时判定购买。
- 矿物猎人领取、交付的矿石同样记录来源商人；表面照色材质失效时自动重新获取。
- 首次进入游戏时在 `UE4SS.log` 输出一次贴图流送与自动保存参数，便于排查卡顿。
- 不改变玩法效果、原版数值、8% 抛光下限与存档格式。

## 注意事项

- 仅单人模式；首次使用前建议备份存档 `%LOCALAPPDATA%\GCMC\Saved\SaveGames`。
- 检测与来源记录保存在 `GCMC\Binaries\Win64\ue4ss\Mods\CounterTools\Scripts\detections.dat`，删除该文件可清空历史记录，不会修改游戏存档。
- 完整说明与已知限制见仓库 [README.md](https://github.com/illusoryRealist/AbyssalLapidary-CounterTools#readme)。
