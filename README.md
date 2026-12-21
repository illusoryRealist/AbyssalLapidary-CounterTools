# CounterTools · 地渊珠宝匠柜台助手

《地渊珠宝匠》（Abyssal Lapidary）的 UE4SS Lua 便利 Mod。把柜台与工作台上重复的检测、照色、抛光石、放大镜和精密小凿操作收进一个可拖动工具栏。只减少操作次数，不改变原版数值、产出与鉴定时长。

当前版本 **v1.5.0**，适配 **Build 27375866**（Steam Windows，UE 5.7）。

> **制作与发布说明**：本 Mod 由 AI 制作，并由 AI 发布。

## 功能

- **可拖动工具栏**：坐上柜台或工作台自动显示，离开后隐藏；工作台采用两行紧凑布局；两个位置分别记忆，读档或切换场景后恢复。
- **一键检测**：查看矿石的遗物、腐化、活化结果；只显示当前拥有的检测工具对应项目，没有工具时按钮禁用并提示缺少的工具；检测后提示本次使用的检测项；买下、入库或取回后保留结果。
- **表面照色**：显示矿石外表面颜色与对应图鉴色名，不透视；柜台与工作台可分别开关；照色过程中按钮变为「取消照色」；买下或入库后保留结果。
- **切割后读数标记**：矿石切割后，原有检测结果显示「切割前读数，可重新检测」，重新检测后清除。
- **抛光石全抛**：用抛光石擦拭破损处一次，自动抛完全部可抛光面；保留原版每面约 8% 的破损下限，并正常消耗耐久；普通砂纸不受影响。
- **精密小凿自动停止**：精密小凿选定区域按住自动凿击时，当选定区域被破坏后，不会自动凿击后方矿石，会自动停手，直到你左键松开选中其他区域为止。
- **手钻精密操作**：开启后按住手钻每次只击打一次，完成后自动停止，松开左键后可再次击打；不影响其他工具。
- **商人购买工具栏**：打开茶商或五金店商品窗口时显示可拖动工具栏；开启「最大数量」后，选中商品会一次买满库存；点击「购买全部」会先显示总价，确认后按最大数量购买所有有库存商品，余额不足或商品变化时停止；关闭窗口后恢复柜台工具栏。
- **放大镜自动鉴定**：逐颗鉴定当前矿石上可见的宝石与矿物露头，保留原版观察时长与技能加速，正常触发图鉴、商人调查和异常事件；结束时提示已查块数、新鉴定数量和「未发现待鉴定露头」；被阻挡时说明需要关闭的窗口；支持随时取消。
- **状态提示**：工具栏底部共用一行显示状态、抛光进度和缺少工具提示，并按普通、完成、警告区分颜色。
- **设置自动保存**：显示悬浮、显示照色、两侧照色显隐、抛光石全抛、精密小凿自动停止、手钻精密操作、「最大数量」开关和各工具栏位置均会保存。

## 安装

发布页提供两个压缩包：

| 文件 | 适用情况 |
|---|---|
| `CounterTools-v1.5.0-OneClick.zip` | 推荐。自带 UE4SS 实验构建，双击 `Install.cmd` 即可 |
| `CounterTools-v1.5.0.zip` | 已安装 UE4SS 的玩家，只含 Mod 脚本 |

### 一键包

1. 完全退出游戏。
2. 把压缩包完整解压到任意文件夹。
3. 双击 `Install.cmd`。脚本会自动从 Steam 库查找游戏；找不到时，把游戏根目录（含 `GCMC` 文件夹）或 `Win64` 文件夹拖进窗口后回车。
4. 启动游戏，坐到柜台或工作台。

脚本仅在缺少 UE4SS 时放入随包的实验构建；已有 UE4SS 时保留现有加载器、设置与其他 Mod。升级时旧版会备份到 `GCMC\Binaries\Win64\CounterTools-Backups\<时间>`，并保留原有 `settings.lua`。

### 手动安装

