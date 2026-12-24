# CounterTools v1.9.1

《地渊珠宝匠》（Abyssal Lapidary）UE4SS Lua 便利 Mod，适配游戏 **v1.0.7**（Steam Windows，UE 5.7）。

> 本 Mod 由 AI 制作，并由 AI 发布。

## 下载

| 文件 | 说明 |
|---|---|
| `CounterTools-v1.9.1-OneClick.zip` | 推荐。自带 UE4SS 实验构建，解压后双击 `Install.cmd` |
| `CounterTools-v1.9.1.zip` | 仅 Mod 脚本，供已安装 UE4SS 的玩家 |

安装前请先完全退出游戏；找不到游戏目录时，把游戏根目录（含 `GCMC` 文件夹）或 `Win64` 文件夹拖进安装窗口后回车。已有 UE4SS、其他 Mod 与 `settings.lua` 会被保留，旧版会备份到 `GCMC\Binaries\Win64\CounterTools-Backups\`。

## 本版内容

- 性能与卡顿优化：降低关闭 UObject 缓存时的全量扫描与属性反射开销，任务栏界面分帧错峰扫描并缓存位置，空闲输入轮询降频。
- 抛光石全抛的采样与逐帧修复按短帧预算分片执行，避免单帧卡顿；线锯切面姿态以 20Hz 缓存同步；表面照色坐标换算精简。
- 重复检测结果不再重复写入 `detections.dat`；玩法效果、原版数值、8% 抛光下限与存档格式均未改变。

## 注意事项

- 仅单人模式；首次使用前建议备份存档 `%LOCALAPPDATA%\GCMC\Saved\SaveGames`。
- 检测与照色记录保存在 `GCMC\Binaries\Win64\ue4ss\Mods\CounterTools\Scripts\detections.dat`，删除该文件可清空历史记录，不会修改游戏存档。
- 完整说明与已知限制见仓库 [README.md](https://github.com/illusoryRealist/AbyssalLapidary-CounterTools#readme)。
