# Ghostrunner Multiplayer
param([string]$Package = (Join-Path $PSScriptRoot 'Steam-P2P-Round7'))
$ErrorActionPreference = 'Stop'
$Package = (Get-Item -LiteralPath $Package).FullName
$source = [IO.File]::ReadAllText((Join-Path $Package 'Run.ps1'))
$start = $source.IndexOf('$module = ')
$end = $source.IndexOf('$mutex = [Threading.Mutex]')
. ([scriptblock]::Create($source.Substring($start,$end-$start).Replace('$PSScriptRoot', '$Package')))
function Get-Process { return $null }

# Compare the full tree before and after an attempted restore, including hidden markers.
function Snapshot($directory) {
    $entries = Get-ChildItem -LiteralPath $directory -Force -Recurse | ForEach-Object {
        $relative = $_.FullName.Substring($directory.Length)
        if ($_.PSIsContainer) { $relative + '\' }
        else { $relative + ' ' + (Get-FileHash -LiteralPath $_.FullName).Hash }
    }
    return ($entries | Sort-Object) -join "`n"
}
function Assert-Untouched($case) {
    $snapshot = Snapshot $dir
    try { Restore-Probe $marker 6>$null } catch {
        if ($snapshot -cne (Snapshot $dir)) { throw "Partial changes on rejection: $case" }
        return
    }
    throw "Unexpected restore: $case"
}

$tempParent = (Get-Item -LiteralPath ([IO.Path]::GetTempPath())).FullName.TrimEnd('\')
$name = 'GRC-' + [guid]::NewGuid().ToString('N')
$dir = Join-Path $tempParent $name
if (Test-Path -LiteralPath $dir) { throw 'Test directory already exists' }
$dir = [IO.Directory]::CreateDirectory($dir).FullName
$probeRoot = Join-Path $dir 'SteamProbe'
$hashes = @{}
try {
    foreach ($relative in $loaderFiles) {
        $hashes[$relative] = (Get-FileHash -LiteralPath (Join-Path $Package "loader\$relative")).Hash
    }
    $hashes[$moduleFiles[1]] = 'E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855'
    $root = Join-Path $dir 'SteamLibrary\steamapps\common\Ghostrunner'
    $bin = [IO.Directory]::CreateDirectory((Join-Path $root 'Ghostrunner\Binaries\Win64')).FullName
    $token = [guid]::NewGuid().ToString('N')
    $marker = ".GRCSteamCheck-$token.pending"
    $folder = [IO.Directory]::CreateDirectory((Join-Path $probeRoot $token)).FullName
    Install-Probe 'temporary' $token $folder
    $record = Join-Path $folder 'install.json'
    $original = [IO.File]::ReadAllBytes($record)
    $data = Get-Content -LiteralPath $record -Raw -Encoding UTF8 | ConvertFrom-Json
    $data.bin = Join-Path $dir 'OldLibrary\Ghostrunner\Binaries\Win64'
    [IO.File]::WriteAllText($record, ($data | ConvertTo-Json))
    Assert-Untouched 'another installation'
    $data.bin = $bin
    $data.mode = 'ugc121'
    [IO.File]::WriteAllText($record, ($data | ConvertTo-Json))
    $previous = Join-Path $bin "dwmapi.dll.$token.orig"
    [IO.File]::WriteAllText($previous, 'third-party backup')
    Assert-Untouched 'unsupported loader mode'
    [IO.File]::Delete($previous)
    [IO.File]::WriteAllBytes($record,$original)
    foreach ($relative in $moduleFiles[0], 'ue4ss\UE4SS-settings.ini') {
        $path = Get-GamePath $relative
        $content = [IO.File]::ReadAllBytes($path)
        [IO.File]::AppendAllText($path, 'customized')
        Assert-Untouched "modified $relative"
        [IO.File]::WriteAllBytes($path, $content)
    }
    Restore-Probe $marker 6>$null
    if ([IO.Directory]::GetFileSystemEntries($bin).Length) { throw 'Same-directory recovery failed' }
    # Use the real, reusable loader without optional documentation.
    foreach ($relative in $bundledRuntimeFiles) {
        $path = Get-GamePath $relative
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        [IO.File]::Copy((Join-Path $Package "loader\$relative"), $path)
    }
    [void][IO.Directory]::CreateDirectory((Get-GamePath 'ue4ss\Mods'))
    if ((Get-LoaderMode) -ne 'shared') { throw 'Missing LICENSE blocked a compatible loader' }
    $before = Snapshot $bin
    # Simulate interruption while the launcher script is still being staged.
    $token = [guid]::NewGuid().ToString('N')
    $marker = ".GRCSteamCheck-$token.pending"
    $folder = [IO.Directory]::CreateDirectory((Join-Path $probeRoot $token)).FullName
    Install-Probe 'shared' $token $folder
    [IO.File]::Delete((Get-GamePath $moduleFiles[1]))
    [IO.File]::Move((Get-GamePath $moduleFiles[0]), (Get-GamePath "$marker.tmp"))
    [IO.File]::WriteAllText((Get-GamePath "$marker.tmp"), 'partial')
    Restore-Probe $marker 6>$null
    if ((Snapshot $bin) -cne $before) { throw 'Incomplete module staging was not cleaned up' }
    Write-Host 'PASS shared loader without LICENSE and interrupted module installation'

    $originalHashes = $preinstalledLoaderHashes
    # Run takeover against disposable stand-ins for the legacy loader.
    $preinstalledLoaderHashes = @{}
    foreach ($relative in $bundledRuntimeFiles) {
        $path = Join-Path $bin $relative
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        [IO.File]::WriteAllText($path,"legacy $relative")
        $preinstalledLoaderHashes[$relative] = (Get-FileHash -LiteralPath $path).Hash
    }
    $mods = Join-Path $bin 'ue4ss\Mods'
    [void][IO.Directory]::CreateDirectory($mods)
    [IO.File]::WriteAllText((Join-Path $mods 'mods.txt'), 'GhostrunnerUGC : 1')
    [IO.File]::WriteAllText((Join-Path $bin 'ue4ss\UE4SS.log'), 'original log')
    $before = Snapshot $bin

    $token = [guid]::NewGuid().ToString('N')
    $marker = ".GRCSteamCheck-$token.pending"
    $folder = [IO.Directory]::CreateDirectory((Join-Path $probeRoot $token)).FullName
    if ((Get-LoaderMode) -ne 'takeover') { throw 'Legacy loader detection failed' }
    Install-Probe 'takeover' $token $folder
    if ((Get-FileHash -LiteralPath (Join-Path $bin 'dwmapi.dll')).Hash -ne $hashes['dwmapi.dll']) {
        throw 'Legacy DLL was not replaced'
    }
    $config = Join-Path $bin 'ue4ss\UE4SS-settings.ini'
    [IO.File]::WriteAllText($config, 'updated by another mod')
    Assert-Untouched 'externally modified configuration'
    [IO.File]::Copy((Join-Path $Package 'loader\ue4ss\UE4SS-settings.ini'),$config,$true)
    $backup = Get-GamePath "$marker.loader\dwmapi.dll"
    $saved = [IO.File]::ReadAllBytes($backup)
    [IO.File]::WriteAllText($backup, 'invalid backup')
    Assert-Untouched 'corrupt loader backup'
    [IO.File]::WriteAllBytes($backup,$saved)
    $lock = [IO.File]::Open((Join-Path $folder 'request.txt'),'CreateNew','Write','None')
    try {
        try {
            Restore-Probe $marker 6>$null
            throw 'Cleanup unexpectedly succeeded'
        } catch {
            if (!$_.Exception.Message.Contains('request.txt')) { throw }
        }
    } finally { $lock.Dispose() }
    if (![IO.File]::Exists((Join-Path $bin $marker)) -or ![IO.File]::Exists($backup)) {
        throw 'Interrupted cleanup lost marker or backup'
    }
    Restore-Probe $marker 6>$null
    if ((Snapshot $bin) -cne $before -or [IO.Directory]::Exists((Get-GamePath "$marker.loader"))) {
        throw 'Retry did not restore the original loader and mod tree'
    }
    Write-Host 'PASS takeover, third-party edits, corrupt backup, interrupted cleanup and retry'

    foreach ($case in 'noCache','v11Backup','extraFile','copied') {
        $token = [guid]::NewGuid().ToString('N')
        $marker = ".GRCSteamCheck-$token.pending"
        $folder = [IO.Directory]::CreateDirectory((Join-Path $probeRoot $token)).FullName
        Install-Probe 'takeover' $token $folder
        $local = Join-Path $folder 'install.json'
        [IO.File]::WriteAllText((Get-GamePath 'ue4ss\UE4SS.log'), 'new log')
        if ($case -eq 'noCache') {
            [IO.File]::Delete($local)
            [IO.Directory]::Delete($folder, $false)
        } elseif ($case -eq 'extraFile') {
            $extra = Get-GamePath "$marker.loader\ue4ss\other.txt"
            [IO.File]::WriteAllText($extra, 'keep me')
            try {
                Restore-InterruptedLaunch 6>$null
                throw 'Unrecognized backup contents should keep a retry marker'
            } catch {
                if (!$_.Exception.Message.Contains((Get-GamePath "$marker.loader"))) { throw }
            }
            if (![IO.File]::Exists((Get-GamePath $marker)) -or [IO.File]::ReadAllText($extra) -cne 'keep me') {
                throw 'Cleanup lost the marker or an unrelated file'
            }
            [IO.File]::Move($extra, (Join-Path $dir 'other.txt'))
        } elseif ($case -eq 'v11Backup') {
            $data = [IO.File]::ReadAllText($local) | ConvertFrom-Json
            $data.PSObject.Properties.Remove('token')
            [IO.File]::WriteAllText($local, ($data | ConvertTo-Json -Depth 5))
            [IO.File]::WriteAllText((Get-GamePath $marker), '')
            [IO.Directory]::Move((Get-GamePath "$marker.loader"), (Join-Path $folder 'loader-backup'))
        } else {
            $sourceBin = $bin
            $snapshot = Snapshot $sourceBin
            $bin = Join-Path $dir 'UGC copy\Ghostrunner\Binaries\Win64'
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($bin))
            Copy-Item -LiteralPath $sourceBin -Destination $bin -Recurse -Force
            Restore-InterruptedLaunch 6>$null
            if ((Snapshot $bin) -cne $before -or (Snapshot $sourceBin) -cne $snapshot) {
                throw 'UGC copied installation modified the original or lost files'
            }
            $bin = $sourceBin
        }
        Restore-InterruptedLaunch 6>$null
        if ((Snapshot $bin) -cne $before) { throw "UGC recovery failed: $case" }
    }
    $preinstalledLoaderHashes = $originalHashes
    Write-Host 'PASS UGC recovery after cache loss, v1.1 backup layout, extra backup file retry and copied games'

    $link = Join-Path $dir 'alias'
    [void](New-Item -ItemType Junction -Path $link -Value $root)
    try {
        $bin = Join-Path $link 'Ghostrunner\Binaries\Win64'
        try {
            Get-GamePath 'dwmapi.dll'
            throw 'Unexpected acceptance of a game directory junction'
        } catch {
            if (!$_.Exception.Message.Contains($link)) { throw }
        }
    } finally {
        $alias = Get-Item -LiteralPath $link -Force
        if ($alias.Parent.FullName -ne $dir -or $alias.LinkType -ne 'Junction' -or @($alias.Target)[0] -ne $root) { throw 'Unsafe junction cleanup' }
        [IO.Directory]::Delete($link, $false)
    }
    Write-Host 'PASS other directory and unsupported loader preserve all files, same-directory cleanup, junction rejected'

    # Copy a complete, interrupted installation without changing its session paths.
    foreach ($case in 'legacyCopy','currentCopy') {
        $root = Join-Path $dir "original $case"
        $bin = [IO.Directory]::CreateDirectory((Join-Path $root 'Ghostrunner\Binaries\Win64')).FullName
        $token = [guid]::NewGuid().ToString('N')
        $marker = ".GRCSteamCheck-$token.pending"
        $folder = [IO.Directory]::CreateDirectory((Join-Path $probeRoot $token)).FullName
        Install-Probe 'temporary' $token $folder
        [IO.File]::WriteAllText((Join-Path $folder 'request.txt'), 'original session')
        if ($case -eq 'legacyCopy') {
            $record = Join-Path $folder 'install.json'
            $data = [IO.File]::ReadAllText($record) | ConvertFrom-Json
            $data.PSObject.Properties.Remove('token')
            [IO.File]::WriteAllText($record, ($data | ConvertTo-Json))
            [IO.File]::WriteAllText((Get-GamePath $marker), '')
        }
        $sourceRoot = $root
        $sourceBefore = Snapshot $sourceRoot
        $cacheBefore = Snapshot $folder
        $root = Join-Path $dir "游戏 副本 $case"
        Copy-Item -LiteralPath $sourceRoot -Destination $root -Recurse -Force
        $bin = Join-Path $root 'Ghostrunner\Binaries\Win64'
        $entry = Get-GamePath $moduleFiles[0]
        $bytes = [IO.File]::ReadAllBytes($entry)
        [IO.File]::AppendAllText($entry, 'customized')
        Assert-Untouched "modified entry in $case"
        [IO.File]::Delete($entry)
        Assert-Untouched "missing entry in $case"
        [IO.File]::WriteAllBytes($entry, $bytes)
        Restore-InterruptedLaunch 6>$null
        Restore-InterruptedLaunch 6>$null
        if ((Get-LoaderMode) -ne 'temporary' -or (Test-Path -LiteralPath (Get-GamePath $marker))) {
            throw "Copied installation did not recover: $case"
        }
        $saved = Get-ChildItem -LiteralPath (Join-Path $root 'Ghostrunner-Multiplayer-Backup') -Recurse -File -Filter main.lua
        if (!$saved -or (Get-FileDigest $saved.FullName) -ne (Get-DataHash $bytes)) { throw "Missing entry backup: $case" }
        if ($sourceBefore -cne (Snapshot $sourceRoot) -or $cacheBefore -cne (Snapshot $folder)) {
            throw "Modified original installation or session: $case"
        }
    }
    Write-Host 'PASS copied installations with legacy and current records, backup, isolation and retry'

    foreach ($case in 'missing','truncated','legacy','newMod','partial','中文','noMarker','sharedMissing') {
        $root = Join-Path $dir $case
        $bin = [IO.Directory]::CreateDirectory((Join-Path $root 'Ghostrunner\Binaries\Win64')).FullName
        $token = [guid]::NewGuid().ToString('N')
        $marker = ".GRCSteamCheck-$token.pending"
        $folder = [IO.Directory]::CreateDirectory((Join-Path $probeRoot $token)).FullName
        Install-Probe 'temporary' $token $folder
        $pending = Get-GamePath $marker
        $record = Join-Path $folder 'install.json'
        if (![IO.FileInfo]::new($pending).Length) { throw 'Missing backup recovery record' }
        if ($case -eq 'truncated') { [IO.File]::WriteAllText($record, '{"bin":') }
        if ($case -in 'missing','legacy') { [IO.File]::Delete($record) }
        if ($case -eq 'legacy') {
            # Older launchers left only an empty marker after the local cache was lost.
            $originalHash = (Get-FileHash -LiteralPath (Get-GamePath $moduleFiles[0])).Hash
            [IO.File]::WriteAllText($pending, '')
        }
        if ($case -eq 'newMod') {
            $other = Get-GamePath 'ue4ss\Mods\OtherMod'
            [void][IO.Directory]::CreateDirectory($other)
            [IO.File]::WriteAllText((Join-Path $other 'enabled.txt'), 'keep')
        }
        if ($case -eq 'partial') {
            [IO.File]::Delete($record)
            [IO.File]::WriteAllText($pending, '')
            foreach ($relative in $loaderFiles) { [IO.File]::Delete((Get-GamePath $relative)) }
        }
        if ($case -eq '中文') {
            $bytes = [IO.File]::ReadAllBytes($pending)
            $cut = [array]::IndexOf($bytes, [Text.Encoding]::UTF8.GetBytes($case)[0])
            if ($cut -lt 0) { throw 'Missing UTF-8 test data' }
            [IO.File]::WriteAllBytes($pending, $bytes[0..$cut])
        }
        if ($case -eq 'noMarker') { [IO.File]::Delete($pending) }
        if ($case -eq 'sharedMissing') {
            [void][IO.Directory]::CreateDirectory((Get-GamePath 'ue4ss\Mods\OtherMod'))
            [IO.File]::Delete((Get-GamePath $loaderFiles[0]))
            Assert-Untouched 'incomplete shared loader'
            continue
        }
        Restore-InterruptedLaunch 6>$null
        if ((Test-Path -LiteralPath $pending) -or (Test-Path -LiteralPath (Get-GamePath $module))) {
            throw "Stale marker or module after recovery: $case"
        }
        $mode = Get-LoaderMode
        if ($case -eq 'legacy') {
            $saved = Get-ChildItem -LiteralPath $root -File -Force -Recurse -Filter main.lua
            if ($mode -notin 'shared','newMods','temporary' -or !$saved -or
                (Get-FileHash -LiteralPath $saved.FullName).Hash -ne $originalHash) {
                throw 'Legacy recovery failed to preserve the original module or allow a restart'
            }
        }
        if ($case -in 'missing','truncated','partial','中文','noMarker' -and $mode -ne 'temporary') { throw "Lost loader ownership: $case" }
        if ($case -eq 'newMod' -and ($mode -ne 'shared' -or [IO.File]::ReadAllText((Join-Path $other 'enabled.txt')) -cne 'keep')) {
            throw 'Removed an additional mod or its shared loader'
        }
    }
    Write-Host 'PASS modified files preserved, partial install, UTF-8 record cutoff, missing records or marker, shared loader'
} finally {
    if ((Get-Item -LiteralPath $dir).FullName -ne (Join-Path $tempParent $name) -or
        ([IO.File]::GetAttributes($dir) -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unsafe test directory' }
    if (Get-ChildItem -LiteralPath $dir -Force -Recurse -Attributes ReparsePoint) { throw 'Unresolved test junction' }
    Remove-Item -LiteralPath $dir -Recurse -Force
}