1. 若尚未安装 UE4SS，下载实验构建 [UE4SS_v3.0.1-998-g32d8a381.zip](https://github.com/UE4SS-RE/RE-UE4SS/releases/download/experimental/UE4SS_v3.0.1-998-g32d8a381.zip)，把 `dwmapi.dll` 和 `ue4ss` 文件夹放入 `GCMC\Binaries\Win64\`。已有同名文件先备份，不要覆盖原有的 `version.dll`。
2. 将 `CounterTools` 文件夹放到 `GCMC\Binaries\Win64\ue4ss\Mods\CounterTools`（内含 `enabled.txt` 与 `Scripts\*.lua`）。
3. 确认 `GCMC\Binaries\Win64\ue4ss\Mods\mods.txt` 里有 `CounterTools : 1`。
4. 启动游戏。

### 卸载与升级

- 卸载：运行 `Uninstall.cmd`，或退出游戏后删除 `ue4ss\Mods\CounterTools`。卸载会把文件夹移到 `CounterTools-Backups\removed-<时间>`，不会改动 UE4SS 与其他 Mod。
- 升级：重新运行新版 `Install.cmd`，或覆盖 Mod 文件夹。设置保存在 `Mods\CounterTools\Scripts\settings.lua`。

## 注意事项

- 仅面向单人模式；与其他 UE4SS Mod 共用时，若同时钩住相同函数可能出现冲突。
- 首次使用前建议备份存档：`%LOCALAPPDATA%\GCMC\Saved\SaveGames`。
- 全抛会真实改变矿石的破损状态；游戏自动保存后，停用 Mod 也不会撤销已保存的修复。照色与悬浮读数只保存在当前会话，不写入存档。
- 排查日志：查看 `GCMC\Binaries\Win64\ue4ss\UE4SS.log` 中带 `[CounterTools]` 的行。

## 已知限制

- 仅在 Steam Windows 版 Build 27375866 上测试；游戏更新后可能失效。
- 表面照色采用外表面采样近似，细小斜面、深凹处可能漏色；不保证与原版手电逐像素一致。
- 放大镜只鉴定露出表面且视线可见的宝石和矿物露头，不透视；不保证与原版逐像素渲染一致。
- 全抛按原版规则抛至每面约 8% 破损下限，不会修到 0%。
- 精密小凿自动停止锁定的是按下时的选区；需要重新对准或换格时先松开左键。精密小凿自动停止与手钻精密操作依赖 Build 27375866 的内部接口，游戏更新后可能失效。
- 商人购买工具栏仅适用于茶商与五金店。

## 仓库结构

```text
Mods/CounterTools/          Mod 本体（enabled.txt 与 Scripts/*.lua）
tests/                      离线回归测试（9 个套件，154 项）
tests/run_tests.py          测试运行器
tools/                      安装/卸载脚本与发布打包脚本
使用说明.txt                 压缩包内附的简明说明
CHANGELOG.md                版本记录
```

## 开发与测试

离线回归测试需要 Lua 5.3 的 64 位动态库（例如 Cheat Engine 7.5 自带的 `lua53-64.dll`）：

```bash
python tests/run_tests.py --lua53 "C:/Program Files/Cheat Engine 7.5/lua53-64.dll"
```

或设置环境变量 `LUA53_DLL` 后运行 `python tests/run_tests.py`。测试用模拟对象覆盖面板、柜台/工作台流程、工具持有判断、精密小凿自动停止、放大镜视线几何、照色、边界、抛光状态与商人购买流程。

重新打包发布文件：

```bash
python tools/build_release.py --ue4ss-zip <UE4SS_v3.0.1-998-g32d8a381.zip>
```

产物生成在 `dist/`。

## 致谢与许可

- 本项目采用 [MIT License](LICENSE)。
- 一键包内的 UE4SS 文件来自 [RE-UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) 的 `UE4SS_v3.0.1-998-g32d8a381` 实验构建，采用 MIT License（随包保留其 `LICENSE`）。
- 《地渊珠宝匠》/ Abyssal Lapidary 版权归 Light Worm / XD 所有。本项目为非官方 Mod，与开发者及发行商无关。
