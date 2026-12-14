<#
  Tests for windows/Dubar-Phone.ps1 (D.U.B.A.R. phone check on Windows, Android via adb) that run anywhere PowerShell 7 runs
  (Linux CI included). A fake adb (a small bash script) answers with sample outputs and LOGS every call; the real script runs
  as a child process with -Adb pointing at it. After all runs, every logged call is checked against an allowlist of its own
  (written separately from the one in the script), and the script's own allowlist/Invoke-Adb is tested directly.

  Run:  pwsh -NoProfile -File tests/phone-windows-test.ps1
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$tmp = Join-Path ([IO.Path]::GetTempPath()) "phone-win-test-$PID"
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
$script:fail = 0; $script:pass = 0
function Assert([bool]$Cond, [string]$Name) {
  if ($Cond) { $script:pass++; Write-Host "  ok    $Name" -ForegroundColor Green } else { $script:fail++; Write-Host "  FAIL  $Name" -ForegroundColor Red }
}
$ps1 = Join-Path $root 'windows/Dubar-Phone.ps1'
$pwshExe = Join-Path $PSHOME 'pwsh'
$FakeSerial = 'FAKESERIAL123XYZ'
$FakeSsid = 'HomeNet-FAKE-5G'
$FakeBssid = 'aa:bb:cc:dd:ee:ff'

# ---------------------------------------------------------------- the fake adb
$mockSrc = @'
#!/bin/bash
# Fake adb: answers from the files in $MOCK_SCEN, logs every call to $MOCK_LOG as "tag|arguments"
echo "__TAG__|$*" >> "$MOCK_LOG"
S="$MOCK_SCEN"
out() { if [ -f "$S/crlf" ]; then sed 's/$/\r/'; else cat; fi; }
if [ "$1" = "devices" ]; then out < "$S/devices.txt"; exit 0; fi
if [ "$1" = "-s" ]; then
  shift 2
  case "$1" in
    get-state) out < "$S/state.txt"; exit 0 ;;
    shell)
      shift
      [ -f "$S/hang_shell" ] && exec sleep 30
      case "$1" in
        getprop) grep -F -- "$2=" "$S/props.txt" | head -1 | cut -d= -f2- | out ;;
        dumpsys) case "$2" in battery) out < "$S/battery.txt" ;; wifi) out < "$S/wifi.txt" ;; *) echo FORBIDDEN; exit 1 ;; esac ;;
        df) out < "$S/df.txt" ;;
        settings) if [ "$2" = get ] && [ -f "$S/settings_$3_$4" ]; then out < "$S/settings_$3_$4"; else echo null; fi ;;
        logcat) out < "$S/logcat.txt" ;;
        date) echo $(( $(date +%s) + $(cat "$S/clock_offset") )) | out ;;
        uptime) out < "$S/uptime.txt" ;;
        *) echo "FORBIDDEN: $*"; exit 1 ;;
      esac
      exit 0 ;;
  esac
fi
echo "FORBIDDEN: $*"; exit 1
'@
function New-MockAdb([string]$Path, [string]$Tag) {
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Path) | Out-Null
  [IO.File]::WriteAllText($Path, ($mockSrc.Replace('__TAG__', $Tag) -replace "`r", ''), (New-Object Text.UTF8Encoding($false)))
  & chmod +x $Path
}
$mockMain = Join-Path $tmp 'bin/adb-main'
New-MockAdb $mockMain 'main'

