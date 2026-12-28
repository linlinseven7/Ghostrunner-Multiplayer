[CmdletBinding()]
param([switch]$Live)
$ErrorActionPreference = 'Stop'

# Load the launcher helpers only. No Steam, game, or network access is needed for the offline checks.
$source = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Steam-P2P-Round7\Run.ps1'))
$start = $source.IndexOf('$module = ')
$end = $source.IndexOf('$mutex = [Threading.Mutex]')
. ([scriptblock]::Create($source.Substring($start, $end - $start)))
$local = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot 'latest.json'))
$release = ConvertFrom-UpdateManifest $local
if ($release.Latest -ne $multiplayerVersion -or $release.Minimum -gt $multiplayerVersion) { throw 'Local release manifest rejected' }

$primary = New-UpdateHandler
$backup = New-UpdateHandler -Fallback
try {
    if ($primary.AllowAutoRedirect -or $backup.AllowAutoRedirect -or $backup.ServerCertificateCustomValidationCallback) {
        throw 'Unexpected redirect policy or GitHub TLS override'
    }
    $request = [Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::Get, 'https://8.138.11.201/ghostrunner/latest.json')
    try {
        $other = Get-ChildItem -LiteralPath Cert:\LocalMachine\Root | Select-Object -First 1
        if (!$other -or $primary.ServerCertificateCustomValidationCallback.Invoke($request, $other, $null, 'None')) {
            throw 'Incorrect update certificate accepted'
        }
    } finally { $request.Dispose() }
} finally {
    $primary.Dispose()
    $backup.Dispose()
}

$utf8 = [Text.UTF8Encoding]::new($false, $true)
$json = @'
{
  "latest_version":"1.10", "minimum_version":"1.3",
  "github_url":"https://github.com/linlinseven7/Ghostrunner-Multiplayer/releases/latest",
  "cloud_url":"https://1815367772.share.123pan.cn/123pan/MHAiVv-0tSHd",
  "changelog":["更新1","更新2"]
}
'@
$required = $utf8.GetBytes($json)
$manifest = ConvertFrom-UpdateManifest $required
if ($manifest.Latest -ne [version]'1.10' -or $manifest.Minimum -ne [version]'1.3' -or
    ($manifest.Changelog -join ',') -cne '更新1,更新2') { throw 'Numeric version ordering or changelog failed' }
$optional = $utf8.GetBytes($json.Replace('"1.3"', '"1.2"'))
$limit = [char]::ConvertFromUtf32(0x20000) * 32
$single = $utf8.GetBytes($json.Replace('["更新1","更新2"]', ('["' + $limit + '"]')))
if ((ConvertFrom-UpdateManifest $single).Changelog[0] -cne $limit) { throw '32-character update rejected' }
$punctuation = $utf8.GetBytes($json.Replace('更新1', '合法标点,}和,]'))
if ((ConvertFrom-UpdateManifest $punctuation).Changelog[0] -cne '合法标点,}和,]') { throw 'Punctuation in a note rejected' }

function Assert-Rejected($case, [byte[]]$payload) {
    try { [void](ConvertFrom-UpdateManifest $payload) } catch { return }
    throw "Accepted invalid manifest: $case"
}
$bad = @{
    malformed = '{'
    objectComma = $json.Replace(']', '],')
    arrayComma = $json.Replace(']', ',]')
    trailingNull = $json + [char]0
    leftSpace = $json.Replace('更新1', ' 更新1')
    rightSpace = $json.Replace('更新1', '更新1 ')
    array = "[$json]"
    duplicate = $json.Replace('"minimum_version":', '"minimum_version":"1.1","minimum_version":')
    missing = $json.Replace('"minimum_version"', '"Minimum_version"')
    numeric = $json.Replace('"1.3"', '1.2')
    prefix = $json.Replace('1.10', 'v1.10')
    suffix = $json.Replace('1.10', '1.10.0')
    leadingZero = $json.Replace('1.10', '1.010')
    overflow = $json.Replace('1.10', '1.2147483648')
    reversed = $json.Replace('1.10', '1.1')
    duplicatePatch = $json.Replace('"latest_version":', '"latest_patch":"1","latest_patch":"2","latest_version":')
    numericPatch = $json.Replace('"latest_version":', '"latest_patch":1,"latest_version":')
    emptyPatch = $json.Replace('"latest_version":', '"latest_patch":"","latest_version":')
    leadingZeroPatch = $json.Replace('"latest_version":', '"latest_patch":"01","latest_version":')
    overflowPatch = $json.Replace('"latest_version":', '"latest_patch":"2147483648","latest_version":')
    github = $json.Replace('github.com', 'github.com.invalid')
    case = $json.Replace('MHAiVv', 'MHAIVv')
    query = $json.Replace('0tSHd', '0tSHd?redirect=x')
    scalar = $json.Replace('["更新1","更新2"]', '"更新1"')
    empty = $json.Replace('["更新1","更新2"]', '[]')
    many = $json.Replace('"更新2"', '"2","3","4"')
    invalidType = $json.Replace('"更新2"', '2')
    blank = $json.Replace('更新2', '  ')
    long = $json.Replace('更新2', ('字' * 33))
    newline = $json.Replace('更新2', 'a\nb')
    control = $json.Replace('更新2', 'a\u0000b')
    separator = $json.Replace('更新2', 'a\u2028b')
}
foreach ($item in $bad.GetEnumerator()) { Assert-Rejected $item.Key ($utf8.GetBytes($item.Value)) }
$broken = $required.Clone()
$broken[[array]::IndexOf($broken, [byte]0xe6)] = 0xff
Assert-Rejected 'invalid UTF-8' $broken
Assert-Rejected 'oversize' ($utf8.GetBytes($json.PadRight(16385)))

