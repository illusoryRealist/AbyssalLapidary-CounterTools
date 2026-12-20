# CounterTools · 地渊珠宝匠柜台助手

《地渊珠宝匠》（Abyssal Lapidary）的 UE4SS Lua 便利 Mod。把柜台与工作台上重复的检测、照色、抛光石和放大镜操作收进一个可拖动工具栏。只减少操作次数，不改变原版数值、产出与鉴定时长。

当前版本 **v1.0.0**，适配 **Build 27375866**（Steam Windows，UE 5.7）。

> **制作与发布说明**：本 Mod 由 AI 制作，并由 AI 发布。

## 功能

### 柜台与工作台工具栏

- 坐到柜台或工作台后，屏幕左侧出现工具栏；离开自动隐藏。
- 拖动左侧 `≡` 移动面板，两个位置分别记忆并写入 `settings.lua`；改分辨率或 DPI 后自动收回可见范围。
- 「显示悬浮」「显示照色」分别控制矿石旁的检测读数与色片。
- 游戏内直接读档或切换场景后，回到柜台/工作台会自动重建工具栏。

### 一键检测

- 柜台：一次读取本批在售矿石（含正在检视的那块）的遗物、腐化、活化结果。
- 工作台：读取当前加工矿石的检测结果。
- 读数显示在矿石旁的悬浮信息卡：遗物为暗金色流光，腐化为锈红色流光，活化为彩色流动；无检出保持白色，未取到读数显示 `?`。
- 已检测的矿石买下、存入仓库或从仓库取回后保留结果，不必重复检测。

### 表面照色

- 一键处理柜台本批在售矿石或工作台当前矿石：只采外表面颜色并显示半透明色片，不透视内部。
- 颜色名直接读取游戏图鉴的矿物原色，并按亮度做柔化。
- 关闭「显示照色」保留已有色片与色名，再次打开不重新采样。
- 已照色矿石买下或收起后保留数据（仓库内不显示色片），重新放回工作台时恢复颜色，无需再照。

### 抛光石全抛

- 在工作台打开「抛光石全抛」，用原版抛光石擦中破损处并产生首次实际修复后，自动按原版规则处理整块矿石的其余可抛光面。
- 保留原版每面约 8% 的破损下限，按修复面数扣除原版抛光石耐久，耐久耗尽即停止。
- 普通砂纸保持原版单面效果。
- 面板区分「全抛完成」「无需抛光」与进度；完成后不再额外尝试，出现新破损、切割或换矿后重新判断。

### 放大镜自动鉴定

- 柜台处理当前在售矿石（含正在检视的那块）；工作台只处理当前加工矿石。
- 点击「放大镜」开始，运行中按钮变为「取消鉴定」。
- 按游戏自己的连续宝石分组逐颗鉴定，保持原版各品质的基础观察时长与 `IdentifySpeed` 技能加速，不提前写入下一颗。
- 只鉴定露出表面、能从外部空气直视看到的宝石；封闭空腔、被岩石挡住或隔着弯孔石壁的宝石不鉴定。
- 通过游戏原生标记与完成事件结算，仍会正常触发图鉴、商人调查、异常事件与矿石鉴定记录。
- 手动放大镜、打开图鉴或角色面板、暂停、购买、切矿、切割、换商人或离开座位时自动中止。

## 安装

发布页提供两个压缩包：

| 文件 | 适用情况 |
|---|---|
| `CounterTools-v1.0.0-OneClick.zip` | 推荐。自带 UE4SS 实验构建，双击 `Install.cmd` 即可 |
| `CounterTools-v1.0.0.zip` | 已安装 UE4SS 的玩家，只含 Mod 脚本 |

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
- 放大镜的可见性判断基于体素直线视线，只鉴定与外部空气连通且存在无遮挡视线的暴露面；不透视，也不与游戏逐像素渲染逐一比对。
- 全抛按原版规则抛至每面约 8% 破损下限，不会修到 0%。

## 仓库结构

```text
Mods/CounterTools/          Mod 本体（enabled.txt 与 Scripts/*.lua）
tests/                      离线回归测试（6 个套件，102 项）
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

或设置环境变量 `LUA53_DLL` 后运行 `python tests/run_tests.py`。测试用模拟对象覆盖面板、柜台/工作台流程、放大镜视线几何、照色、边界与抛光状态。

重新打包发布文件：

```bash
python tools/build_release.py --ue4ss-zip <UE4SS_v3.0.1-998-g32d8a381.zip>
```

产物生成在 `dist/`。

## 致谢与许可

- 本项目采用 [MIT License](LICENSE)。
- 一键包内的 UE4SS 文件来自 [RE-UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) 的 `UE4SS_v3.0.1-998-g32d8a381` 实验构建，采用 MIT License（随包保留其 `LICENSE`）。
- 《地渊珠宝匠》/ Abyssal Lapidary 版权归 Light Worm / XD 所有。本项目为非官方 Mod，与开发者及发行商无关。
