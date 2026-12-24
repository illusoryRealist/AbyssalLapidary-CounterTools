# CounterTools v1.10.0

《地渊珠宝匠》（Abyssal Lapidary）UE4SS Lua 便利 Mod，适配游戏 **v1.0.7**（Steam Windows，UE 5.7）。

> 本 Mod 由 AI 制作，并由 AI 发布。

## 下载

| 文件 | 说明 |
|---|---|
| `CounterTools-v1.10.0-OneClick.zip` | 推荐。自带 UE4SS 实验构建，解压后双击 `Install.cmd` |
| `CounterTools-v1.10.0.zip` | 仅 Mod 脚本，供已安装 UE4SS 的玩家 |

安装前请先完全退出游戏；找不到游戏目录时，把游戏根目录（含 `GCMC` 文件夹）或 `Win64` 文件夹拖进安装窗口后回车。已有 UE4SS、其他 Mod 与 `settings.lua` 会被保留，旧版会备份到 `GCMC\Binaries\Win64\CounterTools-Backups\`。

## 本版内容

- 新增「破碎机辅助」面板：站在破碎机旁打开操作页时显示，可开启「睡前自动启动」与「彻底粉碎记忆」，位置可拖动并单独记忆；不改变原版破碎产出、耗时与矿石消耗。
- 新增矿石来源记录：购入、入库或柜台检视时记录来源商人，信息卡显示「来源：××」，并随检测记录保存，重启后仍可查看。
- 自动检测升级为链式流程：等待矿石落桌稳定后自动完成照色、检测与放大镜鉴定，已鉴定且体量未变的矿石不重复鉴定；自动照色遵循隐藏照色设置。
- 消耗品饰品方案补充线锯与喷灯触发；状态行合并显示放大镜进度；检测记录延迟批量写入。
- 新增脚本 `crusher.lua` 并随两个发布包携带。

## 注意事项

- 仅单人模式；首次使用前建议备份存档 `%LOCALAPPDATA%\GCMC\Saved\SaveGames`。
- 检测与来源记录保存在 `GCMC\Binaries\Win64\ue4ss\Mods\CounterTools\Scripts\detections.dat`，删除该文件可清空历史记录，不会修改游戏存档。
- 破碎机辅助依赖游戏 v1.0.7 的破碎机、床与界面事件，游戏更新后可能失效。
- 完整说明与已知限制见仓库 [README.md](https://github.com/illusoryRealist/AbyssalLapidary-CounterTools#readme)。
