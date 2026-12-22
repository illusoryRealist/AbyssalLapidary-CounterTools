# CounterTools v1.6.4

《地渊珠宝匠》（Abyssal Lapidary）UE4SS Lua 便利 Mod，适配游戏 **v1.0.7**（Steam Windows，UE 5.7）。

> 本 Mod 由 AI 制作，并由 AI 发布。

## 下载

| 文件 | 说明 |
|---|---|
| `CounterTools-v1.6.4-OneClick.zip` | 推荐。自带 UE4SS 实验构建，解压后双击 `Install.cmd` |
| `CounterTools-v1.6.4.zip` | 仅 Mod 脚本，供已安装 UE4SS 的玩家 |

安装前请先完全退出游戏；找不到游戏目录时，把游戏根目录（含 `GCMC` 文件夹）或 `Win64` 文件夹拖进安装窗口后回车。已有 UE4SS、其他 Mod 与 `settings.lua` 会被保留，旧版会备份到 `GCMC\Binaries\Win64\CounterTools-Backups\`。

## 本版内容

- 放大镜在材质索引不可用时改用材质颜色核对露出体素矿种，继续避免透过外层矿物误鉴定内部矿种。
- 离线回归测试扩充到 9 个套件、172 项。

## 注意事项

- 仅单人模式；首次使用前建议备份存档 `%LOCALAPPDATA%\GCMC\Saved\SaveGames`。
- 同矿续凿在无法确认下一选区矿种时会暂停，不会继续凿击。
- 放大镜只鉴定露在表面且视线可见的真实矿种露头，不透视；表面照色为外表面近似，细小斜面和深凹处可能漏色。
- 精密小凿自动停止、同矿续凿与手钻精密操作依赖游戏 v1.0.7 的内部接口，游戏更新后可能失效，失效时会在工作台提示并退回原版行为。
- 完整说明、手动安装与已知限制见仓库 [README.md](https://github.com/illusoryRealist/AbyssalLapidary-CounterTools#readme)。