# ---------------------------------------------------------------- scenarios
function Pick($O, [string]$K, $Default) { if ($O.ContainsKey($K)) { $O[$K] } else { $Default } }
function Write-Lf([string]$Path, [string]$Text) { [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding($false))) }
$script:ScenN = 0
function New-Scen([hashtable]$O = @{}) {
  $script:ScenN++
  $d = Join-Path $tmp "scen$($script:ScenN)"
  New-Item -ItemType Directory -Force -Path $d | Out-Null
  $patch = (Get-Date).AddDays(-(Pick $O 'PatchDays' 20)).ToString('yyyy-MM-dd')
  $fp = Pick $O 'Fingerprint' 'google/husky/husky:15/AP4A.250105.002/12345:user/release-keys'
  Write-Lf "$d/devices.txt" (Pick $O 'Devices' "List of devices attached`n$FakeSerial          device usb:1-1 product:husky model:Pixel_8 device:husky transport_id:1`n`n")
  Write-Lf "$d/state.txt" "$(Pick $O 'State' 'device')`n"
  Write-Lf "$d/props.txt" ("ro.product.model=$(Pick $O 'Model' 'Pixel 8')`nro.product.manufacturer=Google`nro.product.brand=$(Pick $O 'Brand' 'google')`nro.build.version.release=15`nro.build.display.id=$(Pick $O 'DisplayId' 'AP4A.250105.002')`nro.build.fingerprint=$fp`nro.build.version.security_patch=$patch`nro.serialno=$FakeSerial`n")
  $bp = ''
  if ($O.ContainsKey('BatPct')) { $bp = "  Battery health: $($O.BatPct)%`n" }
  Write-Lf "$d/battery.txt" ("Current Battery Service state:`n  AC powered: false`n  USB powered: true`n  status: 2`n  health: $(Pick $O 'Health' 2)`n  present: true`n  level: 85`n  scale: 100`n  voltage: 4100`n  temperature: $(Pick $O 'Temp' 285)`n  technology: Li-ion`n$bp")
  $size = 113000000; $avail = [int]($size * (Pick $O 'FreePct' 55) / 100)
  Write-Lf "$d/df.txt" "Filesystem       1K-blocks     Used Available Use% Mounted on`n/dev/block/dm-9  $size $($size - $avail) $avail  45% /data`n"
  Write-Lf "$d/wifi.txt" ("Wi-Fi is $(Pick $O 'Wifi' 'enabled')`nWifiInfo: SSID: `"$FakeSsid`", BSSID: $FakeBssid, MAC: 11:22:33:44:55:66, Supplicant state: COMPLETED`n")
  Write-Lf "$d/settings_global_airplane_mode_on" "$(Pick $O 'Airplane' 0)`n"
  Write-Lf "$d/settings_global_mobile_data" "$(Pick $O 'MobileData' 1)`n"
  Write-Lf "$d/settings_global_auto_time" "$(Pick $O 'AutoTime' 1)`n"
  Write-Lf "$d/clock_offset" "$(Pick $O 'ClockOffset' 0)"
  $lc = "--------- beginning of crash`n"
  foreach ($c in @(Pick $O 'Crashes' @())) { $lc += "12-05 10:01:02.123  1234  1234 E AndroidRuntime: FATAL EXCEPTION: main`n12-05 10:01:02.123  1234  1234 E AndroidRuntime: Process: $c, PID: 1234`n12-05 10:01:02.123  1234  1234 E AndroidRuntime: java.lang.NullPointerException`n" }
  foreach ($c in @(Pick $O 'NativeCrashes' @())) { $lc += "12-05 10:02:02.123  900  900 F DEBUG   : pid: 900, tid: 900, name: x  >>> $c <<<`n" }
  Write-Lf "$d/logcat.txt" $lc
  Write-Lf "$d/uptime.txt" "$(Pick $O 'Uptime' ' 10:09:08 up 2 days,  3:04,  0 users,  load average: 1.00, 1.00, 1.00')`n"
  if ($O.Hang) { Write-Lf "$d/hang_shell" '1' }
  if ($O.Crlf) { Write-Lf "$d/crlf" '1' }
  $d
}
$script:RunN = 0
$script:Logs = New-Object System.Collections.ArrayList
# Runs the real script as a child process. Returns Exit, Output, Dir (report folder or $null), Res (parsed results.json), Log (adb calls), Out (parent folder)
function Invoke-Phone([string]$Scen, [string[]]$Extra = @('-Lang', 'en'), [hashtable]$Env = @{}, [string]$Script = $ps1, [string]$Adb = $mockMain, [switch]$NoAdbArg, [string]$OutOverride = '') {
  $script:RunN++
  $outDir = Join-Path $tmp "out$($script:RunN)"
  $outArg = $(if ($OutOverride) { $OutOverride } else { $outDir })
  $log = Join-Path $tmp "log$($script:RunN).txt"
  Remove-Item $log -ErrorAction SilentlyContinue
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $log) | Out-Null
  [IO.File]::WriteAllText($log, '')
  $env:MOCK_SCEN = $Scen; $env:MOCK_LOG = $log
  $saved = @{}
  foreach ($k in $Env.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $Env[$k]) }
  $argList = @('-NoProfile', '-File', $Script, '-NoOpen', '-Out', $outArg) + $(if (-not $NoAdbArg) { @('-Adb', $Adb) } else { @() }) + $Extra
  $t0 = Get-Date
  $o = & $pwshExe @argList 2>&1 | Out-String
  $code = $LASTEXITCODE
  foreach ($k in $Env.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
  $dir = $null; $res = $null
  if (Test-Path $outDir) { $dir = Get-ChildItem $outDir -Directory | Where-Object { $_.Name -ne '_history' } | Select-Object -First 1 }
  if ($dir -and (Test-Path (Join-Path $dir.FullName 'results.json'))) { $res = Get-Content (Join-Path $dir.FullName 'results.json') -Raw -Encoding UTF8 | ConvertFrom-Json }
  $calls = @(Get-Content $log | Where-Object { $_ })
  [void]$script:Logs.Add($calls)
  [pscustomobject]@{ Exit = $code; Output = $o; Dir = $(if ($dir) { $dir.FullName } else { $null }); Res = $res; Log = $calls; Out = $outDir; Seconds = ((Get-Date) - $t0).TotalSeconds }
}
function Get-F($Run, [string]$Id) { @($Run.Res.findings | Where-Object { $_.id -eq $Id }) | Select-Object -First 1 }
function St($Run, [string]$Id) { (Get-F $Run $Id).status }
function All-Text($Run) { (@(Get-ChildItem $Run.Dir -File | ForEach-Object { Get-Content $_.FullName -Raw -Encoding UTF8 }) -join "`n") + $Run.Output }

# ---------------------------------------------------------------- 1. static checks of the script
$bytes = [IO.File]::ReadAllBytes($ps1)
Assert ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) 'script is UTF-8 with BOM'
$errs = $null; $toks = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($ps1, [ref]$toks, [ref]$errs)
Assert ($errs.Count -eq 0) 'script parses without errors'
$bad = @($ast.FindAll({ param($n) $n.GetType().Name -in 'TernaryExpressionAst', 'PipelineChainAst' }, $true))
Assert ($bad.Count -eq 0) 'no ternary operator or && / || (Windows PowerShell 5.1)'
$src = Get-Content $ps1 -Raw -Encoding UTF8
Assert ($src -notmatch '\?\?|\?\.|-Parallel|\bForEach-Object\s+-Parallel') 'no ??, ?. or -Parallel'
$varNames = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.VariableExpressionAst] }, $true) | ForEach-Object { $_.VariablePath.UserPath -replace '^(script|global|local):', '' } | Sort-Object -Unique)
$clash = @($varNames | Group-Object { $_.ToLowerInvariant() } | Where-Object { $_.Count -gt 1 })
Assert ($clash.Count -eq 0) ("no variables that differ only by letter case" + $(if ($clash.Count) { ': ' + (($clash | ForEach-Object { $_.Group -join '/' }) -join ', ') }))
foreach ($b in 'Starta-Telefon-Windows.bat', 'Start-Phone-Windows.bat') {
  $bp = Join-Path $root $b
  $bt = [IO.File]::ReadAllText($bp)
  $lang = $(if ($b -like 'Starta*') { 'sv' } else { 'en' })
  Assert ((Test-Path $bp) -and $bt -match 'windows\\Dubar-Phone\.ps1' -and $bt -match "-Lang $lang" -and $bt -match "`r`n" -and $bt -match 'pause') "$b starts Dubar-Phone.ps1 with -Lang $lang"
}

