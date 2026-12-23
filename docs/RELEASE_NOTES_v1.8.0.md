# CounterTools v1.8.0

《地渊珠宝匠》（Abyssal Lapidary）UE4SS Lua 便利 Mod，适配游戏 **v1.0.7**（Steam Windows，UE 5.7）。

> 本 Mod 由 AI 制作，并由 AI 发布。

## 下载

| 文件 | 说明 |
|---|---|
| `CounterTools-v1.8.0-OneClick.zip` | 推荐。自带 UE4SS 实验构建，解压后双击 `Install.cmd` |
| `CounterTools-v1.8.0.zip` | 仅 Mod 脚本，供已安装 UE4SS 的玩家 |

安装前请先完全退出游戏；找不到游戏目录时，把游戏根目录（含 `GCMC` 文件夹）或 `Win64` 文件夹拖进安装窗口后回车。已有 UE4SS、其他 Mod 与 `settings.lua` 会被保留，旧版会备份到 `GCMC\Binaries\Win64\CounterTools-Backups\`。

## 本版内容

- 柜台与工作台新增「自动检测」开关（默认关闭），满足条件时自动检测并汇总异常数量。
- 检测与照色读数按矿石保存到 Mod 的 `Scripts\detections.dat`（最多 2000 条），重启游戏后仍可查看；切割后仍会标记「切割前读数」。
- 工作台工具栏改为操作行、工具开关行与可折叠「设置」行，状态行空闲时隐藏；开关精简为「小凿自动停」「同矿续」「手钻单发」。
- 表面照色按钮统一为「表面照色」「取消照色」「隐藏照色」「显示照色」，可反复显隐缓存外壳，不再需要单独开关或重新采样。
- 饰品套装面板点击方案即切换并保存，移除单独的「保存」按钮；自动切换关闭时隐藏方案行。
- 商店购买确认框居中并补充余额不足 / 无法读取余额提示；修复部分按钮文本刷新。
- 离线回归测试 10 个套件、189 项全部通过。

## 注意事项

- 仅单人模式；首次使用前建议备份存档 `%LOCALAPPDATA%\GCMC\Saved\SaveGames`。
- 检测与照色记录保存在 `GCMC\Binaries\Win64\ue4ss\Mods\CounterTools\Scripts\detections.dat`，删除该文件可清空历史记录，不会修改游戏存档。
- 自动检测可能带来短时卡顿，不需要时可在工具栏关闭。
- 请先在游戏内创建并保存饰品方案；方案被删除或改名后，对应切换会失败并记录日志。售卖、购买与工具触发的场景识别依赖游戏 v1.0.7 的界面状态。
- 放大镜只鉴定露出表面且视线可见的真实矿种露头，不透视；材质无法确认时会保守跳过。
- 精密小凿自动停止、同矿续凿、手钻单发与饰品自动切换依赖游戏 v1.0.7 的内部接口，游戏更新后可能失效。
- 完整说明与已知限制见仓库 [README.md](https://github.com/illusoryRealist/AbyssalLapidary-CounterTools#readme)。
