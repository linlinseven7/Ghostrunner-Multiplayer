# Ghostrunner Multiplayer v1.2-UGC.1

《幽灵行者》Steam 版的非官方 **2–4 人联机 Mod**，支持 Windows 64 位。和队友一起挑战经典、专家、跑杀，在关卡里看见彼此，分享击杀进度，标记下一处会合点。

[**联机兼容版下载与源码**](https://github.com/linlinseven7/Ghostrunner-Multiplayer/releases) · [GhostrunnerUGC v1.2.3](https://github.com/LongKe926/Ghostrunner-UGC/releases/tag/v1.2.3) · QQ 群 **540362042**

在联机项目的 Releases 列表中选择 **UGC Edition**，下载 `Ghostrunner-Multiplayer-v1.2-UGC.1-Win64.zip`。本版与标准版共用 v1.2 联机协议，可在原版关卡组队。

![经典「吸入」虚拟空间里，三位队友站在转盘前，名牌显示各自距离](docs/images/breathe.webp)

*经典「吸入」虚拟空间。使用本机测试数据摆放三名队友，展示四人视角。本文截图均为 3200 × 1800 无损实机画面，点击可查看原图。*

## 安装 GhostrunnerUGC

感谢 [LongKe926](https://github.com/LongKe926) 在 [PR #1](https://github.com/linlinseven7/Ghostrunner-Multiplayer/pull/1) 提供启动器适配。兼容版让联机大厅和 GhostrunnerUGC 在同一个游戏目录下共存。UGC 插件和地图需另行下载，自制关卡及其机关的多人同步尚待验证。

1. 退出游戏，在需要使用 UGC 的游戏副本中安装 GhostrunnerUGC v1.2.3。运行插件包的 `.Install.bat`，输入包含 `Ghostrunner.exe` 的游戏根目录。
2. 手动安装时，默认公开版选 `Laster Patch`，`killrun` 旧版选 `Old Patch`。详见 [UGC 安装和地图目录](docs/sponsors/UGC.md)。

## v1.2 更新

- 同时装了新旧版时，把想玩的游戏根目录拖到启动脚本上，即可指定本次使用的版本。
- 游戏崩溃或启动窗口被提前关闭后，再次启动时会核对并恢复上次的联机文件。
- 改善中文和特殊字符路径下的大厅贴图加载。贴图读取失败时使用纯色背景，保留大厅入口。
- 修复按 U 打开聊天框后有时无法输入的问题，改善输入法和焦点恢复。
- 修复专家「禁区」等关卡部分清怪门在读档后重新上锁、清怪后未自动开启的问题。
- 启动器提示更新时，按 3 可查看 QQ 群文件下载方法。v1.1 玩家可在更新说明里看到群号。

## 第一次联机

**支持 Steam 双版本互联。** 默认公开版（Build `9002517`）和 `killrun` 旧版（Build `6504569`）可以混合组队，也可以同版本组队。启动器自动识别游戏 Build。

1. 退出游戏，登录各自的 Steam 账号。将 `Ghostrunner-Multiplayer-v1.2-UGC.1-Win64.zip` 完整解压到单独的文件夹。
2. 优先双击 `Play Online.cmd` 使用 DX11。需要 DX12 时双击 `Play Online (DX12).cmd`。保留启动窗口，进入主菜单后点「联机大厅」。
3. 房主点「创建房间」，选择模式、起始关卡、人数和可见范围。等队友加入后点「去选关」，进入同一模式和关卡。

![主菜单最右侧的联机大厅入口](docs/images/menu.webp)

### 自定义游戏路径

双击启动脚本默认使用 Steam 安装目录。想指定另一个游戏副本时，**把包含 `Ghostrunner.exe` 的整个文件夹拖到启动脚本图标上**。两个启动脚本都支持拖放。

例如，新版装在 `D:\Games\Ghostrunner`，旧版装在 `E:\Games\Ghostrunner-Old`。这次想玩旧版，就把 `Ghostrunner-Old` 文件夹拖到 `Play Online.cmd` 上，在启动窗口核对路径和 Build `6504569`。下次双击仍使用 Steam 默认目录。

如果弹出目录选择框，选到能直接看到 `Ghostrunner.exe` 的那一层。通过 Steam 切换版本时，在游戏属性的「游戏版本及测试版」中选择版本并等待下载完成。

## 房间与按钮

![房间设置中的经典、专家、跑杀以及人数和同步选项](docs/images/rules.webp)

房主可设置 2–4 人、密码、共享击杀、中途加入、允许队友传送等规则。公开房间可以复制房间号给队友。仅好友或私人房间请打开 Steam 游戏内界面，使用「Steam 邀请好友」。

![默认版与旧版在本机双客户端测试中进入同一房间](docs/images/room.webp)

| 位置 | 按钮或默认按键 | 用法 |
| --- | --- | --- |
| 大厅 | 按房间码查找 / 加入房间 | 粘贴完整房间号，选中房间后加入。按 **F7** 刷新公开列表。 |
| 房间 | 连接线路 **F9** | 在线路页按 **F7** 测试延迟和波动。加入方可按 **F8** 自动选择或 **F10** 强制 SDR 中继。 |
| 房间 | 跟随 | 从队友所在关卡或分段起点进入，需本地存档已解锁。 |
| 关卡 | **Esc** → 切关 | 切到同一模式下队友所在的关卡，当前挑战会结束。 |
| 关卡 | **Esc** → 传送 | 房主先开启「允许队友传送」。双方在同一分段，存活并落地站稳后，点击队友旁的「传送」。 |
| 关卡 | **U** 聊天 | 输入文字，回车发送，Esc 收起，滚轮翻看历史消息。 |
| 关卡 | **V** 标记会合点 | 有同关队友时，站稳后标记当前位置，标记约 10 秒后消失。 |

![专家「禁区」同关队友与清怪门，默认版和旧版在本机双客户端中互联](docs/images/cross-build.webp)

*上图和房间截图来自默认版与旧版的本机双客户端测试。*

### 修改按键和队友显示

打开「游戏设置 → 联机」，选中「联机聊天」或「标记会合点」的主键、副键，按下新按键并应用设置。恢复默认值后，先应用再重新绑定。

![联机标签页里的队友名牌、轮廓、会合点、动画流畅度和改键设置](docs/images/settings.webp)

- 想一直看见队友名字，开启「队友名字」，关闭「远距离隐藏队友名字」。
- 想在靠近队友时也看见模型，关闭「近距离隐藏队友模型」。
- 用左右箭头切换动画流畅度，低、中、高三档，默认中。

## 更新与异常恢复

CMD 检查联机协议版本，显示 `1.2`。更新兼容版时按 **1** 打开 GitHub 发布列表，找带 **UGC Edition** 标识的 Win64 包。按 **2** 打开 123 云盘，按 **3** 查看 QQ 群 **540362042** 的群文件下载步骤，这两个渠道提供标准版。按 **0** 退出。v1.0 玩家请手动下载。每次升级都将新包解压到独立目录。

启动器先校验广州更新服务的 HTTPS 证书指纹，请求失败时读取 [主分支的版本清单](https://github.com/linlinseven7/Ghostrunner-Multiplayer/blob/main/latest.json)。两个来源都无法验证时按 **R** 重试。

启动器会复用匹配的 UE4SS。遇到已知的旧版加载器时，启动器先备份，再临时替换，退出时恢复。正常退出后等启动窗口完成清理。若上次异常退出，请先完全退出游戏，再对同一个游戏目录运行启动脚本。遇到冲突时请保留提示和备份。单人游玩可从 Steam 直接启动。

更多房间规则、日志位置和故障处理见 [用户使用方法](用户使用方法.txt)。Steam App ID 为 `1139900`。

## 赞助鸣谢 · Sponsors

感谢以下玩家对 Ghostrunner Multiplayer 的赞助与支持。塔里见！

| 头像 | 赞助者 | 赞助金额 | 支持版本 |
| :---: | :--- | ---: | :---: |
| <img src="docs/sponsors/shanglihemeng.jpg" width="48" height="48" alt="殇璃和梦的头像"> | **殇璃和梦** | ¥50.00 | v1.1 |

**累计赞助 ¥50.00 · 共 1 人**

## 源码构建

本仓库和 `Ghostrunner-Multiplayer-v1.2-UGC.1-Source.zip` 提供可编辑源码。原生通信模块的入口是 `steam-pair.cpp`，Lua 逻辑、启动器和运行时资源在 `Steam-P2P-Round7/`。目录名沿用工程布局。源码保留旧入口 `Host.cmd` 和 `Join.cmd` 供兼容性测试。玩家通过大厅创建或加入房间。

在 Windows x64 上准备以下依赖。

- Zig 0.15.2，在 PowerShell 中可执行 `zig`，也可给构建脚本传 `-Zig` 指定完整路径。
- Python 3.12 和 Lupa 2.8，使用 Lua 5.4。
- Steamworks SDK 的 `public\steam` 头文件目录。接口版本须为 `SteamNetworkingSockets006` 和 `SteamNetworkingUtils003`。
- 从同版 Win64 包解压出的 `loader` 目录。脚本会核对两份 UE4SS 二进制的 SHA-256。源码树内已提供配置文件及上游许可证。

在仓库根目录打开 PowerShell。将下面两条路径改为本机目录。

```powershell
$headers = 'D:\SDK\Steamworks\public\steam'
$loader = 'D:\Downloads\Ghostrunner-Multiplayer-v1.2-UGC.1-Win64\loader'
python -m pip install lupa==2.8
powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1 -SteamHeaders $headers -LoaderDir $loader
```

### 离线检查与打包

在同一目录依次执行，确认每步退出码为 0。Lua 测试还会生成两份供 C++ 测试读取的姿态样本。

```powershell
python .\check-gameplay-lua.py
powershell -NoProfile -ExecutionPolicy Bypass -File .\check-ui.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\check-update.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\check-moved.ps1
python .\pack-round7.py
```

打包器将 32 个 Lua 模块编译成 Lua 5.4 字节码，逐文件校验后把玩家目录与 ZIP 写入 `dist\`。若目标已存在，使用 `python .\pack-round7.py --output .\dist\next` 指定新位置。

要运行六项原生离线检查，在执行过 Lua 测试后，使用上述 `$headers` 和 PATH 中的 Zig。

```powershell
Get-ChildItem -File -Filter 'check-*.cpp' | ForEach-Object {
    $exe = Join-Path '.\obj' ($_.BaseName + '.exe')
    zig c++ -std=c++17 -target x86_64-windows-gnu -I $headers -O1 -UNDEBUG -lbcrypt -luser32 -limm32 -fno-exceptions -fno-rtti -s $_.FullName -o $exe
    if ($LASTEXITCODE -ne 0) { throw "编译失败 $exe" }
    & $exe
    if ($LASTEXITCODE -ne 0) { throw "检查失败 $exe" }
}
```

离线用例使用模拟的游戏与联网环境。实际线路质量和跨账号体验需要两名以上玩家进入同一房间验证。

## 许可

原创代码使用 **GPL-3.0-only**，仅适用 GNU GPL 第 3 版。与 Win64 包对应的源码附件为 `Ghostrunner-Multiplayer-v1.2-UGC.1-Source.zip`。

[许可全文](LICENSE) · [第三方组件与素材说明](THIRD_PARTY_NOTICES.txt) · [UE4SS 许可证](Steam-P2P-Round7/loader/ue4ss/LICENSE)