# ---------------------------------------------------------------- 2. healthy phone
$s = New-Scen
$r = Invoke-Phone $s
Assert ($r.Exit -eq 0) "healthy phone: exit 0 (was $($r.Exit))"
Assert ($r.Dir -and (Test-Path "$($r.Dir)/results.json") -and (Test-Path "$($r.Dir)/report.html") -and (Test-Path "$($r.Dir)/summary.txt")) 'healthy: results.json, report.html and summary.txt written (en)'
Assert ($r.Dir -match 'phone-Pixel_8_\d{4}-\d{2}-\d{2}_\d{4}$') 'report folder is <name>_<date>'
Assert ($r.Res.tool -eq 'DUBAR' -and $r.Res.version -eq '1.8.0' -and $r.Res.platform -eq 'android' -and @($r.Res.symptoms).Count -eq 1 -and $r.Res.symptoms[0] -eq 'phone') 'results.json: tool, version 1.8.0, platform android, symptoms ["phone"]'
Assert ($r.Res.computer -eq 'phone-Pixel_8' -and $r.Res.detected.device -eq 'phone' -and $r.Res.detected.identity -eq 'unknown' -and $r.Res.detected.management -eq 'none' -and $r.Res.overall -eq 'OK') 'results.json: computer phone-Pixel_8, detected.device phone, overall OK'
Assert (@($r.Res.ladders).Count -eq 0 -and $r.Res.facts.os_flavor -eq 'Android') 'ladders empty, fact os_flavor = Android'
Assert (@($r.Res.findings | Where-Object { $_.area -ne 'Phone' }).Count -eq 0 -and @($r.Res.findings | Where-Object { $_.id -notmatch '^PHONE_[A-Z0-9_]+$' }).Count -eq 0) 'every finding has area Phone and a PHONE_* id'
foreach ($id in 'PHONE_OS_INFO', 'PHONE_PATCH_OLD', 'PHONE_BATTERY_HEALTH', 'PHONE_BATTERY_HOT', 'PHONE_STORAGE_LOW', 'PHONE_AIRPLANE_ON', 'PHONE_WIFI_OFF', 'PHONE_MOBILE_DATA_OFF', 'PHONE_AUTO_TIME_OFF', 'PHONE_CLOCK_OFF', 'PHONE_CRASHES', 'PHONE_UPTIME_LONG', 'PHONE_USB_DEBUG_ON') {
  Assert ($null -ne (Get-F $r $id)) "healthy: finding $id present ($(St $r $id))"
}
Assert ((St $r 'PHONE_USB_DEBUG_ON') -eq 'Info' -and (St $r 'PHONE_OS_INFO') -eq 'Info') 'healthy: USB debugging and OS info are Info on stock Android'
Assert (@($r.Res.findings | Where-Object { $_.status -in 'Warning', 'Error' }).Count -eq 0 -and @($r.Res.not_checked).Count -eq 0) 'healthy: no warnings or errors, nothing not checked'
$html = Get-Content "$($r.Dir)/report.html" -Raw -Encoding UTF8
Assert ($html -match 'D\.U\.B\.A\.R\.' -and $html -notmatch 'DUBAR' -and (Get-Content "$($r.Dir)/summary.txt" -Raw) -notmatch 'DUBAR') 'visible names use dots (D.U.B.A.R.) in the report and the summary'
Assert ($html -match '--bg:#f6f7f9' -and $html -match "class='card hero'") 'report.html has the D.U.B.A.R. look'

# schema validation (python3 + jsonschema, like tests/windows-mock.ps1)
$spy = Join-Path $tmp 'schema-check.py'
[IO.File]::WriteAllText($spy, "import json, sys, jsonschema`njsonschema.validate(json.load(open(sys.argv[1], encoding='utf-8')), json.load(open(sys.argv[2], encoding='utf-8')))`n")
& python3 -I $spy "$($r.Dir)/results.json" (Join-Path $root 'docs/results.schema.json') 2>&1 | ForEach-Object { Write-Host "        $_" -ForegroundColor DarkGray }
Assert ($LASTEXITCODE -eq 0) 'results.json validates against docs/results.schema.json'
$rNone = Invoke-Phone (New-Scen @{ Devices = "List of devices attached`n`n" })
& python3 -I $spy "$($rNone.Dir)/results.json" (Join-Path $root 'docs/results.schema.json') 2>&1 | ForEach-Object { Write-Host "        $_" -ForegroundColor DarkGray }
Assert ($LASTEXITCODE -eq 0) 'results.json of a no-phone run validates against the schema too'
$fk = @($r.Res.facts.PSObject.Properties.Name)
Assert (@('platform', 'model', 'maker', 'android_version', 'build', 'os_flavor', 'security_patch', 'patch_age_days', 'battery_level', 'battery_health', 'battery_health_percent', 'battery_temp_c', 'storage_free_percent', 'uptime_days' | Where-Object { $fk -notcontains $_ -and $_ -ne 'battery_health_percent' }).Count -eq 0 -and $r.Res.facts.platform -eq 'android' -and $r.Res.facts.battery_health -eq 'Good' -and $r.Res.facts.battery_temp_c -eq '28.5' -and $r.Res.facts.storage_free_percent -eq '55.0' -and $r.Res.facts.uptime_days -eq '2' -and $r.Res.facts.patch_age_days -eq '20' -and $r.Res.facts.battery_level -eq '85') 'facts use the same snake_case keys and values as the bash version'

# CRLF output from adb (old adb on Windows)
$r = Invoke-Phone (New-Scen @{ Crlf = $true })
Assert ($r.Exit -eq 0 -and $r.Res.computer -eq 'phone-Pixel_8' -and $r.Res.facts.os_flavor -eq 'Android' -and @($r.Res.not_checked).Count -eq 0) 'adb output with CRLF is read correctly'

