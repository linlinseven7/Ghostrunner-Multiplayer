[CmdletBinding()]
param(
    [ValidateSet('lobby', 'host', 'join', 'self')][string]$Role = 'lobby',
    [string]$GameRoot,
    [switch]$CheckOnly,
    [switch]$DX12
)

$ErrorActionPreference = 'Stop'
$probeRoot = Join-Path $env:LOCALAPPDATA 'GhostrunnerCoop\SteamProbe'
$module = 'ue4ss\Mods\GRCSteamCheck'
$fix11Pending = '.GRC-Fix11-Lobby.pending'
$loaderFiles = 'ue4ss\UE4SS.dll', 'ue4ss\UE4SS-settings.ini', 'ue4ss\LICENSE', 'dwmapi.dll'
# LICENSE is documentation and is optional in an existing installation. These
# are the files actually required to reuse the bundled UE4SS in the game dir.
$bundledRuntimeFiles = 'ue4ss\UE4SS.dll', 'ue4ss\UE4SS-settings.ini', 'dwmapi.dll'
# 已核对过的预装旧版 UE4SS。它缺少联机模块需要的 API，不能在原位复用；
# 联机期间用包内加载器临时替代，原文件先完整备份、退出后再恢复。仅精确匹配这三个文件才接管。
$preinstalledLoaderHashes = @{
    'dwmapi.dll' = '61C41237C8EE97C172AF8596317F16DE7ACFAD3EBFA1B7715D16946A65B70CA7'
    'ue4ss\UE4SS.dll' = '028AD1D14524B4C705D62092F0F94C24358AC77576DF19E281C12FBD46AF81E8'
    'ue4ss\UE4SS-settings.ini' = '3A0FDE591E3853FB990BE2709ED4B3BAE61315C0A935DB5271F58365279EA750'
}
$moduleFiles = "$module\Scripts\main.lua", "$module\enabled.txt"
$multiplayerVersion = [version]'1.2'
$githubDownload = 'https://github.com/linlinseven7/Ghostrunner-Multiplayer/releases/latest'
$ugcReleases = 'https://github.com/linlinseven7/Ghostrunner-Multiplayer/releases'
$cloudDownload = 'https://1815367772.share.123pan.cn/123pan/MHAiVv-0tSHd'

function Get-LauncherPathFile {
    Join-Path $env:LOCALAPPDATA 'GhostrunnerCoop\Launcher\game-path.txt'
}

function Find-SteamGameRoot($steam) {
    $libraries = @(Split-Path $steam -Parent)
    $vdf = Join-Path $libraries[0] 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf -PathType Leaf) {
        foreach ($line in Get-Content -LiteralPath $vdf -Encoding UTF8) {
            if ($line -match '^\s*"path"\s+"([^"]+)"') { $libraries += $Matches[1].Replace('\\','\') }
        }
    }
    foreach ($library in $libraries) {
        $apps = Join-Path $library 'steamapps'
        $manifest = Join-Path $apps 'appmanifest_1139900.acf'
        if (!(Test-Path -LiteralPath $manifest -PathType Leaf)) { continue }
        $text = Get-Content -LiteralPath $manifest -Raw -Encoding UTF8
        if ($text -match '"installdir"\s+"([^"\\/]+)"') {
            $candidate = Join-Path $apps "common\$($Matches[1])"
            if (Test-Path -LiteralPath (Join-Path $candidate 'Ghostrunner.exe') -PathType Leaf) { return $candidate }
        }
    }
}

function Select-GameRoot {
    $saved = Get-LauncherPathFile
    if (Test-Path -LiteralPath $saved -PathType Leaf) {
        $previous = (Get-Content -LiteralPath $saved -Raw -Encoding UTF8).Trim()
        if ($previous -and (Test-Path -LiteralPath (Join-Path $previous 'Ghostrunner.exe') -PathType Leaf)) { return $previous }
    }
    if ($CheckOnly) { throw '找不到 Steam 游戏目录，请通过 -GameRoot 指定。' }
    Add-Type -AssemblyName System.Windows.Forms
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    try {
        $dialog.Description = '请选择 Steam 中包含 Ghostrunner.exe 的游戏安装目录。'
        $dialog.ShowNewFolderButton = $false
        if ($dialog.ShowDialog() -ne 'OK') { throw '已取消选择目录。' }
        return $dialog.SelectedPath
    } finally { $dialog.Dispose() }
}

function Get-GameBuild([string]$hash) {
    switch ($hash) {
        'C6CEBA1A667A7859606CF3922B51ACE6F0032A2637718C2502D6B433A8202454' { return 9002517 }
        '59E6934438335CDD910A5F781DF6AD7EEBB0E6204C0B887D9F64F1F60A8BB07A' { return 6504569 }
        default { throw '游戏版本不匹配。需要 Steam Build 9002517 或 6504569（Kill Run）。' }
    }
}

# 所有修改游戏目录的路径均由固定相对路径生成，并拒绝沿途的目录联接和符号链接。
function Assert-PlainPath([string]$path) {
    for ($current = $path; $current; $current = [IO.Path]::GetDirectoryName($current)) {
        try { $attributes = [IO.File]::GetAttributes($current) }
        catch [IO.FileNotFoundException] { continue }
        catch [IO.DirectoryNotFoundException] { continue }
        if ($attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "请选择实际游戏目录。请检查目录联接或符号链接：$current"
        }
    }
}

function Get-GamePath([string]$relative) {
    $path = [IO.Path]::GetFullPath((Join-Path $bin $relative))
    if (!$path.StartsWith($bin + '\', [StringComparison]::OrdinalIgnoreCase)) { throw "目标路径越界：$path" }
    Assert-PlainPath $path
    return $path
}

function Get-DataHash([byte[]]$bytes) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '') }
    finally { $sha.Dispose() }
}

function Get-FileDigest($path) {
    if (![IO.File]::Exists($path)) { throw "缺少文件或文件类型异常：$path" }
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256 -ErrorAction Stop).Hash
}

function Assert-LoaderLayout {
    foreach ($relative in 'UE4SS.dll', 'UE4SS-settings.ini', 'Mods', 'xinput1_3.dll') {
        if (Test-Path -LiteralPath (Get-GamePath $relative)) { throw "已存在其他组件，请保留并检查：$relative" }
    }
    foreach ($relative in 'ue4ss', 'ue4ss\Mods') {
        if ([IO.File]::Exists((Get-GamePath $relative))) { throw "需要目录，已保留原文件：$relative" }
    }
}

function Get-LoaderMode {
    Assert-LoaderLayout
    if (Test-Path -LiteralPath (Get-GamePath $module)) { throw "已存在其他组件，请保留并检查：$module" }
    $proxy = Get-GamePath 'dwmapi.dll'
    if (![IO.File]::Exists($proxy)) {
        if (Test-Path -LiteralPath $proxy) { throw "现有加载器与联机包不一致，已停止。请检查 $proxy" }
        $loaderDir = Get-GamePath 'ue4ss'
        if (!(Test-Path -LiteralPath $loaderDir)) { return 'temporary' }
        # 崩溃后恢复会保留转储文件。仅允许空目录或普通崩溃转储，其他内容仍需完整校验。
        if ([IO.Directory]::Exists($loaderDir)) {
            $other = Get-ChildItem -LiteralPath $loaderDir -Force -ErrorAction Stop | Where-Object {
                $_.PSIsContainer -or ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                    $_.Name -notlike 'crash_*.dmp'
            } | Select-Object -First 1
            if (!$other) { return 'temporary' }
        }
        throw "现有加载器与联机包不一致，已停止。请检查 $loaderDir"
    }
    $proxyHash = Get-FileDigest $proxy
    $legacy = $proxyHash -eq $preinstalledLoaderHashes['dwmapi.dll']
    $expected = if ($legacy) { $preinstalledLoaderHashes } else { $hashes }
    foreach ($relative in $bundledRuntimeFiles) {
        $file = Get-GamePath $relative
        $digest = if ($relative -eq 'dwmapi.dll') { $proxyHash } elseif ([IO.File]::Exists($file)) { Get-FileDigest $file }
        if ($digest -ne $expected[$relative]) {
            throw "现有加载器与联机包不一致，已停止。请检查 $file"
        }
    }
    if ($legacy) { return 'takeover' }
    $license = Get-GamePath 'ue4ss\LICENSE'
    if ((Test-Path -LiteralPath $license) -and (Get-FileDigest $license) -ne $hashes['ue4ss\LICENSE']) {
        throw "现有加载器与联机包不一致，已停止。请检查 $license"
    }
    if (!(Test-Path -LiteralPath (Get-GamePath 'ue4ss\Mods') -PathType Container)) { return 'newMods' }
    return 'shared'
}

function New-EmptyFile($path) {
    [IO.File]::Open($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write).Dispose()
}

