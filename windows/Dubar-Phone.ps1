<#
  D.U.B.A.R. (Diagnostic Utility Before Admin Resolution) - Phone check on Windows (Android only)
  Reads the state of an Android phone connected by USB and writes a plain-language report.
  READ-ONLY: nothing is installed on or changed in the phone, and nothing on the computer is changed. The only thing
  written is the report. Every adb call goes through Invoke-Adb, which refuses everything that is not on a short allowlist.
  Needs Google's adb (platform-tools). It is NOT included: see the message the tool prints when adb is missing.
  iPhone is not checked on Windows (use D.A.G.A.G. or a Mac/Linux computer).
  Works in Windows PowerShell 5.1. Contains Swedish text: the file MUST stay saved as UTF-8 with BOM.
#>
param(
  # Report language. Default: the Windows display language (Swedish -> sv), otherwise English.
  [string]$Lang = '',
  [switch]$NoOpen,
  # Show a code instead of the model-derived name, and only crash counts (no package names)
  [switch]$Anonymize,
  # Folder where the report folder is made (default: reports next to the tool on the USB stick)
  [string]$Out = '',
  # Full path to adb.exe (default: PATH, then tools\adb\adb.exe on the USB stick)
  [string]$Adb = '',
  # This computer's clock is not trusted (no network time): the phone clock is not compared with it
  [switch]$HostTimeUnknown,
  [switch]$Help,
  [Parameter(ValueFromRemainingArguments = $true)][string[]]$ExtraArgs
)

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

$ToolVersion = '1.8.0'
$Now = Get-Date
$Stamp = $Now.ToString('yyyy-MM-dd_HHmm')
if (-not $Lang) { $Lang = if ((Get-UICulture).TwoLetterISOLanguageName -eq 'sv') { 'sv' } else { 'en' } }
$script:Sv = ($Lang -eq 'sv')
# Every user-facing string is written as (L 'English' 'Swedish')
function L([string]$En, [string]$Sv) { if ($script:Sv) { $Sv } else { $En } }

if ($Help) {
  Write-Host @'
Usage: Dubar-Phone.ps1 [-Lang en|sv] [-Anonymize] [-NoOpen] [-Out <folder>] [-Adb <path to adb.exe>] [-HostTimeUnknown] [-Help]

  Checks an Android phone (also GrapheneOS) connected by USB. Read-only: nothing is changed on the phone.
  -Lang       report language (default: the Windows display language, otherwise English).
  -Anonymize  the phone gets a random code instead of a name; crash lists show counts only.
  -NoOpen     don't open the report in a browser.
  -Out        folder for the report (default: reports on the USB stick, otherwise the desktop).
  -Adb        full path to adb.exe (default: PATH, then tools\adb\adb.exe on the USB stick).
  -HostTimeUnknown  this computer's clock is not trusted: the phone clock is not compared with it.

Exit code: 0 = no problems, 1 = warnings, 2 = errors found, 3 = bad arguments, 4 = no phone found (or adb missing).
'@
  exit 0
}
if ($Lang -notin 'en', 'sv') { Write-Host "Unknown -Lang '$Lang' (use en or sv)." -ForegroundColor Red; exit 3 }
if ($ExtraArgs.Count) { Write-Host "Unknown argument: $($ExtraArgs -join ' '). Try -Help." -ForegroundColor Red; exit 3 }

# ---------------------------------------------------------------- where things are
$ToolRoot = Split-Path -Parent $PSScriptRoot      # the USB stick: the parent of the windows folder
$script:AdbTimeoutMs = 15000
if ("$env:DUBAR_PHONE_TIMEOUT_MS" -match '^\d{2,6}$') { $script:AdbTimeoutMs = [int]$env:DUBAR_PHONE_TIMEOUT_MS }
$script:AdbPath = ''
$script:Findings = New-Object System.Collections.ArrayList
$script:Facts = [ordered]@{}
$script:NotChecked = New-Object System.Collections.ArrayList
$script:TimedOut = $false

function Add-PFinding {
  param(
    [ValidatePattern('^PHONE_[A-Z0-9_]+$')][string]$Id,
    [ValidateSet('OK', 'Info', 'Warning', 'Error')][string]$Status,
    [string]$Title, [string]$Text = '', [string]$Fix = '', [string]$Details = '', [int]$Weight = 5
  )
  [void]$script:Findings.Add([pscustomobject]@{ Id = $Id; Status = $Status; Area = (L 'Phone' 'Telefon'); Title = $Title; Text = $Text; Fix = $Fix; Details = $Details; Weight = $Weight })
}
function Add-NotChecked([string]$What, [string]$Reason, [string]$Text) {
  [void]$script:NotChecked.Add([pscustomobject]@{ What = $What; Reason = $Reason; Text = $Text })
}

# ---------------------------------------------------------------- adb: the allowlist and the one place adb is run
# Allowed: adb devices -l | adb -s <serial> get-state | adb -s <serial> shell <one of the read-only commands below>
function Test-AdbAllowed([string[]]$AdbArgs) {
  $a = @($AdbArgs)
  if ($a.Count -eq 2 -and $a[0] -ceq 'devices' -and $a[1] -ceq '-l') { return $true }
  if ($a.Count -ge 3 -and $a[0] -ceq '-s' -and $a[1] -cmatch '^[A-Za-z0-9][A-Za-z0-9._:-]{0,63}$') {
    if ($a.Count -eq 3 -and $a[2] -ceq 'get-state') { return $true }
    if ($a.Count -ge 4 -and $a[2] -ceq 'shell') {
      $shellLine = ($a[3..($a.Count - 1)]) -join ' '
      foreach ($rx in '^getprop [A-Za-z0-9._]+$', '^dumpsys battery$', '^dumpsys wifi$', '^df (-k )?/data$', '^settings get (global|secure) [a-z0-9_]+$', '^logcat -b crash -d -t 500$', '^date \+%s$', '^uptime$') {
        if ($shellLine -cmatch $rx) { return $true }
      }
    }
  }
  $false
}
function Join-ProcArgs([string[]]$Parts) {
  ($Parts | ForEach-Object { if ($_ -cmatch '^[A-Za-z0-9._:/+@=,%-]+$') { $_ } else { '"' + ($_ -replace '"', '\"') + '"' } }) -join ' '
}
# Returns @{ Ok; Code; Out; TimedOut; Refused }. Never throws.
function Invoke-Adb([string[]]$AdbArgs, [int]$TimeoutMs = 0) {
  if (-not (Test-AdbAllowed $AdbArgs)) { return @{ Ok = $false; Code = 126; Out = ''; TimedOut = $false; Refused = $true } }
  if ($TimeoutMs -le 0) { $TimeoutMs = $script:AdbTimeoutMs }
  try {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $script:AdbPath
    $psi.Arguments = Join-ProcArgs $AdbArgs
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.RedirectStandardInput = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $p = [Diagnostics.Process]::Start($psi)
    $p.StandardInput.Close()
    $so = $p.StandardOutput.ReadToEndAsync(); $se = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutMs)) {
      try { $p.Kill() } catch {}
      return @{ Ok = $false; Code = -1; Out = ''; TimedOut = $true; Refused = $false }
    }
    $p.WaitForExit()
    [void]$so.Wait(2000)
    return @{ Ok = ($p.ExitCode -eq 0); Code = $p.ExitCode; Out = ("$($so.Result)" -replace "`r", ''); TimedOut = $false; Refused = $false }
  } catch {
    return @{ Ok = $false; Code = -2; Out = ''; TimedOut = $false; Refused = $false }
  }
}
function Get-PhoneShell([string]$PhoneId, [string[]]$ShellCmd) {
  $r = Invoke-Adb (@('-s', $PhoneId, 'shell') + $ShellCmd)
  if ($r.TimedOut) { $script:TimedOut = $true }
  if ($r.Ok) { $r.Out } else { $null }
}
function Get-Prop([string]$PhoneId, [string]$Key) { "$(Get-PhoneShell $PhoneId @('getprop', $Key))".Trim() }
function Get-Setting([string]$PhoneId, [string]$Ns, [string]$Key) {
  $v = "$(Get-PhoneShell $PhoneId @('settings', 'get', $Ns, $Key))".Trim()
  if ($v -eq 'null') { '' } else { $v }
}