# Exercise the launcher's real preflight exits. The marker is reached only when launching would continue.
$guard = $source.IndexOf('    if ($CheckOnly) { Write-Host "预检通过')
$after = $source.IndexOf('    if ($direct) {', $guard)
if ($guard -lt $end -or $after -le $guard -or $after -ge $source.IndexOf('Install-Probe $mode $token $folder')) {
    throw 'Expected offline and online checks before installation'
}
$preflight = [scriptblock]::Create($source.Substring($guard, $after - $guard) + "'continue-launch'")

function Test-UpdateMenu([string[]]$replies, [string]$keys, [switch]$CheckOnly, [switch]$BlockFirstLink) {
    $role = 'lobby'
    $calls = [Collections.Generic.List[string]]::new()
    $opened = [Collections.Generic.List[string]]::new()
    function Get-UpdateBytes([switch]$Fallback) {
        $reply = $replies[$calls.Count]
        if ($Fallback) { $calls.Add('GitHub') } else { $calls.Add('primary') }
        switch ($reply) {
            current  { return ,$local }
            optional { return ,$optional }
            required { return ,$required }
            invalid  { return ,$broken }
            default  { throw 'Source offline' }
        }
    }
    function Start-Process {
        [CmdletBinding()]
        param([string]$FilePath)
        $opened.Add($FilePath)
        if ($BlockFirstLink -and $opened.Count -eq 1) { throw 'Browser unavailable' }
    }
    $original = [Console]::In
    try {
        [Console]::SetIn([IO.StringReader]::new($keys))
        $output = @(& $preflight 6>&1)
    } finally { [Console]::SetIn($original) }
    return [pscustomobject]@{
        Allowed = $output -ccontains 'continue-launch'
        Text = $output -join "`n"
        Requests = $calls -join ','
        Links = $opened -join ','
    }
}

$test = Test-UpdateMenu current -CheckOnly
if ($test.Allowed -or $test.Requests -or $test.Links -or !$test.Text.Contains('预检通过')) { throw 'CheckOnly used the network or launched' }

$test = Test-UpdateMenu current
if (!$test.Allowed -or $test.Requests -cne 'primary' -or $test.Links -or
    !$test.Text.Contains('当前版本 v1.2.1') -or !$test.Text.Contains('最新版本 v1.2.1')) { throw 'Current version blocked' }

$test = Test-UpdateMenu @('offline','optional')
if (!$test.Allowed -or $test.Requests -cne 'primary,GitHub' -or $test.Links -or
    !$test.Text.Contains('最新版本 v1.10')) { throw 'Compatible version or fallback failed' }

$test = Test-UpdateMenu @('offline','offline','current') "1`nr`n"
if (!$test.Allowed -or $test.Requests -cne 'primary,GitHub,primary' -or $test.Links -or
    !$test.Text.Contains('[R] 重试')) { throw 'Retry did not recheck the primary' }

$test = Test-UpdateMenu required "R`n9`n3`n1`n2`n0`n1`n" -BlockFirstLink
if ($test.Allowed -or $test.Requests -cne 'primary' -or $test.Links -cne "$githubDownload,$cloudDownload") {
    throw 'Mandatory update bypass or incorrect browser links'
}
foreach ($label in '当前版本 v1.2.1','最新版本 v1.10','联机需要 v1.3','更新1','更新2','[1] GitHub 下载','[2] 123 云盘下载','[3] 加QQ群：540362042，最新版我会放进群文件','加入后打开「群文件」','[0] 退出','无法打开浏览器') {
    if (!$test.Text.Contains($label)) { throw "Missing console output: $label" }
}
foreach ($keys in '', "0`nR`n1`n") {
    $test = Test-UpdateMenu invalid $keys
    if ($test.Allowed -or $test.Requests -cne 'primary' -or $test.Links -or !$test.Text.Contains('版本检查失败')) {
        throw 'Invalid manifest accepted or retried without permission'
    }
    $test = Test-UpdateMenu required $keys
    if ($test.Allowed -or $test.Requests -cne 'primary' -or $test.Links) { throw 'Mandatory update accepted on exit or EOF' }
    $test = Test-UpdateMenu @('offline','offline') $keys
    if ($test.Allowed -or $test.Requests -cne 'primary,GitHub' -or $test.Links) { throw 'Offline exit or EOF continued launch' }
}

Write-Host "PowerShell $($PSVersionTable.PSVersion) offline preflight, update manifest, TLS policy, CMD messages, download choices, retry, fallback and EOF PASS"
if ($Live) {
    $remote = Get-UpdateBytes
    if ((ConvertFrom-UpdateManifest $remote).Latest -ne $multiplayerVersion -or
        ![string]::Equals($utf8.GetString($remote).Replace("`r`n", "`n"),
            $utf8.GetString($local).Replace("`r`n", "`n"), [StringComparison]::Ordinal)) { throw 'Live primary differs from latest.json' }
    Write-Host "Live primary certificate and latest.json ($($remote.Length) bytes) PASS"
}