function Get-PlayPaths {
    $scripts = 'animation', 'chat', 'combat_doors', 'delta-locomotion', 'delta-tracks', 'diagnostics', 'killrun', 'kills', 'lobby', 'main', 'mechanisms', 'radar', 'native-sword',
        'parkour-tracks', 'quaternius-motion', 'quaternius-tracks', 'scope', 'selected-sword-tracks', 'slide-tracks',
        'snapshots', 'teammate_hud_state', 'teammate_native', 'teammate_overlay', 'teammate_outline', 'teammate_umg', 'preferences', 'native_settings', 'teammate_actions',
        'vr_progress', 'vr_bricks', 'vr_panels', 'vr_sync'
    foreach ($name in $scripts) { "Scripts\$name.lua" }
    foreach ($seat in 'host', 'join') {
        $peerName = if ($seat -eq 'host') { '加入方' } else { '房主' }
        $nameHex = [BitConverter]::ToString([Text.Encoding]::UTF8.GetBytes($peerName)).Replace('-','').ToLowerInvariant()
        foreach ($base in 'teammate-icon','teammate-head-icon',"teammate-name-$nameHex") {
            "Hud\$seat\$base.png"
            "Hud\$seat\$base-dead.png"
        }
        "Hud\$seat\teammate-role.png"
        "Hud\$seat\teammate-status-dead.png"
        "Hud\$seat\teammate-rally.png"
    }
    foreach ($seat in 'host','join','3','4') {
        "Hud\$seat\teammate-radar.png"
        foreach ($image in 'hex','dead','line','ptr') {
            "Hud\$seat\teammate-n1-$image.png"
        }
    }
    foreach ($seat in '3','4') {
        foreach ($image in 'icon','role','status-dead','rally') {
            "Hud\$seat\teammate-$image.png"
        }
    }
    foreach ($ui in 'lvl-btn','lvl-btn-active','oml-btn','oml-btn-primary','nav-pill','nav-pill-primary',
        'card-classic','card-classic-active','card-expert','card-expert-active','card-killrun','card-killrun-active',
        'code-card','modal-card','busy-card','team-card','settings-card','room-card','preview-banner',
        'chat-icon-msg','chat-icon-join','chat-icon-level','chat-icon-leave',
        'chat-panel-a','chat-strip-a','notice-card-a','notice-card-warn-a',
        'nameplate-bg-n1','nameplate-bg-dead-n1','nameplate-line-dead-n1','nameplate-ptr-dead-n1') {
        "Ui\$ui.png"
    }
}

function Get-PlayFiles($package) {
    $files = @{}
    foreach ($relative in Get-PlayPaths) {
        $file = Join-Path $package $relative
        if (![IO.File]::Exists($file)) { throw "缺少文件 $file，请完整解压 Ghostrunner Multiplayer v$multiplayerVersion-UGC.1 玩家包。" }
        $files[$relative] = $file
    }
    return $files
}

function Copy-PlayFiles($folder, $files) {
    foreach ($dir in 'Scripts', 'Hud\host', 'Hud\join', 'Hud\3', 'Hud\4', 'Ui') {
        [void][IO.Directory]::CreateDirectory((Join-Path $folder $dir))
    }
    foreach ($relative in $files.Keys) {
        [IO.File]::Copy($files[$relative], (Join-Path $folder $relative), $false)
    }
}