# Swedish
$r = Invoke-Phone (New-Scen) @('-Lang', 'sv')
Assert ($r.Res.language -eq 'sv' -and (Test-Path "$($r.Dir)/rapport.html") -and (Test-Path "$($r.Dir)/sammanfattning.txt") -and -not (Test-Path "$($r.Dir)/report.html")) 'Swedish: rapport.html and sammanfattning.txt'
Assert ((Get-F $r 'PHONE_OS_INFO').title -eq 'Telefon och Androidversion' -and $r.Res.findings[0].area -eq 'Telefon') 'Swedish texts and area Telefon'

# ---------------------------------------------------------------- 3. each check
$r = Invoke-Phone (New-Scen @{ PatchDays = 100 })
Assert ((St $r 'PHONE_PATCH_OLD') -eq 'Warning' -and $r.Exit -eq 1 -and (Get-F $r 'PHONE_PATCH_OLD').fix -match 'System update') 'patch 100 days old: Warning, exit 1, advice System update'
$r = Invoke-Phone (New-Scen @{ PatchDays = 200 })
Assert ((St $r 'PHONE_PATCH_OLD') -eq 'Error' -and $r.Exit -eq 2 -and $r.Res.overall -eq 'Error') 'patch 200 days old: Error, exit 2'
$r = Invoke-Phone (New-Scen @{ PatchDays = 89 })
Assert ((St $r 'PHONE_PATCH_OLD') -eq 'OK') 'patch 89 days old: OK'

$r = Invoke-Phone (New-Scen @{ Health = 3 })
Assert ((St $r 'PHONE_BATTERY_HEALTH') -eq 'Warning' -and (Get-F $r 'PHONE_BATTERY_HEALTH').text -match 'overheated') 'battery health 3 (overheat): Warning'
$r = Invoke-Phone (New-Scen @{ Health = 1 })
Assert ((Get-F $r 'PHONE_BATTERY_HEALTH') -eq $null -and @($r.Res.not_checked | Where-Object { $_.what -eq 'Battery health' -and $_.reason -eq 'other' }).Count -eq 1 -and $r.Exit -eq 0) 'battery health 1 (unknown): not judged, listed under not checked (reason other)'
$r = Invoke-Phone (New-Scen @{ Health = 4 })
Assert ((St $r 'PHONE_BATTERY_HEALTH') -eq 'Warning' -and (Get-F $r 'PHONE_BATTERY_HEALTH').text -match 'dead') 'battery health 4 (dead): Warning'
$r = Invoke-Phone (New-Scen @{ BatPct = 70 })
Assert ((St $r 'PHONE_BATTERY_HEALTH') -eq 'Warning' -and (Get-F $r 'PHONE_BATTERY_HEALTH').text -match '70 %') 'battery capacity 70 %: Warning'
$r = Invoke-Phone (New-Scen @{ BatPct = 92 })
Assert ((St $r 'PHONE_BATTERY_HEALTH') -eq 'OK') 'battery capacity 92 %: OK'
$r = Invoke-Phone (New-Scen @{ Temp = 460 })
Assert ((St $r 'PHONE_BATTERY_HOT') -eq 'Warning') 'battery 46.0 C: Warning'
$r = Invoke-Phone (New-Scen @{ Temp = 520 })
Assert ((St $r 'PHONE_BATTERY_HOT') -eq 'Error' -and $r.Exit -eq 2) 'battery 52.0 C: Error'

$r = Invoke-Phone (New-Scen @{ FreePct = 8 })
Assert ((St $r 'PHONE_STORAGE_LOW') -eq 'Warning') 'storage 8 % free: Warning'
$r = Invoke-Phone (New-Scen @{ FreePct = 3 })
Assert ((St $r 'PHONE_STORAGE_LOW') -eq 'Error') 'storage 3 % free: Error'
$r = Invoke-Phone (New-Scen @{ FreePct = 10 })
Assert ((St $r 'PHONE_STORAGE_LOW') -eq 'OK') 'storage 10 % free: OK'

$r = Invoke-Phone (New-Scen @{ Airplane = 1 })
Assert ((St $r 'PHONE_AIRPLANE_ON') -eq 'Warning') 'airplane mode on: Warning'
$r = Invoke-Phone (New-Scen @{ Wifi = 'disabled' })
Assert ((St $r 'PHONE_WIFI_OFF') -eq 'Info' -and $r.Exit -eq 0) 'Wi-Fi disabled: Info (exit stays 0)'
$r = Invoke-Phone (New-Scen @{ MobileData = 0 })
Assert ((St $r 'PHONE_MOBILE_DATA_OFF') -eq 'Info' -and $r.Exit -eq 0) 'mobile data 0: Info'
$r = Invoke-Phone (New-Scen @{ AutoTime = 0 })
Assert ((St $r 'PHONE_AUTO_TIME_OFF') -eq 'Warning') 'auto_time 0: Warning'
$r = Invoke-Phone (New-Scen @{ ClockOffset = 400 })
Assert ((St $r 'PHONE_CLOCK_OFF') -eq 'Warning') 'phone clock 400 s ahead: Warning'
$r = Invoke-Phone (New-Scen @{ ClockOffset = -900 })
Assert ((St $r 'PHONE_CLOCK_OFF') -eq 'Warning' -and (Get-F $r 'PHONE_CLOCK_OFF').text -match 'behind') 'phone clock 900 s behind: Warning'
$r = Invoke-Phone (New-Scen @{ ClockOffset = 900 }) @('-Lang', 'en', '-HostTimeUnknown')
Assert ($null -eq (Get-F $r 'PHONE_CLOCK_OFF') -and @($r.Res.not_checked | Where-Object { $_.what -eq 'Phone clock' -and $_.reason -eq 'other' }).Count -eq 1 -and -not ($r.Log | Where-Object { $_ -match 'date' })) '-HostTimeUnknown: clock not compared (not checked, reason other), date never asked'
$r = Invoke-Phone (New-Scen @{ ClockOffset = 120 })
Assert ((St $r 'PHONE_CLOCK_OFF') -eq 'OK') 'phone clock 120 s off: OK'

