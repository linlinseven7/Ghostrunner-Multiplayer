$ErrorActionPreference = 'Stop'
$scriptFile = Join-Path $PSScriptRoot 'Steam-P2P-Round7\Run.ps1'
$source = [IO.File]::ReadAllText($scriptFile)
if ([BitConverter]::ToString([IO.File]::ReadAllBytes($scriptFile)[0..2]) -ne 'EF-BB-BF') { throw 'Missing Windows PowerShell UTF-8 BOM' }
[void][scriptblock]::Create($source)
if ($source -match 'TeammateOverlay\.exe|(?:Start|Stop)-TeamOverlay') { throw 'External overlay dependency in launcher' }
$start = $source.IndexOf('$module = ')
$end = $source.IndexOf('$mutex = [Threading.Mutex]')
. ([scriptblock]::Create($source.Substring($start,$end-$start).Replace('$PSScriptRoot', '$package')))
$dir = Join-Path $PSScriptRoot ('验证 7 ' + [Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
$log = Join-Path $dir 'result.log'
$target = Join-Path $dir 'console.txt'
$legacyFiles = 'teammate-icon.png','teammate-room.txt','teammate-ui.txt','teammate-ui.size',
    'teammate-ui-host.txt','teammate-ui-join.txt','teammate-ui-3.txt','teammate-ui-4.txt'
$gameplay = Join-Path $dir 'gameplay.log'
$exited = [pscustomobject]@{HasExited=$true; ExitCode=0}
$game = [Diagnostics.Process]::GetCurrentProcess()
$reader = [Console]::In
$job = $null
function Test-Log([string[]]$lines, $process = $game) {
    [IO.File]::WriteAllLines($log,$lines)
    Wait-Probe $process $log 6>&1 | Out-String
}
try {
    $knownBuilds = @{
        'C6CEBA1A667A7859606CF3922B51ACE6F0032A2637718C2502D6B433A8202454' = 9002517
        '59E6934438335CDD910A5F781DF6AD7EEBB0E6204C0B887D9F64F1F60A8BB07A' = 6504569
    }
    foreach ($hash in $knownBuilds.Keys) {
        $build = Get-GameBuild $hash
        if ($build -ne $knownBuilds[$hash]) { throw "Wrong build for $hash" }
        foreach ($role in 'lobby','host','join','self') {
            if ((Get-Request $build) -cnotmatch "^$role GR-[0-9A-F]{6} $build$") { throw "Bad $role request for $build" }
        }
    }
    try {
        [void](Get-GameBuild ('0' * 64))
        throw 'Accepted an unknown Shipping executable'
    } catch {
        if (!$_.Exception.Message.Contains('游戏版本不匹配')) { throw }
    }
    $package = Split-Path -Parent $scriptFile
    if ((Get-SteamArguments 'abc123') -cne '-applaunch 1139900 -GhostrunnerSteamProbe=abc123' -or
        (Get-SteamArguments 'abc123' -DX12) -cne '-applaunch 1139900 -GhostrunnerSteamProbe=abc123 -dx12') {
        throw 'Steam arguments failed'
    }
    $appIdBefore = $env:SteamAppId
    $testExe = Join-Path $dir '独立 副本 (7) !\Ghostrunner-Win64-Shipping.exe'
    & {
        $pending = [pscustomobject]@{ ProcessId=42; ExecutablePath=$null; CommandLine=$null }
        $ready = [pscustomobject]@{ ProcessId=42; ExecutablePath=$testExe; CommandLine='-steam "-GhostrunnerSteamProbe=abc123" -dx12' }
        $reads = [Collections.Queue]::new()
        $reads.Enqueue($pending)
        $reads.Enqueue($ready)
        function Get-CimInstance { $reads.Dequeue() }
        function Start-Sleep {}
        if ((Wait-GameProcess $testExe 'abc123' $null) -ne $ready) { throw 'Did not wait for the game command line' }
        foreach ($invalid in @(
            @{ Exe=$testExe; Token='abc12' },
            @{ Exe="$testExe.other"; Token='abc123' }
        )) {
            for ($i=0; $i -lt 6; $i++) { $reads.Enqueue($ready) }
            try {
                [void](Wait-GameProcess $invalid.Exe $invalid.Token $null)
                throw 'Accepted a mismatched process'
            } catch {
                if (!$_.Exception.Message.Contains('游戏目录或探测参数不匹配')) { throw }
            }
        }
    }
    foreach ($useDX12 in $false,$true) {
        $info = New-GameStartInfo $testExe 'abc123' -DX12:$useDX12
        $expectedArgs = '-steam -GhostrunnerSteamProbe=abc123'
        if ($useDX12) { $expectedArgs += ' -dx12' }
        if ($info.FileName -cne $testExe -or $info.WorkingDirectory -cne (Split-Path $testExe -Parent) -or
            $info.UseShellExecute -or $info.Arguments -cne $expectedArgs -or
            $info.EnvironmentVariables['SteamAppId'] -cne '1139900' -or $env:SteamAppId -cne $appIdBefore) {
            throw 'Wrong game copy path, arguments or process environment'
        }
    }
    # Exercise the real parameter block with the CMD entries, without running the launcher's main script.
    $stubDir = Join-Path $dir '首次启动 ! (7)'
    [void][IO.Directory]::CreateDirectory($stubDir)
    $stubScript = Join-Path $stubDir 'Run.ps1'
    $stdin = Join-Path $stubDir 'pause.txt'
    $argsLog = Join-Path $stubDir 'role.txt'
    [IO.File]::WriteAllText($stdin, "x`r`n")
    $stub = $source.Substring(0,$source.IndexOf('$ErrorActionPreference')) + @'
$result = $Role
if ($DX12) { $result += '-dx12' }
if ($GameRoot) { $result += " $GameRoot" }
if ($CheckOnly) { $result += ' -CheckOnly' }
if ($env:GRC_LAUNCH_WINDOW -eq '1') { $result += ' interactive' }
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'role.txt'),$result)
exit 7
'@
    [IO.File]::WriteAllText($stubScript, $stub)
    $launchers = [ordered]@{
        'Play Online.cmd' = 'lobby'
        'Play Online (DX12).cmd' = 'lobby-dx12'
        'Host.cmd' = 'host'
        'Join.cmd' = 'join'
    }
    try {
        foreach ($file in $launchers.Keys) {
            $entry = Join-Path $stubDir $file
            [IO.File]::Copy((Join-Path $package $file), $entry)
            $name = $launchers[$file]
            $cases = @(@{ Args = ''; Expected = "$name interactive" })
            if ($name -like 'lobby*') {
                $cases += @{ Args = ' "' + $stubDir + '"'; Expected = "$name $stubDir interactive" }
                $cases += @{ Args = ' -CheckOnly'; Expected = "$name -CheckOnly" }
                $cases += @{ Args = ' -GameRoot "' + $stubDir + '" -CheckOnly'; Expected = "$name $stubDir -CheckOnly" }
            }
            foreach ($case in $cases) {
                $command = '/d /c ""' + $entry + '"' + $case.Args + '"'
                $cmd = Start-Process -FilePath $env:ComSpec -ArgumentList $command -WorkingDirectory $dir -WindowStyle Hidden -RedirectStandardInput $stdin -RedirectStandardOutput (Join-Path $stubDir 'cmd.out') -PassThru
                [void]$cmd.Handle
                try {
                    if (!$cmd.WaitForExit(10000)) { $cmd.Kill(); throw "Launcher timeout: $file $($case.Args)" }
                    if ($cmd.ExitCode -ne 7 -or [IO.File]::ReadAllText($argsLog) -cne $case.Expected) {
                        throw "Launcher failed: $file $($case.Args), code $($cmd.ExitCode)"
                    }
                    [IO.File]::Delete($argsLog)
                } finally { $cmd.Dispose() }
            }
        }
    } finally {
        foreach ($name in @($launchers.Keys) + @('Run.ps1','pause.txt','role.txt','cmd.out')) { [IO.File]::Delete((Join-Path $stubDir $name)) }
        [IO.Directory]::Delete($stubDir, $false)
    }
    [IO.File]::WriteAllText($gameplay,'keep')
    [IO.File]::WriteAllText($log,'keep')
    foreach ($side in 'host', 'join', 'lobby', 'self') {
        $files = Get-PlayFiles $package
        foreach ($lua in Get-ChildItem -LiteralPath (Join-Path $package 'Scripts') -Filter '*.lua' -File) {
            if ($files["Scripts\$($lua.Name)"] -ne $lua.FullName) { throw "Missing $side script: $($lua.Name)" }
        }
        if ($files.Count -ne 109) { throw "Invalid $side gameplay file count" }
        foreach ($uiPng in Get-ChildItem -LiteralPath (Join-Path $package 'Ui') -Filter '*.png' -File) {
            if ($files["Ui\$($uiPng.Name)"] -ne $uiPng.FullName) { throw "Incorrect $side UI image: $($uiPng.Name)" }
        }
        foreach ($hudRole in 'host','join','3','4') {
            foreach ($png in Get-ChildItem -LiteralPath (Join-Path $package "Hud\$hudRole") -Filter '*.png' -File) {
                if ($files["Hud\$hudRole\$($png.Name)"] -ne $png.FullName) { throw "Incorrect $side HUD image: $($png.Name)" }
            }
        }
        Copy-PlayFiles $dir $files
        foreach ($rel in $files.Keys) {
            $copy = Join-Path $dir $rel
            if ((Get-FileHash -LiteralPath $copy).Hash -ne (Get-FileHash -LiteralPath $files[$rel]).Hash) { throw "Bad $side copy $rel" }
        }
        if ($side -eq 'self') {
            # A session copy has only the in-game HUD assets and scripts.
            [void](Get-PlayFiles $dir)
            foreach ($scriptName in 'combat_doors','teammate_umg','vr_progress','vr_bricks','vr_panels','vr_sync') {
                $relative = "Scripts\$scriptName.lua"
                $copy = Join-Path $dir $relative
                [IO.File]::Delete($copy)
                try {
                    [void](Get-PlayFiles $dir)
                    throw "Accepted a package without $scriptName"
                } catch {
                    if (!$_.Exception.Message.Contains($relative)) { throw }
                } finally {
                    [IO.File]::Copy($files[$relative], $copy)
                }
            }
        }
        foreach ($name in $legacyFiles) { [IO.File]::WriteAllText((Join-Path $dir $name),'legacy') }
        [IO.File]::WriteAllText((Join-Path $dir 'SteamCheck.dll'),'test')
        Remove-PlayFiles $dir
        $left = @(Get-ChildItem -LiteralPath $dir -Force | Select-Object -ExpandProperty Name)
        if ($left.Count -ne 2 -or [IO.File]::ReadAllText($log) -cne 'keep' -or [IO.File]::ReadAllText($gameplay) -cne 'keep') {
            throw "Cleanup changed diagnostics or left test content for $side"
        }
    }
    # Use a fresh local directory in place of the game installation. Only the mock process check is scoped here.
    & {
        $probeRoot = $dir
        $bin = Join-Path $dir 'fake bin'
        [void][IO.Directory]::CreateDirectory($bin)
        $hashes = @{}
        foreach ($relative in $loaderFiles) {
            $hashes[$relative] = (Get-FileHash -LiteralPath (Join-Path $package "loader\$relative")).Hash
        }
        $hashes[$moduleFiles[1]] = 'E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855'
        function Test-LoaderRestore($mode) {
            $processState = @{ Running=$false; Exiting=$false }
            function Get-Process { if ($processState.Running) { return 'running' } }
            function Start-Sleep { if ($processState.Exiting) { $processState.Running=$false } }
            $token = [Guid]::NewGuid().ToString('N')
            $folder = Join-Path $dir $token
            [void][IO.Directory]::CreateDirectory($folder)
            $existing = Join-Path $bin 'ue4ss\Mods\GhostrunnerCoop'
            if ($mode -eq 'shared') {
                [void][IO.Directory]::CreateDirectory($existing)
                [IO.File]::WriteAllText((Join-Path $existing 'enabled.txt'),'already installed')
                foreach ($relative in $loaderFiles) {
                    [IO.File]::Copy((Join-Path $package "loader\$relative"), (Join-Path $bin $relative), $false)
                }
            }
            if ((Get-LoaderMode) -ne $mode) { throw "Test loader mode failed: $mode" }
            Install-Probe $mode $token $folder
            if (([IO.File]::ReadAllText((Join-Path $folder 'install.json')) | ConvertFrom-Json).round -ne 7) { throw 'Bad recovery marker' }
            Copy-PlayFiles $folder (Get-PlayFiles $package)
            [IO.File]::WriteAllText((Join-Path $folder 'result.log'),'keep')
            $installed = [IO.File]::ReadAllText((Join-Path $bin $moduleFiles[0]))
            if (!$installed.Contains($token)) { throw 'Marker replacement failed' }
            if (!$installed.Contains($folder.Replace('\','/') + '/') -or $installed.Contains('@TEXTURE_FOLDER@')) {
                throw 'Launcher did not pass the UTF-8 texture directory'
            }
            $marker = ".GRCSteamCheck-$token.pending"
            if ($mode -eq 'temporary') {
                $processState.Running = $true
                try {
                    Restore-Probe $marker 6>$null
                    throw 'Cleanup allowed during gameplay'
                } catch {
                    if (!$_.Exception.Message.Contains('请退出游戏后再次运行')) { throw }
                }
                if (!(Test-Path (Join-Path $bin $marker)) -or !(Test-Path (Join-Path $bin $moduleFiles[0]))) {
                    throw 'Live module or recovery marker removed'
                }
                $processState.Exiting = $true
            }
            Restore-Probe $marker 6>$null
            if ((Get-LoaderMode) -ne $mode -or [IO.Directory]::Exists((Join-Path $folder 'Scripts'))) { throw "Failed $mode restore" }
            if ([IO.File]::ReadAllText((Join-Path $folder 'result.log')) -ne 'keep') { throw 'Restore removed log' }
            if ($mode -eq 'shared') {
                $original = Join-Path $existing 'enabled.txt'
                if ([IO.File]::ReadAllText($original) -ne 'already installed') { throw 'Existing mod changed' }
                [IO.File]::Delete($original)
                foreach ($relative in $loaderFiles) { [IO.File]::Delete((Join-Path $bin $relative)) }
                foreach ($relative in 'ue4ss\Mods\GhostrunnerCoop','ue4ss\Mods','ue4ss') {
                    [IO.Directory]::Delete((Join-Path $bin $relative), $false)
                }
            }
            [IO.File]::Delete((Join-Path $folder 'result.log'))
            [IO.File]::Delete((Join-Path $folder 'install.json'))
            [IO.Directory]::Delete($folder, $false)
        }
        function Test-LoaderConflict($path) {
            [IO.File]::WriteAllText($path,'other loader')
            try {
                Get-LoaderMode
                throw "Unexpected acceptance of a different loader: $path"
            } catch {
                if (!$_.Exception.Message.Contains('现有加载器与联机包不一致')) { throw }
            }
            if ([IO.File]::ReadAllText($path) -cne 'other loader') { throw "Changed third-party loader: $path" }
            [IO.File]::Delete($path)
        }
        $ue4ss = Join-Path $bin 'ue4ss'
        Test-LoaderRestore temporary
        if ([IO.Directory]::Exists($ue4ss)) { throw 'Restore left a temporary ue4ss directory' }
        Test-LoaderRestore shared
        Test-LoaderConflict (Join-Path $bin 'dwmapi.dll')

        [void][IO.Directory]::CreateDirectory($ue4ss)
        Test-LoaderRestore temporary
        if (![IO.Directory]::Exists($ue4ss) -or [IO.Directory]::GetFileSystemEntries($ue4ss).Length) { throw 'Restore changed existing empty ue4ss directory' }
        $dump = Join-Path $ue4ss 'crash_2026_12_15_23_46_23.9156146.dmp'
        [IO.File]::WriteAllBytes($dump,[byte[]](0,1,2,255))
        $dumpHash = (Get-FileHash -LiteralPath $dump).Hash
        foreach ($attempt in 1,2) {
            Test-LoaderRestore temporary
            if ((Get-FileHash -LiteralPath $dump).Hash -ne $dumpHash) { throw "Restore $attempt changed crash dump" }
        }
        Test-LoaderConflict (Join-Path $ue4ss 'UE4SS.dll')
        if ((Get-FileHash -LiteralPath $dump).Hash -ne $dumpHash) { throw 'Loader conflict changed crash dump' }
        [IO.File]::Delete($dump)
        [IO.Directory]::Delete($ue4ss, $false)
        [IO.Directory]::Delete($bin, $false)
    }
    $legacy = Join-Path $dir 'r6'
    [void][IO.Directory]::CreateDirectory($legacy)
    foreach ($name in 'teammate-icon.png','teammate-name-e688bfe4b8bb-dead.png','teammate-keep.png') { [IO.File]::WriteAllText((Join-Path $legacy $name), 'test') }
    Remove-PlayFiles $legacy 6
    $left = @(Get-ChildItem -LiteralPath $legacy)
    if ($left.Count -ne 1 -or $left[0].Name -ne 'teammate-keep.png') { throw 'Incorrect recovery of old HUD files' }
    [IO.File]::Delete($left[0].FullName)
    [IO.Directory]::Delete($legacy,$false)
    $role = 'host'
    $display = Test-Log @('role=host','status=creating_lobby','room=GR-018FBC|房主名字|1','status=hosting','room=GR-018FBC|房主名字|2','status=connecting','status=testing','verified_peers=1','peer_identity_confirmed=1','steam_rtt_ms=42','relay_pop=hkg','status=playing','result=CONNECTED','quality=opaque') $exited
    foreach ($key in 'GR-018FBC','房主名字','1/2 人','2/2 人','Play Online.cmd','在主菜单点击「联机大厅」','verified_peers=1','peer_identity_confirmed=1','steam_rtt_ms=42','relay_pop=hkg','result=CONNECTED','双向通信','手动进入同一关卡','游戏已正常退出') {
        if (!$display.Contains($key)) { throw "Missing host message $key" }
    }
    if ($display.Contains('quality=')) { throw 'Unexpected host diagnostics' }
    $display = Test-Log @('result=CONNECTED','status=playing','status=peer_left','result=DISCONNECTED','probe_finished=1')
    if (!$display.Contains('多人联机已结束')) { throw 'Peer exit failed' }
    try { Test-Log @('status=playing','result=CONNECTED','status=connection_timeout','result=DISCONNECTED','probe_finished=1'); throw 'Connection timeout accepted' }
    catch { if ($_.Exception.Message -notmatch '连接中断（connection_timeout）') { throw } }
    $display = Test-Log @('status=playing','result=CONNECTED','session_ended=peer_left','probe_finished=1')
    if (!$display.Contains('多人联机已结束')) { throw 'Terminal status failed' }
    foreach ($seat in '3','4') {
        $display = Test-Log @('capacity=4',"seat=$seat",'status=playing','result=CONNECTED','session_ended=voluntary','probe_finished=1')
        if (!$display.Contains('双向通信验证通过') -or !$display.Contains('多人联机已结束')) { throw "Seat $seat failed" }
    }
    # Exercise the real wait loop with an isolated window adapter and a delayed process exit.
    Add-Type -TypeDefinition @"
public static class CoopLauncherWindow {
    public static int Action = -1;
    public static bool ShowWindow(System.IntPtr handle, int action) {
        if (handle != (System.IntPtr)123) throw new System.Exception("Unexpected console window");
        Action = action;
        return true;
    }
}
"@
    $script:launcherWindow = [IntPtr]123
    $windowed = [pscustomobject]@{HasExited=$false; ExitCode=0; MainWindowHandle=[IntPtr]100}
    $windowed | Add-Member -MemberType ScriptMethod -Name Refresh -Value { $this.HasExited=$true }
    $display = Test-Log @('status=hosting') $windowed
    if (!$script:launcherHidden -or [CoopLauncherWindow]::Action -ne 0) { throw 'Launcher did not hide on ready' }
    Show-LauncherError
    if ($script:launcherHidden -or [CoopLauncherWindow]::Action -ne 5) { throw 'Failed to restore launcher after error' }
    $script:launcherWindow = [IntPtr]::Zero
    $display = Test-Log @('seat=join','status=playing','result=CONNECTED','session_ended=kicked','probe_finished=1')
    if (!$display.Contains('多人联机已结束')) { throw 'Kick was treated as a launcher failure' }
    $display = Test-Log @('status=hosting') $exited
    if (!$display.Contains('本次未连接队友')) { throw 'Cancellation was reported as success' }
    try { Test-Log @('status=playing','result=CONNECTED') ([pscustomobject]@{HasExited=$true; ExitCode=123}); throw 'Crash accepted as normal exit' }
    catch { if ($_.Exception.Message -notmatch '游戏异常退出（123）') { throw } }
    $role = 'self'
    foreach ($result in 'SELF_PASS','SELF_INCONCLUSIVE') {
        $display = Test-Log @('role=self',"result=$result",'probe_finished=1')
        if (!$display.Contains($result) -or $display.Contains('手动进入同一关卡')) { throw "Bad self result $result" }
    }
    $role = 'join'
    foreach ($result in 'SELF_PASS','SELF_INCONCLUSIVE','FAIL','CONNECTED','PASS') {
        try { Test-Log @('status=lookup_error',"result=$result",'probe_finished=1'); throw "Bad result accepted $result" }
        catch { if ($_.Exception.Message -notmatch '验证未通过（lookup_error）') { throw } }
    }
    $choices = @{ 'GR-123ABC' = '109775242900333706'; 'GR-111111' = $null }
    foreach ($bad in 'GR-111111','GR-123AAB','GR-123ABC 2','109775242900333706','','1','join 109775242900333706 GR-123ABC') {
        if (Send-RoomChoice $bad $choices $dir 6>$null) { throw "Accepted invalid choice $bad" }
        if (Test-Path -LiteralPath $target) { throw 'Wrote command for invalid selection' }
    }
    if (!(Send-RoomChoice 'r' $choices $dir)) { throw 'Refresh not sent' }
    if (Send-RoomChoice 'GR-123ABC' $choices $dir) { throw 'Overwrote unconsumed command' }
    if ([IO.File]::ReadAllText($target).Trim() -cne 'refresh') { throw 'Wrong refresh contents' }
    [IO.File]::Delete($target)
    # Reject stale, duplicate, locked, full and invite-only entries. The last room has reopened under its original ID.
    [Console]::SetIn([IO.StringReader]::new("GR-F1A27B`nGR-AAAAAA`nGR-AAA111`nGR-EEEEEE`nGR-ABCDEF`ngr-123abc`n"))
    [IO.File]::WriteAllLines($log,[string[]]@('role=join','status=searching','list_begin=1','list_end=0','status=no_rooms','status=searching','list_begin=1','candidate=109775242900333707|GR-F1A27B|旧房主|1','list_end=1','status=select_room',
        'selection=full','status=searching','list_begin=1',
        'candidate=109775242900333706|GR-123ABC|选这个|2|关卡测试|classic|6|0|21|public|1|1|0|1|1|2',
        'candidate=109775242900333714|GR-FEDCBA|测试房主|2|满员密码房|classic|2|1|-1|public|1|1|1',
        'list_end=2','status=select_room','status=searching','list_begin=1','candidate=109775242900333705|GR-AAAAAA|一|1','candidate=109775242900333706|GR-123ABC|选这个|2|关卡测试|classic|6|0|21|public|collision|panel|1|0|1|0|1|3','candidate=109775242900333707|GR-AAAAAA|二|1','candidate=109775242900333710|GR-F1A27B|新房主|1','candidate=109775242900333711|GR-AAA111|密码房主|1|设密房|expert|17|1|-1|friends|1|0','candidate=109775242900333712|GR-EEEEEE|满员房主|2|满员|killrun|5|0|30|public|1|0','candidate=109775242900333713|GR-ABCDEF|邀请房主|1|仅限邀请|any|0|0|-1|private|1|1|0','list_end=7','status=select_room'))
    $job = Start-Job -ScriptBlock {
        param($file,$logPath)
        for ($i = 0; $i -lt 30; $i++) {
            if (Test-Path -LiteralPath $file) { break }
            Start-Sleep -Milliseconds 200
        }
        if (!(Test-Path -LiteralPath $file)) {
            [IO.File]::AppendAllLines($logPath,[string[]]@('status=choice_timeout','result=FAIL','probe_finished=1'))
            return
        }
        [IO.File]::AppendAllText($logPath, "status=joining_lobby`nstatus=checking_members`nstatus=connecting`nstatus=testing`nstatus=playing`nresult=CONN")
        Start-Sleep -Milliseconds 420
        [IO.File]::AppendAllLines($logPath,[string[]]@('ECTED','status=peer_left','result=DISCONNECTED','probe_finished=1'))
    } -ArgumentList $target,$log
    $display = Wait-Probe $game $log 6>&1 | Out-String
    $job | Wait-Job | Receive-Job
    if ([IO.File]::ReadAllText($target).Trim() -cne 'join 109775242900333706 GR-123ABC') { throw 'Wrong room or stale selection' }
    if (Test-Path -LiteralPath (Join-Path $dir 'console.tmp')) { throw 'Stage leaked' }
    foreach ($key in '暂时没有','房间名','房主','选这个','关卡测试  已满','满员密码房  已满','房间已满，请刷新','需密码','需邀请','1/2 人','2/3 人','房间码重复','result=CONNECTED','双向通信','result=DISCONNECTED') {
        if (!$display.Contains($key)) { throw "Missing join message $key" }
    }
    try { Wait-Probe $exited (Join-Path $dir 'uncreated.log'); throw 'Exited game accepted' }
    catch { if ($_.Exception.Message -notmatch '游戏在联机验证完成前退出') { throw } }
    $job | Remove-Job
    $job = $null
    # A failed attempt must not appear as a successful join, and a second session can reverse roles.
    $role = 'lobby'
    [Console]::SetIn([IO.StringReader]::new("R`n"))
    [IO.File]::Delete($target)
    [IO.File]::WriteAllLines($log, [string[]]@(
        'role=lobby','capacity=2','status=joining_lobby','seat=join','selection=bad_password','session_ended=bad_password',
        'status=searching','seat=host','status=hosting','status=playing','result=CONNECTED',
        'peer_disconnected=peer_left','status=recovering','seat=host','room=GR-018FBC|当前房主|1','room_retained=1','status=hosting',
        'status=playing','result=CONNECTED','session_ended=voluntary','left_lobby=1','status=searching',
        'seat=join','status=playing','result=CONNECTED','peer_disconnected=connection_ended','status=recovering',
        'seat=host','room=GR-018FBC|当前房主|1','room_retained=1','status=hosting','status=playing','result=CONNECTED',
        'peer_disconnected=send_failed','status=recovering','session_ended=recovery_timeout','left_lobby=1',
        'status=searching','list_begin=1','list_end=0','status=no_rooms'
    ))
    $job = Start-Job -ScriptBlock {
        param($file, $logPath)
        for ($i = 0; $i -lt 30; $i++) {
            if ([IO.File]::Exists($file)) { break }
            Start-Sleep -Milliseconds 200
        }
        [IO.File]::AppendAllLines($logPath,[string[]]@('status=connection_ended','probe_finished=1'))
    } -ArgumentList $target,$log
    $display = Wait-Probe $game $log 6>&1 | Out-String
    $job | Wait-Job | Receive-Job
    if (![IO.File]::Exists($target) -or [IO.File]::ReadAllText($target).Trim() -cne 'refresh') {
        throw 'Console refresh unavailable after failed recovery'
    }
    foreach ($name in $legacyFiles) {
        if ([IO.File]::Exists((Join-Path $dir $name))) { throw "Launcher created legacy overlay file: $name" }
    }
    if (!$display.Contains('房间密码错误') -or [regex]::Matches($display,'双向通信验证通过').Count -ne 4 -or
        [regex]::Matches($display,'队友已断开').Count -ne 3 -or
        [regex]::Matches($display,'已保留原房间').Count -ne 2 -or [regex]::Matches($display,'多人联机已结束').Count -ne 2) {
        throw 'Room retention, failed recovery, wrong-password or role-switch handling failed'
    }
    Write-Host "PowerShell $($PSVersionTable.PSVersion) Ghostrunner Multiplayer UMG launcher: both builds, Steam and copy arguments, CMD launch and drag/drop, lobby/host/join/self, seats 3/4, UMG preflight, legacy cleanup, session copy/cleanup, temporary/shared restore, split log, early exit, disconnect, duplicate/stale atomic selection, locked/full rejection and reopened room, host retention, owner transfer, failed recovery, rejoin PASS"
} finally {
    [Console]::SetIn($reader)
    if ($job) { $job | Remove-Job -Force }
    Remove-PlayFiles $dir
    [IO.File]::Delete($gameplay)
    [IO.File]::Delete($log)
    [IO.File]::Delete($target)
    [IO.File]::Delete((Join-Path $dir 'console.tmp'))
    if (![IO.Directory]::GetFileSystemEntries($dir).Length) { [IO.Directory]::Delete($dir) }
}