# ---------------------------------------------------------------- report writing helpers
function Enc([string]$s) { [System.Net.WebUtility]::HtmlEncode($s) }
function Pl([int]$n, [string]$one, [string]$many) { if ($n -eq 1) { "$n $one" } else { "$n $many" } }
function Write-Report([string]$ReportName, [string]$Platform, [hashtable]$Detected) {
  $rank = @{ 'Error' = 4; 'Warning' = 3; 'Info' = 2; 'OK' = 1 }
  $all = @($script:Findings)
  $nErr = @($all | Where-Object Status -eq 'Error').Count
  $nWarn = @($all | Where-Object Status -eq 'Warning').Count
  $overall = if ($nErr) { 'Error' } elseif ($nWarn) { 'Warning' } else { 'OK' }
  $overallText = @{ 'Error' = (L 'Problems found' 'Problem hittades'); 'Warning' = (L 'A few things to look at' 'Några saker att titta på'); 'OK' = (L 'No problems found' 'Inget fel hittades') }[$overall]
  $statusLabel = @{ 'OK' = 'OK'; 'Info' = 'Info'; 'Warning' = (L 'Warning' 'Varning'); 'Error' = (L 'Error' 'Fel') }
  $sorted = @($all | Sort-Object @{e = { $rank[$_.Status] }; Descending = $true }, @{e = { $_.Weight }; Descending = $true })
  $relevant = @($sorted | Where-Object { $_.Status -in 'Error', 'Warning' } | Select-Object -First 3)
  $nOk = @($all | Where-Object Status -eq 'OK').Count

  # folder
  $base = $Out
  $writeOk = $false
  if (-not $base) { $base = Join-Path $ToolRoot 'reports' }
  try {
    New-Item -ItemType Directory -Force -Path $base -ErrorAction Stop | Out-Null
    $probe = Join-Path $base '.writetest'
    Set-Content -Path $probe -Value 'x' -ErrorAction Stop; Remove-Item $probe -ErrorAction SilentlyContinue
    $writeOk = $true
  } catch {}
  if (-not $writeOk) {
    if ($Out) { Write-Host (L "Cannot write to the folder '$Out'." "Kan inte skriva till mappen '$Out'.") -ForegroundColor Red; exit 3 }
    $base = Join-Path ([Environment]::GetFolderPath('Desktop')) (L 'Dubar-reports' 'Dubar-rapporter')
    New-Item -ItemType Directory -Force -Path $base | Out-Null
  }
  $dir = Join-Path $base "$($ReportName)_$Stamp"
  New-Item -ItemType Directory -Force -Path $dir | Out-Null

  $sb = New-Object Text.StringBuilder
  function W([string]$s) { [void]$sb.AppendLine($s) }
  $dot = ' &middot; '
  W (L '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' '<!doctype html><html lang="sv"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">')
  W (L "<title>Phone check $(Enc $ReportName) $(Enc $Stamp)</title><style>" "<title>Telefonkontroll $(Enc $ReportName) $(Enc $Stamp)</title><style>")
  W @'
:root{--bg:#f6f7f9;--card:#fff;--fg:#1d2330;--mut:#5d6675;--line:#e3e6eb;--ok:#1f8a4c;--okbg:#e6f4ec;--warn:#a86200;--warnbg:#fff3df;--err:#c62828;--errbg:#fdeaea;--info:#2d5fa8;--infobg:#e8effa}
@media (prefers-color-scheme:dark){:root{--bg:#14171c;--card:#1d2128;--fg:#e8eaee;--mut:#9aa3b2;--line:#2c323b;--ok:#5fd08f;--okbg:#17321f;--warn:#f0b35a;--warnbg:#3a2a10;--err:#ff7b7b;--errbg:#3b1717;--info:#8fb6ff;--infobg:#182640}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.5 Segoe UI,system-ui,sans-serif}
.wrap{max-width:980px;margin:0 auto;padding:24px 16px 60px}h1{font-size:24px;margin:0 0 4px}h2{font-size:18px;margin:28px 0 10px}
.mut{color:var(--mut)}.card{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:16px;margin:10px 0}
.hero{display:flex;gap:16px;align-items:center;flex-wrap:wrap}.big{font-size:20px;font-weight:600}
.pill{display:inline-block;padding:2px 10px;border-radius:99px;font-size:12px;font-weight:600;white-space:nowrap}
.OK{background:var(--okbg);color:var(--ok)}.Warning{background:var(--warnbg);color:var(--warn)}.Error{background:var(--errbg);color:var(--err)}.Info,.Skipped{background:var(--infobg);color:var(--info)}
.card.cause{background:var(--card);color:var(--fg);border-left:4px solid var(--err)}.cause.Warning{border-left-color:var(--warn)}.cause h3{margin:0 0 6px;font-size:16px}
.do{margin-top:8px;padding:8px 10px;background:var(--bg);border-radius:6px;white-space:pre-line}.do b{display:block;font-size:12px;text-transform:uppercase;color:var(--mut)}
details{border-top:1px solid var(--line);padding:8px 0}details:first-child{border-top:0}summary{cursor:pointer;display:flex;gap:10px;align-items:center;list-style:none}
summary::-webkit-details-marker{display:none}summary .t{flex:1}pre{white-space:pre-wrap;word-break:break-word;background:var(--bg);padding:8px;border-radius:6px;font-size:12px;margin:8px 0 0}
table{width:100%;border-collapse:collapse;font-size:13px}td,th{text-align:left;padding:6px 8px;border-bottom:1px solid var(--line);vertical-align:top}
.facts td:first-child{color:var(--mut);width:160px}.counts span{margin-right:8px}
'@
  W '</style></head><body><div class="wrap">'
  W (L "<h1>Phone check: $(Enc $ReportName)</h1>" "<h1>Telefonkontroll: $(Enc $ReportName)</h1>")
  W "<div class='mut'>$(Enc $Now.ToString('yyyy-MM-dd HH:mm'))$($dot)$(Enc $Platform)$($dot)D.U.B.A.R. $ToolVersion</div>"
  W (L "<div class='card hero'><span class='pill $overall' style='font-size:14px;padding:6px 14px'>$(Enc $overallText)</span><div class='counts mut'><span>$(Pl $nErr 'error' 'errors')</span><span>$(Pl $nWarn 'warning' 'warnings')</span><span>$nOk OK</span></div></div>" "<div class='card hero'><span class='pill $overall' style='font-size:14px;padding:6px 14px'>$(Enc $overallText)</span><div class='counts mut'><span>$nErr fel</span><span>$(Pl $nWarn 'varning' 'varningar')</span><span>$nOk OK</span></div></div>")
  W (L '<h2>Most likely cause</h2>' '<h2>Mest trolig orsak</h2>')
  if ($relevant.Count) {
    foreach ($r in $relevant) {
      W "<div class='card cause $($r.Status)'><h3>$(Enc $r.Title) <span class='pill $($r.Status)'>$($statusLabel[$r.Status])</span></h3><div>$(Enc $r.Text)</div>"
      if ($r.Fix) { W (L "<div class='do'><b>What to do</b>$(Enc $r.Fix)</div>" "<div class='do'><b>Gör så här</b>$(Enc $r.Fix)</div>") }
      W '</div>'
    }
  } else {
    W (L "<div class='card'>Nothing was found that needs fixing on this phone.</div>" "<div class='card'>Inget hittades som behöver åtgärdas på den här telefonen.</div>")
  }
  W (L '<h2>All checks</h2>' '<h2>Alla kontroller</h2>')
  W "<div class='card'>"
  foreach ($f in $sorted) {
    W "<details$(if ($f.Status -eq 'Error') { ' open' })><summary><span class='pill $($f.Status)'>$($statusLabel[$f.Status])</span><span class='t'>$(Enc $f.Title)</span></summary><div style='margin-top:6px'>$(Enc $f.Text)</div>"
    if ($f.Fix) { W (L "<div class='do'><b>What to do</b>$(Enc $f.Fix)</div>" "<div class='do'><b>Gör så här</b>$(Enc $f.Fix)</div>") }
    if ($f.Details) { W "<pre>$(Enc $f.Details)</pre>" }
    W '</details>'
  }
  W '</div>'
  if ($script:Facts.Count) {
    W (L '<h2>About this phone</h2><div class="card"><table class="facts">' '<h2>Om telefonen</h2><div class="card"><table class="facts">')
    foreach ($k in $script:Facts.Keys) { W "<tr><td>$(Enc $k)</td><td>$(Enc $script:Facts[$k])</td></tr>" }
    W '</table></div>'
  }
  W (L '<h2>Not checked</h2>' '<h2>Inte kontrollerat</h2>')
  if ($script:NotChecked.Count) {
    W '<div class="card"><table>'
    foreach ($nc in $script:NotChecked) { W "<tr><td>$(Enc $nc.What)</td><td>$(Enc $nc.Text)</td></tr>" }
    W '</table></div>'
  } else {
    W (L '<div class="card">Everything was checked.</div>' '<div class="card">Allt kontrollerades.</div>')
  }
  W (L "<p class='mut'>The tool only read the phone and changed nothing on it. It does not store the serial number, IMEI, phone number, Wi-Fi name, accounts, the name of the phone or a list of apps.$(if ($Anonymize) { ' The phone has a random code instead of a name, and crash lists show counts only.' })</p>" "<p class='mut'>Verktyget har bara läst av telefonen och inte ändrat något i den. Det sparar inte serienummer, IMEI, telefonnummer, Wi-Fi-namn, konton, telefonens namn eller en lista över appar.$(if ($Anonymize) { ' Telefonen har en slumpad kod i stället för ett namn, och kraschlistor visar bara antal.' })</p>")
  W '</div></body></html>'
  $html = Join-Path $dir (L 'report.html' 'rapport.html')
  [IO.File]::WriteAllText($html, $sb.ToString(), (New-Object Text.UTF8Encoding($true)))

  $txt = @((L "Phone check $ReportName $($Now.ToString('yyyy-MM-dd HH:mm'))" "Telefonkontroll $ReportName $($Now.ToString('yyyy-MM-dd HH:mm'))"),
    (L "Result: $overallText ($(Pl $nErr 'error' 'errors'), $(Pl $nWarn 'warning' 'warnings'))" "Resultat: $overallText ($nErr fel, $(Pl $nWarn 'varning' 'varningar'))"), '')
  foreach ($r in $relevant) {
    $txt += "* $($statusLabel[$r.Status]): $($r.Title) - $($r.Text)"
    if ($r.Fix) { $txt += (L "  What to do: $(($r.Fix -replace "`n", ' '))" "  Gör så här: $(($r.Fix -replace "`n", ' '))") }
  }
  $txt += (L "Not checked: $($script:NotChecked.Count)" "Inte kontrollerat: $($script:NotChecked.Count)")
  [IO.File]::WriteAllText((Join-Path $dir (L 'summary.txt' 'sammanfattning.txt')), (($txt -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding($true)))

  $json = [ordered]@{
    tool = 'DUBAR'; version = $ToolVersion; platform = $Platform; language = $Lang; computer = $ReportName; anonymized = [bool]$Anonymize
    symptoms = @('phone'); overall = $overall
    facts = $script:Facts
    most_likely_cause = @($relevant | ForEach-Object { $_.Title })
    findings = @($sorted | ForEach-Object {
        [ordered]@{ status = $_.Status; area = $_.Area; title = $_.Title; id = $_.Id; text = $_.Text; fix = $(if ($_.Fix) { $_.Fix } else { $null }); details = $(if ($_.Details) { $_.Details } else { $null }); tags = @('phone'); weight = $_.Weight; needs_admin = $false }
      })
    detected = [ordered]@{ identity = 'unknown'; management = "$($Detected.management)"; management_server = ''; device = 'phone'; cloud = @() }
    ladders = @()
    not_checked = @($script:NotChecked | ForEach-Object { [ordered]@{ what = $_.What; reason = $_.Reason; text = $_.Text } })
  }
  [IO.File]::WriteAllText((Join-Path $dir 'results.json'), ($json | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding($false)))

  Write-Host ''
  Write-Host (L "  Done: $overallText ($(Pl $nErr 'error' 'errors'), $(Pl $nWarn 'warning' 'warnings'))" "  Klart: $overallText ($nErr fel, $(Pl $nWarn 'varning' 'varningar'))") -ForegroundColor $(if ($overall -eq 'Error') { 'Red' } elseif ($overall -eq 'Warning') { 'Yellow' } else { 'Green' })
  Write-Host (L "  Report: $html" "  Rapport: $html")
  if (-not $NoOpen) { try { Start-Process $html } catch {} }
  $overall
}

# ---------------------------------------------------------------- find adb
Write-Host ''
Write-Host (L '  D.U.B.A.R. Phone check (Android). Nothing is changed on the phone.' '  D.U.B.A.R. Telefonkontroll (Android). Inget ändras i telefonen.') -ForegroundColor Cyan
$stickAdb = Join-Path (Join-Path (Join-Path $ToolRoot 'tools') 'adb') 'adb.exe'
$cands = @()
if ($Adb) { $cands += $Adb }
$onPath = Get-Command adb -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if ($onPath) { $cands += $onPath.Source }
$cands += $stickAdb
foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { $script:AdbPath = (Resolve-Path -LiteralPath $c).Path; break } }

function Exit-NoPhone([string]$Name) {
  [void](Write-Report $Name 'android' @{ management = 'none' })
  exit 4
}
$iosText = L "An iPhone cannot be checked from Windows." 'En iPhone går inte att kontrollera från Windows.'
$iosFix = L 'Connect the iPhone to D.A.G.A.G., or run D.U.B.A.R. on a Mac or Linux computer.' 'Koppla in iPhonen i D.A.G.A.G., eller kör D.U.B.A.R. på en Mac- eller Linux-dator.'
if (-not $script:AdbPath) {
  Write-Host (L '  adb (Google platform-tools) was not found.' '  adb (Googles platform-tools) hittades inte.') -ForegroundColor Yellow
  Add-PFinding -Id 'PHONE_NONE' -Status Info -Weight 3 -Title (L 'adb is missing' 'adb saknas') `
    -Text (L "D.U.B.A.R. needs Google's free program adb to talk to an Android phone. It is not included with D.U.B.A.R." 'D.U.B.A.R. behöver Googles gratisprogram adb för att prata med en Android-telefon. Det följer inte med D.U.B.A.R.') `
    -Fix (L "1. Download 'SDK Platform-Tools for Windows' from https://developer.android.com/tools/releases/platform-tools`n2. Unzip the file.`n3. Copy adb.exe, AdbWinApi.dll and AdbWinUsbApi.dll into the folder tools\adb\ on the D.U.B.A.R. USB stick.`n4. Run the phone check again." "1. Ladda ner 'SDK Platform-Tools for Windows' från https://developer.android.com/tools/releases/platform-tools`n2. Packa upp filen.`n3. Kopiera adb.exe, AdbWinApi.dll och AdbWinUsbApi.dll till mappen tools\adb\ på D.U.B.A.R.-USB-minnet.`n4. Kör telefonkontrollen igen.")
  Add-PFinding -Id 'PHONE_IOS_HINT' -Status Info -Weight 2 -Title 'iPhone' -Text $iosText -Fix $iosFix
  Add-NotChecked (L 'Phone' 'Telefon') 'missing_command' (L 'adb was not found, so no phone was checked.' 'adb hittades inte, så ingen telefon kontrollerades.')
  Exit-NoPhone 'phone-none'
}

# ---------------------------------------------------------------- find the phone
$dev = Invoke-Adb @('devices', '-l') 30000
if ($dev.Refused) { Write-Host 'Internal error: adb call refused.' -ForegroundColor Red; exit 3 }
$phones = @()
foreach ($line in ($dev.Out -split "`n")) {
  $t = $line.Trim()
  if (-not $t -or $t.StartsWith('*') -or $t -like 'List of devices*') { continue }
  if ($t -match '^(\S+)\s+(\S+)') { $phones += [pscustomobject]@{ Serial = $Matches[1]; State = $Matches[2] } }
}
$usable = @($phones | Where-Object { $_.State -ceq 'device' })
$serial = ''
if ($usable.Count) {
  $serial = $usable[0].Serial
  $gs = Invoke-Adb @('-s', $serial, 'get-state')
  if (-not $gs.Ok -or $gs.Out.Trim() -ne 'device') { $serial = '' }
}
if (-not $serial) {
  $unauth = @($phones | Where-Object { $_.State -ceq 'unauthorized' })
  $offline = @($phones | Where-Object { $_.State -ceq 'offline' })
  if ($unauth.Count) {
    Write-Host (L '  A phone is connected but has not allowed this computer yet.' '  En telefon är ansluten men har inte godkänt datorn än.') -ForegroundColor Yellow
    Add-PFinding -Id 'PHONE_NONE' -Status Info -Weight 3 -Title (L 'The phone has not allowed this computer' 'Telefonen har inte godkänt datorn') `
      -Text (L "A phone is connected, but it says 'unauthorized': it is waiting for you to accept this computer." "En telefon är ansluten, men den säger 'unauthorized': den väntar på att du ska godkänna den här datorn.") `
      -Fix (L "Unlock the phone and look at its screen. When it asks 'Allow USB debugging?', tick 'Always allow from this computer' and tap Allow (the RSA question).`nIf no question appears: unplug the cable, go to Settings > System > Developer options > Revoke USB debugging authorizations, connect the cable again and tap Allow.`nThen run the phone check again." "Lås upp telefonen och titta på skärmen. När den frågar 'Tillåta USB-felsökning?', bocka i 'Tillåt alltid från den här datorn' och tryck Tillåt (RSA-frågan).`nOm ingen fråga kommer: dra ut kabeln, gå till Inställningar > System > Utvecklaralternativ > Återkalla behörigheter för USB-felsökning, sätt i kabeln igen och tryck Tillåt.`nKör sedan telefonkontrollen igen.")
  } elseif ($phones.Count) {
    Write-Host (L '  A phone is connected but not ready.' '  En telefon är ansluten men inte redo.') -ForegroundColor Yellow
    Add-PFinding -Id 'PHONE_NONE' -Status Info -Weight 3 -Title (L 'The phone is not ready' 'Telefonen är inte redo') `
      -Text (L "A phone is connected, but it answers '$($phones[0].State)' instead of 'device'." "En telefon är ansluten, men den svarar '$($phones[0].State)' i stället för 'device'.") `
      -Fix (L "Unplug the cable, unlock the phone and connect it again. If it still does not work, restart the phone and try another cable or USB port." 'Dra ut kabeln, lås upp telefonen och sätt i den igen. Om det fortfarande inte går: starta om telefonen och prova en annan kabel eller USB-port.')
  } else {
    Write-Host (L '  No phone found.' '  Ingen telefon hittades.') -ForegroundColor Yellow
    Add-PFinding -Id 'PHONE_NONE' -Status Info -Weight 3 -Title (L 'No phone found' 'Ingen telefon hittades') `
      -Text (L 'D.U.B.A.R. could not find an Android phone connected by USB.' 'D.U.B.A.R. hittade ingen Android-telefon ansluten med USB.') `
      -Fix (L "1. Unlock the phone and connect it with a data cable (some cables only charge).`n2. On the phone: Settings > About phone, tap 'Build number' 7 times to turn on developer options.`n3. Settings > System > Developer options: turn on USB debugging.`n4. When the phone asks 'Allow USB debugging?', tick 'Always allow from this computer' and tap Allow.`n5. Run the phone check again.`nGrapheneOS: unlock the phone first. With the USB-C setting 'Charging-only when locked', nothing is shared until the phone is unlocked.`nWork phone: the developer options may be blocked. Ask IT." "1. Lås upp telefonen och koppla in den med en datakabel (vissa kablar laddar bara).`n2. På telefonen: Inställningar > Om telefonen, tryck 7 gånger på 'Build-nummer' för att slå på utvecklaralternativen.`n3. Inställningar > System > Utvecklaralternativ: slå på USB-felsökning.`n4. När telefonen frågar 'Tillåta USB-felsökning?', bocka i 'Tillåt alltid från den här datorn' och tryck Tillåt.`n5. Kör telefonkontrollen igen.`nGrapheneOS: lås upp telefonen först. Med USB-C-inställningen 'Endast laddning när låst' delas inget förrän telefonen är upplåst.`nJobbtelefon: utvecklaralternativen kan vara spärrade. Fråga IT.")
  }
  Add-PFinding -Id 'PHONE_IOS_HINT' -Status Info -Weight 2 -Title 'iPhone' -Text $iosText -Fix $iosFix
  Add-NotChecked (L 'Phone' 'Telefon') 'other' (L 'No phone that could be read was found.' 'Ingen telefon som gick att läsa hittades.')
  Exit-NoPhone 'phone-none'
}
if ($phones.Count -gt 1) {
  Add-PFinding -Id 'PHONE_MORE_DEVICES' -Status Info -Weight 2 -Title (L 'More phones connected' 'Fler telefoner anslutna') `
    -Text (L "$($phones.Count - 1) more device(s) are connected. Only the first phone was checked." "$($phones.Count - 1) enhet(er) till är anslutna. Bara den första telefonen kontrollerades.") `
    -Fix (L 'Unplug the other phones to check them one at a time.' 'Dra ut de andra telefonerna för att kontrollera dem en i taget.')
}

# ---------------------------------------------------------------- the checks (all read-only)
Write-Host (L '  Phone found. Checking...' '  Telefon hittad. Kontrollerar...') -ForegroundColor Cyan
$model = Get-Prop $serial 'ro.product.model'
$maker = Get-Prop $serial 'ro.product.manufacturer'
$brand = Get-Prop $serial 'ro.product.brand'
$release = Get-Prop $serial 'ro.build.version.release'
$buildId = Get-Prop $serial 'ro.build.display.id'
$fingerprint = Get-Prop $serial 'ro.build.fingerprint'
$isGos = [bool](("$fingerprint $brand $buildId") -match '(?i)grapheneos')
$flavor = if ($isGos) { 'GrapheneOS' } else { 'Android' }

if ($Anonymize) {
  $salt = New-Object byte[] 16; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($salt)
  $h = [Security.Cryptography.SHA256]::Create().ComputeHash([byte[]]($salt + [Text.Encoding]::UTF8.GetBytes($serial)))
  $phoneName = 'phone-' + (($h[0..2] | ForEach-Object { $_.ToString('x2') }) -join '')
} else {
  $mn = ($model -replace '[^A-Za-z0-9,._-]', '_').Trim('_')
  $phoneName = 'phone-' + $(if ($mn) { $mn } else { 'Android' })
}
$mgmt = 'none'

$script:Facts['platform'] = 'android'
$script:Facts['model'] = $(if ($model) { $model } else { '?' })
$script:Facts['maker'] = $(if ($maker) { $maker } else { '?' })
$script:Facts['android_version'] = $(if ($release) { $release } else { '?' })
$script:Facts['build'] = $(if ($buildId) { $buildId } else { '?' })
$script:Facts['os_flavor'] = $flavor
$titleInfo = L 'Phone and Android version' 'Telefon och Androidversion'
Add-PFinding -Id 'PHONE_OS_INFO' -Status Info -Weight 1 -Title $titleInfo `
  -Text (L "$maker $model, $(if ($isGos) { 'GrapheneOS, ' })Android $release. Build: $buildId." "$maker $model, $(if ($isGos) { 'GrapheneOS, ' })Android $release. Bygge: $buildId.")

# Security patch
$patch = Get-Prop $serial 'ro.build.version.security_patch'
$pd = [datetime]::MinValue
$fixPatch = L 'Open Settings > System > System update and install what is offered. If nothing is offered, the phone may no longer get updates.' 'Öppna Inställningar > System > Systemuppdatering och installera det som erbjuds. Om inget erbjuds får telefonen kanske inga fler uppdateringar.'
if ($patch -and [datetime]::TryParseExact($patch, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$pd)) {
  $age = [int]($Now.Date - $pd.Date).TotalDays
  $script:Facts['security_patch'] = $patch
  $script:Facts['patch_age_days'] = "$age"
  if ($age -gt 180) { $ps = 'Error'; $pw = 8 } elseif ($age -gt 90) { $ps = 'Warning'; $pw = 6 } else { $ps = 'OK'; $pw = 1 }
  if ($ps -eq 'OK') {
    Add-PFinding -Id 'PHONE_PATCH_OLD' -Status OK -Weight 1 -Title (L 'Security updates' 'Säkerhetsuppdateringar') -Text (L "The latest security update is from $patch ($age days ago)." "Senaste säkerhetsuppdateringen är från $patch (för $age dagar sedan).")
  } else {
    Add-PFinding -Id 'PHONE_PATCH_OLD' -Status $ps -Weight $pw -Title (L 'Old security update' 'Gammal säkerhetsuppdatering') `
      -Text (L "The phone's latest security update is $age days old (from $patch). Old updates leave known security holes open." "Telefonens senaste säkerhetsuppdatering är $age dagar gammal (från $patch). Gamla uppdateringar lämnar kända säkerhetshål öppna.") -Fix $fixPatch
  }
} else {
  Add-NotChecked (L 'Security update' 'Säkerhetsuppdatering') 'missing_command' (L 'The phone did not report the date of its security update.' 'Telefonen angav inte datum för säkerhetsuppdateringen.')
}

# Battery
$bat = Get-PhoneShell $serial @('dumpsys', 'battery')
if ($bat -and $bat -match '(?im)^\s*health:\s*(\d+)') {
  $health = [int]$Matches[1]
  $level = ''; $temp = $null; $pct = $null
  if ($bat -match '(?im)^\s*level:\s*(\d+)') { $level = $Matches[1] }
  if ($bat -match '(?im)^\s*temperature:\s*(-?\d+)') { $temp = [double]$Matches[1] / 10 }
  if ($bat -match '(?im)^\s*battery health(?: percentage)?\s*:\s*(\d{1,3})\s*%?\s*$') {
    $pctVal = [int]$Matches[1]
    if ($bat -match '(?im)^\s*battery health percentage\s*:' -or $bat -match '(?im)^\s*battery health\s*:\s*\d{1,3}\s*%') { $pct = $pctVal }
  }
  $healthNames = @{ 1 = (L 'unknown' 'okänt'); 3 = (L 'overheated' 'överhettat'); 4 = (L 'dead' 'dött'); 5 = (L 'over voltage' 'överspänning'); 6 = (L 'unspecified failure' 'ospecificerat fel'); 7 = (L 'too cold' 'för kallt') }
  $reasons = @()
  if ($health -ge 3 -and $health -le 7) { $reasons += (L "the phone reports the battery as $(if ($healthNames.ContainsKey($health)) { $healthNames[$health] } else { "state $health" })" "telefonen rapporterar batteriet som $(if ($healthNames.ContainsKey($health)) { $healthNames[$health] } else { "tillstånd $health" })") }
  if ($null -ne $pct -and $pct -lt 80) { $reasons += (L "its capacity is about $pct % of new" "kapaciteten är ungefär $pct % av ny") }
  $det = "health=$health$(if ($level) { " level=$level%" })$(if ($null -ne $temp) { " temperature=$temp C" })$(if ($null -ne $pct) { " capacity=$pct%" })"
  if ($level) { $script:Facts['battery_level'] = $level }
  if ($null -ne $pct) { $script:Facts['battery_health_percent'] = "$pct" }
  $script:Facts['battery_health'] = $(if ($health -eq 2) { 'Good' } else { "$health" })
  if ($reasons.Count) {
    Add-PFinding -Id 'PHONE_BATTERY_HEALTH' -Status Warning -Weight 6 -Title (L 'Battery health' 'Batteriets hälsa') -Details $det `
      -Text (L "The battery may be worn: $($reasons -join '; ')." "Batteriet kan vara slitet: $($reasons -join '; ').") `
      -Fix (L 'Let the phone rest and cool down. If the problem stays, have the battery checked or replaced by the maker or a repair shop. Stop using the charger if the battery is swollen or very hot.' 'Låt telefonen vila och svalna. Om problemet finns kvar: låt tillverkaren eller en verkstad kontrollera eller byta batteriet. Sluta använda laddaren om batteriet är svullet eller mycket varmt.')
  } elseif ($health -eq 2) {
    Add-PFinding -Id 'PHONE_BATTERY_HEALTH' -Status OK -Weight 1 -Title (L 'Battery health' 'Batteriets hälsa') -Details $det -Text (L 'The battery reports good health.' 'Batteriet rapporterar bra hälsa.')
  } else {
    Add-NotChecked (L 'Battery health' 'Batterihälsa') 'other' (L 'The phone did not say if the battery is healthy.' 'Telefonen sa inte om batteriet är friskt.')
  }
  if ($null -ne $temp) {
    $script:Facts['battery_temp_c'] = $temp.ToString('0.0', [Globalization.CultureInfo]::InvariantCulture)
    if ($temp -gt 50) {
      Add-PFinding -Id 'PHONE_BATTERY_HOT' -Status Error -Weight 8 -Title (L 'Battery is very hot' 'Batteriet är mycket varmt') -Text (L "The battery is $temp C. Normal is below 40 C." "Batteriet är $temp C. Normalt är under 40 C.") `
        -Fix (L 'Unplug the charger, turn the phone off and let it cool down away from sun and heat. If it gets this hot often, have it checked.' 'Dra ur laddaren, stäng av telefonen och låt den svalna långt från sol och värme. Om den ofta blir så här varm: låt kontrollera den.')
    } elseif ($temp -gt 45) {
      Add-PFinding -Id 'PHONE_BATTERY_HOT' -Status Warning -Weight 6 -Title (L 'Battery is hot' 'Batteriet är varmt') -Text (L "The battery is $temp C. Normal is below 40 C." "Batteriet är $temp C. Normalt är under 40 C.") `
        -Fix (L 'Take the phone out of its case, away from sun and the charger for a while, and close heavy apps. If it often gets this hot, have it checked.' 'Ta ur telefonen ur skalet, bort från sol och laddare en stund och stäng tunga appar. Om den ofta blir så här varm: låt kontrollera den.')
    } else {
      Add-PFinding -Id 'PHONE_BATTERY_HOT' -Status OK -Weight 1 -Title (L 'Battery temperature' 'Batteritemperatur') -Text (L "The battery is $temp C, which is fine." "Batteriet är $temp C, vilket är bra.")
    }
  }
} else {
  Add-NotChecked (L 'Battery health' 'Batterihälsa') 'missing_command' (L 'The phone did not report battery information.' 'Telefonen lämnade ingen batteriinformation.')
}

# Storage (/data)
$df = Get-PhoneShell $serial @('df', '/data')
$dfOk = $false
if ($df) {
  $row = @(($df -split "`n") | Where-Object { $_ -match '^\S+\s+\d+\s+\d+\s+\d+' }) | Select-Object -Last 1
  if ($row) {
    $tok = @($row -split '\s+' | Where-Object { $_ })
    $size = [double]$tok[1]; $avail = [double]$tok[3]
    if ($size -gt 0) {
      $dfOk = $true
      $freePct = [math]::Round($avail * 100 / $size, 1)
      $freeGb = [math]::Round($avail / 1048576, 1); $totGb = [math]::Round($size / 1048576, 1)
      $script:Facts['storage_free_percent'] = $freePct.ToString('0.0', [Globalization.CultureInfo]::InvariantCulture)
      $stTxt = L "Only $freePct % of the storage is free ($freeGb GB of $totGb GB)." "Bara $freePct % av lagringsutrymmet är ledigt ($freeGb GB av $totGb GB)."
      $stFix = L 'Free up space: delete old videos and downloads, move photos to the cloud or the computer, and uninstall apps you do not use (Settings > Storage).' 'Frigör utrymme: ta bort gamla videor och nedladdningar, flytta bilder till molnet eller datorn och avinstallera appar du inte använder (Inställningar > Lagring).'
      if ($freePct -lt 5) { Add-PFinding -Id 'PHONE_STORAGE_LOW' -Status Error -Weight 8 -Title (L 'Storage almost full' 'Lagringen nästan full') -Text $stTxt -Fix $stFix }
      elseif ($freePct -lt 10) { Add-PFinding -Id 'PHONE_STORAGE_LOW' -Status Warning -Weight 6 -Title (L 'Storage getting full' 'Lagringen börjar bli full') -Text $stTxt -Fix $stFix }
      else { Add-PFinding -Id 'PHONE_STORAGE_LOW' -Status OK -Weight 1 -Title (L 'Storage' 'Lagring') -Text (L "$freePct % of the storage is free ($freeGb GB of $totGb GB)." "$freePct % av lagringsutrymmet är ledigt ($freeGb GB av $totGb GB).") }
    }
  }
}
if (-not $dfOk) { Add-NotChecked (L 'Storage' 'Lagring') 'missing_command' (L 'The phone did not report free storage.' 'Telefonen angav inte ledigt lagringsutrymme.') }

# Settings: airplane mode, mobile data, automatic time
$air = Get-Setting $serial 'global' 'airplane_mode_on'
if ($air -eq '1') {
  Add-PFinding -Id 'PHONE_AIRPLANE_ON' -Status Warning -Weight 6 -Title (L 'Airplane mode is on' 'Flygplansläge är på') -Text (L 'Airplane mode is on, so calls, mobile data and Wi-Fi are switched off.' 'Flygplansläge är på, så samtal, mobildata och Wi-Fi är avstängda.') `
    -Fix (L 'Swipe down from the top of the screen and tap the airplane icon, or go to Settings > Network & internet > Airplane mode.' 'Svep ned från toppen av skärmen och tryck på flygplansikonen, eller gå till Inställningar > Nätverk och internet > Flygplansläge.')
} elseif ($air -eq '0') {
  Add-PFinding -Id 'PHONE_AIRPLANE_ON' -Status OK -Weight 1 -Title (L 'Airplane mode' 'Flygplansläge') -Text (L 'Airplane mode is off.' 'Flygplansläge är av.')
} else { Add-NotChecked (L 'Airplane mode' 'Flygplansläge') 'missing_command' (L 'The phone did not answer.' 'Telefonen svarade inte.') }

$wifi = Get-PhoneShell $serial @('dumpsys', 'wifi')
$wifiState = ''
if ($wifi -and $wifi -match 'Wi-Fi is (enabled|disabled)') { $wifiState = $Matches[1] }   # only this word is kept; the network name is never read out
$wifi = $null
if ($wifiState -eq 'disabled') {
  Add-PFinding -Id 'PHONE_WIFI_OFF' -Status Info -Weight 3 -Title (L 'Wi-Fi is off' 'Wi-Fi är av') -Text (L 'Wi-Fi is turned off on the phone.' 'Wi-Fi är avstängt på telefonen.') `
    -Fix (L 'Settings > Network & internet > Internet, then turn on Wi-Fi.' 'Inställningar > Nätverk och internet > Internet, slå sedan på Wi-Fi.')
} elseif ($wifiState -eq 'enabled') {
  Add-PFinding -Id 'PHONE_WIFI_OFF' -Status OK -Weight 1 -Title 'Wi-Fi' -Text (L 'Wi-Fi is on.' 'Wi-Fi är på.')
} else { Add-NotChecked 'Wi-Fi' 'missing_command' (L 'The phone did not report the Wi-Fi state.' 'Telefonen angav inte Wi-Fi-läget.') }

$md = Get-Setting $serial 'global' 'mobile_data'
if ($md -eq '0') {
  Add-PFinding -Id 'PHONE_MOBILE_DATA_OFF' -Status Info -Weight 3 -Title (L 'Mobile data is off' 'Mobildata är av') -Text (L 'Mobile data is turned off, so the phone only has internet on Wi-Fi.' 'Mobildata är avstängt, så telefonen har bara internet via Wi-Fi.') `
    -Fix (L 'Settings > Network & internet > SIMs, then turn on Mobile data.' 'Inställningar > Nätverk och internet > SIM-kort, slå sedan på Mobildata.')
} elseif ($md -eq '1') {
  Add-PFinding -Id 'PHONE_MOBILE_DATA_OFF' -Status OK -Weight 1 -Title (L 'Mobile data' 'Mobildata') -Text (L 'Mobile data is on.' 'Mobildata är på.')
} else { Add-NotChecked (L 'Mobile data' 'Mobildata') 'missing_command' (L 'The phone did not report the mobile data setting.' 'Telefonen angav inte inställningen för mobildata.') }

$fixTime = L "Settings > System > Date & time, then turn on 'Set time automatically'." "Inställningar > System > Datum och tid, slå sedan på 'Ställ in tid automatiskt'."
$at = Get-Setting $serial 'global' 'auto_time'
if ($at -eq '0') {
  Add-PFinding -Id 'PHONE_AUTO_TIME_OFF' -Status Warning -Weight 6 -Title (L 'Automatic time is off' 'Automatisk tid är av') -Text (L 'Automatic date and time is off. A wrong clock breaks sign-in, MFA codes and secure websites.' 'Automatisk tid och datum är av. En felaktig klocka förstör inloggning, MFA-koder och säkra webbplatser.') -Fix $fixTime
} elseif ($at -eq '1') {
  Add-PFinding -Id 'PHONE_AUTO_TIME_OFF' -Status OK -Weight 1 -Title (L 'Automatic time' 'Automatisk tid') -Text (L 'The phone sets its clock automatically.' 'Telefonen ställer klockan automatiskt.')
} else { Add-NotChecked (L 'Automatic time' 'Automatisk tid') 'missing_command' (L 'The phone did not report the time setting.' 'Telefonen angav inte tidsinställningen.') }

# Clock against this computer
$epoch = [datetime]::new(1970, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)
$t0 = ([datetime]::UtcNow - $epoch).TotalSeconds
$ds = $null
if (-not $HostTimeUnknown) { $ds = Get-PhoneShell $serial @('date', '+%s') }
$t1 = ([datetime]::UtcNow - $epoch).TotalSeconds
if ($HostTimeUnknown) {
  Add-NotChecked (L 'Phone clock' 'Telefonens klocka') 'other' (L "This computer's clock is not trusted (no network time), so the phone clock was not compared with it." 'Den här datorns klocka är inte betrodd (ingen nätverkstid), så telefonens klocka jämfördes inte med den.')
} elseif ("$ds".Trim() -match '^\d{9,11}$') {
  $diff = [math]::Round([double]"$($ds.Trim())" - ($t0 + $t1) / 2)
  if ([math]::Abs($diff) -gt 300) {
    $mins = [math]::Round([math]::Abs($diff) / 60)
    Add-PFinding -Id 'PHONE_CLOCK_OFF' -Status Warning -Weight 6 -Title (L 'The phone clock is wrong' 'Telefonens klocka går fel') `
      -Text (L "The phone's clock is about $mins minutes $(if ($diff -gt 0) { 'ahead of' } else { 'behind' }) this computer's clock. A wrong clock breaks sign-in and MFA codes." "Telefonens klocka går ungefär $mins minuter $(if ($diff -gt 0) { 'före' } else { 'efter' }) datorns klocka. En felaktig klocka förstör inloggning och MFA-koder.") -Fix $fixTime
  } else {
    Add-PFinding -Id 'PHONE_CLOCK_OFF' -Status OK -Weight 1 -Title (L 'Phone clock' 'Telefonens klocka') -Text (L 'The phone clock matches this computer.' 'Telefonens klocka stämmer med datorn.')
  }
} else { Add-NotChecked (L 'Phone clock' 'Telefonens klocka') 'missing_command' (L 'The phone did not report its time.' 'Telefonen angav inte tiden.') }