$many = @('com.alpha.app', 'com.alpha.app', 'com.alpha.app', 'com.beta.app', 'com.beta.app', 'com.gamma.app')
$r = Invoke-Phone (New-Scen @{ Crashes = $many; NativeCrashes = @('com.delta.app', 'com.delta.app') })
$cf = Get-F $r 'PHONE_CRASHES'
Assert ($cf.status -eq 'Warning' -and $cf.text -match '^8 app crashes' -and $cf.text -match 'com\.alpha\.app \(3\)' -and $cf.text -match 'com\.beta\.app \(2\)' -and $cf.text -match 'com\.delta\.app \(2\)' -and $cf.text -notmatch 'com\.gamma') '8 crashes: Warning with the top 3 packages and counts (incl. native crash)'
$r = Invoke-Phone (New-Scen @{ Crashes = @('com.alpha.app', 'com.beta.app') })
Assert ((St $r 'PHONE_CRASHES') -eq 'OK') '2 crashes: OK'
$r = Invoke-Phone (New-Scen @{ Crashes = @('com.alpha.app') * 5 })
Assert ((St $r 'PHONE_CRASHES') -eq 'OK') '5 crashes: OK (more than 5 is the limit)'

$r = Invoke-Phone (New-Scen @{ Uptime = ' 10:09:08 up 20 days,  3:04,  0 users,  load average: 1.00, 1.00, 1.00' })
Assert ((St $r 'PHONE_UPTIME_LONG') -eq 'Info' -and (Get-F $r 'PHONE_UPTIME_LONG').fix -match 'Restart') 'uptime 20 days: Info with restart advice'
$r = Invoke-Phone (New-Scen @{ Uptime = ' 10:09:08 up 2 weeks, 1 day,  3:04,  0 users,  load average: 1.00' })
Assert ((St $r 'PHONE_UPTIME_LONG') -eq 'Info' -and (Get-F $r 'PHONE_UPTIME_LONG').text -match '15 days') 'uptime 2 weeks 1 day: 15 days'
$r = Invoke-Phone (New-Scen @{ Uptime = ' 10:09:08 up 14 days,  3:04,  0 users' })
Assert ((St $r 'PHONE_UPTIME_LONG') -eq 'OK') 'uptime exactly 14 days: OK'

# GrapheneOS
$r = Invoke-Phone (New-Scen @{ Fingerprint = 'google/husky/husky:15/AP4A.250105.002/2025010500:user/release-keys'; DisplayId = 'AP4A.250105.002.2025010500 GrapheneOS' })
Assert ($r.Res.facts.os_flavor -eq 'GrapheneOS' -and (St $r 'PHONE_USB_DEBUG_ON') -eq 'Warning' -and (Get-F $r 'PHONE_USB_DEBUG_ON').text -match 'GrapheneOS' -and (Get-F $r 'PHONE_OS_INFO').text -match 'GrapheneOS') 'GrapheneOS in display id: os_flavor GrapheneOS, USB debugging is a Warning'
$r = Invoke-Phone (New-Scen @{ Brand = 'GrapheneOS' })
Assert ($r.Res.facts.os_flavor -eq 'GrapheneOS') 'GrapheneOS in brand (case-insensitive): detected'
$r = Invoke-Phone (New-Scen @{ Fingerprint = 'grapheneos/husky/husky:15/AP4A:user/release-keys' })
Assert ($r.Res.facts.os_flavor -eq 'GrapheneOS') 'GrapheneOS in fingerprint: detected'

# ---------------------------------------------------------------- 4. no phone, unauthorized, several, adb missing
$r = Invoke-Phone (New-Scen @{ Devices = "List of devices attached`n`n" })
$nf = Get-F $r 'PHONE_NONE'
Assert ($r.Exit -eq 4 -and $null -ne $nf -and $nf.status -eq 'Info' -and $r.Res.computer -eq 'phone-none') 'no device: exit 4 and PHONE_NONE Info in results.json'
Assert ($nf.fix -match 'Build number' -and $nf.fix -match '7 times' -and $nf.fix -match 'USB debugging' -and $nf.fix -match 'Allow' -and $nf.fix -match 'GrapheneOS' -and $nf.fix -match 'Ask IT') 'no device: steps (developer options, USB debugging, RSA prompt, GrapheneOS, work phone)'
Assert ((Get-F $r 'PHONE_IOS_HINT').fix -match 'D\.A\.G\.A\.G\.' -and (Get-F $r 'PHONE_IOS_HINT').fix -match 'Mac or Linux') 'no device: iPhone Info finding points to D.A.G.A.G. or a Mac/Linux'
$r = Invoke-Phone (New-Scen @{ Devices = "* daemon not running; starting now at tcp:5037`n* daemon started successfully`nList of devices attached`n`n" })
Assert ($r.Exit -eq 4 -and $r.Res.computer -eq 'phone-none') 'no device with adb daemon start lines: exit 4'
$r = Invoke-Phone (New-Scen @{ Devices = "List of devices attached`n$FakeSerial          unauthorized usb:1-1 transport_id:3`n`n" })
$uf = Get-F $r 'PHONE_NONE'
Assert ($r.Exit -eq 4 -and $uf.title -match 'not allowed' -and $uf.text -match 'unauthorized' -and $uf.fix -match 'Allow USB debugging' -and $uf.fix -match 'Always allow' -and $uf.fix -match 'RSA' -and $uf.fix -match 'Revoke USB debugging') 'unauthorized: exit 4 with clear advice to accept the RSA prompt'
Assert (-not ($r.Log | Where-Object { $_ -match 'shell' })) 'unauthorized: no shell command was tried'
$r = Invoke-Phone (New-Scen @{ Devices = "List of devices attached`n$FakeSerial          unauthorized usb:1-1 transport_id:3`n" }) @('-Lang', 'sv')
Assert ((Get-F $r 'PHONE_NONE').fix -match 'Tillåt alltid' -and (Get-F $r 'PHONE_NONE').fix -match 'RSA') 'unauthorized (sv): advice in Swedish'
$r = Invoke-Phone (New-Scen @{ Devices = "List of devices attached`n$FakeSerial          offline usb:1-1 transport_id:3`n" })
Assert ($r.Exit -eq 4 -and (Get-F $r 'PHONE_NONE').text -match 'offline') 'offline device: exit 4 and a clear message'

