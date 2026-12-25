# Ghostrunner Multiplayer
param(
    [Parameter(Mandatory = $true)][string]$SteamHeaders,
    [Parameter(Mandatory = $true)][string]$LoaderDir,
    [string]$Zig = 'zig'
)
$ErrorActionPreference = 'Stop'
$SteamHeaders = (Get-Item -LiteralPath $SteamHeaders).FullName
$LoaderDir = (Get-Item -LiteralPath $LoaderDir).FullName
$package = Join-Path $PSScriptRoot 'Steam-P2P-Round7'
$obj = Join-Path $PSScriptRoot 'obj'

# Match the interfaces used by both supported Steam builds.
$interfaces = @{
    'isteamnetworkingsockets.h' = 'SteamNetworkingSockets006'
    'isteamnetworkingutils.h' = 'SteamNetworkingUtils003'
}
foreach ($header in $interfaces.Keys) {
    $path = Join-Path $SteamHeaders $header
    if (!(Select-String -LiteralPath $path -SimpleMatch ('"' + $interfaces[$header] + '"') -Quiet)) {
        throw "Expected $($interfaces[$header]) in $path"
    }
}

# Reuse only the loader binaries from this release. Keep the tracked config and license.
$hashes = @{
    'dwmapi.dll' = '21FAFB3E49958E2B16721D57D5C1AF3EFCAAAE6D91A430BB6124A67E80F5FB42'
    'ue4ss\UE4SS.dll' = '3843D81A8280096B0DE3C750EEBF15507E374C250DC551CBF07E7BE7ACC1E2BA'
}
foreach ($file in $hashes.Keys) {
    $source = Join-Path $LoaderDir $file
    $target = Join-Path $package "loader\$file"
    if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ne $hashes[$file]) {
        throw "Loader hash mismatch: $source"
    }
    if ((Test-Path -LiteralPath $target) -and
        (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne $hashes[$file]) {
        throw "Conflicting loader file: $target"
    }
}

[void][IO.Directory]::CreateDirectory($obj)
$output = Join-Path $obj 'SteamCheck.dll'
& $Zig c++ -std=c++17 -target x86_64-windows-gnu -I $SteamHeaders -O2 -lbcrypt -luser32 -limm32 -shared -fno-exceptions -fno-rtti -s "$PSScriptRoot/steam-pair.cpp" -o $output
if ($LASTEXITCODE -ne 0) { throw "Native build failed with exit code $LASTEXITCODE" }

foreach ($file in $hashes.Keys) {
    $target = Join-Path $package "loader\$file"
    if (!(Test-Path -LiteralPath $target)) {
        [IO.File]::Copy((Join-Path $LoaderDir $file), $target, $false)
    }
}
$module = Join-Path $package 'SteamCheck.dll'
Copy-Item -LiteralPath $output -Destination $module -Force
Get-FileHash -LiteralPath $module -Algorithm SHA256
