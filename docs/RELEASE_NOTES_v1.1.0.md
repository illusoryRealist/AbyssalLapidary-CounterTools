# CounterTools v1.1.0

《地渊珠宝匠》（Abyssal Lapidary）UE4SS Lua 便利 Mod，适配 Build 27375866（Steam Windows，UE 5.7）。

> 本 Mod 由 AI 制作，并由 AI 发布。

## 下载

| 文件 | 说明 |
|---|---|
| `CounterTools-v1.1.0-OneClick.zip` | 推荐。自带 UE4SS 实验构建，解压后双击 `Install.cmd` |
| `CounterTools-v1.1.0.zip` | 仅 Mod 脚本，供已安装 UE4SS 的玩家 |

安装前请先完全退出游戏；找不到游戏目录时，把游戏根目录（含 `GCMC` 文件夹）或 `Win64` 文件夹拖进安装窗口后回车。已有 UE4SS、其他 Mod 与 `settings.lua` 会被保留，旧版会备份到 `GCMC\Binaries\Win64\CounterTools-Backups\`。

## 本版内容

- 工作台新增「精密小凿单区」：按住精密小凿时锁定当前格子，连续凿击落在同一格；凿穿或松开左键后停止，普通凿、钻头与抛光石不受影响。
- 自动识别已拥有的检测器与手电：未拥有的检测项不读取，相关按钮禁用；放大镜不受工具限制。
- 柜台与工作台的照色显隐独立保存，抛光石全抛与精密小凿开关写入 `settings.lua`。
- 连续凿石时降低输入轮询频率并减少工具持有检查；详情行重排时复用已有读数控件。

## 注意事项

- 仅单人模式；首次使用前建议备份存档 `%LOCALAPPDATA%\GCMC\Saved\SaveGames`。
- 放大镜仅鉴定与外部空气连通且存在无遮挡直线的暴露面；表面照色为外表面采样，细小斜面和深凹处可能漏色。
- 精密小凿单区依赖 Build 27375866 的组件字段偏移；游戏更新后可能失效，失效时会在工作台提示并退回原版行为。
- 完整说明、手动安装与已知限制见仓库 [README.md](https://github.com/illusoryRealist/AbyssalLapidary-CounterTools#readme)。
