# CounterTools v1.5.0

《地渊珠宝匠》（Abyssal Lapidary）UE4SS Lua 便利 Mod，适配 Build 27375866（Steam Windows，UE 5.7）。

> 本 Mod 由 AI 制作，并由 AI 发布。

## 下载

| 文件 | 说明 |
|---|---|
| `CounterTools-v1.5.0-OneClick.zip` | 推荐。自带 UE4SS 实验构建，解压后双击 `Install.cmd` |
| `CounterTools-v1.5.0.zip` | 仅 Mod 脚本，供已安装 UE4SS 的玩家 |

安装前请先完全退出游戏；找不到游戏目录时，把游戏根目录（含 `GCMC` 文件夹）或 `Win64` 文件夹拖进安装窗口后回车。已有 UE4SS、其他 Mod 与 `settings.lua` 会被保留，旧版会备份到 `GCMC\Binaries\Win64\CounterTools-Backups\`。

## 本版内容

- 商人购买工具栏：打开茶商或五金店商品窗口时显示可拖动工具栏，提供「最大数量」开关与「购买全部」按钮。
- 开启「最大数量」后，选中商品会一次买满当前库存。
- 「购买全部」先显示总价，确认后按最大数量购买所有有库存商品；余额不足或商品变化时停止，可随时取消。
- 商人窗口打开时隐藏柜台矿石面板与读数，关闭后恢复。
- 商人工具栏位置与「最大数量」开关写入 `settings.lua`。

## 注意事项

- 仅单人模式；首次使用前建议备份存档 `%LOCALAPPDATA%\GCMC\Saved\SaveGames`。
- 商人购买工具栏仅适用于茶商与五金店。
- 放大镜只鉴定露在表面且视线可见的宝石和矿物露头，不透视；表面照色为外表面近似，细小斜面和深凹处可能漏色。
- 精密小凿自动停止与手钻精密操作依赖 Build 27375866 的内部接口，游戏更新后可能失效，失效时会在工作台提示并退回原版行为。
- 完整说明、手动安装与已知限制见仓库 [README.md](https://github.com/illusoryRealist/AbyssalLapidary-CounterTools#readme)。