$two = "List of devices attached`nFIRSTSERIAL1          device usb:1-1 product:husky model:Pixel_8 transport_id:1`nSECONDSERIAL2         device usb:1-2 product:x model:Other transport_id:2`n`n"
$r = Invoke-Phone (New-Scen @{ Devices = $two })
$mf = Get-F $r 'PHONE_MORE_DEVICES'
Assert ($r.Exit -eq 0 -and $mf.status -eq 'Info' -and $mf.text -match '1 more') 'several phones: first is checked, the others are listed as Info'
Assert (@($r.Log | Where-Object { $_ -match 'SECONDSERIAL2' }).Count -eq 0 -and @($r.Log | Where-Object { $_ -match 'FIRSTSERIAL1' }).Count -gt 5 -and ((All-Text $r) -notmatch 'FIRSTSERIAL1|SECONDSERIAL2')) 'several phones: only the first is queried, no serials in the output'

# adb search order: -Adb, PATH, <stick>\tools\adb\adb.exe
$stick = Join-Path $tmp 'stick'
New-Item -ItemType Directory -Force -Path (Join-Path $stick 'windows') | Out-Null
Copy-Item $ps1 (Join-Path $stick 'windows/Dubar-Phone.ps1')
$stickScript = Join-Path $stick 'windows/Dubar-Phone.ps1'
$noAdbPath = (Join-Path $tmp 'emptybin') + [IO.Path]::PathSeparator + '/usr/bin' + [IO.Path]::PathSeparator + '/bin'
New-Item -ItemType Directory -Force -Path (Join-Path $tmp 'emptybin') | Out-Null
$s = New-Scen
$r = Invoke-Phone $s -Script $stickScript -NoAdbArg -Env @{ PATH = $noAdbPath }
$nm = Get-F $r 'PHONE_NONE'
Assert ($r.Exit -eq 4 -and $nm.title -match 'adb is missing' -and $nm.fix -match 'developer\.android\.com/tools/releases/platform-tools' -and $nm.fix -match 'adb\.exe' -and $nm.fix -match 'AdbWinApi\.dll' -and $nm.fix -match 'AdbWinUsbApi\.dll' -and $nm.fix -match 'tools\\adb\\') 'adb missing: exit 4, PHONE_NONE Info with the platform-tools link and the three files for tools\adb\'
Assert ($r.Dir -and (Test-Path "$($r.Dir)/results.json") -and $r.Log.Count -eq 0) 'adb missing: results.json written, nothing run'
$r = Invoke-Phone $s -Script $stickScript -NoAdbArg -Env @{ PATH = $noAdbPath } -Extra @('-Lang', 'sv')
Assert ((Get-F $r 'PHONE_NONE').title -eq 'adb saknas' -and (Get-F $r 'PHONE_NONE').fix -match 'Packa upp') 'adb missing (sv): Swedish text'
$mockStick = Join-Path $stick 'tools/adb/adb.exe'; New-MockAdb $mockStick 'stick'
$r = Invoke-Phone $s -Script $stickScript -NoAdbArg -Env @{ PATH = $noAdbPath }
Assert ($r.Exit -eq 0 -and $r.Log.Count -gt 0 -and @($r.Log | Where-Object { $_ -notmatch '^stick\|' }).Count -eq 0) 'adb on the stick (tools\adb\adb.exe) is used when nothing else is found'
$pathBin = Join-Path $tmp 'pathbin'; New-MockAdb (Join-Path $pathBin 'adb') 'path'
$r = Invoke-Phone $s -Script $stickScript -NoAdbArg -Env @{ PATH = $pathBin + [IO.Path]::PathSeparator + $noAdbPath }
Assert ($r.Exit -eq 0 -and $r.Log.Count -gt 0 -and @($r.Log | Where-Object { $_ -notmatch '^path\|' }).Count -eq 0) 'adb on PATH is preferred over the stick'
$r = Invoke-Phone $s -Script $stickScript -Adb $mockMain -Env @{ PATH = $pathBin + [IO.Path]::PathSeparator + $noAdbPath }
Assert ($r.Exit -eq 0 -and $r.Log.Count -gt 0 -and @($r.Log | Where-Object { $_ -notmatch '^main\|' }).Count -eq 0) '-Adb is preferred over PATH and the stick'
$r = Invoke-Phone $s -Script $stickScript -Adb (Join-Path $tmp 'nonexistent/adb') -Env @{ PATH = $noAdbPath }
Assert ($r.Exit -eq 0 -and @($r.Log | Where-Object { $_ -notmatch '^stick\|' }).Count -eq 0) '-Adb pointing at nothing falls through to the stick'

# ---------------------------------------------------------------- 5. bad input
$r = Invoke-Phone (New-Scen) @('-Lang', 'xx')
Assert ($r.Exit -eq 3 -and -not $r.Dir) 'bad -Lang: exit 3, nothing written'
$r = Invoke-Phone (New-Scen) @('-Lang', 'en', '--bogus')
Assert ($r.Exit -eq 3) 'unknown argument: exit 3'
$blocker = Join-Path $tmp 'afile'; [IO.File]::WriteAllText($blocker, 'x')
$r = Invoke-Phone (New-Scen) -OutOverride (Join-Path $blocker 'sub')
Assert ($r.Exit -eq 3) 'unwritable -Out: exit 3'
$r = Invoke-Phone (New-Scen) @('-Help')
Assert ($r.Exit -eq 0 -and $r.Output -match '-Anonymize' -and $r.Output -match '-HostTimeUnknown' -and $r.Output -match '-Adb' -and $r.Output -match 'Exit code' -and $r.Log.Count -eq 0) '-Help: usage text, exit 0, adb not run'