# Crashes (crash buffer, read only)
$lc = Get-PhoneShell $serial @('logcat', '-b', 'crash', '-d', '-t', '500')
if ($null -ne $lc) {
  $pkgs = @{}; $nCrash = 0; $pending = $false
  foreach ($ln in ($lc -split "`n")) {
    if ($ln -match 'FATAL EXCEPTION') { $nCrash++; $pending = $true; continue }
    if ($pending -and $ln -match 'Process:\s*([A-Za-z0-9._]+)') { $pkgs[$Matches[1]] = 1 + [int]$pkgs[$Matches[1]]; $pending = $false; continue }
    if ($ln -match '>>>\s*([A-Za-z0-9._/:-]+)\s*<<<') { $nCrash++; $pkgs[$Matches[1]] = 1 + [int]$pkgs[$Matches[1]] }
  }
  if ($nCrash -gt 5) {
    $top = @($pkgs.GetEnumerator() | Sort-Object @{e = { $_.Value }; Descending = $true }, Name | Select-Object -First 3 | ForEach-Object { "$($_.Name) ($($_.Value))" })
    $topTxt = ''
    if (-not $Anonymize -and $top.Count) { $topTxt = (L ' Most often: ' ' Oftast: ') + ($top -join ', ') + '.' }
    Add-PFinding -Id 'PHONE_CRASHES' -Status Warning -Weight 5 -Title (L 'Apps keep crashing' 'Appar kraschar ofta') `
      -Text (L "$nCrash app crashes are in the phone's crash log.$topTxt" "$nCrash appkrascher finns i telefonens kraschlogg.$topTxt") `
      -Fix (L 'Update the apps (Play Store > profile picture > Manage apps) and the phone, then restart the phone. If one app keeps crashing, clear its cache or reinstall it.' 'Uppdatera apparna (Play Butik > profilbilden > Hantera appar) och telefonen, starta sedan om telefonen. Om en app fortsätter krascha: töm dess cache eller installera om den.')
  } else {
    Add-PFinding -Id 'PHONE_CRASHES' -Status OK -Weight 1 -Title (L 'App crashes' 'Appkrascher') -Text (L "$nCrash app crash(es) in the crash log, which is normal." "$nCrash appkrasch(er) i kraschloggen, vilket är normalt.")
  }
} else { Add-NotChecked (L 'App crashes' 'Appkrascher') 'missing_command' (L 'The phone did not return its crash log.' 'Telefonen lämnade ingen kraschlogg.') }

