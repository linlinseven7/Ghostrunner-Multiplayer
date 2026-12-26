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
    Restore-Probe $marker 6>$null
    if ([IO.Directory]::GetFileSystemEntries($bin).Length) { throw 'Same-directory recovery failed' }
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
    Write-Host 'PASS interrupted module installation'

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
    $backup = Join-Path $folder 'loader-backup\dwmapi.dll'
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
    if ((Snapshot $bin) -cne $before -or [IO.Directory]::Exists((Join-Path $folder 'loader-backup'))) {
        throw 'Retry did not restore the original loader and mod tree'
    }
    Write-Host 'PASS takeover, third-party edits, corrupt backup, interrupted cleanup and retry'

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
} finally {
    if ((Get-Item -LiteralPath $dir).FullName -ne (Join-Path $tempParent $name) -or
        ([IO.File]::GetAttributes($dir) -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unsafe test directory' }
    if (Get-ChildItem -LiteralPath $dir -Force -Recurse -Attributes ReparsePoint) { throw 'Unresolved test junction' }
    Remove-Item -LiteralPath $dir -Recurse -Force
}
