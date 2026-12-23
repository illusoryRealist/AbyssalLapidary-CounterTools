# CounterTools v1.7.0

《地渊珠宝匠》（Abyssal Lapidary）UE4SS Lua 便利 Mod，适配游戏 **v1.0.7**（Steam Windows，UE 5.7）。

> 本 Mod 由 AI 制作，并由 AI 发布。

## 下载

| 文件 | 说明 |
|---|---|
| `CounterTools-v1.7.0-OneClick.zip` | 推荐。自带 UE4SS 实验构建，解压后双击 `Install.cmd` |
| `CounterTools-v1.7.0.zip` | 仅 Mod 脚本，供已安装 UE4SS 的玩家 |

安装前请先完全退出游戏；找不到游戏目录时，把游戏根目录（含 `GCMC` 文件夹）或 `Win64` 文件夹拖进安装窗口后回车。已有 UE4SS、其他 Mod 与 `settings.lua` 会被保留，旧版会备份到 `GCMC\Binaries\Win64\CounterTools-Backups\`。

## 本版内容

- 角色饰品页新增饰品套装自动切换配置面板，可为凿石、消耗品、刻面、售卖、购买分别绑定已保存的饰品方案，支持保存、清空与位置记忆。
- 进入工作台、刻面台、售卖/交付、后门拍卖场或柜台商人商品列表，或拿起凿石/消耗品工具时自动切换一次；饰品未变化时不重复提示。
- 新增「自动切换」与「切换提示」开关；无需先打开角色饰品页即可自动切换。
- 离线回归测试 10 个套件、187 项全部通过。

## 注意事项

- 仅单人模式；首次使用前建议备份存档 `%LOCALAPPDATA%\GCMC\Saved\SaveGames`。
- 请先在游戏内创建并保存饰品方案；方案被删除或改名后，对应切换会失败并记录日志。
- 售卖、购买与工具触发的场景识别依赖游戏 v1.0.7 的界面状态，游戏更新后可能失效。
- 同矿续凿在无法确认下一选区矿种时会暂停，不会继续凿击。
- 精密小凿自动停止、同矿续凿、手钻精密操作与饰品自动切换依赖游戏 v1.0.7 的内部接口，游戏更新后可能失效。
- 完整说明、手动安装与已知限制见仓库 [README.md](https://github.com/illusoryRealist/AbyssalLapidary-CounterTools#readme)。