# Uptime
$up = Get-PhoneShell $serial @('uptime')
if ($up -and $up -match '\bup\s+(?:(\d+)\s+weeks?,?\s*)?(?:(\d+)\s+days?,?\s*)?') {
  $days = 7 * [int]$Matches[1] + [int]$Matches[2]
  $script:Facts['uptime_days'] = "$days"
  if ($days -gt 14) {
    Add-PFinding -Id 'PHONE_UPTIME_LONG' -Status Info -Weight 3 -Title (L 'Not restarted for a long time' 'Inte startad om på länge') -Text (L "The phone has been on for $days days without a restart." "Telefonen har varit på i $days dagar utan omstart.") `
      -Fix (L 'Restart the phone now and then, for example once a week. It clears many small problems.' 'Starta om telefonen då och då, till exempel en gång i veckan. Det rensar bort många småfel.')
  } else {
    Add-PFinding -Id 'PHONE_UPTIME_LONG' -Status OK -Weight 1 -Title (L 'Restarts' 'Omstarter') -Text (L "The phone was restarted $days days ago or less." "Telefonen startades om för $days dagar sedan eller mindre.")
  }
} else { Add-NotChecked (L 'Time since restart' 'Tid sedan omstart') 'missing_command' (L 'The phone did not report its uptime.' 'Telefonen angav inte drifttid.') }

# USB debugging: it is on, or the tool could not have read the phone
if ($isGos) {
  Add-PFinding -Id 'PHONE_USB_DEBUG_ON' -Status Warning -Weight 5 -Title (L 'USB debugging is on' 'USB-felsökning är på') `
    -Text (L 'USB debugging is on. On GrapheneOS this weakens the protection: a connected computer can read and change a lot on the phone while it is unlocked.' 'USB-felsökning är på. På GrapheneOS försvagar det skyddet: en ansluten dator kan läsa och ändra mycket på telefonen medan den är upplåst.') `
    -Fix (L 'Turn it off when you are done: Settings > System > Developer options > USB debugging.' 'Stäng av den när du är klar: Inställningar > System > Utvecklaralternativ > USB-felsökning.')
} else {
  Add-PFinding -Id 'PHONE_USB_DEBUG_ON' -Status Info -Weight 2 -Title (L 'USB debugging is on' 'USB-felsökning är på') `
    -Text (L 'USB debugging is on, which was needed for this check.' 'USB-felsökning är på, vilket behövdes för den här kontrollen.') `
    -Fix (L 'Turn it off when you are done: Settings > System > Developer options > USB debugging.' 'Stäng av den när du är klar: Inställningar > System > Utvecklaralternativ > USB-felsökning.')
}
if ($script:TimedOut) { Add-NotChecked (L 'Some checks' 'Vissa kontroller') 'timeout' (L 'The phone answered too slowly for some checks.' 'Telefonen svarade för långsamt på vissa kontroller.') }

$overall = Write-Report $phoneName 'android' @{ management = $mgmt }
exit $(switch ($overall) { 'Error' { 2 } 'Warning' { 1 } default { 0 } })