function Get-PlayCleanup($folder, $round) {
    # 先验证会话目录，避免沿目录联接清理其他安装。Round6 的 HUD 文件位于会话根目录。
    Assert-PlainPath $folder
    $dirs = @('Scripts')
    if ($round -eq 7) { $dirs += 'Hud', 'Hud\host', 'Hud\join', 'Hud\3', 'Hud\4', 'Ui' }
    foreach ($dir in $dirs) { Assert-PlainPath (Join-Path $folder $dir) }
    $files = @('request.txt', 'SteamCheck.dll', 'teammate-icon.png',
        'ui.txt', 'ui.tmp', 'console.txt', 'console.tmp', 'teammate-ui.txt', 'teammate-ui.size', 'teammate-room.txt',
        'teammate-ui-host.txt', 'teammate-ui-join.txt', 'teammate-ui-3.txt', 'teammate-ui-4.txt')
    foreach ($relative in Get-PlayPaths) {
        if ($round -eq 6) {
            if ($relative.StartsWith('Ui\')) { continue }
            if ($relative.StartsWith('Hud\')) { $relative = [IO.Path]::GetFileName($relative) }
        }
        $files += $relative
    }
    [array]::Reverse($dirs)
    return @{ files = $files; dirs = $dirs }
}

function Remove-PlayFiles($folder, $round = 7) {
    $cleanup = Get-PlayCleanup $folder $round
    foreach ($relative in $cleanup.files) {
        $path = Join-Path $folder $relative
        if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }
    }
    foreach ($relative in $cleanup.dirs) {
        $path = Join-Path $folder $relative
        if ([IO.Directory]::Exists($path) -and ![IO.Directory]::GetFileSystemEntries($path).Length) {
            [IO.Directory]::Delete($path, $false)
        }
    }
}

function Write-NewFile($path, [byte[]]$bytes) {
    $stream = [IO.File]::Open($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
    try {
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
    } finally { $stream.Dispose() }
}

function Set-LoaderFile($source, $target, $expectedHash, $currentHash, $staged) {
    if (Test-Path -LiteralPath $staged) { throw "临时文件已存在，已保留：$staged" }
    try {
        [IO.File]::Copy($source, $staged, $false)
        if ((Get-FileDigest $staged) -ne $expectedHash) { throw "加载器副本校验失败：$source" }
        if ($null -eq $currentHash) {
            [IO.File]::Move($staged, $target)
        } else {
            if ((Get-FileDigest $target) -ne $currentHash) { throw "加载器已变化，已保留：$target" }
            [IO.File]::Replace($staged, $target, [NullString]::Value)
        }
    } finally {
        if ([IO.File]::Exists($staged)) { [IO.File]::Delete($staged) }
    }
}

function Install-Probe($mode, $token, $folder) {
    $template = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'main.lua'))
    if (!$template.Contains('@PROBE_TOKEN@') -or !$template.Contains('@TEXTURE_FOLDER@')) {
        throw 'Invalid Steam check script.'
    }
    # Lua file APIs use the Windows code page. UE4SS expects UTF-8 for FString arguments.
    $textureFolder = $folder.Replace('\','/').Replace('"','\"') + '/'
    $source = $template.Replace('@PROBE_TOKEN@', $token).Replace('@TEXTURE_FOLDER@', $textureFolder)
    $payload = [Text.Encoding]::UTF8.GetBytes($source)
    $hashes[$moduleFiles[0]] = Get-DataHash $payload
    $record = @{
        bin = $bin; mode = $mode; hashes = $hashes; round = 7; token = $token
        keepLoaderDirectory = [IO.Directory]::Exists((Get-GamePath 'ue4ss'))
    }
    if ($mode -eq 'takeover') {
        $record.keepModsDirectory = [IO.Directory]::Exists((Get-GamePath 'ue4ss\Mods'))
        $record.takeover = @{}
        foreach ($name in $loaderFiles + 'ue4ss\UE4SS.log') {
            $path = Get-GamePath $name
            # Windows PowerShell 5.1 会把无输出的 if 序列化为 {}，缺失原件必须写入 JSON null。
            $digest = $null
            if (Test-Path -LiteralPath $path) { $digest = Get-FileDigest $path }
            if ($preinstalledLoaderHashes.ContainsKey($name) -and $digest -ne $preinstalledLoaderHashes[$name]) {
                throw "预装加载器已变化，已停止：$path"
            }
            $record.takeover[$name] = $digest
        }
    }
    # 两处记录都落盘后才安装。即使用户清空了整个本地缓存，游戏目录仍有完整副本。
    $marker = ".GRCSteamCheck-$token.pending"
    $bytes = [Text.Encoding]::UTF8.GetBytes(($record | ConvertTo-Json -Depth 5))
    Assert-PlainPath $folder
    Write-NewFile (Join-Path $folder 'install.json') $bytes
    Write-NewFile (Get-GamePath $marker) $bytes

    # 同卷改名，安装中断时不会留下半个入口脚本或 DLL。
    $stage = Get-GamePath "$marker.tmp"
    if ($mode -eq 'takeover') {
        # 备份随游戏副本移动。双记录先落盘，全部原件校验完才替换加载器。
        [void][IO.Directory]::CreateDirectory((Get-GamePath "$marker.loader\ue4ss"))
        foreach ($name in $record.takeover.Keys) {
            $digest = $record.takeover[$name]
            if (!$digest) { continue }
            Set-LoaderFile (Get-GamePath $name) (Get-GamePath "$marker.loader\$name") $digest $null $stage
        }
    }
    [void][IO.Directory]::CreateDirectory((Get-GamePath "$module\Scripts"))
    Write-NewFile $stage $payload
    [IO.File]::Move($stage, (Get-GamePath $moduleFiles[0]))
    New-EmptyFile (Get-GamePath $moduleFiles[1])
    if ($mode -in 'temporary','takeover') {
        foreach ($name in $loaderFiles) {
            $current = if ($mode -eq 'takeover') { $record.takeover[$name] }
            Set-LoaderFile (Join-Path $PSScriptRoot "loader\$name") (Get-GamePath $name) $hashes[$name] $current $stage
        }
    }
}

function Get-ProbeToken($path) {
    # 将实际入口还原为发布时的模板，只核对字节，绝不执行残留脚本。
    if ([IO.FileInfo]::new($path).Length -gt 65536) { throw "联机入口大小异常，已保留：$path" }
    $text = [Text.UTF8Encoding]::new($false, $true).GetString([IO.File]::ReadAllBytes($path))
    if ($text -cnotmatch '(?m)^local token = "([a-f0-9]{32})"\r?$') { throw "联机入口编号无法识别，已保留：$path" }
    $id = $Matches[1]
    $template = $text
    if ($text -cmatch '(?m)^local textureFolder = "([^"\r\n]+)"\r?$') {
        $texture = $Matches[1]
        $expected = (Join-Path $probeRoot $id).Replace('\','/') + '/'
        if ($texture -cne $expected -and $texture -cnotmatch "^[A-Za-z]:/[^""]+/GhostrunnerCoop/SteamProbe/$id/$") {
            throw "联机入口的会话路径不匹配，已保留：$path"
        }
        $template = $template.Replace($texture, '@TEXTURE_FOLDER@')
    }
    $template = $template.Replace($id, '@PROBE_TOKEN@')
    $known = @(
        '442787E58517CB75AD29B1166F45EAF02BEECA0376D19AE03035A70D156D24C5' # Check 至 Round4
        '8ED10EC84902CEAE71E104F46CF6EF3CAAAECCF94B09CFC4319EF5D1DAA7C060' # Round5
        '0377A899CBCC91E2A1D72567E9E286EBA3F47920E20532C8576F08E08626C177' # Round6
        'E2E63D82CDDF6C34B5670979A7812C9ACADF94B126915BA35FF3C428174D703E' # Fix11 至 v1.1
        (Get-FileDigest (Join-Path $PSScriptRoot 'main.lua'))
    )
    if ((Get-DataHash ([Text.Encoding]::UTF8.GetBytes($template))) -notin $known) {
        throw "联机入口内容已修改或版本未知，已保留：$path"
    }
    return $id
}

function Read-ProbeRecord($file, $pending, $token) {
    $record = $null
    Assert-PlainPath $file
    foreach ($path in $file, $pending) {
        if ([IO.Directory]::Exists($path) -or ([IO.File]::Exists($path) -and [IO.FileInfo]::new($path).Length -gt 65536)) {
            throw "恢复记录的类型或大小异常，已保留：$path"
        }
    }
    $primary = [IO.File]::Exists($file) -and [IO.FileInfo]::new($file).Length
    $backup = [IO.File]::Exists($pending) -and [IO.FileInfo]::new($pending).Length
    if (!$primary -and !$backup) { return }
    if ($primary) {
        try { $record = [IO.File]::ReadAllText($file) | ConvertFrom-Json }
        catch {
            if (!$backup) { throw "恢复记录损坏且没有备用记录，已停止：$file" }
            Write-Host '本地恢复记录损坏，正在核对游戏目录中的备用记录。'
        }
    }
    if (!$record) {
        if (!$backup) { throw "恢复记录内容异常，已停止：$file" }
        try { $record = [IO.File]::ReadAllText($pending) | ConvertFrom-Json }
        catch { throw "备用恢复记录损坏，已保留文件：$pending" }
        if (!$record.token) { throw "备用恢复记录缺少编号，已停止：$pending" }
        Write-Host '正在使用游戏目录中的备用记录。'
    } elseif ($backup) {
        # 第二次写入可能停在 UTF-8 字符中间，只允许与有效主记录完全相同的字节前缀。
        $first = [IO.File]::ReadAllBytes($file)
        $second = [IO.File]::ReadAllBytes($pending)
        if (!$record.token -or $second.Length -gt $first.Length -or
            (Get-DataHash $second) -ne (Get-DataHash $first[0..($second.Length - 1)])) {
            throw "两份恢复记录不一致，已停止。请核对 $file 和 $pending"
        }
    }
    if ($record.bin -isnot [string] -or
        ($record.bin -ne $bin -and $record.bin -notmatch '^(?:[A-Za-z]:|\\\\.+)\\(?:.+\\)?Ghostrunner\\Binaries\\Win64$')) {
        throw "恢复记录中的游戏目录无效，已保留：$pending"
    }
    if ($null -ne $record.token -and ($record.token -isnot [string] -or $record.token -cne $token)) {
        throw "恢复记录的编号与标记不匹配：$pending"
    }
    if ($record.mode -isnot [string] -or $record.mode -notin 'temporary','shared','newMods','takeover' -or
        ($record.mode -eq 'takeover') -ne ($null -ne $record.takeover)) {
        throw "请使用上次的联机包恢复原加载器：$file"
    }
    $entry = $moduleFiles[0]
    if ($record.hashes.$entry -isnot [string] -or $record.hashes.$entry -notmatch '^[a-f0-9]{64}$') {
        throw "恢复记录缺少有效的入口校验值，已停止：$file"
    }
    foreach ($relative in $loaderFiles + $moduleFiles[1]) {
        if ($record.hashes.$relative -isnot [string] -or $record.hashes.$relative -ne $hashes[$relative]) {
            throw "恢复记录与已验证的组件不匹配，已停止：$relative"
        }
    }
    return $record
}

function Get-Fix11Files {
    $plan = [ordered]@{}
    # 仅处理曾被直接解压到 Win64 的 Fix11。正式包及其同名资源不参与迁移。
    if ($PSScriptRoot -eq $bin -or [IO.File]::Exists("$bin\Play Online.cmd") -or
        [IO.File]::Exists("$bin\Play Online (DX12).cmd")) { return $plan }
    $staged = Get-GamePath $fix11Pending
    $resume = Test-Path -LiteralPath $staged
    if (!$resume -and ![IO.File]::Exists("$bin\Run.ps1") -and ![IO.File]::Exists("$bin\Lobby.cmd")) { return $plan }

    $list = Join-Path $PSScriptRoot 'loader\Fix11.sha256'
    $bytes = [IO.File]::ReadAllBytes($list)
    if ((Get-DataHash $bytes) -ne 'A04B03474E26D075FAD49F3246328CDD59F6895FCD0DCCB57F73B26653DB7F44') {
        throw "旧版校验清单损坏，请重新解压完整联机包：$list"
    }
    $known = [ordered]@{}
    foreach ($line in [Text.Encoding]::ASCII.GetString($bytes).TrimEnd().Split([char]10)) {
        $known[$line.Substring(66)] = $line.Substring(0,64)
    }
    $run = Get-GamePath 'Run.ps1'
    $lobby = Get-GamePath 'Lobby.cmd'
    $overlayName = $known.Keys | Where-Object { $_ -like '*.exe' }
    $overlay = Get-GamePath $overlayName
    $isFix11 = [IO.File]::Exists($run) -and (Get-FileDigest $run) -eq $known['Run.ps1']
    if ($resume) {
        if ((Test-Path -LiteralPath $run) -or (Test-Path -LiteralPath $lobby) -or
            (Get-FileDigest $staged) -ne $known['Lobby.cmd']) {
            throw "旧联机包的恢复标记冲突或已被修改，已保留：$staged"
        }
    } elseif (!$isFix11) {
        $hasLobby = [IO.File]::Exists($lobby) -and (Get-FileDigest $lobby) -eq $known['Lobby.cmd']
        $hasOverlay = [IO.File]::Exists($overlay) -and (Get-FileDigest $overlay) -eq $known[$overlayName]
        if (!$hasLobby -or !$hasOverlay) {
            if ($hasLobby -or $hasOverlay) {
                throw "旧联机包的启动文件已修改或不完整，已保留。请检查 $run 和 $lobby"
            }
            return $plan
        }
    }
    # 最后再移动用于识别版本的文件，中途退出后仍能继续。
    $anchors = $overlayName, 'Lobby.cmd', 'Run.ps1'
    $files = @($known.Keys | Where-Object { $_ -notin $anchors }) + $anchors
    foreach ($name in $files) {
        $path = if ($resume -and $name -eq 'Lobby.cmd') { $staged } else { Get-GamePath $name }
        if (!(Test-Path -LiteralPath $path)) { continue }
        if ((Get-FileDigest $path) -ne $known[$name]) { throw "旧版联机文件已被修改，已停止恢复：$path" }
        $plan[$name] = $known[$name]
    }
    return $plan
}

function Remove-EmptyGameDirs($dirs) {
    foreach ($relative in ($dirs | Sort-Object -Unique | Sort-Object Length -Descending)) {
        $path = Get-GamePath $relative
        if ([IO.Directory]::Exists($path) -and ![IO.Directory]::GetFileSystemEntries($path).Length) {
            [IO.Directory]::Delete($path, $false)
        }
    }
}

function Backup-ProbeFiles($plan, $marker) {
    $backup = Join-Path $root ('Ghostrunner-Multiplayer-Backup\' + [guid]::NewGuid().ToString('N') + '\Win64')
    Assert-PlainPath $backup
    $moved = [Collections.Generic.List[string]]::new()
    Write-Host "备份旧版联机文件到 $backup"
    # 若缺少 Run.ps1，两份特征文件共同确认旧版。用同卷改名保留已核实的入口，最后再移入备份。
    $pair = $plan.Contains('Lobby.cmd') -and !$plan.Contains('Run.ps1')
    $renamed = $false
    if ($pair) {
        $lobby = Get-GamePath 'Lobby.cmd'
        $staged = Get-GamePath $fix11Pending
        if ([IO.File]::Exists($lobby)) {
            if ((Get-FileDigest $lobby) -ne $plan['Lobby.cmd']) { throw "恢复期间文件已变更：$lobby" }
            [IO.File]::Move($lobby, $staged)
            $renamed = $true
        }
    }
    try {
        foreach ($name in $plan.Keys) {
            $source = if ($pair -and $name -eq 'Lobby.cmd') { Get-GamePath $fix11Pending } else { Get-GamePath $name }
            $dest = Join-Path $backup $name
            Assert-PlainPath $dest
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
            if ((Get-FileDigest $source) -ne $plan[$name]) { throw "恢复期间文件已变更：$source" }
            if ($name -eq $marker) {
                [IO.File]::Copy($source, $dest, $false)
            } else {
                [IO.File]::Move($source, $dest)
                $moved.Add($name)
            }
            if ((Get-FileDigest $dest) -ne $plan[$name]) { throw "备份校验失败：$dest" }
        }
    } catch {
        for ($i = $moved.Count - 1; $i -ge 0; $i--) {
            $name = $moved[$i]
            try {
                $dest = Join-Path $backup $name
                Assert-PlainPath $dest
                $original = if ($pair -and $name -eq 'Lobby.cmd') { $fix11Pending } else { $name }
                [IO.File]::Move($dest, (Get-GamePath $original))
            } catch { Write-Warning "文件无法放回，请保留备份并核对：$dest" }
        }
        if ($renamed -and [IO.File]::Exists($staged)) { [IO.File]::Move($staged, $lobby) }
        throw "恢复中断，请关闭占用文件的程序后重试。$($_.Exception.Message)"
    }
}

function Remove-EmptyFix11Dirs($legacy) {
    $dirs = foreach ($file in $legacy.Keys) {
        for ($dir = [IO.Path]::GetDirectoryName($file); $dir; $dir = [IO.Path]::GetDirectoryName($dir)) { $dir }
    }
    Remove-EmptyGameDirs $dirs
}

function Test-SharedLoader {
    $mods = Get-GamePath 'ue4ss\Mods'
    if ([IO.Directory]::Exists($mods)) {
        foreach ($item in [IO.Directory]::GetFileSystemEntries($mods)) {
            if ([IO.Path]::GetFileName($item) -ne 'GRCSteamCheck') { return $true }
        }
    }
    $dir = Get-GamePath 'ue4ss'
    if ([IO.Directory]::Exists($dir)) {
        foreach ($item in Get-ChildItem -LiteralPath $dir -Force) {
            if ($item.Name -in 'Mods','UE4SS.dll','UE4SS-settings.ini','LICENSE','UE4SS.log') { continue }
            if (!$item.PSIsContainer -and !($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
                $item.Name -like 'crash_*.dmp') { continue }
            return $true
        }
    }
    return $false
}

function Assert-ProbeLayout {
    foreach ($name in $module, "$module\Scripts") {
        $dir = Get-GamePath $name
        if ([IO.File]::Exists($dir)) { throw "联机模块目录类型异常：$dir" }
        if (![IO.Directory]::Exists($dir)) { continue }
        foreach ($path in [IO.Directory]::GetFileSystemEntries($dir)) {
            $relative = $path.Substring($bin.Length + 1)
            if ($relative -ne "$module\Scripts" -and $relative -notin $moduleFiles) {
                throw "联机模块内有无法确认的文件，已停止恢复：$path"
            }
        }
    }
}

function Get-TakeoverPlan($record, $backupRoot) {
    # 先核对整组原件、备份和现有文件。还原到一半时，已恢复的文件可安全跳过。
    $files = @()
    foreach ($name in $loaderFiles + 'ue4ss\UE4SS.log') {
        $entry = $record.takeover.PSObject.Properties[$name]
        $original = $entry.Value
        if (!$entry -or ($null -ne $original -and ($original -isnot [string] -or $original -notmatch '^[a-f0-9]{64}$')) -or
            ($preinstalledLoaderHashes.ContainsKey($name) -and $original -ne $preinstalledLoaderHashes[$name])) {
            throw "无法确认预装加载器，已保留：$name"
        }
        $path = Get-GamePath $name
        $current = if (Test-Path -LiteralPath $path) { Get-FileDigest $path }
        if ($current -and $current -ne $original -and $name -ne 'ue4ss\UE4SS.log' -and $current -ne $hashes[$name]) {
            throw "加载器已被其他程序修改，已保留：$path"
        }
        $backup = Join-Path $backupRoot $name
        Assert-PlainPath $backup
        if (Test-Path -LiteralPath $backup) {
            if ((Get-FileDigest $backup) -ne $original) { throw "原加载器备份已变化，已保留：$backup" }
        } elseif ($current -ne $original -and $original) {
            throw "缺少原加载器备份，已停止：$backup"
        }
        $files += @{ name = $name; backup = $backup; original = $original; current = $current }
    }
    return $files
}

function Restore-TakeoverLoader($files, $stage) {
    foreach ($file in $files) {
        if ($file.current -eq $file.original) { continue }
        $path = Get-GamePath $file.name
        if ($file.original) {
            Set-LoaderFile $file.backup $path $file.original $file.current $stage
        } else {
            if ((Get-FileDigest $path) -ne $file.current) { throw "清理期间文件已变更：$path" }
            [IO.File]::Delete($path)
        }
    }
}

function Remove-TakeoverBackup($files, $backupRoot) {
    foreach ($file in $files) {
        $path = Get-GamePath $file.name
        $digest = if (Test-Path -LiteralPath $path) { Get-FileDigest $path }
        if ($digest -ne $file.original) { throw "加载器还原校验失败，已保留备份：$path" }
    }
    foreach ($file in $files) {
        Assert-PlainPath $file.backup
        if (![IO.File]::Exists($file.backup)) { continue }
        if ((Get-FileDigest $file.backup) -ne $file.original) { throw "原加载器备份已变化：$($file.backup)" }
        [IO.File]::Delete($file.backup)
    }
    foreach ($path in (Join-Path $backupRoot 'ue4ss'), $backupRoot) {
        Assert-PlainPath $path
        if ([IO.Directory]::Exists($path) -and ![IO.Directory]::GetFileSystemEntries($path).Length) {
            [IO.Directory]::Delete($path, $false)
        }
    }
    if (Test-Path -LiteralPath $backupRoot) {
        throw "原加载器已恢复，备份目录中还有其他文件。请将它们移出后重试：$backupRoot"
    }
}

function Restore-Probe($marker, $legacy = $null) {
    if ($marker -cnotmatch '^\.GRCSteamCheck-([0-9a-f]{32})\.pending$') { throw "无法识别恢复记录：$marker" }
    $token = $Matches[1]
    $pending = Get-GamePath $marker
    $pendingHash = if ([IO.File]::Exists($pending)) { Get-FileDigest $pending }
    $folder = Join-Path $probeRoot $token
    $file = Join-Path $folder 'install.json'
    $record = Read-ProbeRecord $file $pending $token
    # 复制或移动游戏后，两处记录可能仍属于原安装。旧路径只作比较，所有操作限定在当前副本。
    $relocated = $null -ne $record -and $record.bin -ne $bin
    # Wait-Process 返回后，系统的进程列表可能仍短暂保留退出中的游戏。
    $retries = 0
    while (Get-Process -Name 'Ghostrunner-Win64-Shipping' -ErrorAction SilentlyContinue) {
        if (++$retries -gt 20) { throw '请退出游戏后再次运行，以恢复临时组件。' }
        Start-Sleep -Milliseconds 100
    }
    $takeover = $record.mode -eq 'takeover'
    $oldBackup = Join-Path $folder 'loader-backup'
    $gameBackup = Get-GamePath "$marker.loader"
    if (!$takeover -and ((Test-Path -LiteralPath $oldBackup) -or (Test-Path -LiteralPath $gameBackup))) {
        throw "检测到其他版本的加载器备份，请用原联机包恢复：$folder"
    }
    Assert-LoaderLayout
    Assert-ProbeLayout
    $plan = [ordered]@{}
    $dirs = @("$module\Scripts", $module)
    $main = Get-GamePath $moduleFiles[0]
    $hasEntry = [IO.File]::Exists($main)
    if ($hasEntry) {
        if ((Get-ProbeToken $main) -cne $token) { throw "联机模块与恢复标记的编号不一致，已保留：$main" }
    } elseif (![IO.File]::Exists($pending)) {
        throw "缺少可识别的联机入口和恢复标记，已保留：$module"
    }

    # 共享加载器必须完整。独占安装可能刚写完部分文件就中断。
    $present = [ordered]@{}
    foreach ($name in @($loaderFiles[3]) + $loaderFiles[0..2]) {
        foreach ($suffix in 'orig','stage') {
            if (Test-Path -LiteralPath (Get-GamePath "$name.$token.$suffix")) {
                throw "检测到旧 UGC 加载器备份，请使用原版启动器恢复：$name.$token.$suffix"
            }
        }
        if ($takeover) { continue }
        $path = Get-GamePath $name
        if (!(Test-Path -LiteralPath $path)) { continue }
        if ((Get-FileDigest $path) -ne $hashes[$name]) { throw "现有加载器与联机包不一致，已停止。请检查 $path" }
        $present[$name] = $hashes[$name]
    }
    if ($takeover) {
        # v1.1-UGC.1 仅在本地会话中保留原件，复制游戏后不能移走原安装的备份。
        $backupRoot = if ($record.token) { $gameBackup } else { $oldBackup }
        $loaderPlan = Get-TakeoverPlan $record $backupRoot
        if (!$record.keepModsDirectory) { $dirs += 'ue4ss\Mods' }
    }
    $shared = $record.mode -in 'shared','newMods' -or (Test-SharedLoader)
    $incomplete = !$takeover -and @($bundledRuntimeFiles | Where-Object { !$present.Contains($_) }).Count -gt 0
    if ($incomplete -and ($shared -or (!$record -and $present.Count -and ![IO.File]::Exists($main) -and !$legacy.Count))) {
        throw "现有加载器缺少组件，无法确认归属，已保留。请检查 $bin\ue4ss 和 dwmapi.dll"
    }
    # 没有记录时，完整的加载器优先复用，避免移走其他 Mod 安装的文件。
    $temporary = !$takeover -and !$shared -and ($record.mode -eq 'temporary' -or $incomplete -or
        ($legacy.Count -and [IO.File]::Exists($main)))
    if ($temporary) {
        foreach ($name in $present.Keys) { $plan[$name] = $present[$name] }
    }
    $stage = Get-GamePath "$marker.tmp"
    if (Test-Path -LiteralPath $stage) {
        if (!$record.token) { throw "无法确认临时文件的来源，已保留：$stage" }
        $plan["$marker.tmp"] = Get-FileDigest $stage
    }
    if ($temporary) {
        $log = Get-GamePath 'ue4ss\UE4SS.log'
        if ([IO.Directory]::Exists($log)) { throw "加载器日志路径异常，已保留：$log" }
        if ([IO.File]::Exists($log)) { $plan['ue4ss\UE4SS.log'] = Get-FileDigest $log }
        if (!$record.keepLoaderDirectory) { $dirs += 'ue4ss' }
    }
    if ($temporary -or $record.mode -eq 'newMods') { $dirs += 'ue4ss\Mods' }
    foreach ($name in $legacy.Keys) { $plan[$name] = $legacy[$name] }
    # 最后才移动入口。中断后可凭入口继续核验，或在只剩标记时完成收尾。
    foreach ($name in $moduleFiles[1], $moduleFiles[0]) {
        $path = Get-GamePath $name
        if (!(Test-Path -LiteralPath $path)) { continue }
        $digest = Get-FileDigest $path
        if (($record -and $digest -ne $record.hashes.$name) -or
            ($name -eq $moduleFiles[1] -and $digest -ne $hashes[$name])) {
            throw "联机文件已被修改，已停止恢复：$path"
        }
        $plan[$name] = $digest
    }
    if ($relocated) {
        if (!$hasEntry -and $plan.Count) { throw "副本缺少可核验的联机入口，已保留文件：$bin" }
        Write-Host '检测到游戏目录已移动或复制，正在备份并恢复当前副本。'
    }
    $cleanSession = !$relocated -and $record.round -in 6,7 -and [IO.Directory]::Exists($folder)
    if ($cleanSession) { [void](Get-PlayCleanup $folder $record.round) }

    # 孤立的入口通过校验后也补上标记。直至整个清理结束，保留下一次重试的依据。
    if (!$pendingHash) {
        New-EmptyFile $pending
        $pendingHash = Get-FileDigest $pending
    }
    if ($takeover) {
        if ($plan.Contains("$marker.tmp")) {
            if ((Get-FileDigest $stage) -ne $plan["$marker.tmp"]) { throw "临时文件已变化：$stage" }
            [IO.File]::Delete($stage)
            $plan.Remove("$marker.tmp")
        }
        Restore-TakeoverLoader $loaderPlan $stage
    }
    if ($relocated -or !$record.token -or $legacy.Count -or $plan.Contains("$marker.tmp")) {
        $plan[$marker] = $pendingHash
        Backup-ProbeFiles $plan $marker
        if ($legacy.Count) { Remove-EmptyFix11Dirs $legacy }
    } else {
        foreach ($name in $plan.Keys) {
            $path = Get-GamePath $name
            if ((Get-FileDigest $path) -ne $plan[$name]) { throw "清理期间文件已变更，已保留：$path" }
            [IO.File]::Delete($path)
        }
    }
    Remove-EmptyGameDirs $dirs
    if ($cleanSession) { Remove-PlayFiles $folder $record.round }
    [void](Get-LoaderMode)
    if ((Get-FileDigest (Get-GamePath $marker)) -ne $pendingHash) { throw "恢复标记已变化，请核对：$pending" }
    if ($takeover -and (!$relocated -or $record.token)) { Remove-TakeoverBackup $loaderPlan $backupRoot }
    [IO.File]::Delete($pending)
    Write-Host '已清理本次临时组件。'
}

function Restore-InterruptedLaunch {
    $entries = @(Get-ChildItem -LiteralPath $bin -Filter '.GRCSteamCheck-*.pending' -Force)
    $hasModule = Test-Path -LiteralPath (Get-GamePath $module)
    $legacy = Get-Fix11Files
    if (!$entries.Count -and !$hasModule) {
        $orphan = Get-ChildItem -LiteralPath $bin -Filter '.GRCSteamCheck-*.pending.loader' -Force | Select-Object -First 1
        if ($orphan) { throw "检测到缺少恢复标记的原加载器备份，请保留并核对：$($orphan.FullName)" }
        if (!$legacy.Count) { return }
    }
    if ($CheckOnly) { throw '发现待恢复的联机组件，正常启动脚本可恢复。' }
    if ($entries.Count -gt 1) { throw "存在多份待恢复标记，无法确认会话。请保留文件并核对：$bin" }
    if (Get-Process -Name 'Ghostrunner','Ghostrunner-Win64-Shipping','TeammateOverlay' -ErrorAction SilentlyContinue) {
        throw '请先退出游戏和队友叠加窗口后重试。'
    }
    Write-Host '检测到上次联机异常退出或旧版残留，正在检查并恢复游戏环境……' -ForegroundColor Yellow
    if ($entries.Count) {
        if ($entries[0].PSIsContainer) { throw "恢复标记类型异常：$($entries[0].FullName)" }
        Restore-Probe $entries[0].Name $legacy
    } elseif ($hasModule) {
        $entry = Get-GamePath $moduleFiles[0]
        if (![IO.File]::Exists($entry)) { throw "无法确认联机模块的来源，已保留。请检查：$entry" }
        $id = Get-ProbeToken $entry
        Restore-Probe ".GRCSteamCheck-$id.pending" $legacy
    } else {
        [void](Get-LoaderMode)
        Backup-ProbeFiles $legacy
        Remove-EmptyFix11Dirs $legacy
    }
    Write-Host '游戏环境恢复成功。' -ForegroundColor Green
}

function Wait-GameProcess([string]$exe, [string]$token, $game) {
    $deadline = [DateTime]::UtcNow.AddSeconds(100)
    $mismatches = 0
    do {
        if ($game -and $game.HasExited) { throw "游戏副本启动后提前退出，退出码 $($game.ExitCode)。" }
        $process = Get-CimInstance Win32_Process -Filter "Name='Ghostrunner-Win64-Shipping.exe'" | Select-Object -First 1
        if ($process) {
            if ($process.ExecutablePath -eq $exe -and $process.CommandLine -cmatch "(?:^|[\s`"])-GhostrunnerSteamProbe=$token(?=[\s`"]|$)") {
                return $process
            }
            # 进程刚出现时，CIM 可能还读不到路径或完整命令行。
            if (++$mismatches -ge 6) { throw 'Steam 启动的游戏目录或探测参数不匹配。' }
        }
        Start-Sleep -Milliseconds 400
    } while ([DateTime]::UtcNow -lt $deadline)
    throw '等待游戏启动超时，请检查 Steam 提示。'
}

function Get-SteamArguments([string]$token, [switch]$DX12, [switch]$Direct) {
    $prefix = if ($Direct) { '-steam' } else { '-applaunch 1139900' }
    $launch = "$prefix -GhostrunnerSteamProbe=$token"
    if ($DX12) { $launch += ' -dx12' }
    return $launch
}

function New-GameStartInfo([string]$exe, [string]$token, [switch]$DX12) {
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $exe
    $info.WorkingDirectory = [IO.Path]::GetDirectoryName($exe)
    $info.UseShellExecute = $false
    $info.Arguments = Get-SteamArguments $token -DX12:$DX12 -Direct
    $info.EnvironmentVariables['SteamAppId'] = '1139900'
    return $info
}

function Get-Request([int]$build) {
    $label = [guid]::NewGuid().ToString('N').Substring(0, 6).ToUpperInvariant()
    return "$($Role.ToLowerInvariant()) GR-$label $build"
}

function Send-RoomChoice($choice, $rooms, $directory) {
    $label = $choice.Trim().ToUpperInvariant()
    if ($label -eq 'R') {
        $command = 'refresh'
    } elseif (!$rooms.ContainsKey($label)) {
        Write-Host '请选择有空位的未加密房间，或输入 R 刷新。' -ForegroundColor Yellow
        return $false
    } elseif (!$rooms[$label]) {
        Write-Host '房间码重复或已被重新使用。请在游戏内核对房主后加入。' -ForegroundColor Yellow
        return $false
    } else {
        $command = "join $($rooms[$label]) $label"
    }
    $target = Join-Path $directory 'console.txt'
    if ([IO.File]::Exists($target)) { return $false }
    $stage = Join-Path $directory 'console.tmp'
    [IO.File]::WriteAllText($stage, "$command`r`n", [Text.Encoding]::ASCII)
    [IO.File]::Move($stage, $target)
    return $true
}

# Only hide a dedicated launcher console. Never hide an existing user terminal.
function Get-LauncherWindow {
    if ($env:GRC_LAUNCH_WINDOW -ne '1' -or $Role -eq 'self') { return [IntPtr]::Zero }
    try {
        $processInfo = Get-CimInstance Win32_Process -Filter "ProcessId=$PID"
        $parent = Get-CimInstance Win32_Process -Filter "ProcessId=$($processInfo.ParentProcessId)"
        if ($parent.Name -ne 'cmd.exe' -or $parent.CommandLine -notmatch '(?:^|\s)/c\s') { return [IntPtr]::Zero }
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class CoopLauncherWindow {
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("kernel32.dll")] public static extern uint GetConsoleProcessList([Out] uint[] ids, uint size);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hwnd, int command);
}
"@
        $handle = [CoopLauncherWindow]::GetConsoleWindow()
        $ids = [uint32[]]::new(2)
        if ([CoopLauncherWindow]::GetConsoleProcessList($ids,2) -eq 2 -and $ids -contains $PID -and
            $ids -contains $parent.ProcessId -and [CoopLauncherWindow]::IsWindowVisible($handle)) { return $handle }
    } catch { Write-Warning "启动窗口将保持可见。$($_.Exception.Message)" }
    return [IntPtr]::Zero
}

function Show-LauncherError {
    if ($script:launcherHidden) {
        [void][CoopLauncherWindow]::ShowWindow($script:launcherWindow, 5)
        $script:launcherHidden = $false
    }
}

function New-UpdateHandler([switch]$Fallback) {
    Add-Type -AssemblyName System.Net.Http
    # TLS 回调在工作线程上执行，使用 C# 委托。仅主源固定整张证书，备用源使用系统验证。
    if (!$Fallback -and !('CoopUpdateCertificate' -as [type])) {
        $refs = if ($PSVersionTable.PSEdition -eq 'Desktop') { 'System.dll', 'System.Net.Http.dll' }
        Add-Type -ReferencedAssemblies $refs -TypeDefinition @'
using System;
using System.Net.Http;
using System.Net.Security;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
public static class CoopUpdateCertificate {
    public const string Url = "https://8.138.11.201/ghostrunner/latest.json";
    public static readonly Func<HttpRequestMessage, X509Certificate2, X509Chain, SslPolicyErrors, bool> Validate =
        (request, cert, chain, errors) => {
            if (request == null || request.RequestUri == null || request.RequestUri.AbsoluteUri != Url || cert == null) return false;
            using (var sha = SHA256.Create()) {
                return BitConverter.ToString(sha.ComputeHash(cert.RawData)).Replace("-", "") ==
                    "DD3D0B31528D1A0AB57B8C3AC30A9E06566556F0C98439503099D8C5E96FD388";
            }
        };
}
'@
    }
    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect = $false
    $handler.UseCookies = $false
    if (!$Fallback) { $handler.ServerCertificateCustomValidationCallback = [CoopUpdateCertificate]::Validate }
    return $handler
}

function Get-UpdateBytes([switch]$Fallback) {
    $handler = New-UpdateHandler -Fallback:$Fallback
    if ($Fallback) { $url = 'https://raw.githubusercontent.com/linlinseven7/Ghostrunner-Multiplayer/main/latest.json' }
    else { $url = [CoopUpdateCertificate]::Url }
    $client = [Net.Http.HttpClient]::new($handler)
    try {
        $client.Timeout = [TimeSpan]::FromSeconds(3)
        $client.MaxResponseContentBufferSize = 16384
        $client.DefaultRequestHeaders.CacheControl = [Net.Http.Headers.CacheControlHeaderValue]::Parse('no-cache')
        $response = $client.GetAsync($url).GetAwaiter().GetResult()
        try {
            if ([int]$response.StatusCode -ne 200) { throw "HTTP $([int]$response.StatusCode)" }
            return ,$response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
        } finally { $response.Dispose() }
    } finally { $client.Dispose() }
}

function ConvertFrom-UpdateManifest([byte[]]$bytes) {
    if (!$bytes.Length -or $bytes.Length -gt 16384) { throw '更新清单大小无效。' }
    # .NET JSON 读取器允许尾逗号和末尾 NUL。检查标点时跳过引号内的内容。
    $utf8 = [Text.UTF8Encoding]::new($false, $true)
    $structure = $utf8.GetString($bytes) -creplace '"(?:[^"\\]|\\.)*"', '""'
    if ($structure -cmatch '\x00|,\s*[\]}]') { throw '更新清单格式无效。' }
    # PowerShell 5.1 的 ConvertFrom-Json 会合并重名字段。用 .NET JSON 读取器保留字段和类型。
    Add-Type -AssemblyName System.Runtime.Serialization
    $reader = [Runtime.Serialization.Json.JsonReaderWriterFactory]::CreateJsonReader(
        $bytes, 0, $bytes.Length, $utf8, [Xml.XmlDictionaryReaderQuotas]::new(), $null)
    $document = [Xml.XmlDocument]::new()
    try { $document.Load($reader) } finally { $reader.Dispose() }
    $root = $document.DocumentElement
    $values = @{}
    foreach ($key in 'latest_version', 'minimum_version', 'github_url', 'cloud_url') {
        $nodes = $root.SelectNodes($key)
        if ($nodes.Count -ne 1 -or $nodes[0].GetAttribute('type') -cne 'string') { throw "更新清单字段无效 $key" }
        $values[$key] = $nodes[0].InnerText
    }
    if (!$values.github_url.Equals($githubDownload) -or !$values.cloud_url.Equals($cloudDownload)) {
        throw '更新地址无效。'
    }
    $format = '\A(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\z'
    if ($values.latest_version -cnotmatch $format -or $values.minimum_version -cnotmatch $format) { throw '更新版本号无效。' }
    $latest = [version]$values.latest_version
    $minimum = [version]$values.minimum_version
    if ($minimum -gt $latest) { throw '最低版本高于最新版本。' }

    $changes = $root.SelectNodes('changelog')
    if ($changes.Count -ne 1 -or $changes[0].GetAttribute('type') -cne 'array' -or
        $changes[0].ChildNodes.Count -notin 1,2,3) { throw '更新说明应为一至三条。' }
    # 每条最多 32 个 Unicode 码点。代理对按一个字计，拒绝控制符和换行。
    $linePattern = '\A(?:[^\p{Cc}\p{Cf}\p{Cs}\p{Zl}\p{Zp}]|[\uD800-\uDBFF][\uDC00-\uDFFF]){1,32}\z'
    $notes = foreach ($item in $changes[0].ChildNodes) {
        if ($item.GetAttribute('type') -cne 'string' -or [string]::IsNullOrWhiteSpace($item.InnerText) -or
            $item.InnerText -cmatch '\A | \z' -or $item.InnerText -cnotmatch $linePattern) {
            throw '每条更新说明须为一至三十二个字，不能包含控制字符或首尾空格。'
        }
        $item.InnerText
    }
    return [pscustomobject]@{ Latest = $latest; Minimum = $minimum; Changelog = @($notes) }
}

function Read-UpdateChoice($menu, $choices) {
    do {
        Write-Host "$menu    [0] 退出"
        $line = [Console]::ReadLine()
        if ($null -eq $line) { return '0' }
        $choice = $line.Trim()
    } while ($choice -ne '0' -and $choice -notin $choices)
    return $choice
}

function Confirm-MultiplayerVersion {
    Write-Host "当前版本 v$multiplayerVersion"
    while ($true) {
        Write-Host '正在检查联机包更新。'
        try {
            # 仅请求失败时尝试备用源。收到的清单必须独立通过校验。
            try { $bytes = Get-UpdateBytes } catch { $bytes = Get-UpdateBytes -Fallback }
            $manifest = ConvertFrom-UpdateManifest $bytes
            break
        } catch {
            Write-Verbose $_.Exception.Message
            Write-Host '版本检查失败，暂时无法启动联机。' -ForegroundColor Yellow
            if ((Read-UpdateChoice '[R] 重试' 'R') -eq '0') { return $false }
        }
    }

    Write-Host "最新版本 v$($manifest.Latest)"
    if ($multiplayerVersion -ge $manifest.Minimum) { return $true }

    Write-Host "联机需要 v$($manifest.Minimum) 或更高版本。请下载并解压新版联机包，从新目录启动。" -ForegroundColor Yellow
    Write-Host '更新说明'
    foreach ($note in $manifest.Changelog) { Write-Host "  - $note" }
    while ($true) {
        Write-Host '[1] GitHub 下载（请在发布列表选择 UGC Edition）    [2] 123 云盘下载（标准版）'
        $choice = Read-UpdateChoice '[3] 加QQ群：540362042，最新版我会放进群文件' @('1', '2', '3')
        if ($choice -eq '3') {
            Write-Host '在 QQ 搜索群号 540362042，加入后打开「群文件」，下载标准版。UGC 兼容版请选 1。' -ForegroundColor Cyan
            continue
        }
        if ($choice -eq '0') { return $false }
        $url = if ($choice -eq '1') { $ugcReleases } else { $cloudDownload }
        try { Start-Process -FilePath $url -ErrorAction Stop }
        catch { Write-Host "无法打开浏览器，请复制链接到浏览器中打开 $url" -ForegroundColor Yellow }
    }
}

function Wait-Probe($game, $log) {
    $directory = Split-Path -Parent $log
    $offset = 0
    $connected = $false
    $played = $false
    $seat = $Role
    $deadline = [DateTime]::UtcNow.AddMinutes(22)
    $capacity = 2 # 第六轮的日志没有 capacity 字段。
    $recovering = $false
    $result = $null
    $status = $null
    $rooms = @{}
    $knownIds = @{}
    $listing = $false
    $inputTask = $null
    $consoleOpen = $Role -ne 'self'
    $roomPattern = '(?<code>GR-[0-9A-F]{6})\|(?<owner>[^|\p{Cc}]+)\|(?<count>[1-9]\d?)(?:\|(?<title>[^|\p{Cc}]+)\|(?:classic|expert|killrun|any)\|\d+\|(?<locked>[01])\|(?:-1|\d+)\|(?<visibility>public|friends|private)(?:(?:\|collision)?(?:\|panel)?(?:\|countdown)?(?:\|timeball)?(?:\|teleport)?(?:\|[01]){5}(?:\|(?<limit>[2-4]))?|(?:\|[01]){2,3}))?$'
    $messages = @{
        waiting_for_steam = '等待 Steam 登录。'
        creating_lobby = '正在创建房间。'
        hosting = '等待队友加入。队友可运行 Play Online.cmd，在主菜单点击「联机大厅」选房或接受邀请。'
        searching = '正在搜索公开房间。'
        no_rooms = '暂时没有找到房间。'
        select_room = '请在「联机大厅」选择房间。'
        joining_lobby = '正在加入 Steam 大厅。'
        checking_members = '正在核对房主和房间成员。'
        connecting = '正在建立 Steam P2P 连接。'
        testing = '正在核对 Steam 身份和双向通信。'
        verifying = '正在验证连续三轮双向回执。'
        playing = '正在确认多人联机状态。'
        peer_left = '队友已退出房间。'
    }
    if ($Role -eq 'self') { $messages.hosting = '本机搜索验证中。' }
    while ($true) {
        if ([IO.File]::Exists($log)) {
            # 只读新增的完整 UTF-8 行。分段写入的末行留给下次读取。
            $stream = [IO.File]::Open($log, 'Open', 'Read', 'ReadWrite')
            try {
                $stream.Position = $offset
                $buffer = [byte[]]::new($stream.Length - $offset)
                $read = $stream.Read($buffer, 0, $buffer.Length)
            } finally { $stream.Dispose() }
            while ($read -gt 0 -and $buffer[$read - 1] -ne 10) { $read-- }
            $offset += $read
            $lines = [Text.Encoding]::UTF8.GetString($buffer, 0, $read) -split '\r?\n'
            foreach ($line in $lines) {
                if ($line -cmatch '^status=([a-z_]+)$') {
                    $status = $Matches[1]
                    if ($messages.ContainsKey($status)) { Write-Host $messages[$status] }
                } elseif ($line -cmatch '^capacity=([1-9]\d?)$') {
                    $capacity = [int]$Matches[1]
                    if (!$connected) { $seat = $null }
                } elseif ($line -cmatch '^seat=(host|join|3|4)$') {
                    $seat = $Matches[1]
                } elseif ($line -cmatch ('^room=' + $roomPattern)) {
                    $roomCapacity = if ($Matches.limit) { [int]$Matches.limit } else { $capacity }
                    Write-Host "房间 $($Matches.code)  $($Matches.title)    房主 $($Matches.owner)    $($Matches.count)/$roomCapacity 人" -ForegroundColor Cyan
                } elseif ($line -ceq 'list_begin=1') {
                    $listing = $true
                    $rooms = @{}
                    $rows = @()
                } elseif ($listing -and $line -cmatch ('^candidate=(?<id>[1-9][0-9]{0,19})\|' + $roomPattern)) {
                    $lobbyId = $Matches.id
                    $label = $Matches.code
                    # 重复或已重新使用的房间码只能在游戏内选择。加密房间只由游戏内的密码框处理。
                    if (!$knownIds.ContainsKey($label)) { $knownIds[$label] = $lobbyId }
                    if ($knownIds[$label] -cne $lobbyId) {
                        $knownIds[$label] = $null
                        $rooms.Remove($label)
                    }
                    $lock = ''
                    $roomCapacity = if ($Matches.limit) { [int]$Matches.limit } else { $capacity }
                    if ([int]$Matches.count -ge $roomCapacity) { $lock = '  已满' }
                    elseif ($Matches.locked -eq '1') { $lock = '  需密码' }
                    elseif ($Matches.visibility -in 'friends','private') { $lock = '  需邀请' }
                    else { $rooms[$label] = $knownIds[$label] }
                    $rows += "$label    $($Matches.count)/$roomCapacity 人    $($Matches.owner)    $($Matches.title)$lock"
                } elseif ($listing -and $line -cmatch '^list_end=(\d+)$') {
                    $listing = $false
                    if ($rows.Count -ne [int]$Matches[1]) {
                        $rooms = @{}
                        Write-Host '房间列表不完整，请在游戏中重新搜索。' -ForegroundColor Yellow
                    } elseif ($rows.Count) {
                        Write-Host "`n房间码       人数      房主    房间名" -ForegroundColor Cyan
                        foreach ($row in $rows) { Write-Host $row }
                        if ($consoleOpen -and $rooms.Count) { Write-Host '未加密房间有空位时，输入完整房间码并回车即可加入。输入 R 刷新。' }
                        elseif ($consoleOpen) { Write-Host '输入 R 刷新。' }
                    }
                } elseif ($line -ceq 'selection=full') {
                    if ($status -eq 'awaiting_response') { $status = 'select_room' }
                    Write-Host '房间已满，请刷新列表后再试。' -ForegroundColor Yellow
                } elseif ($line -ceq 'selection=bad_password') {
                    Write-Host '房间密码错误，请在游戏内重新输入。' -ForegroundColor Yellow
                } elseif ($line -cmatch '^selection=(stale|unavailable)$') {
                    Write-Host '该房间已不可用，请重新选择。' -ForegroundColor Yellow
                } elseif ($line -cmatch '^(verified_peers|peer_identity_confirmed|steam_rtt_ms|relay_pop)=') {
                    Write-Host $line
                } elseif ($line -cmatch '^result=(CONNECTED|DISCONNECTED|FAIL|SELF_PASS|SELF_INCONCLUSIVE)$') {
                    $result = $Matches[1]
                    Write-Host $line
                } elseif ($line -cmatch '^peer_disconnected=([a-z_]+)$') {
                    $status = $Matches[1]
                    $result = 'DISCONNECTED'
                    if ($connected) {
                        $connected = $false
                        $recovering = $true
                        if ($status -eq 'route_switch') {
                            Write-Host '正在切换线路，等待房主确认。' -ForegroundColor Yellow
                        } else {
                            Write-Host '队友已断开，正在尝试保留房间。' -ForegroundColor Yellow
                        }
                    }
                } elseif ($line -ceq 'room_retained=1') {
                    Write-Host '已保留原房间，你现在是房主。' -ForegroundColor Green
                } elseif ($line -cmatch '^session_ended=([a-z_]+)$') {
                    $status = $Matches[1]
                    $result = 'DISCONNECTED'
                    if (!$connected) {
                        if ($recovering) {
                            $recovering = $false
                            Write-Host '本次多人联机已结束，可在大厅再次创建或加入房间。' -ForegroundColor Yellow
                        }
                        $seat = $null
                    }
                } elseif ($line -ceq 'probe_finished=1') {
                    if ($Role -eq 'self' -and $result -eq 'SELF_PASS') {
                        Write-Host '本机创建并搜到自己的公开房间。跨账号加入和双向通信仍需实测。' -ForegroundColor Green
                    } elseif ($Role -eq 'self' -and $result -eq 'SELF_INCONCLUSIVE') {
                        Write-Host '本机未能确认公开搜索结果，请用第二个 Steam 账号验证。' -ForegroundColor Yellow
                    } elseif ($played -and $result -eq 'DISCONNECTED') {
                        if ($status -notin 'peer_left','connection_ended','voluntary','kicked') { throw "多人联机连接中断（$status）。" }
                    } else {
                        throw "Steam 联机验证未通过（$status），详情见 result.log。"
                    }
                    return
                }
                if (!$connected -and $seat -in 'host','join','3','4' -and $result -eq 'CONNECTED' -and $status -eq 'playing') {
                    $connected = $true
                    $recovering = $false
                    $played = $true
                    Write-Host 'Steam 身份及双向通信验证通过。房间成员现在可以手动进入同一关卡，或在房间内跟随队友，启动器将在游戏退出后自动关闭。' -ForegroundColor Green
                } elseif ($connected -and $result -eq 'DISCONNECTED') {
                    $connected = $false
                    $seat = $null
                    Write-Host '本次多人联机已结束，可在大厅再次创建或加入房间。' -ForegroundColor Yellow
                }
            }
        }
        if ($game.HasExited) {
            if ($game.ExitCode -ne 0) { throw "游戏异常退出（$($game.ExitCode)），详见联机日志。" }
            if ($played) { Write-Host '游戏已正常退出，本次多人联机结束。'; return }
            if ($Role -ne 'self' -and $status -in 'hosting','no_rooms','select_room','searching','voluntary','kicked') {
                Write-Host '游戏已退出，本次未连接队友。'
                return
            }
            throw '游戏在联机验证完成前退出。'
        }
        if (!$status -and [DateTime]::UtcNow -ge $deadline) { throw '等待 Steam 大厅启动超时。' }
        if ($script:launcherWindow -and $script:launcherWindow -ne [IntPtr]::Zero -and !$script:launcherHidden -and
            $status -in 'select_room','no_rooms','hosting','playing') {
            $game.Refresh()
            if ($game.MainWindowHandle -ne [IntPtr]::Zero) {
                [void][CoopLauncherWindow]::ShowWindow($script:launcherWindow, 0)
                $script:launcherHidden = $true
                $consoleOpen = $false
            }
        }
        if ($consoleOpen -and $status -in 'select_room','no_rooms' -and !$listing) {
            if (!$inputTask) {
                $reader = [Delegate]::CreateDelegate([Func[string]], [Console], 'ReadLine')
                $inputTask = [Threading.Tasks.Task]::Run($reader)
            } elseif ($inputTask.IsCompleted) {
                $choice = $inputTask.GetAwaiter().GetResult()
                $inputTask = $null
                if ($null -eq $choice) { $consoleOpen = $false }
                elseif (Send-RoomChoice $choice $rooms $directory) { $status = 'awaiting_response' }
            }
        }
        Start-Sleep -Milliseconds 250
    }
}

$mutex = [Threading.Mutex]::new($false, 'Local\GhostrunnerCoopSteamProbe')
$locked = $false
$exitCode = 0
try {
    try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (!$locked) { throw '已有联机启动器在运行。' }
    $steam = (Get-ItemProperty -LiteralPath 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamExe
    if (!$steam -or !(Test-Path -LiteralPath $steam -PathType Leaf)) { throw '请先打开 Steam 并登录拥有《幽灵行者》的账号。' }
    $steamRoot = Find-SteamGameRoot $steam
    if (!$GameRoot) { $GameRoot = $steamRoot }
    if (!$GameRoot) { $GameRoot = Select-GameRoot }
    $root = (Get-Item -LiteralPath $GameRoot -Force).FullName
    $direct = $root.TrimEnd('\') -ne $steamRoot
    $bin = (Get-Item -LiteralPath (Join-Path $root 'Ghostrunner\Binaries\Win64')).FullName
    $exe = Get-GamePath 'Ghostrunner-Win64-Shipping.exe'
    if (!(Test-Path -LiteralPath (Join-Path $root 'Ghostrunner.exe') -PathType Leaf)) { throw "游戏目录缺少 Ghostrunner.exe：$root" }
    $build = Get-GameBuild (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash
    if (Get-Process -Name 'Ghostrunner-Win64-Shipping' -ErrorAction SilentlyContinue) {
        throw '检测到《幽灵行者》仍在运行。请退出游戏，等 Steam 显示“开始游戏”后重新运行脚本，由脚本启动游戏。'
    }
    Write-Host "Ghostrunner Multiplayer v$multiplayerVersion-UGC.1  |  Steam Build $build  $root"
    if ($direct) { Write-Host '将使用本机 Steam 启动指定的游戏副本。' }
    if ($DX12) { Write-Host '已选择 DirectX 12 启动。' }
    $dll = Join-Path $PSScriptRoot 'SteamCheck.dll'
    if (!(Test-Path -LiteralPath $dll -PathType Leaf)) { throw "缺少 $dll" }
    $hashes = @{}
    foreach ($relative in $loaderFiles) {
        $hashes[$relative] = (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot "loader\$relative")).Hash
    }
    if (!(Test-Path -LiteralPath (Join-Path $PSScriptRoot 'main.lua') -PathType Leaf)) { throw 'Missing main.lua' }
    $hashes[$moduleFiles[1]] = 'E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855'
    $playFiles = Get-PlayFiles $PSScriptRoot
    Restore-InterruptedLaunch
    $mode = Get-LoaderMode
    if ($mode -eq 'temporary') { Write-Host '将临时安装加载器和联机模块。' }
    elseif ($mode -eq 'takeover') { Write-Host '检测到兼容的旧版 UE4SS，将备份原件并临时切换加载器，退出后恢复。' }
    else { Write-Host '已校验现有加载器，将仅添加联机模块。' }
    if ($CheckOnly) { Write-Host "预检通过  $Role"; return }
    if (!(Confirm-MultiplayerVersion)) { return }

    if ($direct) {
        $client = Get-ItemProperty -LiteralPath 'HKCU:\Software\Valve\Steam\ActiveProcess' -ErrorAction SilentlyContinue
        if (!$client.ActiveUser -or !(Get-Process -Name 'steam' -ErrorAction SilentlyContinue | Where-Object { $_.Id -eq $client.pid })) {
            throw '启动独立副本前，请先打开本机 Steam 并登录拥有《幽灵行者》的账号。'
        }
    }
    Write-Host '请保持 Steam 登录、游戏关闭。脚本会自动启动游戏。'
    if ((Get-GameBuild (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash) -ne $build) {
        throw '检查更新期间游戏版本已变化，请重新运行启动脚本。'
    }
    $request = Get-Request $build
    if (Get-Process -Name 'Ghostrunner-Win64-Shipping' -ErrorAction SilentlyContinue) {
        throw '预检后《幽灵行者》已启动。请退出游戏，等 Steam 显示“开始游戏”后重新运行脚本，由脚本启动游戏。'
    }
    if ((Get-LoaderMode) -ne $mode) {
        throw '预检后 UE4SS 加载器状态已改变。请等其他安装或清理操作完成后重新运行脚本。'
    }
    $token = [guid]::NewGuid().ToString('N')
    $folder = Join-Path $probeRoot $token
    Assert-PlainPath $folder
    [void][IO.Directory]::CreateDirectory($folder)
    $log = Join-Path $folder 'result.log'
    Write-Host "联机日志：$log"
    $marker = ".GRCSteamCheck-$token.pending"
    $game = $null
    try {
        Install-Probe $mode $token $folder
        Copy-PlayFiles $folder $playFiles
        [IO.File]::Copy($dll, (Join-Path $folder 'SteamCheck.dll'), $false)
        [IO.File]::WriteAllText((Join-Path $folder 'request.txt'), "$request`r`n", [Text.Encoding]::ASCII)
        if ($direct) {
            $game = [Diagnostics.Process]::Start((New-GameStartInfo $exe $token -DX12:$DX12))
            if (!$game) { throw '未能启动指定的游戏副本。' }
            Write-Host '正在启动指定的游戏副本，请保留本窗口。'
        } else {
            Start-Process -FilePath $steam -ArgumentList (Get-SteamArguments $token -DX12:$DX12) -WindowStyle Hidden
            Write-Host '请确认 Steam 启动提示，并保留本窗口。'
        }
        if ($Role -ne 'self') { Write-Host '进入游戏主菜单后，点击「联机大厅」。' }
        $process = Wait-GameProcess $exe $token $game
        if ($direct -and ($process.ProcessId -ne $game.Id -or $process.CommandLine -cnotmatch '(?:^|[\s"])-steam(?=[\s"]|$)')) {
            throw '游戏副本的进程或 Steam 参数不匹配。'
        }
        if ($process.CommandLine -match '(?:^|[\s"])-(?:UserDir=|StableNullID(?=[\s"]|$))') {
            throw 'Steam 启动选项指定了独立存档。请退出游戏并清除 -UserDir 或 -StableNullID，再重新启动。'
        }
        if ($DX12 -and ($process.CommandLine -notmatch '(?:^|[\s"])-(?:dx12|d3d12)(?=[\s"]|$)' -or
                $process.CommandLine -match '(?:^|[\s"])-(?:dx11|d3d11|vulkan)(?=[\s"]|$)')) {
            Write-Host '未能确认 DX12 启动参数，请检查 Steam 中的图形启动选项。' -ForegroundColor Yellow
        }
        if (!$direct) { $game = [Diagnostics.Process]::GetProcessById($process.ProcessId) }
        [void]$game.Handle
        $script:launcherWindow = Get-LauncherWindow
        Wait-Probe $game $log
    } catch {
        Show-LauncherError
        Write-Host $_.Exception.Message -ForegroundColor Red
        $exitCode = 1
    } finally {
        if ($game) { $game.Dispose() }
        Write-Host "联机日志：$log"
        if (Test-Path -LiteralPath (Get-GamePath $marker)) {
            $running = Get-Process -Name 'Ghostrunner-Win64-Shipping' -ErrorAction SilentlyContinue
            if ($running) {
                Write-Host '请正常退出游戏，待此窗口清理完成后再关闭。中断时可再次运行脚本恢复。'
                $running | Wait-Process
            }
            Restore-Probe $marker
        }
    }
} catch {
    Show-LauncherError
    Write-Host $_.Exception.Message -ForegroundColor Red
    $exitCode = 1
} finally {
    if ($locked) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
exit $exitCode
