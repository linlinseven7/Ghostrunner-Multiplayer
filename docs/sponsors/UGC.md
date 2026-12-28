# Ghostrunner Multiplayer 与 GhostrunnerUGC 共存

联机包 **v1.2-UGC.1** 使用 v1.2 联机协议，插件 **GhostrunnerUGC v1.2.3** 需单独安装。主菜单中的「联机大厅」用于组队，「UGC」用于打开自制关卡。自制关卡和机关的多人同步尚待验证。

## 安装 GhostrunnerUGC

退出游戏，找到能直接看到 `Ghostrunner.exe` 的游戏根目录。如果装有其他 Mod，先备份 `Ghostrunner\Binaries\Win64\ue4ss\Mods\mods.txt` 等自定义文件。

解压 [GhostrunnerUGC v1.2.3](https://github.com/LongKe926/Ghostrunner-UGC/releases/tag/v1.2.3)，运行 `.Install.bat`，输入游戏根目录。安装脚本会自动选择补丁。新旧版各装了一份游戏时，给需要使用 UGC 的副本分别安装。

### 手动安装 v1.2.3

1. 把 `scripts` 文件夹里的内容复制到游戏根目录下的 `Ghostrunner\Binaries\Win64`。
2. 按下表选择一个补丁，把所选文件夹里的内容复制到 `Ghostrunner\Content\Paks`。

| 游戏版本 | 插件包内的补丁文件夹 |
| --- | --- |
| 默认公开版，Build `9002517` | `pak mod\Laster Patch` |
| `killrun` 旧版，Build `6504569` | `pak mod\Old Patch` |

安装后应能找到 `Ghostrunner\Content\Paks\LogicMods\GhostrunnerUGC.pak`。插件包内的 `Img\UGC_v1.0安装视频.mp4` 演示旧版安装方式。

如果使用 v1.2.2 的旧压缩包，请按其中的 `中文.txt` 选择 `Laster Patch` 或 `Old Patch`，将所选版本下的 `Ghostrunner` 文件夹复制到游戏根目录。

## 启动联机与加载地图

1. 在 [联机项目的 Releases 列表](https://github.com/linlinseven7/Ghostrunner-Multiplayer/releases) 选择 **UGC Edition**，把 `Ghostrunner-Multiplayer-v1.2-UGC.1-Win64.zip` 完整解压到单独目录。
2. 房主和队友登录各自的 Steam 账号，退出游戏，双击 `Play Online.cmd` 使用 DX11。要指定副本，就把已安装 UGC 的游戏根目录拖到启动脚本上。
3. 在主菜单点「联机大厅」，房主创建房间并分享房间号，队友查找后点「加入房间」。连接后点「去选关」，进入同一模式和关卡。

要玩自制地图，将 `.json` 文件放到游戏根目录下的 `Ghostrunner\Content\Paks\GhostrunnerUGC`，文件名请用英文或数字。重启游戏，点主菜单的「UGC」，选择已安装的地图。

[Ghostrunner-UGC](https://github.com/LongKe926/Ghostrunner-UGC) · [联机使用说明](../../README.md)
