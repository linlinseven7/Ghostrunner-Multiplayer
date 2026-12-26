# Ghostrunner Multiplayer v1.1

《幽灵行者》Windows Steam 版的非官方 2–4 人联机 Mod。支持经典、专家和跑杀，可创建房间、邀请好友，在关卡里查看队友、聊天、标记会合点或跟随队友切关。

**支持 Steam 双版本联机。默认公开版本（新版，Build 9002517）和 `killrun`（旧版，Build 6504569）可以互联，也可以同版本组队。**

所有人都用同一个 v1.1 联机包，启动器自动识别游戏版本。进入房间后，请选择相同模式和关卡。

## UGC 兼容测试版 v1.1-ugc.1

感谢 [LongKe926](https://github.com/LongKe926) 在 [PR #1](https://github.com/linlinseven7/Ghostrunner-Multiplayer/pull/1) 提供启动器适配。先安装 [GhostrunnerUGC v1.2.2](https://github.com/LongKe926/Ghostrunner-UGC/releases/tag/v1.2.2)，公开版用 `Laster Patch`，killrun 用 `Old Patch`。本包支持联机大厅与 UGC 共存，自制地图多人同步尚待验证。优先使用 DX11。

## 下载与启动

1. 在 **Releases → v1.1-ugc.1** 下载 `Ghostrunner-Multiplayer-v1.1-UGC.1-Win64.zip`，每位玩家完整解压到独立目录。
2. 房主和队友都先登录 Steam，退出游戏后双击 `Play Online.cmd`。需要 DirectX 12 时用 `Play Online (DX12).cmd`。
3. 在主菜单点「联机大厅」。房主创建房间并分享房间号，队友查找后点「加入房间」。连接后点「去选关」。

Steam App ID 为 1139900。跟随需要本地存档已解锁目标关卡。退出游戏时等待启动窗口完成清理。

默认 **U** 聊天，**V** 标记会合点。两项都能在「游戏设置 → 联机」中改键。该页的动画流畅度用左右箭头切换低、中、高，默认中。

[用户使用方法](用户使用方法.txt) 包含房间权限、传送条件、线路测试、异常恢复和日志位置。恢复默认值后若立即绑定到冲突按键，预览可能回到先前键位。请先应用默认值，再重新绑定并保存。

## 联机版本检查

启动器检查 v1.1 联机协议版本。下方两个更新入口指向标准版，UGC 玩家请在 [发布列表](https://github.com/linlinseven7/Ghostrunner-Multiplayer/releases) 选择对应版本的 UGC Edition。

从 [GitHub 发布页](https://github.com/linlinseven7/Ghostrunner-Multiplayer/releases/latest) 或 [123 云盘](https://1815367772.share.123pan.cn/123pan/MHAiVv-0tSHd) 下载最新的 Win64 包。v1.0 玩家需要手动更新一次。v1.1 与 v1.0 使用不同的联机协议，组队前请全员升级。

从 v1.1 起，双击启动脚本后，CMD 窗口会在游戏启动前显示当前版本和最新版本。检查通过后自动启动游戏。需要更新时，窗口会列出更新内容。输入 1 打开 GitHub，输入 2 打开 123 云盘，输入 0 退出。将新版 Win64 包完整解压至新目录，再双击新目录中的启动脚本。

检查失败时输入 R 重试。需要玩单机时，可以直接从 Steam 启动游戏。

启动器优先访问广州版本服务，按固定的服务器证书指纹校验 HTTPS 请求。请求失败时改从本仓库 main 分支读取 [latest.json](latest.json)。两个来源都无法验证时暂停联机。更新清单仅提供版本和说明，两个下载选项只打开上述固定地址。

## 赞助鸣谢 · Sponsors

感谢以下玩家对 Ghostrunner Multiplayer 的赞助与支持。塔里见！

| 头像 | 赞助者 | 赞助金额 | 支持版本 |
| :---: | :--- | ---: | :---: |
| <img src="docs/sponsors/shanglihemeng.jpg" width="48" height="48" alt="殇璃和梦的头像"> | **殇璃和梦** | ¥50.00 | v1.1 |

**累计赞助 ¥50.00 · 共 1 人**

## 源码构建

本仓库和 `Ghostrunner-Multiplayer-v1.1-UGC.1-Source.zip` 提供可编辑源码。原生通信模块的入口是 `steam-pair.cpp`，Lua 逻辑、启动器和运行时资源在 `Steam-P2P-Round7/`。目录名沿用工程布局。源码保留旧入口 `Host.cmd` 和 `Join.cmd` 供兼容性测试。玩家通过大厅创建或加入房间。

在 Windows x64 上准备以下依赖。

- Zig 0.15.2，在 PowerShell 中可执行 `zig`，也可给构建脚本传 `-Zig` 指定完整路径。
- Python 3.12 和 Lupa 2.8，使用 Lua 5.4。
- Steamworks SDK 的 `public\steam` 头文件目录。接口版本须为 `SteamNetworkingSockets006` 和 `SteamNetworkingUtils003`。
- 从同版 Win64 包解压出的 `loader` 目录。脚本会核对两份 UE4SS 二进制的 SHA-256。源码树内已提供配置文件及上游许可证。

在仓库根目录打开 PowerShell。将下面两条路径改为本机目录。

```powershell
$headers = 'D:\SDK\Steamworks\public\steam'
$loader = 'D:\Downloads\Ghostrunner-Multiplayer-v1.1-UGC.1-Win64\loader'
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

打包器将 31 个 Lua 模块编译成 Lua 5.4 字节码，逐文件校验后把玩家目录与 ZIP 写入 `dist\`。若目标已存在，使用 `python .\pack-round7.py --output .\dist\next` 指定新位置。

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

原创代码使用 **GPL-3.0-only**，仅适用 GNU GPL 第 3 版。与 Win64 包对应的源码附件为 `Ghostrunner-Multiplayer-v1.1-UGC.1-Source.zip`。

[许可全文](LICENSE) · [第三方组件与素材说明](THIRD_PARTY_NOTICES.txt) · [UE4SS 许可证](Steam-P2P-Round7/loader/ue4ss/LICENSE)
