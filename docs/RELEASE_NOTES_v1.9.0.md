# CounterTools v1.9.0

《地渊珠宝匠》（Abyssal Lapidary）UE4SS Lua 便利 Mod，适配游戏 **v1.0.7**（Steam Windows，UE 5.7）。

> 本 Mod 由 AI 制作，并由 AI 发布。

## 下载

| 文件 | 说明 |
|---|---|
| `CounterTools-v1.9.0-OneClick.zip` | 推荐。自带 UE4SS 实验构建，解压后双击 `Install.cmd` |
| `CounterTools-v1.9.0.zip` | 仅 Mod 脚本，供已安装 UE4SS 的玩家 |

安装前请先完全退出游戏；找不到游戏目录时，把游戏根目录（含 `GCMC` 文件夹）或 `Win64` 文件夹拖进安装窗口后回车。已有 UE4SS、其他 Mod 与 `settings.lua` 会被保留，旧版会备份到 `GCMC\Binaries\Win64\CounterTools-Backups\`。

## 本版内容

- 工作台新增「线锯切面辅助」栏：拿起线锯时显示，可在直切与 45° 斜面间切换、按顺序切换 9 个切面、或换侧进刀。
- 使用键盘旋转或翻转线锯时，同样按顺序切换到下一个切面并朝向当前视角；线锯锁定或锯切中按钮禁用。
- 切面栏仅在持有线锯时出现，不改变线锯本体的切割判定与耐久消耗。
- 离线回归测试 11 个套件、199 项全部通过。

## 注意事项

- 仅单人模式；首次使用前建议备份存档 `%LOCALAPPDATA%\GCMC\Saved\SaveGames`。
- 检测与照色记录保存在 `GCMC\Binaries\Win64\ue4ss\Mods\CounterTools\Scripts\detections.dat`，删除该文件可清空历史记录，不会修改游戏存档。
- 线锯切面辅助依赖游戏 v1.0.7 的线锯工具字段与蓝图事件，游戏更新后可能失效。
- 完整说明与已知限制见仓库 [README.md](https://github.com/illusoryRealist/AbyssalLapidary-CounterTools#readme)。
