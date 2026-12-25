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