# ---------------------------------------------------------------- 6. anonymize and privacy
$many2 = @('com.private.bank.app') * 7
$r1 = Invoke-Phone (New-Scen @{ Crashes = $many2 }) @('-Lang', 'en', '-Anonymize')
Assert ($r1.Res.anonymized -eq $true -and $r1.Res.computer -match '^phone-[0-9a-f]{6}$' -and $r1.Dir -match 'phone-[0-9a-f]{6}_') 'anonymize: computer is phone-<6 hex> (also in the folder name)'
$all1 = All-Text $r1
Assert ($all1 -notmatch [regex]::Escape($FakeSerial) -and $all1 -notmatch [regex]::Escape($FakeSsid) -and $all1 -notmatch [regex]::Escape($FakeBssid) -and $all1 -notmatch '11:22:33:44:55:66') 'anonymize: no serial, SSID or MAC in any output file or on screen'
$crf = Get-F $r1 'PHONE_CRASHES'
Assert ($crf.status -eq 'Warning' -and $crf.text -match '7 app crashes' -and $all1 -notmatch 'com\.private\.bank') 'anonymize: crashes shown as counts only (no package names anywhere)'
$r2 = Invoke-Phone (New-Scen) @('-Lang', 'en', '-Anonymize')
$r3 = Invoke-Phone (New-Scen) @('-Lang', 'en', '-Anonymize')
Assert ($r2.Res.computer -ne $r3.Res.computer) 'anonymize: random salt per run (same phone, different code each run)'
Assert ($r2.Res.computer -notmatch $FakeSerial.Substring(0, 6)) 'anonymize: the code is not derived visibly from the serial'
# the same without -Anonymize: serial, SSID, MAC, IMEI-like data and the device name still never appear
$r = Invoke-Phone (New-Scen @{ Crashes = $many })
$allN = All-Text $r
Assert ($allN -notmatch [regex]::Escape($FakeSerial) -and $allN -notmatch [regex]::Escape($FakeSsid) -and $allN -notmatch [regex]::Escape($FakeBssid) -and $allN -notmatch '11:22:33:44:55:66') 'normal run: serial, SSID and MAC are never written either'
Assert ($allN -match 'com\.alpha\.app') 'normal run: top crash packages are shown'
Assert (-not ($r.Log | Where-Object { $_ -match 'ro\.serialno|persist\.sys\.device_name|gsm\.|wifi\.|bluetooth|ro\.boot\.serialno|device_name|\bpm\b|packages' })) 'privacy: no call asks for serial, IMEI, number, device name, MAC or app list'

# ---------------------------------------------------------------- 7. timeout
$r = Invoke-Phone (New-Scen @{ Hang = $true }) -Env @{ DUBAR_PHONE_TIMEOUT_MS = '800' }
Assert ($r.Seconds -lt 45 -and $r.Res -and @($r.Res.not_checked | Where-Object { $_.reason -eq 'timeout' }).Count -ge 1) "timeouts: a hanging phone does not hang the tool; reported as not checked (timeout), ran $([int]$r.Seconds) s"
Assert (@($r.Res.not_checked).Count -ge 8) 'timeouts: every check that got no answer is listed under not checked'

# ---------------------------------------------------------------- 8. the allowlist
Assert ((Test-Path variable:AdbPath) -eq $false) 'allowlist test: clean scope'
$fnAst = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Test-AdbAllowed', 'Join-ProcArgs', 'Invoke-Adb' }, $true))
Assert ($fnAst.Count -eq 3) 'Test-AdbAllowed, Join-ProcArgs and Invoke-Adb found in the script'
foreach ($fa in $fnAst) { Invoke-Expression $fa.Extent.Text }
$script:AdbTimeoutMs = 5000
$script:AdbPath = $mockMain
$allowedOk = @(
  @('devices', '-l'), @('-s', 'ABC123', 'get-state'),
  @('-s', 'ABC123', 'shell', 'getprop', 'ro.product.model'), @('-s', 'ABC123', 'shell', 'dumpsys', 'battery'), @('-s', 'ABC123', 'shell', 'dumpsys', 'wifi'),
  @('-s', 'ABC123', 'shell', 'df', '/data'), @('-s', 'ABC123', 'shell', 'df', '-k', '/data'),
  @('-s', 'ABC123', 'shell', 'settings', 'get', 'global', 'airplane_mode_on'), @('-s', 'ABC123', 'shell', 'settings', 'get', 'secure', 'user_setup_complete'),
  @('-s', 'ABC123', 'shell', 'logcat', '-b', 'crash', '-d', '-t', '500'), @('-s', 'ABC123', 'shell', 'date', '+%s'), @('-s', 'ABC123', 'shell', 'uptime'))
$allowedBad = @(
  @('install', 'x.apk'), @('uninstall', 'com.x'), @('push', 'a', '/sdcard/a'), @('pull', '/sdcard/a'), @('reboot'), @('root'), @('unroot'), @('remount'), @('tcpip', '5555'), @('forward', 'tcp:1', 'tcp:2'), @('reverse', 'tcp:1', 'tcp:2'),
  @('connect', '1.2.3.4'), @('kill-server'), @('shell', 'ls'), @('devices'), @('devices', '-l', 'extra'), @('-s', 'ABC123', 'reboot'), @('-s', 'ABC123', 'get-state', 'x'), @('-s', 'ABC123', 'install', 'x.apk'),
  @('-s', 'ABC123', 'shell', 'pm', 'list', 'packages'), @('-s', 'ABC123', 'shell', 'pm', 'uninstall', 'com.x'), @('-s', 'ABC123', 'shell', 'am', 'start', 'x'), @('-s', 'ABC123', 'shell', 'svc', 'wifi', 'disable'),
  @('-s', 'ABC123', 'shell', 'settings', 'put', 'global', 'airplane_mode_on', '1'), @('-s', 'ABC123', 'shell', 'settings', 'get', 'system', 'x'), @('-s', 'ABC123', 'shell', 'settings', 'get', 'global', 'a;reboot'),
  @('-s', 'ABC123', 'shell', 'dumpsys', 'device_policy'), @('-s', 'ABC123', 'shell', 'dumpsys', 'battery', 'set', 'level', '5'), @('-s', 'ABC123', 'shell', 'reboot'), @('-s', 'ABC123', 'shell', 'cat', '/data/system/users/0.xml'),
  @('-s', 'ABC123', 'shell', 'getprop', 'a;reboot'), @('-s', 'ABC123', 'shell', 'getprop', 'a', '&&', 'reboot'), @('-s', 'ABC123', 'shell', 'getprop ro.x | sh'), @('-s', 'ABC123', 'shell', 'getprop'),
  @('-s', 'ABC123', 'shell', 'df', '/sdcard'), @('-s', 'ABC123', 'shell', 'logcat', '-c'), @('-s', 'ABC123', 'shell', 'logcat', '-b', 'all', '-d'), @('-s', 'ABC123', 'shell', 'uptime', '-s'), @('-s', 'ABC123', 'shell', 'date', '-s', '2020'),
  @('-s', 'ABC123', 'shell'), @('-s', 'AB C', 'get-state'), @('-s', '-a', 'get-state'), @('-s', 'ABC;rm', 'get-state'), @('-s', 'ABC123', 'shell', 'DUMPSYS', 'battery'), @())
$okAll = $true; foreach ($a in $allowedOk) { if (-not (Test-AdbAllowed $a)) { $okAll = $false; Write-Host "        wrongly refused: $($a -join ' ')" -ForegroundColor Red } }
Assert $okAll "allowlist: all $($allowedOk.Count) allowed read-only calls are accepted"
$badAll = $true; foreach ($a in $allowedBad) { if (Test-AdbAllowed $a) { $badAll = $false; Write-Host "        wrongly allowed: $($a -join ' ')" -ForegroundColor Red } }
Assert $badAll "allowlist: all $($allowedBad.Count) forbidden or odd calls are refused"
$env:MOCK_SCEN = (New-Scen); $env:MOCK_LOG = Join-Path $tmp 'direct-log.txt'; [IO.File]::WriteAllText($env:MOCK_LOG, '')
$refusedAll = $true
foreach ($a in $allowedBad) { $x = Invoke-Adb $a; if (-not $x.Refused -or $x.Ok) { $refusedAll = $false } }
Assert ($refusedAll -and (Get-Content $env:MOCK_LOG | Where-Object { $_ }).Count -eq 0) 'Invoke-Adb refuses every forbidden call without starting adb'
$x = Invoke-Adb @('-s', 'ABC123', 'shell', 'getprop', 'ro.product.model')
Assert ($x.Ok -and -not $x.Refused -and (Get-Content $env:MOCK_LOG | Where-Object { $_ }).Count -eq 1) 'Invoke-Adb runs an allowed call through adb (and logs it in the mock)'
$env:MOCK_SCEN = (New-Scen @{ Hang = $true })
$t0 = Get-Date; $x = Invoke-Adb @('-s', 'ABC123', 'shell', 'uptime') 700
Assert ($x.TimedOut -and -not $x.Ok -and ((Get-Date) - $t0).TotalSeconds -lt 10) 'Invoke-Adb times out a hanging adb'

# every call that any run made (independent allowlist, written separately from the script's)
$indep = @('^devices -l$', '^-s [A-Za-z0-9._:-]+ get-state$', '^-s [A-Za-z0-9._:-]+ shell getprop [A-Za-z0-9._]+$', '^-s [A-Za-z0-9._:-]+ shell dumpsys (battery|wifi)$', '^-s [A-Za-z0-9._:-]+ shell df (-k )?/data$',
  '^-s [A-Za-z0-9._:-]+ shell settings get (global|secure) [a-z0-9_]+$', '^-s [A-Za-z0-9._:-]+ shell logcat -b crash -d -t 500$', '^-s [A-Za-z0-9._:-]+ shell date \+%s$', '^-s [A-Za-z0-9._:-]+ shell uptime$')
$forbiddenWords = '\b(install|uninstall|pm|am|svc|put|reboot|root|unroot|remount|push|pull|tcpip|forward|reverse|connect|kill-server|rm|mv|cp|chmod|su|input|monkey|bugreport|backup|restore|sideload|wait-for-device|usb|disable-verity)\b'
$total = 0; $viol = @()
foreach ($calls in $script:Logs) { foreach ($c in $calls) {
    $total++
    $argsOnly = $c -replace '^[a-z]+\|', ''
    $okCall = $false; foreach ($rx in $indep) { if ($argsOnly -cmatch $rx) { $okCall = $true } }
    if (-not $okCall -or $argsOnly -match $forbiddenWords) { $viol += $c }
  } }
Assert ($total -gt 200 -and $viol.Count -eq 0) "allowlist: none of the $total adb calls made in all runs is outside the read-only allowlist$(if ($viol.Count) { ': ' + ($viol | Select-Object -First 3) -join ' / ' })"
Assert (-not (Select-String -Path $ps1 -Pattern 'Start-Process\s+adb|&\s*adb|\badb\s+(install|push|pull|reboot|root|shell)' -Quiet)) 'script never runs adb outside Invoke-Adb'

Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ''
Write-Host "$($script:pass) passed, $($script:fail) failed" -ForegroundColor $(if ($script:fail) { 'Red' } else { 'Green' })
exit $(if ($script:fail) { 1 } else { 0 })
