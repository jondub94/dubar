<#
  DUBAR (Diagnostic Utility Before Admin Resolution) - Windows
  Reads the state of the computer and writes a plain-language report on why something isn't working.
  READ-ONLY: the script does not change any settings, services, drivers or files on the computer.
  The only thing it writes is the report (next to the tool, otherwise on the desktop).
  Works in Windows PowerShell 5.1 (Windows 10/11). Contains Swedish text: the file MUST stay saved as UTF-8 with BOM.
#>
param(
  # One or more of: audio display keys network printer office slow signin bluetooth camera all  (several: "audio,network")
  [string]$Symptom = '',
  # When the problem started (yyyy-MM-dd). Events around that day are highlighted.
  [string]$StartDate = '',
  # Report language. Default: the Windows display language (Swedish -> sv), otherwise English.
  [ValidateSet('', 'en', 'sv')][string]$Lang = '',
  [switch]$NoOpen,
  # Replace computer name, user names, serial number, e-mail, Wi-Fi names, IDs, IP and MAC addresses in the report
  [switch]$Anonymize,
  # The computer is cabled straight to a D.A.G.A.G. box: a 169.254 address and no DHCP, gateway, DNS or internet are expected
  [switch]$DirectCable,
  [switch]$Help
)

$ErrorActionPreference = 'SilentlyContinue'
$RunClock = [Diagnostics.Stopwatch]::StartNew()   # run time, and the time per check (results.json "timings")
# Windows updates from December 2025 (KB5074596) make Invoke-WebRequest in Windows PowerShell 5.1 ask a security question unless
# -UseBasicParsing is given; the tool must never stop and wait for an answer, so it is the default for every call.
$PSDefaultParameterValues['Invoke-WebRequest:UseBasicParsing'] = $true
$ProgressPreference    = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$ToolVersion = '1.8.0'
# Release date of this version: a copy that is more than a year old says so in the report (the world around it has moved on)
$ToolDate = '2026-12-07'
# Known MDM server host names (one row = one substring and one vendor). Anything else shows as 'other' with its address.
$MdmVendors = [ordered]@{ 'manage.microsoft.com' = 'intune'; 'jamfcloud.com' = 'jamf'; 'kandji.io' = 'kandji'; 'awmdm.com' = 'workspace_one'; 'mosyle.com' = 'mosyle' }
if (-not $Lang) { $Lang = if ((Get-UICulture).TwoLetterISOLanguageName -eq 'sv') { 'sv' } else { 'en' } }
$script:Sv = ($Lang -eq 'sv')
# Every user-facing string is written as (L 'English' 'Swedish'), so a check is changed in one place.
function L([string]$En, [string]$Sv) { if ($script:Sv) { $Sv } else { $En } }

if ($Help) {
  Write-Host @'
Usage: Dubar.ps1 [-Symptom audio,network] [-StartDate yyyy-MM-dd] [-Lang en|sv] [-NoOpen] [-Anonymize] [-DirectCable]

  -Symptom    one or more of: audio display keys network printer office slow signin bluetooth camera all
              Without a symptom you get a menu.
  -StartDate  when the problem started; events around that day are highlighted.
  -Lang       report language (default: the Windows display language, otherwise English).
  -NoOpen     don't open the report in a browser.
  -Anonymize  replace computer name, user names, serial number, e-mail, Wi-Fi names, IDs, IP and MAC
              addresses in the report with codes (the same value always gets the same code).
  -DirectCable  the computer is cabled straight to a D.A.G.A.G. box: a 169.254 address and no DHCP, gateway, DNS or
              internet are expected, so the network ladder reports those as Info, not as a problem.

Exit code: 0 = no problems, 1 = warnings, 2 = errors found, 3 = bad arguments.
'@
  exit 0
}

$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$Computer = $env:COMPUTERNAME
$RunAsUser = [Security.Principal.WindowsIdentity]::GetCurrent().Name
# The person at the screen. UserName is empty over Remote Desktop, then the owner of explorer.exe is used.
$ConsoleUser = "$((Get-CimInstance Win32_ComputerSystem).UserName)"
if (-not $ConsoleUser) {
  $ex = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" | Select-Object -First 1
  if ($ex) { $o = Invoke-CimMethod -InputObject $ex -MethodName GetOwner; if ($o.User) { $ConsoleUser = "$($o.Domain)\$($o.User)" } }
}
$OtherUser = [bool]($ConsoleUser -and $RunAsUser -and ($ConsoleUser -ne $RunAsUser))
$Now = Get-Date
$Stamp = $Now.ToString('yyyy-MM-dd_HHmm')

# ---------------------------------------------------------------- symptom menu
$SymptomNames = [ordered]@{
  'audio'=(L 'Sound' 'Ljud'); 'display'=(L 'Brightness / display' 'Ljusstyrka / skärm'); 'keys'=(L 'Fn keys / hotkeys' 'Fn-tangenter / snabbtangenter');
  'network'=(L 'Network / Wi-Fi / internet' 'Nätverk / Wi-Fi / internet'); 'printer'=(L 'Printer' 'Skrivare'); 'office'='Teams / Outlook / OneDrive';
  'slow'=(L 'Slow computer' 'Långsam dator'); 'signin'=(L 'Sign-in / MFA / access' 'Inloggning / MFA / åtkomst');
  'bluetooth'=(L 'Bluetooth / headset' 'Bluetooth / headset'); 'camera'=(L 'Camera / webcam' 'Kamera / webbkamera'); 'all'=(L 'Full check (everything)' 'Full kontroll (allt)')
}

if (-not $Symptom) {
  Write-Host ''
  Write-Host (L '  D.U.B.A.R. - what is not working?' '  D.U.B.A.R. - vad är det som inte fungerar?') -ForegroundColor Cyan
  Write-Host (L '  (this tool only reads the computer, it changes nothing)' '  (verktyget läser bara av datorn, det ändrar ingenting)') -ForegroundColor DarkGray
  Write-Host ''
  $keys = @($SymptomNames.PSBase.Keys)  # PSBase: a key named "keys" would otherwise hide the .Keys property
  for ($i = 0; $i -lt $keys.Count; $i++) { Write-Host ("  {0,3}. {1}" -f ($i + 1), $SymptomNames[$keys[$i]]) }
  Write-Host ''
  Write-Host (L '  You can pick several: type the numbers with spaces or commas, e.g. 1 4' '  Du kan välja flera: skriv siffrorna med mellanslag eller komma, t.ex. 1 4')
  $choice = Read-Host (L '  Pick number(s) (Enter = full check)' '  Välj siffra/siffror (Enter = full kontroll)')
  $picked = foreach ($c in ($choice -split '[\s,;]+' | Where-Object { $_ })) {
    $n = 0
    if ([int]::TryParse($c, [ref]$n) -and $n -ge 1 -and $n -le $keys.Count) { $keys[$n - 1] }
  }
  $Symptom = if ($picked) { $picked -join ',' } else { 'all' }
  if (-not $StartDate) { $StartDate = Read-Host (L '  When did the problem start? (YYYY-MM-DD, today, yesterday; Enter = not sure)' '  När började problemet? (ÅÅÅÅ-MM-DD, idag, igår; Enter = vet inte)') }
  if (-not $Anonymize) {
    Write-Host ''
    Write-Host (L '  [ ] Anonymize the report?' '  [ ] Anonymisera rapporten?') -ForegroundColor Cyan
    Write-Host (L '      Hides computer name, user names, serial number, e-mail, Wi-Fi names, IP and MAC addresses,' '      Döljer datornamn, användarnamn, serienummer, e-post, Wi-Fi-namn, IP- och MAC-adresser,') -ForegroundColor DarkGray
    Write-Host (L '      so the report can be shared outside IT.' '      så att rapporten kan delas utanför IT.') -ForegroundColor DarkGray
    $ans = Read-Host (L '      Type y to tick the box (Enter = no)' '      Skriv j för att kryssa i rutan (Enter = nej)')
    $Anonymize = [bool]("$ans".Trim() -match '^(y|yes|j|ja|x)$')
  }
  if ($Anonymize) { Write-Host (L '  [x] The report will be anonymized' '  [x] Rapporten anonymiseras') -ForegroundColor Green }
}
# Normalize to a list without duplicates; "all" wins over everything else
$Symptoms = @($Symptom -split '[\s,;]+' | Where-Object { $_ } | ForEach-Object { $_.ToLower() } | Select-Object -Unique)
foreach ($s in $Symptoms) {
  if (-not $SymptomNames.Contains($s)) { Write-Host (L "  Unknown symptom '$s'. Use one or more of: $($SymptomNames.PSBase.Keys -join ' ')" "  Okänt symptom '$s'. Använd ett eller flera av: $($SymptomNames.PSBase.Keys -join ' ')") -ForegroundColor Red; exit 3 }
}
if (-not $Symptoms.Count -or $Symptoms -contains 'all') { $Symptoms = @('all') }
$SymptomText = ($Symptoms | ForEach-Object { $SymptomNames[$_] }) -join ', '

$ProblemStart = $null
$tmpDate = [datetime]::MinValue
$StartDate = "$StartDate".Trim()
if ($StartDate -in 'today', 'idag') { $ProblemStart = $Now.Date }
elseif ($StartDate -in 'yesterday', 'igår', 'igar') { $ProblemStart = $Now.Date.AddDays(-1) }
elseif ($StartDate -and [datetime]::TryParseExact($StartDate, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$tmpDate)) { $ProblemStart = $tmpDate }
elseif ($StartDate) { Write-Host (L "  Could not read the date '$StartDate' (use YYYY-MM-DD). Continuing without a start date." "  Kunde inte läsa datumet '$StartDate' (använd ÅÅÅÅ-MM-DD). Fortsätter utan startdatum.") -ForegroundColor Yellow }

# ---------------------------------------------------------------- anonymized report (-Anonymize, or ticked in the menu)
# The report is first built in a private folder under TEMP on this computer; only a copy where names, addresses and IDs are
# replaced is written to the report folder (the stick). Each value gets a code from an HMAC with a random key that stays in
# reports\_history\.anon-key: the same computer or address gets the same code every time (runs can be compared), but the code
# cannot be turned back into the name without that key.
function Initialize-Anon {
  $kf = Join-Path $HistDir '.anon-key'
  $k = ''
  if ((Test-Path -LiteralPath $kf) -and -not ((Get-Item -LiteralPath $kf -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { $k = "$(Get-Content -LiteralPath $kf -Raw)".Trim() }
  if ($k.Length -lt 32) {
    $b = New-Object byte[] 32; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b); $k = [Convert]::ToBase64String($b)
    Set-Content -LiteralPath $kf -Value $k -Encoding ascii -NoNewline
  }
  $script:AnonHmac = New-Object Security.Cryptography.HMACSHA256 (, [Text.Encoding]::UTF8.GetBytes($k))
}
function Get-Pseudo([string]$Kind, [string]$Value) {
  $h = $script:AnonHmac.ComputeHash([Text.Encoding]::UTF8.GetBytes("$Kind|$($Value.ToLowerInvariant())"))
  "$Kind-" + (($h[0..2] | ForEach-Object { $_.ToString('x2') }) -join '')
}
# Names that are only known on this computer: they are replaced wherever they appear (also inside paths and host names)
function Get-AnonTokens {
  $stop = @('admin', 'administrator', 'administratör', 'user', 'guest', 'gäst', 'test', 'owner', 'default', 'public', 'system', 'local', 'azuread',
            'workgroup', 'nt authority', 'support', 'home', 'wifi', 'wi-fi', 'office', 'microsoft', 'windows', 'contoso')
  $list = New-Object System.Collections.ArrayList
  $seen = @{}
  $addTok = { param([string]$Kind, $V) $v2 = "$V".Trim(); if ($v2.Length -ge 3 -and $stop -notcontains $v2.ToLowerInvariant() -and -not $seen.ContainsKey($v2.ToLowerInvariant())) { $seen[$v2.ToLowerInvariant()] = 1; [void]$list.Add([pscustomobject]@{ Value = $v2; Code = (Get-Pseudo $Kind $v2) }) } }
  & $addTok 'pc' $Computer
  & $addTok 'serial' "$($BIOS.SerialNumber)"
  & $addTok 'user' $env:USERNAME
  foreach ($acc in $RunAsUser, $ConsoleUser) {
    if (-not $acc) { continue }
    $parts = "$acc" -split '\\', 2
    if ($parts.Count -eq 2) { if ($parts[0] -ne $Computer) { & $addTok 'domain' $parts[0] }; & $addTok 'user' $parts[1] } else { & $addTok 'user' $parts[0] }
  }
  & $addTok 'domain' $env:USERDOMAIN; & $addTok 'domain' $env:USERDNSDOMAIN
  foreach ($d in @(Get-DnsClient | ForEach-Object { $_.ConnectionSpecificSuffix }) + @((Get-DnsClientGlobalSetting).SuffixSearchList)) { & $addTok 'domain' $d }
  foreach ($l in @(dsregcmd /status 2>$null)) { if ("$l" -match '^\s*TenantName\s*:\s*(.+)$') { & $addTok 'org' $Matches[1] } }
  foreach ($od in $env:OneDriveCommercial, $env:OneDrive) { if ("$od" -match 'OneDrive - (.+)$') { & $addTok 'org' $Matches[1] } }
  # Wi-Fi names: the one in use and the saved ones (netsh lists profiles indented, in the Windows display language)
  foreach ($l in @(netsh wlan show interfaces 2>$null)) { if ("$l" -match '^\s*(SSID|Profile|Profil)\s*:\s*(.+)$') { & $addTok 'wifi' $Matches[2] } }
  foreach ($l in @(netsh wlan show profiles 2>$null)) { if ("$l" -match '^\s{4}\S.*?\s:\s(.+)$') { & $addTok 'wifi' $Matches[1] } }
  # longest first, so "Contoso Ltd" is replaced before "Contoso"
  $script:AnonTokens = @($list | Sort-Object { $_.Value.Length } -Descending)
}
function Protect-Text([string]$s) {
  if (-not $s) { return $s }
  $rx = [Text.RegularExpressions.RegexOptions]::IgnoreCase
  $s = [regex]::Replace($s, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', [Text.RegularExpressions.MatchEvaluator] { param($m) (Get-Pseudo 'email' $m.Value) + '@example.invalid' })
  $s = [regex]::Replace($s, '\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b', [Text.RegularExpressions.MatchEvaluator] { param($m) Get-Pseudo 'id' $m.Value }, $rx)
  # the customer part of an MDM server name (company.jamfcloud.com)
  $s = [regex]::Replace($s, '\b[A-Za-z0-9-]+\.(jamfcloud\.com|kandji\.io|awmdm\.com|mosyle\.com)', [Text.RegularExpressions.MatchEvaluator] { param($m) (Get-Pseudo 'tenant' $m.Value) + '.' + $m.Groups[1].Value }, $rx)
  # \\server\ (also written \\\\server\\ inside JSON); a drive path such as C:\Users is not touched
  $s = [regex]::Replace($s, '(?<![A-Za-z0-9:\\])(\\\\\\\\|\\\\)([A-Za-z0-9._-]+)(?=\\)', [Text.RegularExpressions.MatchEvaluator] { param($m) $m.Groups[1].Value + (Get-Pseudo 'server' $m.Groups[2].Value) })
  foreach ($t in $script:AnonTokens) {
    foreach ($form in @($t.Value, [System.Net.WebUtility]::HtmlEncode($t.Value)) | Select-Object -Unique) {
      $s = [regex]::Replace($s, '(?<![A-Za-z0-9])' + [regex]::Escape($form) + '(?![A-Za-z0-9])', $t.Code, $rx)
    }
  }
  $s = [regex]::Replace($s, '(?<![0-9A-Fa-f:-])(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}(?![0-9A-Fa-f:-])', [Text.RegularExpressions.MatchEvaluator] { param($m)
    if ($m.Value -match '^(00[:-]){5}00$|^(ff[:-]){5}ff$') { $m.Value } else { Get-Pseudo 'mac' $m.Value } })
  $s = [regex]::Replace($s, '(?<![0-9A-Fa-f:])(?:(?:[0-9A-Fa-f]{1,4}:){7}[0-9A-Fa-f]{1,4}|(?:[0-9A-Fa-f]{1,4}:){1,7}:(?:[0-9A-Fa-f]{1,4}(?::[0-9A-Fa-f]{1,4}){0,6})?)(?:%\d+)?(?![0-9A-Fa-f:])', [Text.RegularExpressions.MatchEvaluator] { param($m) Get-Pseudo 'ipv6' $m.Value })
  $s = [regex]::Replace($s, '(?<![\d.vV])\d{1,3}(?:\.\d{1,3}){3}(?!\.?\d)', [Text.RegularExpressions.MatchEvaluator] { param($m)
    $o = @($m.Value -split '\.' | ForEach-Object { [int]$_ })
    if (@($o | Where-Object { $_ -gt 255 }).Count) { return $m.Value }   # a version number, not an address
    $ip = $o -join '.'
    # addresses that say something about the problem but nothing about the place: loopback, self-assigned, masks, public DNS, examples
    if ($o[0] -in 0, 127, 255 -or ($o[0] -eq 169 -and $o[1] -eq 254) -or ($o[0] -ge 224) -or
        $ip -in '8.8.8.8', '8.8.4.4', '1.1.1.1', '1.0.0.1', '9.9.9.9', '149.112.112.112', '208.67.222.222', '208.67.220.220' -or
        $ip -match '^(192\.0\.2|198\.51\.100|203\.0\.113)\.') { return $m.Value }
    if ($o[0] -eq 10 -or ($o[0] -eq 172 -and $o[1] -ge 16 -and $o[1] -le 31) -or ($o[0] -eq 192 -and $o[1] -eq 168)) {
      # local network: the network gets a code, the last number stays, so "same network" can still be seen
      return (Get-Pseudo 'lan' ($o[0..2] -join '.')) + ".$($o[3])"
    }
    Get-Pseudo 'ip' $ip })
  $s
}
# Copy the private build folder to the report folder, text files only, with Protect-Text applied to every one
function Copy-Anonymized([string]$From, [string]$To) {
  $skipped = @()
  foreach ($f in @(Microsoft.PowerShell.Management\Get-ChildItem -LiteralPath $From -Recurse -File -Force)) {
    $rel = $f.FullName.Substring($From.Length).TrimStart('\', '/')
    if ($f.Name -like '.*') { continue }
    if ($f.Extension -notin '.html', '.htm', '.json', '.csv', '.txt', '.log', '.xml') { $skipped += $rel; continue }
    $dest = Join-Path $To $rel
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
    $bytes = [IO.File]::ReadAllBytes($f.FullName)
    $bom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $text = [Text.Encoding]::UTF8.GetString($bytes, $(if ($bom) { 3 } else { 0 }), $bytes.Length - $(if ($bom) { 3 } else { 0 }))
    [IO.File]::WriteAllText($dest, (Protect-Text $text), (New-Object Text.UTF8Encoding($bom)))
  }
  $skipped
}

# ---------------------------------------------------------------- where the report goes
$ToolRoot = Split-Path -Parent $PSScriptRoot
$ReportBase = Join-Path $ToolRoot 'reports'
$WriteOk = $false
try {
  # A junction or link in place of the report folder (possible on an NTFS stick) could send the report, written as admin,
  # somewhere else on the computer: then the folder is not used.
  foreach ($rp in $ReportBase, (Join-Path $ReportBase '_history')) {
    if ((Test-Path -LiteralPath $rp) -and ((Get-Item -LiteralPath $rp -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'link' }
  }
  New-Item -ItemType Directory -Force -Path $ReportBase -ErrorAction Stop | Out-Null
  $probe = Join-Path $ReportBase '.writetest'
  Set-Content -Path $probe -Value 'x' -ErrorAction Stop; Remove-Item $probe -ErrorAction SilentlyContinue
  $WriteOk = $true
} catch {}
if (-not $WriteOk) {
  # The USB stick may be read-only (e.g. Defender device control) - save to the desktop instead
  $ReportBase = Join-Path ([Environment]::GetFolderPath('Desktop')) (L 'Dubar-reports' 'Dubar-rapporter')
  New-Item -ItemType Directory -Force -Path $ReportBase | Out-Null
}
$HistDir   = Join-Path $ReportBase '_history'
New-Item -ItemType Directory -Force -Path $HistDir | Out-Null
# The name in folder, ZIP and history file names: the computer name, or its code in an anonymized report
$NameBase = $Computer
if ($Anonymize) { Initialize-Anon; $NameBase = Get-Pseudo 'pc' $Computer }
$s0 = $Stamp; $n = 2
while ((Test-Path (Join-Path $ReportBase "$($NameBase)_$Stamp")) -or (Test-Path (Join-Path $ReportBase "$($NameBase)_$Stamp.zip"))) { $Stamp = "$s0-$n"; $n++ }   # two runs in the same minute
$ReportDir = Join-Path $ReportBase "$($NameBase)_$Stamp"
$FinalDir  = $ReportDir
if ($Anonymize) {
  # built here first; only the anonymized copy goes to $FinalDir
  $ReportDir = Join-Path ([IO.Path]::GetTempPath()) ('dubar-build-' + [IO.Path]::GetRandomFileName())
}
$LogDir    = Join-Path $ReportDir (L 'logs' 'loggar')
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

# ---------------------------------------------------------------- helpers
$script:Findings = New-Object System.Collections.ArrayList
$script:Timeline = New-Object System.Collections.ArrayList
$script:Facts    = [ordered]@{}
$AllTags = @('audio','display','keys','network','printer','office','slow','signin','bluetooth','camera')

function Add-Finding {
  param(
    [string]$Area, [string]$Title,
    [ValidateSet('OK','Info','Warning','Error','Skipped')][string]$Status,
    [string]$Text = '', [string]$Fix = '', [string]$Details = '',
    [string[]]$Tags = @(), [int]$Weight = 5, [switch]$Admin,
    # -Only: the check is about one kind of computer. On another kind it is still shown, as Info with a note (see Set-Applicability).
    # -KeepIfSymptom: keep Warning/Error anyway when the person picked one of these symptoms. -OnlyNote: a note instead of the standard one.
    [ValidateSet('', 'laptop', 'desktop', 'work_account')][string]$Only = '', [string[]]$KeepIfSymptom = @(), [string]$OnlyNote = '',
    # -Id: stable finding id for F.I.X.A.R. (1.7), upper case letters, digits and _ ; written to results.json as "id" when set
    [ValidatePattern('^([A-Z][A-Z0-9_]*)?$')][string]$Id = ''
  )
  [void]$script:Findings.Add([pscustomobject]@{
    Area=$Area; Title=$Title; Status=$Status; Text=$Text; Fix=$Fix; Details=$Details
    Tags=$Tags; Weight=$Weight; Admin=[bool]$Admin; Only=$Only; KeepIfSymptom=@($KeepIfSymptom); OnlyNote=$OnlyNote; NotApplicable=$false; Id=$Id
  })
}

function Add-Event([datetime]$Time, [string]$Type, [string]$Text) {
  if ($Time -lt $Now.AddDays(-30)) { return }
  [void]$script:Timeline.Add([pscustomobject]@{ Time=$Time; Type=$Type; Text=$Text })
}

function Test-ShouldRun([string[]]$Tags) {
  if ($Symptoms -contains 'all' -or $Tags -contains 'base') { return $true }
  return [bool]($Tags | Where-Object { $Symptoms -contains $_ })
}

$script:Timings = New-Object System.Collections.ArrayList
function Invoke-Check([string]$Name, [string[]]$Tags, [scriptblock]$Body) {
  if (-not (Test-ShouldRun $Tags)) { return }
  Write-Host "   - $Name" -ForegroundColor DarkGray
  $sw = [Diagnostics.Stopwatch]::StartNew()
  try { & $Body } catch {
    Add-Finding -Area (L 'Tool' 'Verktyget') -Title (L "The check '$Name' could not run" "Kontrollen '$Name' kunde inte köras") -Status Info -Text $_.Exception.Message
  }
  [void]$script:Timings.Add([pscustomobject]@{ Check = $Name; Seconds = [math]::Round($sw.Elapsed.TotalSeconds, 1) })
}

# CSV for Excel: a cell that starts with = + - @ gets a leading ' so Excel shows it as text instead of running it as a formula
# (program names under HKCU, for example, can be chosen by the user without admin rights).
function ConvertTo-SafeCsvRow {
  process {
    $row = [ordered]@{}
    foreach ($pr in $_.PSObject.Properties) {
      $v = $pr.Value
      if ($v -is [string] -and $v -match '^[=+\-@\t\r]') { $v = "'" + $v }
      $row[$pr.Name] = $v
    }
    [pscustomobject]$row
  }
}

function Save-Log([string]$Name, $Content) {
  try { $Content | Out-File -FilePath (Join-Path $LogDir $Name) -Encoding utf8 -Width 400 } catch {}
}

function Test-Tcp([string]$HostName, [int]$Port, [int]$Ms = 3000) {
  $c = New-Object Net.Sockets.TcpClient
  try { $t = $c.ConnectAsync($HostName, $Port); return ($t.Wait($Ms) -and $c.Connected) } catch { return $false } finally { $c.Dispose() }
}

# Test-TcpMany HOSTS PORT MS: one TCP connection attempt per host, all started at once; returns one bool per host, in order
function Test-TcpMany([string[]]$HostNames, [int]$Port, [int]$Ms = 3000) {
  if (-not $HostNames.Count) { return @() }
  $clients = @(); $tasks = @()
  foreach ($h in $HostNames) {
    $c = New-Object Net.Sockets.TcpClient; $clients += $c
    try { $tasks += $c.ConnectAsync($h, $Port) } catch { $tasks += $null }
  }
  $deadline = [DateTime]::UtcNow.AddMilliseconds($Ms)
  $out = @(for ($i = 0; $i -lt $clients.Count; $i++) {
    $left = [int][Math]::Max(0, ($deadline - [DateTime]::UtcNow).TotalMilliseconds)
    $ok = $false
    try { if ($tasks[$i]) { $ok = ($tasks[$i].Wait($left) -and $clients[$i].Connected) } } catch { $ok = $false }
    $ok
  })
  foreach ($c in $clients) { try { $c.Dispose() } catch { } }
  $out
}

function Get-Svc([string]$Name) { Get-Service -Name $Name -ErrorAction SilentlyContinue }

function Get-InstalledProgram {
  $paths = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
           'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
           'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
  Get-ItemProperty $paths -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName -and -not $_.SystemComponent } |
    Select-Object DisplayName, DisplayVersion, Publisher, InstallDate -Unique
}

# ===== LADDERS (framework)
# A ladder is an ordered list of steps (one per layer, e.g. adapter -> IP -> gateway -> DNS -> internet).
# The first failing step is where the chain breaks; later steps become 'not_tested' unless marked -Cheap.
$script:Ladders       = New-Object System.Collections.ArrayList
$script:NotChecked    = New-Object System.Collections.ArrayList
$script:PinnedFindings = New-Object System.Collections.ArrayList   # ladder cause findings, shown before other likely causes
$script:CoveredFindings = New-Object System.Collections.ArrayList  # step findings of a ladder that has a cause finding: not repeated among the likely causes
$script:Detected      = [ordered]@{ identity = 'unknown'; management = 'none'; management_server = ''; cloud = @() }
$script:DsReg = @{}; $script:DsRegRaw = @()   # dsregcmd /status, read once by the detection
$script:ClockDiff = $null; $script:ClockFinding = $null   # seconds the clock is off (null = unknown), read again by the identity ladder

function New-Ladder([string]$Id, [string]$Title, [string[]]$Tags) {
  $l = [pscustomobject]@{ Id=$Id; Title=$Title; Tags=@($Tags); Steps=(New-Object System.Collections.ArrayList)
                          FailedAt=$null; Cause=$null; UnknownCause=$false; Related=@(); Completed=$false; Direct=$false }
  [void]$script:Ladders.Add($l)
  $l
}

function Set-Step($Ladder, [string]$Id, [string]$Title,
                  [ValidateSet('ok','fail','warn','n/a','not_checked','not_tested')][string]$Status,
                  [string]$Text = '', [string]$Raw = '', [string[]]$PatternsChecked = @(), [switch]$Cheap) {
  # A cheap step keeps its own status and never decides FailedAt; any other step after a failure is not tested
  if (-not $Cheap -and @($Ladder.Steps | Where-Object { $_.Status -eq 'fail' -and -not $_.Cheap }).Count) { $Status = 'not_tested' }
  [void]$Ladder.Steps.Add([pscustomobject]@{ Id=$Id; Title=$Title; Status=$Status; Text=$Text; Raw=$Raw; PatternsChecked=@($PatternsChecked); Cheap=[bool]$Cheap })
}

function Set-Cause($Ladder, [string]$Pattern, [string]$Title, [string]$Text, [string]$Fix) {
  if ($Ladder.Cause) { return }   # the first matching pattern (the most specific one, checked first) wins
  $Ladder.Cause = [pscustomobject]@{ Pattern=$Pattern; Title=$Title; Text=$Text; Fix=$Fix }
}

function Add-NotChecked([string]$What, [ValidateSet('cloud','admin','missing_command','timeout','other_account','profile_error','no_network')][string]$Reason, [string]$Text) {
  [void]$script:NotChecked.Add([pscustomobject]@{ What=$What; Reason=$Reason; Text=$Text })
}

# Routine events that happen on every computer every day and would drown the list: drivers for USB sticks (the one DUBAR runs from
# adds one every run), portable devices, HID, printers, Bluetooth, audio and displays; Defender definition updates, Store apps,
# failed updates without a name.
$script:RelatedNoise = '(?i)USBSTOR|WPDBUSENUM|SWD\\WPD|\bHID\\|HID_|USBPRINT|PRINTENUM|BTHENUM|HDAUDIO|MMDEVAPI|DISPLAY\\|MONITOR\\|SCSI\\Disk|STORAGE\\Volume|KB2267602|KB2461484|Security Intelligence|S.kerhetsinformation|Definition Update|\b9[A-Z0-9]{11}-|Microsoft\.LanguageExperiencePack|^(Update failed|Uppdatering misslyckades): -?\d+$'
# What each ladder may be related to (type or text): network = drivers, network software and cumulative Windows updates;
# identity = management and sign-in software, BIOS/firmware and cumulative Windows updates. The same idea as RELATED_NET/RELATED_ID in dubar.sh.
$script:RelatedByLadder = @{
  'network'  = @('^(Driver|Drivrutin)$', '(?i)Wi-?Fi|WLAN|Wireless|Ethernet|Network|N.tverk|VPN|Netw|Realtek|Killer|Intel.*(Wireless|Ethernet)|Proxy|Firewall|Brandv.gg|AnyConnect|GlobalProtect|FortiClient|Zscaler|Cumulative Update|Kumulativ uppdatering')
  'identity' = @('(?i)Intune|Company Portal|F.retagsportal|Entra|Azure AD|AAD|BIOS|Firmware|TPM|Cumulative Update|Kumulativ uppdatering|Windows Hello|Credential')
}

# Timeline entries up to 48 h before $Before whose Type or Text matches one of the regexes in $Types (routine noise left out).
function Get-RelatedEvents([datetime]$Before, [string[]]$Types) {
  $from = $Before.AddHours(-48)
  @($script:Timeline | Where-Object {
      $e = $_
      $e.Time -ge $from -and $e.Time -le $Before -and "$($e.Text)" -notmatch $script:RelatedNoise -and [bool]($Types | Where-Object { $e.Type -match $_ -or $e.Text -match $_ })
    } | Sort-Object Time -Descending | Select-Object -First 5 | ForEach-Object { "$($_.Text) $($_.Time.ToString('yyyy-MM-dd HH:mm'))" })
}

function Complete-Ladder($Ladder, [string[]]$RelatedTypes = @('Driver', 'Drivrutin', 'Update', 'Uppdatering', 'Program')) {
  if ($Ladder.Completed) { return }
  $Ladder.Completed = $true
  $failed = @($Ladder.Steps | Where-Object { $_.Status -eq 'fail' -and -not $_.Cheap }) | Select-Object -First 1
  $Ladder.FailedAt = if ($failed) { $failed.Id } else { $null }
  $Ladder.UnknownCause = [bool]($Ladder.FailedAt -and -not $Ladder.Cause)
  if ($script:RelatedByLadder.ContainsKey($Ladder.Id)) { $RelatedTypes = $script:RelatedByLadder[$Ladder.Id] }
  # direct cable (Invoke-NetworkLadder sets Direct): the findings of net.3 and later are Info with a note and never a likely cause
  $dNote = $(if ($Ladder.Direct) { (L '(Direct cable to D.A.G.A.G.: no DHCP or internet is expected.)' '(Direktkabel till D.A.G.A.G.: ingen DHCP eller internet är väntat.)') + ' ' } else { '' })
  if (($Ladder.FailedAt -or $Ladder.Cause) -and -not $dNote) { $Ladder.Related = @(Get-RelatedEvents $(if ($ProblemStart) { $ProblemStart } else { $Now }) $RelatedTypes | Select-Object -First 3) }
  foreach ($st in $Ladder.Steps) {
    if ($st.Status -notin 'fail', 'warn') { continue }
    if ($dNote -and $st.Id -match '^net\.[3-7]$') {
      Add-Finding -Area $Ladder.Title -Title $st.Title -Status Info -Text ($dNote + $st.Text) -Details $st.Raw -Tags $Ladder.Tags -Weight 3
      continue
    }
    Add-Finding -Area $Ladder.Title -Title $st.Title -Status $(if ($st.Status -eq 'fail') { 'Error' } else { 'Warning' }) `
      -Text $st.Text -Details $st.Raw -Tags $Ladder.Tags -Weight 8
    # a failing step is repeated by the cause finding; a warning step only when it is itself the source of the cause
    # (the wrong-account cause only stands for its own step, id.1: other warnings stay visible)
    if ($st.Status -eq 'fail' -or ($Ladder.Cause -and -not $Ladder.FailedAt -and ($Ladder.Cause.Pattern -ne 'idm-wrong-account' -or $st.Id -eq 'id.1'))) { [void]$script:CoveredFindings.Add($script:Findings[$script:Findings.Count - 1]) }
  }
  if (-not ($Ladder.Cause -or $Ladder.FailedAt)) { return }
  if ($Ladder.Cause -and $Ladder.Cause.Pattern -eq 'idm-wrong-account' -and $script:RunAsFinding) { return }   # already shown first, as its own finding
  if ($Ladder.Cause) { $title = $Ladder.Cause.Title; $text = $Ladder.Cause.Text; $fix = $Ladder.Cause.Fix }
  else {
    $title = L "Unknown cause in step $($failed.Id): $($failed.Title)" "Okänd orsak i steg $($failed.Id): $($failed.Title)"
    $text = $failed.Text; $fix = ''
  }
  if ($Ladder.Related.Count) {
    # one "May be related:" line only: a step may already carry one (an earlier warning pattern), then the events are added to it
    $relMark = L 'May be related: ' 'Kan hänga ihop: '
    $text = $(if ("$text".IndexOf($relMark, [StringComparison]::Ordinal) -ge 0) { "$text".TrimEnd('.') + '; ' + ($Ladder.Related -join '; ') } else { ("$text " + $relMark + ($Ladder.Related -join '; ')).Trim() })
  }
  if ($dNote) { Add-Finding -Area $Ladder.Title -Title $title -Status Info -Text ($dNote + $text) -Fix $fix -Tags $Ladder.Tags -Weight 3; return }
  Add-Finding -Area $Ladder.Title -Title $title -Status $(if ($Ladder.FailedAt) { 'Error' } else { 'Warning' }) `
    -Text $text -Fix $fix -Tags $Ladder.Tags -Weight 10
  [void]$script:PinnedFindings.Add($script:Findings[$script:Findings.Count - 1])
}

$PnpErrors = @{
  1=(L 'is not configured correctly' 'är felkonfigurerad'); 3=(L 'may have a corrupt driver' 'drivrutinen kan vara skadad'); 10=(L 'cannot start' 'kan inte starta'); 12=(L 'cannot find free resources' 'hittar inga lediga resurser');
  14=(L 'needs a restart' 'kräver omstart'); 18=(L 'needs its driver reinstalled' 'drivrutinen behöver installeras om'); 19=(L 'has a corrupt registry entry' 'registret är skadat för enheten');
  21=(L 'is being removed' 'håller på att tas bort'); 22=(L 'is disabled' 'är inaktiverad'); 24=(L 'is not present or not working' 'finns inte eller fungerar inte'); 28=(L 'has no driver installed' 'saknar drivrutin');
  29=(L 'is disabled in BIOS/firmware' 'är inaktiverad i BIOS/firmware'); 31=(L 'is not working properly' 'fungerar inte korrekt'); 37=(L 'driver failed to start' 'drivrutinen kunde inte starta');
  39=(L 'driver could not be loaded' 'drivrutinen kunde inte laddas'); 43=(L 'was stopped by Windows after reporting a problem' 'har stoppats av Windows efter ett fel'); 48=(L 'driver is blocked' 'drivrutinen är blockerad');
  52=(L 'driver is not signed' 'drivrutinen är inte signerad')
}

Write-Host ''
Write-Host ((L "  Running checks for: {0}   (admin: {1})" "  Kör kontroller för: {0}   (admin: {1})") -f $SymptomText, $(if ($IsAdmin) {(L 'yes' 'ja')} else {(L 'no' 'nej')})) -ForegroundColor Cyan

# Base data used by several checks
$CS    = Get-CimInstance Win32_ComputerSystem
$OS    = Get-CimInstance Win32_OperatingSystem
$BIOS  = Get-CimInstance Win32_BIOS
$Encl  = Get-CimInstance Win32_SystemEnclosure
$Batt  = @(Get-CimInstance Win32_Battery)
$IsLaptop = ($Batt.Count -gt 0) -or (@($Encl.ChassisTypes | Where-Object { $_ -in 8,9,10,11,12,14,18,21,30,31,32 }).Count -gt 0)
$Vendor = "$($CS.Manufacturer)".Trim()
$Programs = @(Get-InstalledProgram)
$AllPnp = @(Get-CimInstance Win32_PnPEntity)

# Slow reads that no other check depends on start now, as background jobs, and run while the other checks run:
# the Windows Update search (up to 2 minutes) and the driver list for logs\drivers.csv (often 5-15 seconds).
$script:WuJob = $null
if (Test-ShouldRun @('audio','display','keys','all')) {
  $script:WuJob = Start-Job -ScriptBlock {
    $s = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
    $r = $s.Search("IsInstalled=0 and IsHidden=0")
    foreach ($u in $r.Updates) { [pscustomobject]@{ Title=$u.Title; Driver=($u.Type -eq 2) } }
  }
}
$script:WuClock = [Diagnostics.Stopwatch]::StartNew()
$script:DrvJob = Start-Job -ScriptBlock {
  Get-CimInstance Win32_PnPSignedDriver | Where-Object DeviceName | Select-Object DeviceName, DeviceClass, DriverVersion, @{n='DriverDate';e={if ($_.DriverDate) {([datetime]$_.DriverDate).ToString('yyyy-MM-dd')}}}, Manufacturer
}

# ================================================================= SYSTEM (always)
if ($OtherUser) {
  Add-Finding -Area (L 'Tool' 'Verktyget') -Title (L 'Run as a different account' 'Körs som ett annat konto') -Status Warning -Weight 10 -Tags $AllTags `
    -Text (L "The tool runs as $RunAsUser, but $ConsoleUser is signed in. Per-user checks (OneDrive, Teams, sound, camera privacy, Entra registration) describe $RunAsUser, not the person with the problem." "Verktyget körs som $RunAsUser, men $ConsoleUser är inloggad. Kontroller per användare (OneDrive, Teams, ljud, kamerasekretess, Entra-registrering) gäller $RunAsUser, inte den som har problemet.") `
    -Fix (L 'Run Start-Windows.bat as the signed-in user first, without admin. Use the admin launcher only for the extra system checks.' 'Kör Starta-Windows.bat som den inloggade användaren först, utan admin. Använd admin-startfilen bara för de extra systemkontrollerna.')
  $script:RunAsFinding = $script:Findings[$script:Findings.Count - 1]   # always shown first among the likely causes
}
Invoke-Check (L 'Basic computer info' 'Grundinfo om datorn') @('base') {
  $uptime = $Now - $OS.LastBootUpTime
  $script:Facts[(L 'Computer' 'Dator')]             = $Computer
  $toolAge = [int]($Now - [datetime]::ParseExact($ToolDate, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)).TotalDays
  if ($toolAge -gt 365) {
    Add-Finding -Area (L 'Tool' 'Verktyget') -Title (L 'This D.U.B.A.R. is old' 'Den här D.U.B.A.R. är gammal') -Status Info -Weight 2 `
      -Text (L "This copy of D.U.B.A.R. (version $ToolVersion) is from $ToolDate, $([math]::Floor($toolAge / 30)) months ago. Windows has changed since then, so some checks and dates may be out of date." "Den här kopian av D.U.B.A.R. (version $ToolVersion) är från $ToolDate, för $([math]::Floor($toolAge / 30)) månader sedan. Windows har ändrats sedan dess, så vissa kontroller och datum kan vara inaktuella.") `
      -Fix (L 'Check for a newer version of D.U.B.A.R. and copy it to the stick.' 'Kolla om det finns en nyare version av D.U.B.A.R. och kopiera den till stickan.')
  }
  if ($Anonymize) { $script:Facts[(L 'Anonymized' 'Anonymiserad')] = L 'yes - names, addresses and IDs are replaced with codes' 'ja - namn, adresser och ID:n är utbytta mot koder' }
  $script:Facts[(L 'User' 'Användare')]             = "$env:USERDOMAIN\$env:USERNAME"
  $script:Facts[(L 'Manufacturer' 'Tillverkare')]   = $Vendor
  $script:Facts[(L 'Model' 'Modell')]               = "$($CS.Model)"
  $script:Facts[(L 'Type' 'Typ')]                   = $(if ($IsLaptop) { (L 'Laptop' 'Bärbar') } else { (L 'Desktop' 'Stationär') })
  $script:Facts['Windows']       = "$($OS.Caption) ($($OS.Version), build $($OS.BuildNumber))"
  $script:Facts['BIOS']          = "$($BIOS.SMBIOSBIOSVersion) ($(([datetime]$BIOS.ReleaseDate).ToString('yyyy-MM-dd')))"
  $script:Facts[(L 'Serial number' 'Serienummer')]  = "$($BIOS.SerialNumber)"
  $script:Facts[(L 'Last boot' 'Senaste start')]    = $OS.LastBootUpTime.ToString('yyyy-MM-dd HH:mm')
  $script:Facts['RAM']           = '{0:N0} GB' -f ($CS.TotalPhysicalMemory / 1GB)

  if ($uptime.TotalDays -gt 7) {
    Add-Finding -Area 'System' -Title (L 'Not restarted in a long time' 'Datorn har inte startats om på länge') -Status Warning -Weight 6 -Tags $AllTags `
      -Text ((L "The computer has been running for {0:N0} days without a restart.$(if ($IsLaptop) {" Closing the lid doesn't count,"} else {' Sleep does not count,'}) and with Fast Startup 'Shut down' doesn't fully reset things either." "Datorn har varit igång i {0:N0} dagar utan omstart.$(if ($IsLaptop) {' Att fälla ner locket räknas inte som omstart,'} else {' Viloläge räknas inte som omstart,'}) och Snabbstart gör att 'Stäng av' inte heller nollställer allt.") -f $uptime.TotalDays) `
      -Fix (L 'Start > Power > Restart (not Shut down). Then try again.' 'Start > Ström > Starta om (inte Stäng av). Testa sedan igen.')
  } else {
    Add-Finding -Area 'System' -Title (L 'Not restarted in a long time' 'Datorn har inte startats om på länge') -Status OK -Text ((L "Last restart {0:N1} days ago." "Senaste omstart för {0:N1} dagar sedan.") -f $uptime.TotalDays)
  }
  Add-Event $OS.LastBootUpTime (L 'Restart' 'Omstart') (L 'Last boot of the computer' 'Senaste start av datorn')
}

# ================================================================= WINDOWS VERSION AND SUPPORT
# End of security updates per build, from Microsoft's release information. Home/Pro get 24 months per Windows 11 version,
# Enterprise/Education 36 months; LTSC editions have their own dates. Update this table (and the date) every autumn, when the
# new Windows version is out. After 18 months without an update the report says the dates may be out of date.
$LifecycleUpdated = '2026-11-17'
$WinLifecycle = @(
  @{ Build=19045; Name='Windows 10 22H2';             Home='2025-10-14'; Ent='2025-10-14' }
  @{ Build=22000; Name='Windows 11 21H2';             Home='2023-10-10'; Ent='2024-10-08' }
  @{ Build=22621; Name='Windows 11 22H2';             Home='2024-10-08'; Ent='2025-10-14' }
  @{ Build=22631; Name='Windows 11 23H2';             Home='2025-11-11'; Ent='2026-11-10' }
  @{ Build=26100; Name='Windows 11 24H2';             Home='2026-10-13'; Ent='2027-10-12' }
  @{ Build=26200; Name='Windows 11 25H2';             Home='2027-10-12'; Ent='2028-10-10' }
  @{ Build=26300; Name='Windows 11 26H2';             Home='2028-10-10'; Ent='2029-10-09' }
  @{ Build=28000; Name='Windows 11 26H1';             Home='2028-03-14'; Ent='2029-03-13' }   # only on new Snapdragon X2 PCs
)
$WinLtsc = @(   # Build, IoT: end for LTSC/LTSB and for IoT LTSC
  @{ Build=14393; Name='Windows 10 LTSB 2016';        Ltsc='2026-10-13'; Iot='2026-10-13' }
  @{ Build=17763; Name='Windows 10 LTSC 2019';        Ltsc='2029-01-09'; Iot='2029-01-09' }
  @{ Build=19044; Name='Windows 10 LTSC 2021';        Ltsc='2027-01-12'; Iot='2032-01-13' }
  @{ Build=26100; Name='Windows 11 LTSC 2024';        Ltsc='2029-10-09'; Iot='2034-10-10' }
)
# Windows 10 Extended Security Updates (paid licence per year)
$EsuYearEnd = @{ 1='2026-10-13'; 2='2027-10-12'; 3='2028-10-10' }

# Partition style (MBR or GPT) of the disk Windows is installed on. Read-only; Get-Disk can fail without admin on some computers,
# then Style is $null and Reason says why (the caller shows "not checked").
function Get-SystemDiskStyle {
  $letter = "$env:SystemDrive".TrimEnd(':', '\')
  if (-not $letter) { $letter = 'C' }
  try {
    $part = @(Get-Partition -DriveLetter $letter -ErrorAction Stop | Select-Object -First 1)
    if (-not $part.Count -or $null -eq $part[0].DiskNumber) { return [pscustomobject]@{ Style = $null; Reason = (L 'the partition was not found' 'partitionen hittades inte') } }
    $disk = @(Get-Disk -Number $part[0].DiskNumber -ErrorAction Stop | Select-Object -First 1)
    $style = $(if ($disk.Count) { "$($disk[0].PartitionStyle)".ToUpper() } else { '' })
    if ($style -in 'MBR', 'GPT') { return [pscustomobject]@{ Style = $style; Reason = '' } }
    return [pscustomobject]@{ Style = $null; Reason = (L 'the partition style was not reported' 'partitionsstilen rapporterades inte') }
  } catch {
    return [pscustomobject]@{ Style = $null; Reason = $_.Exception.Message }
  }
}

# Can this Windows 10 computer run Windows 11? Windows' own compatibility check (the "appraiser", the same data Windows Update
# uses) wins when it has run; otherwise the tool's own reading of TPM, UEFI, Secure Boot, memory, disk and processor.
function Get-Win11Readiness {
  $items = New-Object System.Collections.ArrayList
  $yn = { param($v) if ($null -eq $v) { L 'unknown' 'okänt' } elseif ($v) { L 'yes' 'ja' } else { L 'no' 'nej' } }
  $uefi = $null
  if ($env:firmware_type) { $uefi = ($env:firmware_type -eq 'UEFI') }
  $sb = $null
  $sbState = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State'
  if ($sbState -and $null -ne $sbState.UEFISecureBootEnabled) { $sb = ([int]$sbState.UEFISecureBootEnabled -eq 1) }
  if ($uefi -eq $false) { $sb = $false }
  $tpm2 = $null
  $wt = Get-CimInstance -Namespace 'root/cimv2/Security/MicrosoftTpm' -ClassName Win32_Tpm   # needs admin
  if ($wt -and "$($wt.SpecVersion)") { $tpm2 = ("$($wt.SpecVersion)" -match '^\s*2\.') }
  else {
    $pnpTpm = @($AllPnp | Where-Object { "$($_.Name)" -match 'Trusted Platform Module\s*(\d)\.' } | Select-Object -First 1)
    if ($pnpTpm.Count) { $tpm2 = ("$($pnpTpm[0].Name)" -match 'Module\s*2\.') } else { $tpm2 = $false }
  }
  $ramOk = ($CS.TotalPhysicalMemory -ge 3.9GB)
  $sys = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'" | Select-Object -First 1
  $diskOk = $(if ($sys.Size) { [double]$sys.Size -ge 60GB } else { $null })
  # Processor: Microsoft keeps a long list; as a rule of thumb Intel 8th generation and AMD Ryzen 2000 and newer are on it
  $cpuName = "$((Get-CimInstance Win32_Processor | Select-Object -First 1).Name)"
  $cpuOk = $null
  if ($cpuName -match 'Core\(TM\) Ultra|Core Ultra|Intel\(R\) Core\(TM\) [3579] ') { $cpuOk = $true }
  elseif ($cpuName -match 'i[3579]-(\d{4,5})') { $num = $Matches[1]; $gen = $(if ($num.Length -eq 5 -or $num -match '^1\d{3}$') { [int]$num.Substring(0, 2) } else { [int]$num.Substring(0, 1) }); $cpuOk = ($gen -ge 8) }
  elseif ($cpuName -match 'Ryzen.*?\b(\d)\d{3}') { $cpuOk = ([int]$Matches[1] -ge 2) }
  elseif ($cpuName -match 'Core\(TM\)2|Pentium|Celeron|Athlon|Phenom|FX-') { $cpuOk = $false }
  $cpuTxt = $(if ($null -eq $cpuOk) { L 'unknown (check with PC Health Check)' 'okänt (kontrollera med PC Hälsokontroll)' } elseif ($cpuOk) { L 'probably yes' 'troligen ja' } else { L 'probably not' 'troligen inte' })
  [void]$items.Add("TPM 2.0: $(& $yn $tpm2)")
  [void]$items.Add("UEFI: $(& $yn $uefi)")
  $ds = Get-SystemDiskStyle
  [void]$items.Add("$(L 'System disk partition style' 'Systemdiskens partitionsstil'): $(if ($ds.Style) { $ds.Style } else { (L 'not checked' 'inte kontrollerat') + $(if ($ds.Reason) { " ($($ds.Reason))" }) })")
  [void]$items.Add("Secure Boot $(L 'on' 'på'): $(& $yn $sb)")
  [void]$items.Add("$(L 'Memory 4 GB or more' 'Minne 4 GB eller mer'): $(& $yn $ramOk)")
  [void]$items.Add("$(L 'System disk 64 GB or more' 'Systemdisk 64 GB eller mer'): $(& $yn $diskOk)")
  [void]$items.Add("CPU: $cpuTxt ($cpuName)")

  $ready = $null
  $redText = @()
  $apr = @(Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\TargetVersionUpgradeExperienceIndicators' | ForEach-Object { Get-ItemProperty $_.PSPath } | Where-Object { $_ -and $_.UpgEx })
  $byWindows = $false
  if ($apr.Count) {
    $byWindows = $true
    if (@($apr | Where-Object { "$($_.UpgEx)" -eq 'Green' }).Count) { $ready = $true }
    else {
      $ready = $false
      $reasons = @($apr | ForEach-Object { "$($_.RedReason)" -split '[\s,;]+' } | Where-Object { $_ -and $_ -ne 'None' } | Select-Object -Unique)
      $map = @{ 'TPM'=(L 'no TPM 2.0' 'ingen TPM 2.0'); 'UefiSecureBoot'=(L 'no UEFI/Secure Boot' 'ingen UEFI/Secure Boot'); 'CpuFms'=(L 'the processor is not supported' 'processorn stöds inte');
                'CpuModel'=(L 'the processor is not supported' 'processorn stöds inte'); 'CpuCores'=(L 'too few processor cores' 'för få processorkärnor'); 'CpuFreq'=(L 'the processor is too slow' 'processorn är för långsam');
                'Memory'=(L 'too little memory' 'för lite minne'); 'SystemDriveSize'=(L 'the system disk is too small' 'systemdisken är för liten') }
      $redText = @($reasons | ForEach-Object { if ($map.ContainsKey($_)) { $map[$_] } else { $_ } } | Select-Object -Unique)
      [void]$items.Insert(0, (L "Windows' own check: not compatible ($($redText -join ', '))" "Windows egen kontroll: inte kompatibel ($($redText -join ', '))"))
    }
    if ($ready) { [void]$items.Insert(0, (L "Windows' own check: compatible" 'Windows egen kontroll: kompatibel')) }
  }
  $hardNo = ($tpm2 -eq $false) -or ($uefi -eq $false) -or ($cpuOk -eq $false) -or (-not $ramOk) -or ($diskOk -eq $false)
  if (-not $byWindows) {
    if ($hardNo -or $sb -eq $false) { $ready = $false }
    elseif ($tpm2 -and $uefi -and $sb -and ($cpuOk -eq $true)) { $ready = $true }
  }
  # Only a setting is missing: UEFI computer with a TPM and a supported processor, but Secure Boot (or the TPM) turned off
  $settingOnly = (-not $ready) -and $uefi -and ($cpuOk -ne $false) -and $ramOk -and ($diskOk -ne $false) -and ($sb -eq $false) -and ($tpm2 -ne $false) -and
                 (-not $byWindows -or -not @($redText | Where-Object { $_ -notmatch 'Secure Boot|TPM' }).Count)
  # Legacy/CSM boot from an MBR disk: Windows 11 needs UEFI, so the disk has to be converted to GPT first (mbr2gpt) and CSM turned off.
  # Only when nothing else rules the computer out.
  $legacyMbr = (-not $ready) -and ($uefi -eq $false) -and ($ds.Style -eq 'MBR') -and ($cpuOk -ne $false) -and $ramOk -and ($diskOk -ne $false) -and ($tpm2 -ne $false) -and
               (-not $byWindows -or -not @($redText | Where-Object { $_ -notmatch 'UEFI|Secure Boot|TPM' }).Count)
  [pscustomobject]@{ Ready = $ready; SettingOnly = [bool]$settingOnly; LegacyMbr = [bool]$legacyMbr; Details = ($items -join "`n"); ByWindows = $byWindows }
}

Invoke-Check (L 'Windows version and support' 'Windows-version och support') @('base') {
  $build = [int]"$($OS.BuildNumber)"
  $cap = "$($OS.Caption)"
  $isLtsc = $cap -match 'LTSC|LTSB'
  $isIot = $cap -match 'IoT'
  $isEnt = $cap -match 'Enterprise|Education'
  $isWin10 = $build -lt 22000
  $title = L 'Windows support' 'Windows-support'
  $row = $null; $end = $null; $name = ''
  if ($isLtsc) { $row = $WinLtsc | Where-Object { $_.Build -eq $build } | Select-Object -First 1; if ($row) { $end = $(if ($isIot) { $row.Iot } else { $row.Ltsc }) } }
  if (-not $row) { $row = $WinLifecycle | Where-Object { $_.Build -eq $build } | Select-Object -First 1; if ($row) { $end = $(if ($isEnt) { $row.Ent } else { $row.Home }) } }
  # A build missing from the table that is newer than every version whose support has ended is a version this copy of the tool
  # does not know yet (a new release, an Insider build): never call that unsupported.
  $lifeDate = [datetime]::ParseExact($LifecycleUpdated, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
  $endedBuilds = @($WinLifecycle | Where-Object { [datetime]::ParseExact($(if ($isEnt) { $_.Ent } else { $_.Home }), 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) -lt $lifeDate } | ForEach-Object { $_.Build })
  $lastEnded = ($endedBuilds | Measure-Object -Maximum).Maximum
  $stale = ($Now - $lifeDate).TotalDays -gt 548
  $staleNote = $(if ($stale) { L " (The tool's list of support dates is from $LifecycleUpdated, so check Microsoft's Windows release information.)" " (Verktygets lista med supportdatum är från $LifecycleUpdated, så kontrollera Microsofts versionsinformation för Windows.)" })
  if ($row) { $name = $row.Name }
  elseif ($build -gt $lastEnded) {
    Add-Finding -Area 'System' -Title $title -Status Info -Text (L "$cap (build $build) is a version this tool does not know, so its support date is not checked. Settings > Windows Update shows whether it still gets updates." "$cap (build $build) är en version verktyget inte känner till, så supportdatumet kontrolleras inte. Inställningar > Windows Update visar om den fortfarande får uppdateringar.")
    return
  } else { $name = $(if ($isWin10) { "Windows 10 (build $build)" } else { "Windows 11 (build $build)" }) }

  $endDate = $null
  if ($end) { $endDate = [datetime]::ParseExact($end, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) }
  $ended = (-not $endDate) -or ($Now.Date -gt $endDate)
  if (-not $ended) {
    $days = [int]($endDate - $Now.Date).TotalDays
    $soon = $days -le 90
    Add-Finding -Area 'System' -Title $title -Status $(if ($soon -or $stale) { 'Info' } else { 'OK' }) -Weight 3 `
      -Text ((L "$cap ($name) gets security updates until {0}{1}.{2}" "$cap ($name) får säkerhetsuppdateringar till {0}{1}.{2}") -f $end, $(if ($soon) { L " - in $days days" " - om $days dagar" }), $staleNote) `
      -Fix $(if ($soon) { L 'Install the next Windows version via Windows Update before then (Settings > Windows Update).' 'Installera nästa Windows-version via Windows Update innan dess (Inställningar > Windows Update).' })
    return
  }
  $endTxt = $(if ($end) { (L "ended $end" "upphörde $end") } else { L 'ended long ago' 'upphörde för länge sedan' })
  $base = L "$cap ($name) no longer gets security updates: support $endTxt. The computer is exposed to new security holes." "$cap ($name) får inte längre säkerhetsuppdateringar: supporten $endTxt. Datorn är öppen för nya säkerhetshål."
  if (-not $isWin10) {
    Add-Finding -Area 'System' -Title $title -Status Warning -Weight 6 -Text $base `
      -Fix (L 'Install the newest Windows 11 version via Windows Update (Settings > Windows Update). It is free and keeps files and programs.' 'Installera den senaste Windows 11-versionen via Windows Update (Inställningar > Windows Update). Det är gratis och behåller filer och program.')
    return
  }
  # Windows 10: paid Extended Security Updates?
  $esu = @(Get-CimInstance SoftwareLicensingProduct -Filter "Name like '%ESU%' and LicenseStatus=1" | Where-Object { "$($_.Name)" -match 'ESU' -and "$($_.LicenseStatus)" -eq '1' -and $_.PartialProductKey })
  $esuEnd = $null
  foreach ($e in $esu) { if ("$($e.Name)" -match 'Year\s*(\d)') { $y = [int]$Matches[1]; if ($EsuYearEnd.ContainsKey($y) -and ((-not $esuEnd) -or $EsuYearEnd[$y] -gt $esuEnd)) { $esuEnd = $EsuYearEnd[$y] } } }
  $rd = Get-Win11Readiness
  $upg = $(if ($rd.Ready -eq $true) { L ' The computer meets the Windows 11 requirements, so it can be upgraded for free.' ' Datorn uppfyller kraven för Windows 11, så den kan uppgraderas gratis.' }
           elseif ($rd.SettingOnly) { L ' The computer can run Windows 11 once Secure Boot/TPM is turned on in the BIOS settings.' ' Datorn kan köra Windows 11 när Secure Boot/TPM slås på i BIOS-inställningarna.' }
           elseif ($rd.LegacyMbr) { L ' The system disk is MBR and the computer boots in Legacy/CSM mode, which is why Windows 11 is not offered. It can be fixed without reinstalling: convert the disk to GPT and switch to UEFI (see what to do).' ' Systemdisken är MBR och datorn startar i Legacy/CSM-läge, och därför erbjuds inte Windows 11. Det går att fixa utan ominstallation: konvertera disken till GPT och byt till UEFI (se vad du ska göra).' }
           elseif ($rd.Ready -eq $false) { L ' The computer cannot run Windows 11 (see details).' ' Datorn kan inte köra Windows 11 (se detaljer).' }
           else { L ' Whether it can run Windows 11 could not be determined (see details).' ' Om den klarar Windows 11 gick inte att avgöra (se detaljer).' })
  $fix = $(if ($rd.Ready -eq $true) { L 'Upgrade to Windows 11 via Windows Update, or ask IT to do it. Files and programs are kept.' 'Uppgradera till Windows 11 via Windows Update, eller be IT göra det. Filer och program behålls.' }
           elseif ($rd.SettingOnly) { L 'IT: turn on Secure Boot (and TPM/PTT/fTPM if it is off) in the BIOS/UEFI settings, then upgrade to Windows 11 via Windows Update.' 'IT: slå på Secure Boot (och TPM/PTT/fTPM om den är av) i BIOS/UEFI-inställningarna och uppgradera sedan till Windows 11 via Windows Update.' }
           elseif ($rd.LegacyMbr) { L 'IT: back up first. In an admin Command Prompt run mbr2gpt /validate /allowFullOS, then mbr2gpt /convert /allowFullOS. Right after, restart into the BIOS/UEFI settings, turn CSM/Legacy off and UEFI on (Secure Boot too), then upgrade via Windows Update. D.U.B.A.R. never runs mbr2gpt itself.' 'IT: ta backup först. I en Kommandotolk som admin kör mbr2gpt /validate /allowFullOS och sedan mbr2gpt /convert /allowFullOS. Starta direkt efteråt om till BIOS/UEFI-inställningarna, slå av CSM/Legacy och slå på UEFI (och Secure Boot), och uppgradera sedan via Windows Update. D.U.B.A.R. kör aldrig mbr2gpt själv.' }
           elseif ($rd.Ready -eq $false) { L 'Plan to replace the computer, or buy Extended Security Updates (ESU) for Windows 10 as a stopgap. Contact IT.' 'Planera byte av datorn, eller köp förlängda säkerhetsuppdateringar (ESU) för Windows 10 som tillfällig lösning. Kontakta IT.' }
           else { L "Run Microsoft's PC Health Check app, or run D.U.B.A.R. as admin for a full reading. Contact IT." 'Kör Microsofts app PC Hälsokontroll, eller kör D.U.B.A.R. som admin för en fullständig avläsning. Kontakta IT.' })
  if ($esuEnd -and $Now.Date -le [datetime]::ParseExact($esuEnd, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)) {
    Add-Finding -Area 'System' -Title $title -Status Info -Weight 3 -Details $rd.Details `
      -Text ((L "$cap gets security updates through a paid ESU licence until {0}. Plan for Windows 11 before then.{1}" "$cap får säkerhetsuppdateringar genom en betald ESU-licens till {0}. Planera för Windows 11 innan dess.{1}") -f $esuEnd, $upg) -Fix $fix
    return
  }
  Add-Finding -Area 'System' -Title $title -Status Warning -Weight 6 -Text ($base + $upg) -Fix $fix -Details $rd.Details
}

Invoke-Check (L 'Detect identity and management' 'Avkänning av inloggning och hantering') @('base') {
  # dsregcmd is read once here; later checks can reuse $script:DsReg
  $dsRaw = dsregcmd /status
  $script:DsRegRaw = $dsRaw
  $script:DsReg = @{}
  foreach ($dl in $dsRaw) { if ($dl -match '^\s*([A-Za-z]+)\s*:\s*(.*)$') { $script:DsReg[$Matches[1]] = $Matches[2].Trim() } }

  $idKind = 'unknown'
  if ($script:DsReg['AzureAdJoined'] -eq 'YES') { $idKind = 'entra_joined' }
  elseif ($script:DsReg['DomainJoined'] -eq 'YES') { $idKind = 'ad' }
  elseif ($script:DsReg['WorkplaceJoined'] -eq 'YES') { $idKind = 'entra_registered' }
  # Microsoft-account logins also end up as 'local' with this heuristic (account domain = computer name)
  elseif ("$RunAsUser" -match '^([^\\]+)\\' -and $Matches[1] -ieq "$env:COMPUTERNAME") { $idKind = 'local' }

  # Management: only finished enrollments (EnrollmentState 1) count. The vendor comes from the server host name.
  $mgmt = 'none'; $mgmtServer = ''
  $enrolled = @(Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Enrollments' | ForEach-Object { Get-ItemProperty $_.PSPath } |
    Where-Object { $_.EnrollmentState -eq 1 -and ($_.ProviderID -or $_.DiscoveryServiceFullURL -or $_.EnrollmentServerUrl) } |
    # Windows creates its own enrollments (provisioning and trust: Deploy/Cloud/Local Authority), also on Windows Home. They are not management.
    Where-Object { "$($_.ProviderID)" -notin 'Deploy Authority', 'Cloud Authority', 'Local Authority' })
  foreach ($en in $enrolled) {
    $url = $(if ($en.DiscoveryServiceFullURL) { "$($en.DiscoveryServiceFullURL)" } else { "$($en.EnrollmentServerUrl)" })
    $hostName = ''
    try { if ($url) { $hostName = ([Uri]$url).Host } } catch { $hostName = '' }
    $vendor = ''
    if ($hostName) { foreach ($k in $MdmVendors.Keys) { if ($hostName -like "*$k*") { $vendor = $MdmVendors[$k]; break } } }
    if ($vendor) { $mgmt = $vendor; $mgmtServer = $hostName; break }
    if ($hostName) { if ($mgmt -eq 'none') { $mgmt = 'other'; $mgmtServer = $hostName }; continue }
    if ($mgmt -ne 'none') { continue }
    # No readable host: a finished enrollment still means managed. Show the raw URL, or the ProviderID when there is no URL.
    if ($url) { $mgmt = 'other'; $mgmtServer = $url }
    elseif ($en.ProviderID -eq 'MS DM Server') { $mgmt = 'intune' }
    else { $mgmt = 'other'; $mgmtServer = "$($en.ProviderID)" }
  }

  $cloudList = @()
  if ((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration') -or $env:OneDriveCommercial -or $idKind -like 'entra_*') { $cloudList += 'm365' }
  if ((Test-Path 'HKLM:\SOFTWARE\Google\DriveFS') -or (Test-Path 'HKLM:\SOFTWARE\Google\GCPW')) { $cloudList += 'google_workspace' }

  $script:Detected.identity = $idKind
  $script:Detected.management = $mgmt
  $script:Detected.management_server = $mgmtServer
  $script:Detected.cloud = @($cloudList)
}

Invoke-Check (L 'Pending restart' 'Väntande omstart') @('base') {
  $pending = @()
  if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $pending += (L 'Windows components' 'Windows-komponenter') }
  if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $pending += 'Windows Update' }
  if ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager').PendingFileRenameOperations) { $pending += (L 'files replaced at restart' 'filer som byts vid omstart') }
  if ($pending.Count) {
    Add-Finding -Area 'System' -Title (L 'A restart is pending' 'En omstart väntar') -Status Warning -Weight 8 -Tags $AllTags `
      -Text ((L "Windows is waiting for a restart to finish: {0}. Drivers and updates are not fully installed until then." "Windows väntar på omstart för att bli klar med: {0}. Drivrutiner och uppdateringar är inte helt installerade förrän dess.") -f ($pending -join ', ')) `
      -Fix (L 'Save your work and choose Start > Power > Update and restart / Restart.' 'Spara arbetet och välj Start > Ström > Uppdatera och starta om / Starta om.')
  } else { Add-Finding -Area 'System' -Title (L 'A restart is pending' 'En omstart väntar') -Status OK -Text (L 'No restart is pending.' 'Ingen omstart väntar.') }
}

Invoke-Check (L 'Disk space' 'Diskutrymme') @('base') {
  $c = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
  $pct = [math]::Round(100 * $c.FreeSpace / $c.Size, 0)
  $txt = (L '{0:N0} GB free of {1:N0} GB ({2} %).' '{0:N0} GB ledigt av {1:N0} GB ({2} %).') -f ($c.FreeSpace/1GB), ($c.Size/1GB), $pct
  if ($pct -lt 10 -or $c.FreeSpace -lt 10GB) {
    Add-Finding -Area 'System' -Title (L 'Free disk space on C:' 'Ledigt diskutrymme på C:') -Status Error -Weight 7 -Tags @('slow','office') -Text (L "The disk is almost full. $txt This makes the computer slow and can block updates." "Disken är nästan full. $txt Det gör datorn långsam och kan stoppa uppdateringar.") `
      -Fix (L 'Settings > System > Storage > Cleanup recommendations. Empty Downloads and the Recycle Bin.' 'Inställningar > System > Lagring > Rensningsrekommendationer. Töm Hämtade filer och papperskorgen.')
  } elseif ($pct -lt 20) {
    Add-Finding -Area 'System' -Title (L 'Free disk space on C:' 'Ledigt diskutrymme på C:') -Status Warning -Tags @('slow') -Text (L "Low on free space. $txt" "Lite ledigt utrymme. $txt") -Fix (L 'Clean up via Settings > System > Storage.' 'Rensa via Inställningar > System > Lagring.')
  } else { Add-Finding -Area 'System' -Title (L 'Free disk space on C:' 'Ledigt diskutrymme på C:') -Status OK -Text $txt }
}

Invoke-Check (L 'Disk health (SMART)' 'Diskens hälsa (SMART)') @('base') {
  $disks = @(Get-PhysicalDisk)
  $bad = @($disks | Where-Object { $_.HealthStatus -ne 'Healthy' })
  $det = ($disks | ForEach-Object {
    $r = $_ | Get-StorageReliabilityCounter
    $extra = if ($r) { (L " - wear $($r.Wear) %, temp $($r.Temperature) C, uncorrected read errors $($r.ReadErrorsUncorrected)" " - slitage $($r.Wear) %, temp $($r.Temperature) C, läsfel $($r.ReadErrorsUncorrected)") } else { '' }
    "$($_.FriendlyName) ($($_.MediaType)): $($_.HealthStatus)$extra"
  }) -join "`n"
  if ($bad.Count) {
    Add-Finding -Area 'System' -Title (L 'Disk health' 'Diskens hälsa') -Status Error -Weight 9 -Tags @('slow') -Text (L 'Windows reports that the disk is not healthy. It may be about to fail.' 'Windows rapporterar att disken inte är frisk. Den kan vara på väg att gå sönder.') `
      -Fix (L 'Make sure everything important is backed up (e.g. OneDrive). Contact IT about replacing the disk.' 'Se till att allt viktigt är säkerhetskopierat (t.ex. i OneDrive). Kontakta IT om byte av disk.') -Details $det
  } else { Add-Finding -Area 'System' -Title (L 'Disk health' 'Diskens hälsa') -Status OK -Text (L 'The disk reports as healthy.' 'Disken rapporteras som frisk.') -Details $det }
  if (-not $IsAdmin) { Add-Finding -Area 'System' -Title (L 'Detailed disk stats (wear, temperature)' 'Detaljerad diskstatistik (slitage, temperatur)') -Status Skipped -Admin -Text (L 'Reading wear and temperature needs admin.' 'Kräver admin för att läsa slitage och temperatur.') }
}

Invoke-Check (L 'Clock and time sync' 'Klocka och tidssynk') @('base') {
  $diff = $null
  try {
    $dateHeader = $null
    try {
      $r = Invoke-WebRequest -Uri 'https://login.microsoftonline.com' -Method Head -UseBasicParsing -TimeoutSec 8 -ErrorAction Stop
      $dateHeader = "$($r.Headers['Date'])"
    } catch {
      # A 4xx/5xx answer still carries the server's Date header
      if ($_.Exception.Response) { $dateHeader = "$($_.Exception.Response.Headers['Date'])" }
    }
    if ($dateHeader) {
      $server = [DateTimeOffset]::ParseExact($dateHeader, 'r', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal).UtcDateTime
      $diff = [math]::Round(([datetime]::UtcNow - $server).TotalSeconds, 0)
    }
  } catch {}
  $script:ClockDiff = $diff
  $tz = (Get-TimeZone).DisplayName
  Save-Log (L 'timesync.txt' 'tidssynk.txt') (w32tm /query /status 2>&1)
  if ($null -eq $diff) {
    Add-Finding -Area 'System' -Title (L 'Clock is correct' 'Klockan går rätt') -Status Info -Text (L "Could not compare with internet time (no connection?). Time zone: $tz" "Kunde inte jämföra med internettid (ingen anslutning?). Tidszon: $tz")
  } elseif ([math]::Abs($diff) -gt 300) {
    Add-Finding -Area 'System' -Title (L 'Clock is correct' 'Klockan går rätt') -Status Error -Weight 9 -Tags @('signin','office','network') -Id 'CLOCK_OFF' `
      -Text (L "The clock is $diff seconds off from Microsoft's servers. A wrong clock causes strange errors with sign-in, MFA and certificates." "Datorns klocka skiljer sig $diff sekunder från Microsofts servrar. Fel tid ger konstiga fel vid inloggning, MFA och certifikat.") `
      -Fix (L 'Settings > Time & language > Date & time > turn on "Set time automatically" and click "Sync now".' 'Inställningar > Tid och språk > Datum och tid > slå på "Ange tid automatiskt" och klicka "Synkronisera nu".')
    $script:ClockFinding = $script:Findings[$script:Findings.Count - 1]
  } elseif ([math]::Abs($diff) -gt 60) {
    Add-Finding -Area 'System' -Title (L 'Clock is correct' 'Klockan går rätt') -Status Warning -Tags @('signin') -Id 'CLOCK_OFF' -Text (L "The clock is $diff seconds off." "Klockan skiljer $diff sekunder.") -Fix (L 'Settings > Time & language > Sync now.' 'Inställningar > Tid och språk > Synkronisera nu.')
  } else { Add-Finding -Area 'System' -Title (L 'Clock is correct' 'Klockan går rätt') -Status OK -Text (L "The clock is correct (off by $diff s). Time zone: $tz" "Klockan stämmer (skillnad $diff s). Tidszon: $tz") }
}

Invoke-Check (L 'Important services' 'Viktiga tjänster') @('base') {
  $svcs = [ordered]@{
    'Audiosrv'=(L 'Windows Audio' 'Windows-ljud'); 'AudioEndpointBuilder'=(L 'Windows Audio Endpoint Builder' 'Byggare av ljudslutpunkter'); 'Winmgmt'=(L 'WMI (system information)' 'WMI (systeminformation)');
    'wuauserv'='Windows Update'; 'Dnscache'=(L 'DNS Client' 'DNS-klient'); 'Spooler'=(L 'Print Spooler' 'Utskriftshanterare'); 'BITS'=(L 'Background Intelligent Transfer (BITS)' 'Bakgrundsöverföring (BITS)')
  }
  $tagMap = @{ 'Audiosrv'=@('audio'); 'AudioEndpointBuilder'=@('audio'); 'Winmgmt'=@('display','keys','slow'); 'wuauserv'=@('display','audio','keys'); 'Dnscache'=@('network','office','signin'); 'Spooler'=@('printer'); 'BITS'=@('office') }
  # These should always be running. Windows Update and BITS start on demand, so for them it's enough that they aren't disabled.
  $mustRun = 'Audiosrv','AudioEndpointBuilder','Winmgmt','Dnscache','Spooler'
  $lines = @()
  foreach ($k in $svcs.Keys) {
    $s = Get-Svc $k
    if (-not $s) { continue }
    $lines += (L "{0} ({1}): {2}, startup: {3}" "{0} ({1}): {2}, start: {3}") -f $svcs[$k], $k, $s.Status, $s.StartType
    $problem = ($s.StartType -eq 'Disabled') -or (($k -in $mustRun) -and $s.Status -ne 'Running')
    if ($problem) {
      $svcId = $(if ($s.StartType -eq 'Disabled') { 'SVC_DISABLED_' } else { 'SVC_STOPPED_' }) + $k.ToUpperInvariant()
      Add-Finding -Area (L 'Services' 'Tjänster') -Title (L "Service: $($svcs[$k])" "Tjänsten $($svcs[$k])") -Status Error -Weight 9 -Tags $tagMap[$k] -Id $svcId `
        -Text (L "The service $k is $($s.Status) (startup: $($s.StartType)). It is needed for this to work." "Tjänsten $k är $($s.Status) (start: $($s.StartType)). Den behövs för att det ska fungera.") `
        -Fix (L "Restart the computer. If that doesn't help: open services.msc, find $k and start it (needs admin). Check with IT first." "Starta om datorn. Hjälper inte det: öppna services.msc, leta upp $k och starta den (kräver admin). Stäm av med IT först.")
    }
  }
  Add-Finding -Area (L 'Services' 'Tjänster') -Title (L 'Overview of important services' 'Översikt viktiga tjänster') -Status Info -Text (L 'Status of the services this tool cares about.' 'Status för de tjänster verktyget bryr sig om.') -Details ($lines -join "`n")
}

# Group policy not refreshed (1.7): only on a computer joined to an on-prem domain. Reads when the computer policy was last applied.
Invoke-Check (L 'Group Policy refresh' 'Uppdatering av grupprincip') @('signin','office','network') {
  if (-not $CS.PartOfDomain) { return }
  $gp = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Group Policy\State\Machine\Extension-List\{00000000-0000-0000-0000-000000000000}' -ErrorAction SilentlyContinue
  $applied = $null
  if ($gp -and $null -ne $gp.EndTimeLo -and $null -ne $gp.EndTimeHi) {
    try {
      # the registry DWORDs can come back as negative Int32
      $gLo = [int64]$gp.EndTimeLo; if ($gLo -lt 0) { $gLo += 4294967296 }
      $gHi = [int64]$gp.EndTimeHi; if ($gHi -lt 0) { $gHi += 4294967296 }
      $applied = [datetime]::FromFileTime(($gHi * 4294967296) + $gLo)
    } catch {}
  }
  $area = L 'Policies' 'Policyer'
  $title = L 'Group Policy is up to date' 'Grupprincipen är uppdaterad'
  if (-not $applied) {
    Add-Finding -Area $area -Title $title -Status Info -Text (L 'The computer is joined to a domain, but the time of the last Group Policy refresh could not be read.' 'Datorn är ansluten till en domän, men tiden för senaste uppdatering av grupprincip gick inte att läsa.')
    return
  }
  $days = [int][math]::Round(($Now - $applied).TotalDays, 0)
  if ($days -gt 7) {
    Add-Finding -Area $area -Title $title -Status Warning -Weight 6 -Tags @('signin','office','network') -Id 'GPO_STALE' `
      -Text (L "Group Policy was last applied $days days ago ($($applied.ToString('yyyy-MM-dd'))). Settings and permissions from the domain may be out of date. This often means the computer has not reached the domain controller (VPN or office network)." "Grupprincipen uppdaterades senast för $days dagar sedan ($($applied.ToString('yyyy-MM-dd'))). Inställningar och behörigheter från domänen kan vara gamla. Det beror ofta på att datorn inte når domänkontrollanten (VPN eller kontorsnätet).") `
      -Fix (L 'Connect to the office network or VPN, restart the computer and sign in again. If it still is old, ask IT to run gpupdate /force.' 'Anslut till kontorsnätet eller VPN, starta om datorn och logga in igen. Är den fortfarande gammal, be IT köra gpupdate /force.')
  } else {
    Add-Finding -Area $area -Title $title -Status OK -Text (L "Group Policy was last applied $days days ago." "Grupprincipen uppdaterades senast för $days dagar sedan.")
  }
}

Invoke-Check (L 'Devices with errors in Device Manager' 'Enheter med fel i Enhetshanteraren') @('base') {
  $bad = @($AllPnp | Where-Object { $_.ConfigManagerErrorCode -and $_.ConfigManagerErrorCode -ne 0 -and $_.ConfigManagerErrorCode -ne 45 })
  if (-not $bad.Count) { Add-Finding -Area (L 'Drivers' 'Drivrutiner') -Title (L 'Devices with errors in Device Manager' 'Enheter med fel i Enhetshanteraren') -Status OK -Text (L 'No devices with a yellow warning triangle.' 'Inga enheter har gul varningstriangel.'); return }
  foreach ($d in $bad) {
    $code = [int]$d.ConfigManagerErrorCode
    $why = if ($PnpErrors.ContainsKey($code)) { $PnpErrors[$code] } else { (L "has error code $code" "har felkod $code") }
    $cls = "$($d.PNPClass)"
    $tags = switch -Regex ($cls) { '^(MEDIA|AudioEndpoint)$' {@('audio')} '^(Display|Monitor)$' {@('display')} '^(HIDClass|Keyboard|System|SoftwareComponent|Extension)$' {@('keys','display','audio')} '^Net$' {@('network')} '^(Printer|PrintQueue)$' {@('printer')} '^(Bluetooth)$' {@('bluetooth','audio')} '^(Camera|Image)$' {@('camera')} '^Biometric$' {@('signin','camera')} default {@('all')} }
    $name = if ($d.Name) { $d.Name } else { $d.DeviceID }
    Add-Finding -Area (L 'Drivers' 'Drivrutiner') -Title (L "Device with error: $name" "Enhet med fel: $name") -Status $(if ($code -eq 22) {'Warning'} else {'Error'}) -Weight 8 -Tags $tags `
      -Text (L "The device '$name' (class $cls) $why (error code $code)." "Enheten '$name' (klass $cls) $why (felkod $code).") `
      -Fix $(if ($code -eq 22) { (L 'The device is disabled. Right-click it in Device Manager > Enable device (may need admin).' 'Enheten är avstängd. Högerklicka på den i Enhetshanteraren > Aktivera enhet (kan kräva admin).') } else { (L 'Run Windows Update > Advanced options > Optional updates, and the manufacturer''s update tool. If that doesn''t help: uninstall the device in Device Manager and restart (needs admin).' 'Kör Windows Update > Avancerade alternativ > Valfria uppdateringar, och tillverkarens uppdateringsverktyg. Hjälper det inte: avinstallera enheten i Enhetshanteraren och starta om (kräver admin).') }) `
      -Details "DeviceID: $($d.DeviceID)"
  }
}

# ================================================================= TIMELINE (always)
Invoke-Check (L 'What changed in the last 30 days' 'Vad har ändrats senaste 30 dagarna') @('base') {
  $since = $Now.AddDays(-30)
  Get-HotFix | Where-Object { $_.InstalledOn -and $_.InstalledOn -gt $since } | ForEach-Object { Add-Event $_.InstalledOn (L 'Update' 'Uppdatering') "$($_.HotFixID) $($_.Description)" }
  # Windows Update (including drivers delivered through WU)
  Get-WinEvent -FilterHashtable @{ LogName='System'; ProviderName='Microsoft-Windows-WindowsUpdateClient'; Id=19; StartTime=$since } -MaxEvents 200 |
    ForEach-Object { $t = ($_.Properties | Select-Object -First 1).Value; Add-Event $_.TimeCreated (L 'Update' 'Uppdatering') (L "Installed: $t" "Installerad: $t") }
  Get-WinEvent -FilterHashtable @{ LogName='System'; ProviderName='Microsoft-Windows-WindowsUpdateClient'; Id=20; StartTime=$since } -MaxEvents 50 |
    ForEach-Object { $t = ($_.Properties | Select-Object -First 1).Value; Add-Event $_.TimeCreated (L 'Failed' 'Fel') (L "Update failed: $t" "Uppdatering misslyckades: $t") }
  # Drivers installed
  Get-WinEvent -FilterHashtable @{ LogName='System'; ProviderName='Microsoft-Windows-UserPnp'; Id=20001,20003; StartTime=$since } -MaxEvents 200 |
    ForEach-Object { $m = ($_.Message -split "`r?`n")[0]; Add-Event $_.TimeCreated (L 'Driver' 'Drivrutin') $m }
  # Programs
  Get-WinEvent -FilterHashtable @{ LogName='Application'; ProviderName='MsiInstaller'; Id=11707,11724,1033; StartTime=$since } -MaxEvents 200 |
    ForEach-Object { $m = ($_.Message -split "`r?`n")[0]; Add-Event $_.TimeCreated 'Program' $m }
  foreach ($p in $Programs) {
    $d = [datetime]::MinValue
    if ($p.InstallDate -and [datetime]::TryParseExact("$($p.InstallDate)", 'yyyyMMdd', $null, 'None', [ref]$d) -and $d -gt $since) { Add-Event $d 'Program' (L "Installed/updated: $($p.DisplayName) $($p.DisplayVersion)" "Installerat/uppdaterat: $($p.DisplayName) $($p.DisplayVersion)") }
  }
  # Crashes, blue screens, unexpected shutdowns
  Get-WinEvent -FilterHashtable @{ LogName='System'; Id=41; ProviderName='Microsoft-Windows-Kernel-Power'; StartTime=$since } -MaxEvents 50 | ForEach-Object { Add-Event $_.TimeCreated (L 'Crash' 'Krasch') (L 'Unexpected shutdown (power loss, freeze or blue screen)' 'Datorn stängdes av oväntat (strömavbrott, frysning eller blåskärm)') }
  Get-WinEvent -FilterHashtable @{ LogName='System'; Id=1001; ProviderName='Microsoft-Windows-WER-SystemErrorReporting'; StartTime=$since } -MaxEvents 50 | ForEach-Object { Add-Event $_.TimeCreated (L 'Crash' 'Krasch') (L 'Blue screen (BugCheck)' 'Blåskärm (BugCheck)') }
  # Hardware errors reported by the processor, memory or PCIe (WHEA): errors and critical only, corrected ones are too many for the list
  Get-WinEvent -FilterHashtable @{ LogName='System'; ProviderName='Microsoft-Windows-WHEA-Logger'; Level=1,2; StartTime=$since } -MaxEvents 50 |
    ForEach-Object { Add-Event $_.TimeCreated (L 'Hardware' 'Hårdvara') (L "Hardware error reported by Windows (WHEA, event $($_.Id))" "Hårdvarufel rapporterat av Windows (WHEA, händelse $($_.Id))") }
  Get-WinEvent -FilterHashtable @{ LogName='Application'; Id=1000; ProviderName='Application Error'; StartTime=$since } -MaxEvents 300 |
    ForEach-Object { $app = ($_.Properties | Select-Object -First 1).Value; Add-Event $_.TimeCreated (L 'Crash' 'Krasch') (L "App crashed: $app" "Programmet $app kraschade") }

  $tl = @($script:Timeline)
  $crash = @($tl | Where-Object { $_.Type -eq (L 'Crash' 'Krasch') })
  $bsod = @($crash | Where-Object { $_.Text -like (L 'Blue screen*' 'Blåskärm*') -or $_.Text -like (L 'Unexpected shutdown*' 'Datorn stängdes*') })
  if ($bsod.Count -ge 2) {
    Add-Finding -Area (L 'Stability' 'Stabilitet') -Title (L 'Blue screens and unexpected shutdowns' 'Blåskärmar och oväntade avstängningar') -Status Error -Weight 7 -Tags @('slow','audio','display') `
      -Text (L "$($bsod.Count) blue screens / unexpected shutdowns in the last 30 days. Usually a driver or hardware." "$($bsod.Count) blåskärmar/oväntade avstängningar senaste 30 dagarna. Ofta en drivrutin eller hårdvara.") `
      -Fix (L 'Check the timeline: did it start after a new driver or update? Update drivers and BIOS with the manufacturer''s tool.' 'Se tidslinjen: hände det efter en ny drivrutin eller uppdatering? Uppdatera drivrutiner och BIOS via tillverkarens verktyg.')
  } else { Add-Finding -Area (L 'Stability' 'Stabilitet') -Title (L 'Blue screens and unexpected shutdowns' 'Blåskärmar och oväntade avstängningar') -Status OK -Text (L "$($bsod.Count) in the last 30 days." "$($bsod.Count) st senaste 30 dagarna.") }
  $appCrash = @($crash | Where-Object { $_.Text -like (L 'App crashed*' 'Programmet*') })
  if ($appCrash.Count -ge 5) {
    $top = $appCrash | Group-Object Text | Sort-Object Count -Descending | Select-Object -First 5 | ForEach-Object { (L "$($_.Count)x: $($_.Name)" "$($_.Count) ggr: $($_.Name)") }
    Add-Finding -Area (L 'Stability' 'Stabilitet') -Title (L 'Apps that crash' 'Program som kraschar') -Status Warning -Tags @('office','slow') -Text (L "$($appCrash.Count) app crashes in the last 30 days." "$($appCrash.Count) programkrascher senaste 30 dagarna.") -Details ($top -join "`n") -Fix (L 'Update or repair the app that crashes the most.' 'Uppdatera eller reparera programmet som kraschar mest.')
  }
  $md = @(Get-ChildItem 'C:\Windows\Minidump' -Filter *.dmp)
  if ($md.Count) { Add-Finding -Area (L 'Stability' 'Stabilitet') -Title (L 'Blue screen memory dumps' 'Minnesdumpar från blåskärmar') -Status Info -Text (L "$($md.Count) dump files in C:\Windows\Minidump (latest $($md | Sort-Object LastWriteTime | Select-Object -Last 1 | ForEach-Object { $_.LastWriteTime.ToString('yyyy-MM-dd') }))." "$($md.Count) dumpfiler finns i C:\Windows\Minidump (senaste $($md | Sort-Object LastWriteTime | Select-Object -Last 1 | ForEach-Object { $_.LastWriteTime.ToString('yyyy-MM-dd') })).") }
  elseif (-not $IsAdmin) { Add-Finding -Area (L 'Stability' 'Stabilitet') -Title (L 'Blue screen memory dumps' 'Minnesdumpar från blåskärmar') -Status Skipped -Admin -Text (L 'C:\Windows\Minidump can only be read as admin.' 'Mappen C:\Windows\Minidump kan bara läsas som admin.') }
}

# ================================================================= MANUFACTURER
Invoke-Check (L 'Manufacturer drivers and tools' 'Tillverkarens drivrutiner och verktyg') @('audio','display','keys','all') {
  $progNames = ($Programs | ForEach-Object { $_.DisplayName }) -join '|'
  $pnpNames  = ($AllPnp | ForEach-Object { $_.Name }) -join '|'
  $appx = @(Get-AppxPackage | ForEach-Object { $_.Name })
  function Has($pattern) { return ($progNames -match $pattern) -or ($pnpNames -match $pattern) }

  $v = $Vendor.ToUpper()
  $checks = @()  # @(name, found, explanation)
  if ($v -match 'ASUS') {
    $checks += ,@('ASUS System Control Interface', (Has 'ASUS System Control Interface'), (L 'Controls Fn keys, brightness, keyboard backlight and power modes.' 'Styr Fn-tangenter, ljusstyrka, tangentbordsbelysning och strömlägen.'))
    $checks += ,@('MyASUS', (($appx -match 'ASUSPCAssistant').Count -gt 0), (L 'ASUS app for drivers and updates.' 'ASUS app för drivrutiner och uppdateringar.'))
    $tool = (L 'Open MyASUS > Customer Support > Live Update and install everything. No MyASUS? Get it from the Microsoft Store or asus.com/support for the model ' 'Öppna MyASUS > Kundsupport > Live Update och installera allt. Saknas MyASUS: hämta den från Microsoft Store eller asus.com/support för modellen ') + $CS.Model + '.'
  } elseif ($v -match 'DELL') {
    $checks += ,@((L 'Dell Command | Update or SupportAssist' 'Dell Command | Update eller SupportAssist'), (Has 'Dell Command|SupportAssist'), (L 'Dell''s tools for drivers and BIOS.' 'Dells verktyg för drivrutiner och BIOS.'))
    $tool = (L 'Run Dell Command | Update (or SupportAssist) and install all drivers and BIOS.' 'Kör Dell Command | Update (eller SupportAssist) och installera alla drivrutiner och BIOS.')
  } elseif ($v -match 'HP|HEWLETT') {
    $checks += ,@('HP Hotkey Support', ((Has 'HP Hotkey') -or ($null -ne (Get-Svc 'HotKeyServiceUWP'))), (L 'Controls Fn keys and hotkeys on HP.' 'Styr Fn-tangenter och snabbtangenter på HP.'))
    $checks += ,@('HP Application Enabling Software', (Has 'HP Application Enabling|HP Application Driver'), (L 'Needed for HP keys and apps to work.' 'Behövs för att HP:s tangenter och appar ska fungera.'))
    $checks += ,@('HP Support Assistant / Image Assistant', (Has 'HP Support Assistant|HP Image Assistant'), (L 'HP''s tools for drivers.' 'HP:s verktyg för drivrutiner.'))
    $tool = (L 'Run HP Support Assistant (or HP Image Assistant) and install drivers.' 'Kör HP Support Assistant (eller HP Image Assistant) och installera drivrutiner.')
  } elseif ($v -match 'LENOVO') {
    $checks += ,@('Lenovo System Interface Foundation', ($null -ne (Get-Svc 'ImControllerService') -or (Has 'System Interface Foundation')), (L 'Needed for Fn keys and Lenovo Vantage.' 'Behövs för Fn-tangenter och Lenovo Vantage.'))
    $checks += ,@('Lenovo Hotkey / Vantage', ((Has 'Hotkey') -or (($appx -match 'LenovoCompanion|Vantage').Count -gt 0)), (L 'Controls hotkeys and settings.' 'Styr snabbtangenter och inställningar.'))
    $tool = (L 'Run Lenovo Vantage (or Lenovo System Update / Commercial Vantage) and install drivers.' 'Kör Lenovo Vantage (eller Lenovo System Update / Commercial Vantage) och installera drivrutiner.')
  } else {
    Add-Finding -Area (L 'Manufacturer' 'Tillverkare') -Title (L 'Manufacturer tools' 'Tillverkarens verktyg') -Status Info -Text (L "Manufacturer: $Vendor. This tool has no specific checks for this manufacturer." "Tillverkare: $Vendor. Verktyget har inga särskilda kontroller för den här tillverkaren.") -Fix (L 'Use the manufacturer''s support page for the model and Windows Update > Optional updates.' 'Använd tillverkarens supportsida för modellen och Windows Update > Valfria uppdateringar.')
    return
  }
  foreach ($c in $checks) {
    if ($c[1]) { Add-Finding -Area (L 'Manufacturer' 'Tillverkare') -Title $c[0] -Status OK -Text (L "Installed. $($c[2])" "Installerad. $($c[2])") }
    else {
      Add-Finding -Area (L 'Manufacturer' 'Tillverkare') -Title $c[0] -Status $(if ($c[0] -match 'Interface|Hotkey|Enabling') {'Error'} else {'Warning'}) -Weight $(if ($c[0] -match 'Interface|Hotkey|Enabling') {9} else {5}) -Tags @('keys','display','audio') -Only $(if ($c[0] -match 'Interface|Hotkey|Enabling') {'laptop'} else {''}) `
        -Text $(if ($IsLaptop -or $c[0] -match 'Interface|Hotkey|Enabling') { (L "Not found. $($c[2]) Without it the Fn keys for sound and brightness often don't work, even when the sliders in Windows do." "Hittades inte. $($c[2]) Utan den fungerar ofta inte Fn-tangenterna för ljud och ljusstyrka, även om reglagen i Windows fungerar.") } else { (L "Not found. $($c[2])" "Hittades inte. $($c[2])") }) -Fix $tool
    }
  }
}

# ================================================================= BRIGHTNESS / DISPLAY
Invoke-Check (L 'Graphics adapter' 'Bildskärmskort') @('display','slow','all') {
  $vc = @(Get-CimInstance Win32_VideoController)
  $det = ($vc | ForEach-Object { (L "$($_.Name) - driver $($_.DriverVersion) ($(if ($_.DriverDate) { ([datetime]$_.DriverDate).ToString('yyyy-MM-dd') }))" "$($_.Name) - drivrutin $($_.DriverVersion) ($(if ($_.DriverDate) { ([datetime]$_.DriverDate).ToString('yyyy-MM-dd') }))") }) -join "`n"
  $basic = @($vc | Where-Object { $_.Name -match 'Basic Display|Basic Render|Standard VGA|Microsoft Basic' })
  if ($basic.Count) {
    Add-Finding -Area (L 'Display' 'Skärm') -Title (L 'Correct graphics driver' 'Rätt drivrutin för bildskärmskortet') -Status Error -Weight 10 -Tags @('display','slow') `
      -Text (L 'Windows is using "Microsoft Basic Display Adapter". The real graphics driver (e.g. AMD Radeon, Intel or NVIDIA) is missing, and then brightness cannot be changed.' 'Windows använder "Microsoft Basic Display Adapter". Den riktiga grafikdrivrutinen (t.ex. AMD Radeon, Intel eller NVIDIA) saknas, och då går ljusstyrkan inte att ändra.') `
      -Fix (L 'Windows Update > Advanced options > Optional updates > Driver updates. Or the manufacturer''s tool (MyASUS, Dell Command Update, HP Support Assistant, Lenovo Vantage). Restart afterwards.' 'Windows Update > Avancerade alternativ > Valfria uppdateringar > Drivrutinsuppdateringar. Eller tillverkarens verktyg (MyASUS, Dell Command Update, HP Support Assistant, Lenovo Vantage). Starta om efteråt.') -Details $det
  } else { Add-Finding -Area (L 'Display' 'Skärm') -Title (L 'Correct graphics driver' 'Rätt drivrutin för bildskärmskortet') -Status OK -Text (L 'A proper graphics driver is installed.' 'Riktig grafikdrivrutin är installerad.') -Details $det }
}

Invoke-Check (L 'Brightness control support' 'Stöd för ljusstyrka') @('display','keys','all') {
  $br = @(Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorBrightness)
  $monitors = @(Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID | ForEach-Object { -join ($_.UserFriendlyName | Where-Object { $_ -gt 0 } | ForEach-Object { [char]$_ }) })
  $monTxt = (L "Displays: " "Skärmar: ") + ($(if ($monitors.Count) { $monitors -join ', ' } else { (L 'unknown' 'okänt') }))
  if ($br.Count) {
    $lvl = $br[0].CurrentBrightness
    Add-Finding -Area (L 'Display' 'Skärm') -Title (L 'Brightness can be controlled' 'Skärmen går att styra ljusstyrka på') -Status OK -Text (L "Windows can control the brightness. Current level: $lvl %." "Windows kan styra ljusstyrkan. Nuvarande nivå: $lvl %.") -Details $monTxt
    if ($lvl -le 5) { Add-Finding -Area (L 'Display' 'Skärm') -Title (L 'Brightness is almost zero' 'Ljusstyrkan är nästan noll') -Status Warning -Tags @('display') -Text (L "Brightness is $lvl %." "Ljusstyrkan är $lvl %.") -Fix (L 'Drag up the brightness slider in Quick Settings (click the battery/sound icon at the bottom right).' 'Dra upp ljusreglaget i snabbinställningarna (klicka på batteri-/ljudikonen nere till höger).') }
  } elseif ($IsLaptop) {
    Add-Finding -Area (L 'Display' 'Skärm') -Title (L 'Brightness can be controlled' 'Skärmen går att styra ljusstyrka på') -Status Error -Weight 9 -Tags @('display','keys') `
      -Text (L 'Windows cannot find a built-in display whose brightness it can control. This is almost always a missing graphics driver or manufacturer control driver.' 'Windows hittar ingen inbyggd skärm som går att styra ljusstyrkan på. Det beror nästan alltid på att grafikdrivrutinen eller tillverkarens styrdrivrutin saknas.') `
      -Fix (L 'Install the graphics driver and the manufacturer''s drivers (see other items in the report) and restart.' 'Installera grafikdrivrutinen och tillverkarens drivrutiner (se andra punkter i rapporten) och starta om.') -Details $monTxt
  } else {
    Add-Finding -Area (L 'Display' 'Skärm') -Title (L 'Brightness can be controlled' 'Skärmen går att styra ljusstyrka på') -Status Info -Text (L 'Desktop with external monitor: brightness is normally set with the buttons on the monitor.' 'Stationär dator med extern skärm: ljusstyrkan ställs normalt med knapparna på skärmen.') -Details $monTxt
  }
  $q = powercfg /q SCHEME_CURRENT SUB_VIDEO ADAPTBRIGHT 2>$null
  $ac = ($q | Select-String -Pattern '0x0000000(\d)' | Select-Object -Last 2 | ForEach-Object { $_.Matches[0].Groups[1].Value })
  if ($ac) { Add-Finding -Area (L 'Display' 'Skärm') -Title (L 'Adaptive brightness' 'Adaptiv ljusstyrka') -Status Info -Only laptop -Text ((L "Adaptive brightness: plugged in {0}, on battery {1}. When it's on, the screen can change brightness by itself." "Adaptiv ljusstyrka: nätström {0}, batteri {1}. När den är på kan skärmen ändra ljus av sig själv.") -f $(if ($ac[0] -eq '1') {(L 'on' 'på')} else {(L 'off' 'av')}), $(if ($ac[-1] -eq '1') {(L 'on' 'på')} else {(L 'off' 'av')})) }
}

# ================================================================= MEMORY, DISPLAY, HARDWARE ERRORS, BIOS, CHIPSET
Invoke-Check (L 'Memory speed and channels' 'Minnets hastighet och kanaler') @('slow','all') {
  $area = L 'Memory' 'Minne'
  $mods = @(Get-CimInstance Win32_PhysicalMemory)
  if (-not $mods.Count) {
    Add-Finding -Area $area -Title (L 'Memory speed' 'Minnets hastighet') -Status Info -Text (L 'Not checked: Windows did not report the memory modules (speed and slots).' 'Inte kontrollerat: Windows lämnade inga uppgifter om minnesmodulerna (hastighet och platser).')
    return
  }
  $lines = @(); $slow = @(); $unknownConf = @()
  foreach ($m in $mods) {
    $rated = [int]$m.Speed; $conf = [int]$m.ConfiguredClockSpeed
    $hint = 0
    foreach ($mt in [regex]::Matches("$($m.PartNumber)", '(?<![0-9])(1[6-9]\d\d|[2-7]\d\d\d|8000)(?![0-9])')) { if ([int]$mt.Value -gt $hint) { $hint = [int]$mt.Value } }
    $top = [Math]::Max($rated, $hint)
    $slot = (("$($m.DeviceLocator)" + ' ' + "$($m.BankLabel)").Trim())
    $gb = $(if ($m.Capacity) { '{0:N0} GB' -f ([double]$m.Capacity / 1GB) } else { '?' })
    $lines += (L "$slot`: $gb $("$($m.Manufacturer)".Trim()) $("$($m.PartNumber)".Trim()) - rated $(if ($rated) { "$rated MHz" } else { 'unknown' })$(if ($hint -gt $rated) { ", part number suggests $hint MHz" }), runs $(if ($conf) { "$conf MHz" } else { 'unknown' })" "$slot`: $gb $("$($m.Manufacturer)".Trim()) $("$($m.PartNumber)".Trim()) - märkt $(if ($rated) { "$rated MHz" } else { 'okänt' })$(if ($hint -gt $rated) { ", artikelnumret tyder på $hint MHz" }), kör $(if ($conf) { "$conf MHz" } else { 'okänt' })")
    if ($conf -gt 0 -and $top -gt 0 -and $top -ge ($conf * 1.1)) { $slow += [pscustomobject]@{ Conf = $conf; Top = $top } }
    elseif (-not $conf -and $hint -gt 0 -and $hint -ge ($rated * 1.1)) { $unknownConf += $hint }
  }
  $det = $lines -join "`n"
  if ($slow.Count) {
    $w = $slow | Sort-Object { $_.Top - $_.Conf } -Descending | Select-Object -First 1
    Add-Finding -Area $area -Title (L 'Memory runs slower than it is rated for' 'Minnet går långsammare än det är märkt för') -Status Warning -Weight 4 -Tags @('slow') -Only desktop -Details $det `
      -Text (L "The memory runs at $($w.Conf) MHz but is rated for $($w.Top) MHz. XMP/EXPO is probably turned off, so the computer is slower than it needs to be, most noticeable in games and heavy programs. It is turned on in the BIOS/UEFI settings." "Minnet kör på $($w.Conf) MHz men är märkt för $($w.Top) MHz. XMP/EXPO är troligen avstängt, så datorn är långsammare än den behöver vara, mest märkbart i spel och tunga program. Det slås på i BIOS/UEFI-inställningarna.") `
      -Fix (L 'Restart and open the BIOS/UEFI settings (often Del or F2 at startup). Turn on XMP (Intel), EXPO or DOCP (AMD) in the memory settings, save and restart. If the computer then freezes or gets blue screens, turn it off again and ask IT.' 'Starta om och öppna BIOS/UEFI-inställningarna (ofta Del eller F2 vid start). Slå på XMP (Intel), EXPO eller DOCP (AMD) i minnesinställningarna, spara och starta om. Om datorn då hänger sig eller får blåskärmar, slå av det igen och fråga IT.')
  } elseif ($unknownConf.Count) {
    Add-Finding -Area $area -Title (L 'Memory speed' 'Minnets hastighet') -Status Info -Only desktop -Details $det `
      -Text (L "The part number suggests the memory is made for $($unknownConf[0]) MHz, but Windows did not report what speed it runs at, so it was not checked." "Artikelnumret tyder på att minnet är gjort för $($unknownConf[0]) MHz, men Windows lämnade inget värde för vilken hastighet det kör på, så det kontrollerades inte.")
  } else {
    Add-Finding -Area $area -Title (L 'Memory speed' 'Minnets hastighet') -Status OK -Details $det -Text (L 'The memory runs at the speed it is rated for.' 'Minnet kör på den hastighet det är märkt för.')
  }

  # Channels: only on a desktop (laptop memory is often soldered or has its own layout)
  if ($IsLaptop) { return }
  $chTitle = L 'Memory channels' 'Minneskanaler'
  $slots = ($mods | ForEach-Object { (("$($_.DeviceLocator)" + ' ' + "$($_.BankLabel)").Trim()) }) -join ', '
  if ($mods.Count -eq 1) {
    Add-Finding -Area $area -Title $chTitle -Status Info -Details $slots -Text (L 'Only one memory module is installed, so the memory runs on a single channel. Two matching modules in the right slots are usually noticeably faster.' 'Bara en minnesmodul är installerad, så minnet kör på en enda kanal. Två likadana moduler i rätt platser är oftast märkbart snabbare.')
    return
  }
  if ($mods.Count -ne 2) { return }
  $chan = @($mods | ForEach-Object {
    $mm = $null
    foreach ($src in "$($_.DeviceLocator)", "$($_.BankLabel)") {
      if ($mm) { break }
      $mm = [regex]::Match($src, '(?i)channel[\s_-]*([A-D])\b')
      if (-not $mm.Success) { $mm = [regex]::Match($src, '(?i)\bDIMM[\s_-]?([A-D])\d\b') }
      if (-not $mm.Success) { $mm = $null }
    }
    $(if ($mm) { $mm.Groups[1].Value.ToUpper() } else { '' })
  })
  if ($chan[0] -and $chan[1] -and $chan[0] -eq $chan[1]) {
    Add-Finding -Area $area -Title (L 'Both memory modules are on the same channel' 'Båda minnesmodulerna sitter på samma kanal') -Status Warning -Weight 4 -Tags @('slow') -Details $slots `
      -Text (L "Both memory modules sit on channel $($chan[0]) ($slots). The memory then runs on a single channel, which gives lower memory speed than two channels." "Båda minnesmodulerna sitter på kanal $($chan[0]) ($slots). Minnet kör då på en enda kanal, vilket ger lägre minneshastighet än två kanaler.") `
      -Fix (L 'Switch the computer off, unplug it and move one module to a slot on the other channel. The motherboard manual shows which slots: often A2 and B2. Then check in the BIOS/UEFI settings that XMP/EXPO is still on.' 'Stäng av datorn, dra ut sladden och flytta en modul till en plats på den andra kanalen. Moderkortets manual visar vilka platser: ofta A2 och B2. Kontrollera sedan i BIOS/UEFI att XMP/EXPO fortfarande är på.')
  } elseif ($chan[0] -and $chan[1]) {
    Add-Finding -Area $area -Title $chTitle -Status OK -Details $slots -Text (L "The two memory modules sit on different channels ($($chan[0]) and $($chan[1])): dual channel." "De två minnesmodulerna sitter på olika kanaler ($($chan[0]) och $($chan[1])): dubbla kanaler.")
  } else {
    Add-Finding -Area $area -Title $chTitle -Status Info -Details $slots -Text (L "Two memory modules are installed in: $slots. Windows does not say which channels they use, so this was not judged. The motherboard manual shows which slots give dual channel (often A2 and B2)." "Två minnesmoduler är installerade i: $slots. Windows anger inte vilka kanaler de använder, så det bedömdes inte. Moderkortets manual visar vilka platser som ger dubbla kanaler (ofta A2 och B2).")
  }
}

Invoke-Check (L 'Display refresh rate' 'Skärmens uppdateringsfrekvens') @('display','slow','all') {
  $area = L 'Display' 'Skärm'
  $title = L 'Refresh rate' 'Uppdateringsfrekvens'
  $vc = @(Get-CimInstance Win32_VideoController | Where-Object { [int]$_.CurrentRefreshRate -gt 0 -and "$($_.Name)" -notmatch 'Remote|Virtual|Parsec|Citrix|VNC|Basic' })
  if (-not $vc.Count) { return }
  foreach ($a in $vc) {
    $cur = [int]$a.CurrentRefreshRate; $max = [int]$a.MaxRefreshRate
    $det = (L "$($a.Name): now $cur Hz, the graphics card reports up to $max Hz" "$($a.Name): nu $cur Hz, grafikkortet anger upp till $max Hz")
    if ($cur -le 60 -and $max -ge 100) {
      Add-Finding -Area $area -Title (L 'Screen runs at 60 Hz but can do more' 'Skärmen kör 60 Hz men klarar mer') -Status Warning -Weight 3 -Tags @('display') -Details $det `
        -Text (L "The screen runs at $cur Hz, but the graphics card reports up to $max Hz. If the screen is a 100/144 Hz one, the picture is less smooth than it could be.$(if ($IsLaptop) { ' On a laptop, Windows can also lower the rate on purpose to save battery.' })" "Skärmen kör $cur Hz, men grafikkortet anger upp till $max Hz. Om skärmen är en 100/144 Hz-skärm blir bilden mindre mjuk än den kan vara.$(if ($IsLaptop) { ' På en bärbar kan Windows också sänka frekvensen med flit för att spara batteri.' })") `
        -Fix (L 'Settings > System > Display > Advanced display, then pick the highest Hz under "Choose a refresh rate". If the higher rate is missing, use a DisplayPort cable (or HDMI 2.0 or newer) and connect it to the graphics card, not to the motherboard. Also update the graphics driver.' 'Inställningar > System > Skärm > Avancerade skärminställningar, och välj högsta Hz under "Välj en uppdateringsfrekvens". Saknas den högre frekvensen: använd en DisplayPort-kabel (eller HDMI 2.0 eller nyare) och koppla den till grafikkortet, inte till moderkortet. Uppdatera också grafikdrivrutinen.')
    } else {
      Add-Finding -Area $area -Title $title -Status OK -Details $det -Text (L "The screen runs at $cur Hz." "Skärmen kör $cur Hz.")
    }
  }
}

Invoke-Check (L 'Hardware errors (WHEA)' 'Hårdvarufel (WHEA)') @('slow','all') {
  $area = L 'Stability' 'Stabilitet'
  $title = L 'Hardware errors reported by Windows' 'Hårdvarufel rapporterade av Windows'
  $since = $Now.AddDays(-7)
  try { $ev = @(Get-WinEvent -FilterHashtable @{ LogName='System'; ProviderName='Microsoft-Windows-WHEA-Logger'; StartTime=$since } -MaxEvents 200 -ErrorAction Stop) }
  catch {
    if ("$($_.FullyQualifiedErrorId)" -match 'NoMatchingEventsFound') { $ev = @() }
    else {
      Add-Finding -Area $area -Title $title -Status Info -Text (L "Not checked: the System event log could not be read ($($_.Exception.Message))." "Inte kontrollerat: händelseloggen System kunde inte läsas ($($_.Exception.Message)).")
      return
    }
  }
  $ev = @($ev | Where-Object { $_ })
  if (-not $ev.Count) { Add-Finding -Area $area -Title $title -Status OK -Text (L 'No hardware errors reported in the last 7 days.' 'Inga hårdvarufel rapporterade senaste 7 dagarna.'); return }
  $fatal = @($ev | Where-Object { [int]$_.Level -in 1, 2 })
  $corr = @($ev | Where-Object { [int]$_.Level -notin 1, 2 })
  $det = (@($ev | Sort-Object TimeCreated -Descending | Select-Object -First 5 | ForEach-Object {
    "$($_.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  Id $($_.Id) (Level $($_.Level)): $((("$($_.Message)" -split "`r?`n")[0]).Trim())" }) -join "`n")
  $hint = L 'Windows reports hardware errors from the processor, memory or the PCIe bus. They are common after turning on XMP/EXPO or overclocking, and with unstable memory.' 'Windows rapporterar hårdvarufel från processorn, minnet eller PCIe-bussen. De är vanliga efter att XMP/EXPO eller överklockning slagits på, och med instabilt minne.'
  if ($fatal.Count) {
    Add-Finding -Area $area -Title $title -Status Warning -Weight 7 -Tags @('slow') -Details $det `
      -Text (L "$($fatal.Count) hardware error(s) in the last 7 days ($($corr.Count) corrected). $hint" "$($fatal.Count) hårdvarufel senaste 7 dagarna ($($corr.Count) korrigerade). $hint") `
      -Fix (L 'Turn off XMP/EXPO or any overclocking in the BIOS/UEFI settings and see if the errors stop. Run Windows Memory Diagnostic (search for it in Start) and update the BIOS. If it keeps happening, contact IT: it can be the memory, the processor or the power supply.' 'Slå av XMP/EXPO eller överklockning i BIOS/UEFI och se om felen försvinner. Kör Windows minnesdiagnostik (sök i Start) och uppdatera BIOS. Fortsätter det, kontakta IT: det kan vara minnet, processorn eller nätaggregatet.')
  } else {
    Add-Finding -Area $area -Title $title -Status Info -Weight 3 -Details $det `
      -Text (L "$($corr.Count) corrected hardware error(s) in the last 7 days. The hardware fixed them itself, so they are not serious one by one. $hint" "$($corr.Count) korrigerade hårdvarufel senaste 7 dagarna. Hårdvaran rättade dem själv, så de är inte allvarliga var för sig. $hint") `
      -Fix (L 'If the computer also freezes or crashes, try turning XMP/EXPO off to test, and run Windows Memory Diagnostic.' 'Om datorn också hänger sig eller kraschar: testa att slå av XMP/EXPO och kör Windows minnesdiagnostik.')
  }
}

Invoke-Check (L 'BIOS age and chipset driver' 'BIOS-ålder och chipsetdrivrutin') @('slow','all') {
  # BIOS age
  $rel = $null
  if ($BIOS -and $BIOS.ReleaseDate) { try { $rel = [datetime]$BIOS.ReleaseDate } catch { $rel = $null } }
  if ($rel) {
    $years = ($Now - $rel).TotalDays / 365.25
    $when = $rel.ToString('yyyy-MM')
    if ($years -gt 3) {
      Add-Finding -Area 'System' -Title (L 'BIOS is old' 'BIOS är gammal') -Status Info -Weight 2 -Tags @('slow') -Details "$($BIOS.SMBIOSBIOSVersion) ($($rel.ToString('yyyy-MM-dd')))" `
        -Text (L "The BIOS is from $when ($([math]::Floor($years)) years old). A newer one may fix stability and memory problems. D.U.B.A.R. does not check online." "BIOS är från $when ($([math]::Floor($years)) år gammal). En nyare kan rätta problem med stabilitet och minne. D.U.B.A.R. kollar inte på nätet.") `
        -Fix (L "Check the manufacturer's support page for the model for a newer BIOS. Note that the XMP/EXPO setting is reset by a BIOS update and has to be turned on again." 'Kolla tillverkarens supportsida för modellen efter ett nyare BIOS. Observera att XMP/EXPO nollställs vid BIOS-uppdatering och måste slås på igen.')
    }
  }

  # Chipset driver
  $cpu = "$((Get-CimInstance Win32_Processor | Select-Object -First 1).Name)"
  $isAmd = $cpu -match 'AMD|Ryzen'
  $isIntel = $cpu -match 'Intel'
  if (-not $isAmd -and -not $isIntel) { return }
  $names = @(@($Programs | ForEach-Object { "$($_.DisplayName)" }) + @($AllPnp | ForEach-Object { "$($_.Name)" }))
  $rx = $(if ($isAmd) { 'AMD Chipset|AMD SMBus|AMD GPIO|AMD PSP|AMD SFH|AMD I2C' } else { 'Intel\(R\) Chipset|Intel\(R\) Management Engine|Intel\(R\) Serial IO|Intel\(R\) SMBus|Intel\(R\) PCI Express Root Port|Intel Management Engine' })
  $found = @($names | Where-Object { $_ -match $rx } | Select-Object -Unique)
  $cTitle = L 'Chipset driver' 'Chipsetdrivrutin'
  if ($isAmd) {
    if ($found.Count) {
      Add-Finding -Area 'System' -Title $cTitle -Status OK -Details ($found -join "`n") -Text (L 'AMD chipset drivers are installed.' 'AMD:s chipsetdrivrutiner är installerade.')
    } else {
      Add-Finding -Area 'System' -Title (L 'AMD chipset driver not found' 'AMD:s chipsetdrivrutin hittades inte') -Status Info -Weight 3 -Tags @('slow') -Details $cpu `
        -Text (L 'The processor is an AMD Ryzen, but no AMD chipset software or driver was found. Windows then uses its generic drivers, which can mean worse power management and performance.' 'Processorn är en AMD Ryzen, men ingen AMD-chipsetprogramvara eller drivrutin hittades. Windows använder då sina generella drivrutiner, vilket kan ge sämre energihantering och prestanda.') `
        -Fix (L 'Download and install "AMD Chipset Software" from amd.com (or the motherboard maker''s support page), then restart. D.U.B.A.R. does not check online.' 'Hämta och installera "AMD Chipset Software" från amd.com (eller moderkortstillverkarens supportsida) och starta om. D.U.B.A.R. kollar inte på nätet.')
    }
  } elseif ($found.Count) {
    Add-Finding -Area 'System' -Title $cTitle -Status OK -Details ($found -join "`n") -Text (L 'Intel chipset drivers are installed.' 'Intels chipsetdrivrutiner är installerade.')
  }
}

# ================================================================= AUDIO
Invoke-Check (L 'Audio devices, default device and mute' 'Ljudenheter, standardenhet och avstängt ljud') @('audio','keys','office','all') {
  $snd = @(Get-CimInstance Win32_SoundDevice)
  $det = ($snd | ForEach-Object { "$($_.Name): $($_.Status)" }) -join "`n"
  if (-not $snd.Count) {
    Add-Finding -Area (L 'Audio' 'Ljud') -Title (L 'Sound card present' 'Ljudkort finns') -Status Error -Weight 10 -Tags @('audio') -Text (L 'Windows cannot find any sound card.' 'Windows hittar inget ljudkort alls.') -Fix (L 'Run Windows Update and the manufacturer''s driver tool. Check Device Manager under "Sound, video and game controllers".' 'Kör Windows Update och tillverkarens drivrutinsverktyg. Kolla i Enhetshanteraren under "Ljud-, video- och spelkontroller".')
  } else { Add-Finding -Area (L 'Audio' 'Ljud') -Title (L 'Sound card present' 'Ljudkort finns') -Status OK -Text (L "$($snd.Count) audio device(s) found." "$($snd.Count) ljudenhet(er) hittades.") -Details $det }

  $ep = @($AllPnp | Where-Object { $_.PNPClass -eq 'AudioEndpoint' })
  $disabled = @($ep | Where-Object { $_.ConfigManagerErrorCode -eq 22 })
  if ($disabled.Count) {
    Add-Finding -Area (L 'Audio' 'Ljud') -Title (L 'Disabled audio outputs' 'Avstängda ljudutgångar') -Status Warning -Weight 6 -Tags @('audio') -Text ((L "Disabled: " "Avstängda: ") + (($disabled | ForEach-Object { $_.Name }) -join ', ')) `
      -Fix (L 'Settings > System > Sound > More sound settings > right-click > Show disabled devices > Enable.' 'Inställningar > System > Ljud > Fler ljudinställningar > högerklicka > Visa inaktiverade enheter > Aktivera.')
  }

  if (-not ('DubarDiag.Audio' -as [type])) {
    Add-Type -ErrorAction Stop -TypeDefinition @'
using System; using System.Runtime.InteropServices;
namespace DubarDiag {
  [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IAudioEndpointVolume {
    [PreserveSig] int RegisterControlChangeNotify(IntPtr p); [PreserveSig] int UnregisterControlChangeNotify(IntPtr p);
    [PreserveSig] int GetChannelCount(out uint c);
    [PreserveSig] int SetMasterVolumeLevel(float f, ref Guid g); [PreserveSig] int SetMasterVolumeLevelScalar(float f, ref Guid g);
    [PreserveSig] int GetMasterVolumeLevel(out float f); [PreserveSig] int GetMasterVolumeLevelScalar(out float f);
    [PreserveSig] int SetChannelVolumeLevel(uint c, float f, ref Guid g); [PreserveSig] int SetChannelVolumeLevelScalar(uint c, float f, ref Guid g);
    [PreserveSig] int GetChannelVolumeLevel(uint c, out float f); [PreserveSig] int GetChannelVolumeLevelScalar(uint c, out float f);
    [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool m, ref Guid g);
    [PreserveSig] int GetMute([MarshalAs(UnmanagedType.Bool)] out bool m);
  }
  [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IMMDevice {
    [PreserveSig] int Activate(ref Guid iid, int ctx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o);
    [PreserveSig] int OpenPropertyStore(int a, out IntPtr p);
    [PreserveSig] int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
    [PreserveSig] int GetState(out int s);
  }
  [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IMMDeviceEnumerator {
    [PreserveSig] int EnumAudioEndpoints(int flow, int mask, out IntPtr c);
    [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IMMDevice d);
  }
  [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDeviceEnumeratorCom {}
  public class EndpointInfo { public bool Found; public string Id; public bool Muted; public float Volume; }
  public static class Audio {
    // flow: 0 = playback, 1 = recording. Read-only: only Get* methods are called.
    public static EndpointInfo GetDefault(int flow) {
      var r = new EndpointInfo();
      var en = (IMMDeviceEnumerator)(new MMDeviceEnumeratorCom());
      IMMDevice dev;
      if (en.GetDefaultAudioEndpoint(flow, 0, out dev) != 0 || dev == null) return r;
      r.Found = true; string id; dev.GetId(out id); r.Id = id;
      Guid iid = typeof(IAudioEndpointVolume).GUID; object o;
      if (dev.Activate(ref iid, 23, IntPtr.Zero, out o) == 0) {
        var v = (IAudioEndpointVolume)o; bool m; float f;
        v.GetMute(out m); v.GetMasterVolumeLevelScalar(out f); r.Muted = m; r.Volume = f;
      }
      return r;
    }
  }
}
'@
  }
  foreach ($flow in 0, 1) {
    $label = if ($flow -eq 0) { (L 'Speakers/headphones (playback)' 'Högtalare/hörlurar (uppspelning)') } else { (L 'Microphone (recording)' 'Mikrofon (inspelning)') }
    $info = [DubarDiag.Audio]::GetDefault($flow)
    if (-not $info.Found) {
      $missingStatus = if ($flow -eq 0 -or $IsLaptop -or $Symptoms -contains 'audio' -or $Symptoms -contains 'camera') {'Error'} else {'Warning'}
      Add-Finding -Area (L 'Audio' 'Ljud') -Title (L "Default device: $label" "Standardenhet: $label") -Status $missingStatus -Weight 9 -Tags @('audio','office') -Only $(if ($flow -eq 1) {'laptop'} else {''}) -KeepIfSymptom audio,camera `
        -OnlyNote (L 'A desktop computer has no microphone of its own: one comes with a headset or a webcam.' 'En stationär dator har ingen egen mikrofon: den kommer med ett headset eller en webbkamera.') -Text (L "There is no default device for $($label.ToLower())." "Det finns ingen standardenhet för $($label.ToLower()).") -Fix (L 'Settings > System > Sound: pick the right device under Output/Input. If it is missing: see the driver items in the report.' 'Inställningar > System > Ljud: välj rätt enhet under Utdata/Indata. Saknas den: se drivrutinspunkterna i rapporten.')
      continue
    }
    $guid = ($info.Id -split '\}\.')[-1]
    $branch = if ($flow -eq 0) { 'Render' } else { 'Capture' }
    $props = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\$branch\$guid\Properties"
    $nm = "$($props.'{a45c254e-df1c-4efd-8020-67d146a850e0},2') ($($props.'{b3f8fa53-0004-438e-9003-51a46e139bfc},6'))"
    $vol = [math]::Round($info.Volume * 100)
    # Sound to a monitor (HDMI/DisplayPort audio from the graphics driver) is a common surprise: the monitor may have no speakers
    $monitorNote = $(if ($flow -eq 0 -and $nm -match 'Display Audio|NVIDIA High Definition Audio|AMD High Definition Audio|Intel\(R\) Display') { (L ' The sound goes to the monitor (HDMI/DisplayPort): if it has no speakers, pick the speakers or headset as output instead.' ' Ljudet går till bildskärmen (HDMI/DisplayPort): har den inga högtalare, välj högtalarna eller headsetet som utgång i stället.') } else { '' })
    if ($info.Muted) {
      # an Error only when sound (or office, which tags audio too) was the symptom; otherwise a Warning that stays out of "most likely cause"
      $muteAudio = [bool]($Symptoms -contains 'audio' -or $Symptoms -contains 'office')
      Add-Finding -Area (L 'Audio' 'Ljud') -Title (L "Sound is muted: $label" "Ljudet är avstängt: $label") -Status $(if ($muteAudio) { 'Error' } else { 'Warning' }) -Weight $(if ($muteAudio) { 10 } else { 5 }) -Tags @('audio','office') -Text ((L "The default device $nm is muted." "Standardenheten $nm är avstängd (mute).") + $monitorNote) -Fix (L 'Click the sound icon at the bottom right and unmute, or press the mute key.' 'Klicka på ljudikonen nere till höger och slå på ljudet, eller tryck på ljud-på/av-tangenten.')
    } elseif ($vol -le 3) {
      Add-Finding -Area (L 'Audio' 'Ljud') -Title (L "Volume is almost zero: $label" "Volymen är nästan noll: $label") -Status Warning -Weight 8 -Tags @('audio','office') -Text (L "The volume on $nm is $vol %." "Volymen på $nm är $vol %.") -Fix (L 'Drag up the volume slider in Quick Settings.' 'Dra upp volymreglaget i snabbinställningarna.')
    } else {
      Add-Finding -Area (L 'Audio' 'Ljud') -Title (L "Default device: $label" "Standardenhet: $label") -Status OK -Text ((L "$nm, volume $vol %, not muted." "$nm, volym $vol %, inte avstängd.") + $monitorNote)
    }
  }
}

# ================================================================= BLUETOOTH
Invoke-Check (L 'Bluetooth' 'Bluetooth') @('bluetooth','audio') {
  $bt = @($AllPnp | Where-Object { $_.PNPClass -eq 'Bluetooth' })
  # The radio itself sits on USB/PCI; paired devices show up as BTHENUM/BTHLE entries
  $radios = @($bt | Where-Object { $_.DeviceID -notmatch '^(BTH|SWD)' })
  $paired = @($bt | Where-Object { $_.DeviceID -match '^(BTHENUM|BTHLE)\\DEV_' } | ForEach-Object { $_.Name } | Where-Object { $_ } | Sort-Object -Unique)
  $airplane = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\RadioManagement\SystemRadioState').'(default)'
  if ($airplane -eq 1) {
    Add-Finding -Area 'Bluetooth' -Title (L 'Airplane mode' 'Flygplansläge') -Status Error -Weight 10 -Tags @('bluetooth','network','audio') `
      -Text (L 'Airplane mode is on, so Wi-Fi and Bluetooth are turned off.' 'Flygplansläget är på, så Wi-Fi och Bluetooth är avstängda.') `
      -Fix (L 'Click the network icon at the bottom right and turn off Airplane mode.' 'Klicka på nätverksikonen nere till höger och stäng av Flygplansläge.')
  }
  if (-not $radios.Count) {
    Add-Finding -Area 'Bluetooth' -Title (L 'Bluetooth adapter' 'Bluetooth-adapter') -Status $(if ($IsLaptop) {'Error'} else {'Info'}) -Weight 9 -Tags @('bluetooth') `
      -Only laptop -KeepIfSymptom bluetooth -OnlyNote (L 'Many desktop computers have no Bluetooth; a USB Bluetooth adapter adds it.' 'Många stationära datorer saknar Bluetooth; en USB-adapter för Bluetooth löser det.') `
      -Text (L 'Windows cannot find a Bluetooth adapter. It may be missing a driver, be turned off in the BIOS, or the computer has none.' 'Windows hittar ingen Bluetooth-adapter. Drivrutinen kan saknas, den kan vara avstängd i BIOS, eller så har datorn ingen.') `
      -Fix (L 'Install drivers with Windows Update and the manufacturer''s tool. A USB Bluetooth dongle also works.' 'Installera drivrutiner med Windows Update och tillverkarens verktyg. En Bluetooth-dongel i USB fungerar också.')
    return
  }
  $off = @($radios | Where-Object { $_.ConfigManagerErrorCode -eq 22 })
  if ($off.Count) {
    Add-Finding -Area 'Bluetooth' -Title (L 'Bluetooth adapter' 'Bluetooth-adapter') -Status Warning -Weight 9 -Tags @('bluetooth','audio') `
      -Text (L "The Bluetooth adapter is disabled in Device Manager: $(($off | ForEach-Object Name) -join ', ')." "Bluetooth-adaptern är inaktiverad i Enhetshanteraren: $(($off | ForEach-Object Name) -join ', ').") `
      -Fix (L 'Device Manager > Bluetooth > right-click the adapter > Enable device (may need admin).' 'Enhetshanteraren > Bluetooth > högerklicka på adaptern > Aktivera enhet (kan kräva admin).')
  } else {
    Add-Finding -Area 'Bluetooth' -Title (L 'Bluetooth adapter' 'Bluetooth-adapter') -Status OK -Text (L "Found: $(($radios | ForEach-Object Name | Select-Object -First 2) -join ', ')." "Hittad: $(($radios | ForEach-Object Name | Select-Object -First 2) -join ', ').")
  }
  $svc = Get-Svc 'bthserv'
  if ($svc -and $svc.StartType -eq 'Disabled') {
    Add-Finding -Area 'Bluetooth' -Title (L 'Bluetooth service' 'Bluetooth-tjänsten') -Status Error -Weight 9 -Tags @('bluetooth','audio') `
      -Text (L 'The Bluetooth Support Service (bthserv) is disabled. Devices cannot be paired or connect.' 'Tjänsten Bluetooth Support Service (bthserv) är inaktiverad. Enheter kan inte parkopplas eller ansluta.') `
      -Fix (L 'Contact IT. The service may have been disabled by a policy.' 'Kontakta IT. Tjänsten kan ha stängts av med en policy.')
  }
  Add-Finding -Area 'Bluetooth' -Title (L 'Paired devices' 'Parkopplade enheter') -Status Info -Text (L "$($paired.Count) paired device(s)." "$($paired.Count) parkopplade enheter.") -Details ($paired -join "`n") `
    -Fix $(if (-not $paired.Count) { (L 'Settings > Bluetooth & devices > Add device.' 'Inställningar > Bluetooth och enheter > Lägg till enhet.') })
}

# ================================================================= CAMERA AND MICROPHONE PRIVACY
function Get-AppAccess([string]$Cap) {
  # Read-only: the Windows privacy switches for camera/microphone, and which apps are using the device right now
  $base = "Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\$Cap"
  $inUse = foreach ($root in "HKCU:\$base", "HKCU:\$base\NonPackaged") {
    Get-ChildItem $root | Where-Object { $_.PSChildName -ne 'NonPackaged' } | ForEach-Object {
      $p = Get-ItemProperty $_.PSPath
      if ($p.LastUsedTimeStart -and "$($p.LastUsedTimeStop)" -eq '0') { (($_.PSChildName -split '#')[-1] -split '_')[0] }
    }
  }
  $policyName = @{ webcam='LetAppsAccessCamera'; microphone='LetAppsAccessMicrophone' }[$Cap]
  [pscustomobject]@{
    Policy  = (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy').$policyName   # 2 = forced off
    Machine = (Get-ItemProperty "HKLM:\$base").Value
    User    = (Get-ItemProperty "HKCU:\$base").Value
    Desktop = (Get-ItemProperty "HKCU:\$base\NonPackaged").Value
    InUse   = @($inUse | Where-Object { $_ } | Sort-Object -Unique)
  }
}

function Add-PrivacyFinding([string]$Cap, [string]$Name, [string[]]$Tags) {
  $a = Get-AppAccess $Cap
  $settings = if ($Cap -eq 'webcam') { (L 'Settings > Privacy & security > Camera' 'Inställningar > Sekretess och säkerhet > Kamera') } else { (L 'Settings > Privacy & security > Microphone' 'Inställningar > Sekretess och säkerhet > Mikrofon') }
  $det = "Policy: $($a.Policy)`nDevice: $($a.Machine)`nUser: $($a.User)`nDesktop apps: $($a.Desktop)"
  if ($a.Policy -eq 2) {
    Add-Finding -Area (L 'Privacy' 'Sekretess') -Title (L "$Name blocked by policy" "$Name blockerad av policy") -Status Error -Weight 10 -Tags $Tags -Details $det `
      -Text (L "A policy from IT blocks all apps from using the $($Name.ToLower())." "En policy från IT hindrar alla appar från att använda $($Name.ToLower()).") -Fix (L 'Contact IT.' 'Kontakta IT.')
  } elseif ($a.Machine -eq 'Deny' -or $a.User -eq 'Deny') {
    Add-Finding -Area (L 'Privacy' 'Sekretess') -Title (L "$Name access is off" "Åtkomst till $($Name.ToLower()) är avstängd") -Status Error -Weight 10 -Tags $Tags -Details $det `
      -Text (L "Windows does not let apps use the $($Name.ToLower()). Teams and the browser then see no device at all." "Windows låter inga appar använda $($Name.ToLower()). Teams och webbläsaren ser då ingen enhet alls.") `
      -Fix (L "$settings > turn on access for apps." "$settings > slå på åtkomst för appar.")
  } elseif ($a.Desktop -eq 'Deny') {
    Add-Finding -Area (L 'Privacy' 'Sekretess') -Title (L "$Name off for desktop apps" "$Name avstängd för skrivbordsappar") -Status Warning -Weight 8 -Tags $Tags -Details $det `
      -Text (L "Desktop apps (for example Zoom, Outlook and some versions of Teams) may not use the $($Name.ToLower())." "Skrivbordsappar (till exempel Zoom, Outlook och vissa versioner av Teams) får inte använda $($Name.ToLower()).") `
      -Fix (L "$settings > turn on 'Let desktop apps access'." "$settings > slå på 'Låt skrivbordsappar komma åt'.")
  } else {
    Add-Finding -Area (L 'Privacy' 'Sekretess') -Title (L "$Name access for apps" "Åtkomst till $($Name.ToLower()) för appar") -Status OK -Text (L 'Apps are allowed to use it.' 'Appar får använda den.') -Details $det
  }
  if ($a.InUse.Count) {
    Add-Finding -Area (L 'Privacy' 'Sekretess') -Title (L "$Name in use right now" "$Name används just nu") -Status $(if ($Cap -eq 'webcam') {'Warning'} else {'Info'}) -Weight 6 -Tags $Tags `
      -Text (L "Used right now by: $($a.InUse -join ', '). A camera can usually only be used by one app at a time." "Används just nu av: $($a.InUse -join ', '). En kamera kan oftast bara användas av en app i taget.") `
      -Fix (L 'Close the other app and try again.' 'Stäng den andra appen och försök igen.')
  }
}

Invoke-Check (L 'Camera' 'Kamera') @('camera','office') {
  $cams = @($AllPnp | Where-Object { $_.PNPClass -in 'Camera','Image' -and $_.Name -notmatch 'Scan|Print|Fax' })
  if (-not $cams.Count) {
    Add-Finding -Area (L 'Camera' 'Kamera') -Title (L 'Camera found' 'Kamera hittad') -Status $(if ($IsLaptop) {'Error'} else {'Warning'}) -Weight 9 -Tags @('camera','office') `
      -Only laptop -KeepIfSymptom camera -OnlyNote (L 'A desktop computer has no camera of its own: it needs a webcam plugged in.' 'En stationär dator har ingen egen kamera: den behöver en ansluten webbkamera.') `
      -Text (L 'Windows cannot find any camera.' 'Windows hittar ingen kamera.') `
      -Fix (L 'Many laptops have a camera switch or an Fn key (camera icon) that cuts the camera off completely - check it. Otherwise: check the BIOS and install drivers. On a desktop: plug the webcam into another USB port.' 'Många bärbara har en kamerabrytare eller Fn-tangent (kameraikon) som stänger av kameran helt - kontrollera den. Annars: kontrollera BIOS och installera drivrutiner. På en stationär: sätt webbkameran i en annan USB-port.')
  } else {
    $off = @($cams | Where-Object { $_.ConfigManagerErrorCode -eq 22 })
    if ($off.Count) {
      Add-Finding -Area (L 'Camera' 'Kamera') -Title (L 'Camera is disabled' 'Kameran är inaktiverad') -Status Error -Weight 9 -Tags @('camera','office') `
        -Text (L "Disabled in Device Manager: $(($off | ForEach-Object Name) -join ', ')." "Inaktiverad i Enhetshanteraren: $(($off | ForEach-Object Name) -join ', ').") `
        -Fix (L 'Device Manager > Cameras > right-click > Enable device (may need admin).' 'Enhetshanteraren > Kameror > högerklicka > Aktivera enhet (kan kräva admin).')
    } else {
      Add-Finding -Area (L 'Camera' 'Kamera') -Title (L 'Camera found' 'Kamera hittad') -Status OK -Text (($cams | ForEach-Object Name) -join ', ')
    }
  }
  Add-PrivacyFinding 'webcam' (L 'Camera' 'Kamera') @('camera','office')
}

Invoke-Check (L 'Microphone privacy' 'Mikrofonsekretess') @('audio','office','camera') {
  Add-PrivacyFinding 'microphone' (L 'Microphone' 'Mikrofon') @('audio','office')
}

# ================================================================= EXTERNAL MONITORS AND DOCKS
Invoke-Check (L 'External monitors and docks' 'Externa skärmar och dockor') @('display') {
  # VideoOutputTechnology is a uint32 (0x80000000 = built-in panel), so it is compared as text
  $tech = @{ '0'='VGA'; '4'='DVI'; '5'='HDMI'; '6'='LVDS'; '10'='DisplayPort'; '11'='DisplayPort (embedded)'; '15'='Miracast'; '16'=(L 'USB (DisplayLink or similar)' 'USB (DisplayLink e.d.)'); '2147483648'=(L 'built-in' 'inbyggd') }
  $ids = @{}
  Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID | ForEach-Object { $ids[$_.InstanceName] = -join ($_.UserFriendlyName | Where-Object { $_ -gt 0 } | ForEach-Object { [char]$_ }) }
  $mons = @(Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorConnectionParams | ForEach-Object {
    $t = "$($_.VideoOutputTechnology)"
    [pscustomobject]@{ Name = $(if ($ids[$_.InstanceName]) { $ids[$_.InstanceName] } else { (L 'unknown' 'okänd') }); Conn = $(if ($tech.ContainsKey($t)) { $tech[$t] } else { "type $t" }); Internal = ($t -in '2147483648', '6', '11') }
  })
  $ext = @($mons | Where-Object { -not $_.Internal })
  $docks = @($AllPnp | Where-Object { $_.Name -match 'Dock|DisplayLink|Thunderbolt|USB4' })
  $badDock = @($docks | Where-Object { $_.ConfigManagerErrorCode -and $_.ConfigManagerErrorCode -ne 45 })
  $det = (L 'Monitors:' 'Skärmar:') + "`n" + (($mons | ForEach-Object { "  $($_.Name) - $($_.Conn)" }) -join "`n") + "`n" + (L 'Docks / Thunderbolt / DisplayLink:' 'Dockor / Thunderbolt / DisplayLink:') + "`n" + (($docks | ForEach-Object { "  $($_.Name)$(if ($_.ConfigManagerErrorCode -and $_.ConfigManagerErrorCode -ne 45) { " (error $($_.ConfigManagerErrorCode))" })" }) -join "`n")
  if ($badDock.Count) {
    Add-Finding -Area (L 'Display' 'Skärm') -Title (L 'Dock or DisplayLink driver' 'Docka eller DisplayLink-drivrutin') -Status Error -Weight 9 -Tags @('display') -Details $det `
      -Text (L "The dock/USB display device has a problem: $(($badDock | ForEach-Object Name) -join ', '). External monitors on the dock then stay black." "Dockan/USB-skärmenheten har ett problem: $(($badDock | ForEach-Object Name) -join ', '). Externa skärmar i dockan blir då svarta.") `
      -Fix (L 'Install the dock''s driver/firmware (Dell, HP and Lenovo docks have their own update tool; DisplayLink docks need the DisplayLink driver). Unplug the dock for 10 seconds and plug it back in.' 'Installera dockans drivrutin/firmware (Dell-, HP- och Lenovo-dockor har egna uppdateringsverktyg; DisplayLink-dockor behöver DisplayLink-drivrutinen). Dra ur dockan i 10 sekunder och sätt i den igen.')
  } else {
    Add-Finding -Area (L 'Display' 'Skärm') -Title (L 'External monitors' 'Externa skärmar') -Status Info -Details $det `
      -Text (L "$($ext.Count) external monitor(s) connected$(if ($docks.Count) { ', dock/Thunderbolt found' })." "$($ext.Count) extern(a) skärm(ar) ansluten$(if ($docks.Count) { ', docka/Thunderbolt hittad' }).") `
      -Fix $(if ($docks.Count -and -not $ext.Count) { (L 'If a monitor on the dock stays black: try Win+P > Extend, another cable/port, and unplug the dock for 10 seconds.' 'Om en skärm i dockan är svart: prova Win+P > Utöka, en annan kabel/port och dra ur dockan i 10 sekunder.') })
  }
}

# ================================================================= KEYS
Invoke-Check (L 'Fn keys' 'Fn-tangenter') @('keys') {
  Add-Finding -Area (L 'Keys' 'Tangenter') -Title (L 'Fn lock' 'Fn-lås') -Status Info -Tags @('keys') -Weight 3 -Only laptop `
    -Text (L 'Fn lock cannot be read from Windows. If the sliders in Windows work but the keys do not, it is usually Fn lock or the manufacturer''s driver.' 'Fn-lås går inte att läsa av från Windows. Om reglagen i Windows fungerar men inte tangenterna är det oftast Fn-lås eller tillverkarens drivrutin.') `
    -Fix (L 'Try Fn + Esc (ASUS, Dell, Lenovo) or Fn + Shift/Ctrl (HP) and test the keys again.' 'Prova Fn + Esc (ASUS, Dell, Lenovo) eller Fn + Skift/Ctrl (HP) och testa tangenterna igen.')
  $hid = @($AllPnp | Where-Object { $_.PNPClass -in 'Keyboard','HIDClass' -and $_.ConfigManagerErrorCode -ne 0 -and $_.ConfigManagerErrorCode -ne 45 })
  if (-not $hid.Count) { Add-Finding -Area (L 'Keys' 'Tangenter') -Title (L 'Keyboard and HID devices' 'Tangentbord och HID-enheter') -Status OK -Text (L 'No errors on keyboard or HID devices.' 'Inga fel på tangentbord eller HID-enheter.') }
}

# ================================================================= WINDOWS UPDATE (pending, incl. drivers)

# ================================================================= NETWORK (ladder)
# Get-NetState only gathers (read-only cmdlets, every probe has a timeout). Invoke-NetworkLadder only judges: it never
# touches the computer, so it can be tested with a hand-made state. Verdicts use cmdlet values and enums (AddressState,
# PrefixOrigin, NdisPhysicalMedium), never localized netsh/ipconfig text; netsh is read for the SSID and signal only.
function Test-SameSubnet([string]$Ip, [int]$Prefix, [string]$Other) {
  try {
    $a = [Net.IPAddress]::Parse($Ip).GetAddressBytes(); $b = [Net.IPAddress]::Parse($Other).GetAddressBytes()
    if ($a.Length -ne 4 -or $b.Length -ne 4) { return $true }   # not IPv4: no verdict
    for ($i = 0; $i -lt 4; $i++) {
      $bits = [Math]::Min(8, [Math]::Max(0, $Prefix - 8 * $i))
      $mask = (0xFF -shl (8 - $bits)) -band 0xFF
      if (($a[$i] -band $mask) -ne ($b[$i] -band $mask)) { return $false }
    }
    return $true
  } catch { return $true }
}

function Get-GatewayMac([string]$Gateway) {
  $n = @(Get-NetNeighbor -IPAddress $Gateway -ErrorAction SilentlyContinue |
    Where-Object { "$($_.State)" -match '^(Reachable|Stale|Delay|Probe|Permanent)$' -and $_.LinkLayerAddress -and "$($_.LinkLayerAddress)" -notmatch '^(00[-:]?){5}00$' }) | Select-Object -First 1
  if ($n) { "$($n.LinkLayerAddress)" } else { '' }
}

function Get-NetState {
  $vpnRe = 'VPN|TAP|WireGuard|Fortinet|Cisco|AnyConnect|Pulse|GlobalProtect|Wintun'
  $virtRe = 'Hyper-V|VMware|VirtualBox|Bluetooth|Loopback|vEthernet'
  $st = [pscustomobject]@{
    Adapter = $null; OtherAdapters = @(); NoLinkRoutes = @(); Metric = $null; IsWifi = $false; Connected = $true; Ssid = ''; SignalPct = $null
    Ip = ''; PrefixLength = 0; AddressState = ''; PrefixOrigin = ''; Gateway = ''; GatewayMac = ''; PingOk = $null
    DnsOk = $false; DnsDetail = ''; ProbeResult = 'none'; ProbeDetail = ''; ProxyOn = $false; ProxyText = ''; VpnUp = $false; VpnText = ''
    Conflict4199Found = $false; Conflict4199 = ''; Conflict4199Text = ''; ServiceResults = @(); WifiOff = @()
  }
  $getIp = { param($Index) @(Get-NetIPAddress -InterfaceIndex $Index -AddressFamily IPv4 -ErrorAction SilentlyContinue |
      Sort-Object { if ("$($_.AddressState)" -eq 'Preferred' -and "$($_.IPAddress)" -notlike '169.254.*') { 0 } else { 1 } }) }

  # --- adapters: judge the one with the default route of lowest metric, name the others
  # net.1 = adapters that are present and not disabled; net.2 = the judged one is connected (Status Up). An unplugged cable
  # or Wi-Fi without a network is 'Disconnected', so it must reach net.2 instead of vanishing before net.1.
  # Under a full-tunnel VPN the physical adapter is judged here; the VPN itself is covered by net-proxy-vpn in net.7.
  $allAd = @(Get-NetAdapter -ErrorAction SilentlyContinue)
  $present = @($allAd | Where-Object { "$($_.Status)" -notin 'Disabled', 'Not Present' })
  # Wi-Fi turned off (pattern net-wifi-off): disabled in Network Connections (Status Disabled) or in Device Manager (problem code 22).
  # An unplugged USB adapter is also 'Not Present' but is not in Win32_PnPEntity, so Device Manager only counts with code 22.
  $wifiRe = 'Wi-?Fi|Wireless|WLAN|802\.11'
  # Device Manager comes first: a device disabled there ALSO shows as Disabled in Get-NetAdapter, and Settings cannot turn it back on.
  $wifiDm = @($AllPnp | Where-Object { "$($_.PNPClass)" -eq 'Net' -and "$($_.ConfigManagerErrorCode)" -eq '22' -and "$($_.Name)" -match $wifiRe } |
      ForEach-Object { [pscustomobject]@{ Name = "$($_.Name)"; Where = 'devmgr' } })
  $wifiNc = @($allAd | Where-Object { "$($_.Status)" -eq 'Disabled' -and ("$($_.NdisPhysicalMedium)" -match '^(9|Native802_11)$' -or "$($_.InterfaceDescription)" -match $wifiRe -or "$($_.Name)" -match $wifiRe) } |
      Where-Object { $d = "$($_.InterfaceDescription)"; -not @($wifiDm | Where-Object { $_.Name -eq $d }).Count } |
      ForEach-Object { [pscustomobject]@{ Name = "$($_.InterfaceDescription)"; Where = 'connections' } })
  $st.WifiOff = @($wifiDm) + @($wifiNc)
  $up = @($present | Where-Object { "$($_.Status)" -eq 'Up' })
  $vpn = @($up | Where-Object { $_.InterfaceDescription -match $vpnRe })
  $st.VpnUp = [bool]$vpn.Count
  if ($vpn.Count) { $st.VpnText = ($vpn | ForEach-Object { "$($_.InterfaceDescription)" }) -join ', ' }
  $phys = @($present | Where-Object { $_.InterfaceDescription -notmatch $vpnRe })
  if (-not $phys.Count) { $phys = $present }   # only a VPN adapter is present
  $routes = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue)
  $pick = $null; $pickMetric = $null
  # A cable that was just pulled can leave its default route behind for a while (Status Up, but no link). Pass 1 only looks at
  # adapters that have a link, so a working Wi-Fi is judged instead of the dead Ethernet; pass 2 takes any adapter with a route.
  $hasLink = { param($a) ("$($a.Status)" -eq 'Up') -and ("$($a.MediaConnectionState)" -ne 'Disconnected') -and ("$($a.MediaConnectState)" -notin '2', 'Disconnected') }
  foreach ($pass in 1, 2) {
    foreach ($ad in $phys) {
      if ($pass -eq 1 -and -not (& $hasLink $ad)) { continue }
      $rt = @($routes | Where-Object { $_.InterfaceIndex -eq $ad.InterfaceIndex } | Sort-Object { [int]$_.RouteMetric + [int]$_.InterfaceMetric }) | Select-Object -First 1
      if ($rt) {
        $m = [int]$rt.RouteMetric + [int]$rt.InterfaceMetric
        if ($null -eq $pickMetric -or $m -lt $pickMetric) { $pick = $ad; $pickMetric = $m }
      }
    }
    if ($pick) { break }
  }
  if ($pick) {
    $st.NoLinkRoutes = @($phys | Where-Object { $_.InterfaceIndex -ne $pick.InterfaceIndex -and -not (& $hasLink $_) } | Where-Object { $i = $_.InterfaceIndex; @($routes | Where-Object { $_.InterfaceIndex -eq $i }).Count } | ForEach-Object { "$($_.Name)" })
  }
  if (-not $pick -and $phys.Count) {   # no default route (no gateway yet): a physical adapter before a virtual one
    $pick = @($phys | Sort-Object { $(if ("$($_.Status)" -eq 'Up') { 0 } else { 2 }) + $(if ($_.InterfaceDescription -match $virtRe) { 1 } else { 0 }) }) | Select-Object -First 1
  }
  if ($pick) {
    $st.Adapter = $pick; $st.Metric = $pickMetric
    $st.OtherAdapters = @($present | Where-Object { $_.InterfaceIndex -ne $pick.InterfaceIndex } | ForEach-Object {
        $oa = $_; $oip = @(& $getIp $oa.InterfaceIndex) | Select-Object -First 1
        $orte = @($routes | Where-Object { $_.InterfaceIndex -eq $oa.InterfaceIndex } | Sort-Object { [int]$_.RouteMetric + [int]$_.InterfaceMetric }) | Select-Object -First 1
        "$($oa.Name) ($($oa.InterfaceDescription), $($oa.Status)), IPv4 $(if ($oip) { $oip.IPAddress } else { '-' }), $(if ($orte) { 'metric ' + ([int]$orte.RouteMetric + [int]$orte.InterfaceMetric) } else { 'no default route' })" })
    $st.IsWifi = "$($pick.NdisPhysicalMedium)" -match '^(9|Native802_11)$'   # 9 = native 802.11
    $mcs = "$($pick.MediaConnectionState)"
    $st.Connected = ("$($pick.Status)" -eq 'Up')
    if ($st.Connected -and $mcs) { $st.Connected = ($mcs -ne 'Disconnected') }
    elseif ($st.Connected -and $null -ne $pick.MediaConnectState) { $st.Connected = ("$($pick.MediaConnectState)" -notin '2', 'Disconnected') }
    $addr = @(& $getIp $pick.InterfaceIndex) | Select-Object -First 1
    if ($addr) {
      $st.Ip = "$($addr.IPAddress)"; $st.PrefixLength = [int]$addr.PrefixLength
      $st.AddressState = "$($addr.AddressState)"; $st.PrefixOrigin = "$($addr.PrefixOrigin)"
    }
    # gateway: the default route of this adapter, else the adapter's own configuration
    $rt = @($routes | Where-Object { $_.InterfaceIndex -eq $pick.InterfaceIndex } | Sort-Object { [int]$_.RouteMetric + [int]$_.InterfaceMetric }) | Select-Object -First 1
    if ($rt -and "$($rt.NextHop)" -notin '', '0.0.0.0') { $st.Gateway = "$($rt.NextHop)" }
    else {
      $ic = @(Get-NetIPConfiguration -InterfaceIndex $pick.InterfaceIndex -ErrorAction SilentlyContinue) | Select-Object -First 1
      if ($ic -and $ic.IPv4DefaultGateway) { $st.Gateway = "$(@($ic.IPv4DefaultGateway)[0].NextHop)" }
    }
    if ($st.Gateway) {
      $st.GatewayMac = Get-GatewayMac $st.Gateway
      if (-not $st.GatewayMac) {   # ping only as a second chance: many routers do not answer it. A reply also fills the ARP table.
        try { $st.PingOk = [bool](Test-Connection -ComputerName $st.Gateway -Count 1 -Quiet -ErrorAction Stop) } catch { $st.PingOk = $false }
        if ($st.PingOk) { $st.GatewayMac = Get-GatewayMac $st.Gateway }
      }
    }
    if ($st.IsWifi) {
      $wl = netsh wlan show interfaces 2>$null
      Save-Log 'wifi.txt' $wl
      $sig = ($wl | Select-String -Pattern '^\s*(Signal|Signalstyrka)\s*:\s*(\d+)\s*%' | Select-Object -First 1)
      if ($sig) { $st.SignalPct = [int]$sig.Matches[0].Groups[2].Value }
      $ssidLine = $wl | Select-String -Pattern '^\s*SSID\s*:\s*(.+)$' | Select-Object -First 1
      if ($ssidLine) { $st.Ssid = $ssidLine.Matches[0].Groups[1].Value.Trim() }
    }
  }

  # The ladder stops at net.1-3 when there is no adapter, no link, a 169.254 address or a duplicate address:
  # the probes below would only wait for timeouts, so they are skipped then.
  $reach = [bool]($st.Adapter -and $st.Connected -and "$($st.Ip)" -notlike '169.254.*' -and $st.AddressState -ne 'Duplicate')
  # Same for a router that does not answer (net.4 fails): DNS and the probes cannot change the verdict. Without an IPv4
  # gateway (IPv6, VPN, container) they still run, since they decide net.3/net.4 there.
  if ($st.Gateway -and -not $st.GatewayMac -and -not $st.PingOk) { $reach = $false }

  # --- DNS: three neutral names, one answer is enough
  $dnsDone = @()
  foreach ($h in $(if ($reach) { 'www.msftconnecttest.com', 'captive.apple.com', 'connectivitycheck.gstatic.com' } else { @() })) {
    $okDns = $false
    try { $okDns = [bool](Resolve-DnsName -Name $h -DnsOnly -QuickTimeout -ErrorAction Stop) } catch {}
    $dnsDone += "$h`: $(if ($okDns) { 'OK' } else { 'failed' })"
    if ($okDns) { $st.DnsOk = $true; break }
  }
  $st.DnsDetail = $dnsDone -join '; '

  # --- proxy (user setting, read as a registry value)
  try { $px = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction Stop } catch { $px = $null }
  $pv = @()
  if ($px -and $px.ProxyEnable -eq 1) { $pv += (L "Proxy on: $($px.ProxyServer)" "Proxy på: $($px.ProxyServer)") }
  if ($px -and $px.AutoConfigURL) { $pv += (L "Proxy script: $($px.AutoConfigURL)" "Proxyskript: $($px.AutoConfigURL)") }
  $st.ProxyOn = [bool]$pv.Count; $st.ProxyText = $pv -join '. '

  # --- internet: the neutral addresses the operating systems use themselves; stop at the first expected answer
  $probes = @(
    @{ Url = 'http://www.msftconnecttest.com/connecttest.txt'; Code = 200; Text = 'Microsoft Connect Test' },
    @{ Url = 'http://captive.apple.com/hotspot-detect.html'; Code = 200; Text = 'Success' },
    @{ Url = 'http://connectivitycheck.gstatic.com/generate_204'; Code = 204; Text = '' })
  $responded = $false; $pd = @()
  # When DNS fails (net.5 fails) the probes cannot change the verdict either
  foreach ($p in $(if ($reach -and $st.DnsOk) { $probes } else { @() })) {
    $code = $null; $body = ''
    $perr = $null
    try {
      # Windows PowerShell 5.1 RETURNS a 3xx response with -MaximumRedirection 0 (and only writes a non-terminating error), so
      # the returned response is used first. PowerShell 7 and 4xx/5xx errors carry it on the exception instead.
      # 5 s for the first address; after an address that did not answer at all the next ones get 3 s (keeps a dead network under the 15 s budget)
      $resp = Invoke-WebRequest -Uri $p.Url -UseBasicParsing -TimeoutSec $(if ($pd.Count -and -not $responded) { 3 } else { 5 }) -MaximumRedirection 0 -ErrorAction SilentlyContinue -ErrorVariable perr
      if ($resp) { $code = [int]$resp.StatusCode; $body = "$($resp.Content)" }
      elseif ($perr) { $er = @($perr)[0].Exception.Response; if ($er) { try { $code = [int]$er.StatusCode } catch { $code = 0 } } }
    } catch {
      $er = $_.Exception.Response
      if ($er) { try { $code = [int]$er.StatusCode } catch { $code = 0 } }
    }
    if ($null -eq $code) { $pd += "$($p.Url): no answer"; continue }
    $responded = $true
    $good = ($code -eq $p.Code) -and (-not $p.Text -or $body -match [regex]::Escape($p.Text))
    $pd += "$($p.Url): HTTP $code$(if ($good) { ' (expected)' } else { ' (not the expected answer)' })"
    if ($good) { $st.ProbeResult = 'ok'; break }
  }
  if ($st.ProbeResult -ne 'ok' -and $responded) { $st.ProbeResult = 'portal' }
  $st.ProbeDetail = $pd -join "`n"

  # --- address conflict: event 4199 (Tcpip) the last 7 days, counted only when it names this computer's current address
  $evs = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 4199; StartTime = $Now.AddDays(-7) } -MaxEvents 5 -ErrorAction SilentlyContinue |
    Where-Object { "$($_.ProviderName)" -match 'Tcpip' })
  foreach ($ev in $evs) {
    $msg = "$($ev.Message)"
    $evIp = [regex]::Match($msg, '\b\d{1,3}(?:\.\d{1,3}){3}\b').Value
    # An event whose address cannot be read counts only when Windows marks the address Duplicate (it then just supplies the MAC)
    if ($evIp) { if ($evIp -ne $st.Ip) { continue } } elseif ($st.AddressState -ne 'Duplicate') { continue }
    $macs = @([regex]::Matches($msg, '[0-9A-Fa-f]{2}(?:[-:][0-9A-Fa-f]{2}){5}'))
    $st.Conflict4199Found = $true
    $st.Conflict4199 = $(if ($macs.Count) { $macs[$macs.Count - 1].Value } else { '' })
    $st.Conflict4199Text = "$($ev.TimeCreated.ToString('yyyy-MM-dd HH:mm')) $evIp"
    break
  }

  # --- the organization's services (net.7): only those that detection found
  $svc = @()
  if ($reach -and $st.DnsOk -and ($st.ProbeResult -ne 'portal' -or $st.ProxyOn)) {
    if ('m365' -in @($script:Detected.cloud)) {
      $svc += [ordered]@{ (L 'Sign-in (Entra)' 'Inloggning (Entra)')='login.microsoftonline.com'; 'Outlook'='outlook.office365.com'; 'Teams'='teams.microsoft.com'; 'SharePoint/OneDrive'='www.office.com'; 'Intune'='enrollment.manage.microsoft.com' }
    }
    if ('google_workspace' -in @($script:Detected.cloud)) {
      $svc += [ordered]@{ (L 'Google sign-in' 'Google-inloggning')='accounts.google.com'; 'Google APIs'='www.googleapis.com' }
    }
  }
  # all services at once (each cut off after 4 s), so a blocked network costs 4 s and not 4 s per service
  $svcList = @(foreach ($grp in $svc) { foreach ($k in $grp.Keys) { [pscustomobject]@{ Name = $k; Host = $grp[$k] } } })
  $okList = @(Test-TcpMany @($svcList | ForEach-Object { $_.Host }) 443 4000)
  $st.ServiceResults = @(for ($i = 0; $i -lt $svcList.Count; $i++) { [pscustomobject]@{ Name = $svcList[$i].Name; Host = $svcList[$i].Host; Ok = [bool]$okList[$i] } })
  $st
}

function Invoke-NetworkLadder($S) {
  $lad = New-Ladder 'network' (L 'Network' 'Nätverk') @('network', 'office', 'signin')
  $T = @{
    'net.1' = (L 'Network adapter up' 'Nätverkskort uppe'); 'net.2' = (L 'Connected' 'Ansluten'); 'net.3' = (L 'Valid IP address' 'Giltig IP-adress')
    'net.4' = (L 'Router answers' 'Svarar routern'); 'net.5' = (L 'Name lookup (DNS)' 'Namnuppslag (DNS)'); 'net.6' = (L 'Reaches the internet' 'Når internet')
    'net.7' = (L "Reaches the organization's services" 'Når organisationens tjänster')
  }
  $skip = L 'Not tested, the step above failed.' 'Inte testat, steget ovanför fallerade.'
  $stop = $false
  $pending = New-Object System.Collections.ArrayList   # causes found on warning steps; used only if no step fails
  $A = $S.Adapter
  $name = if ($A) { "$($A.Name)" } else { '' }
  $ip = "$($S.Ip)"
  $ipRaw = if ($ip) { "$ip/$($S.PrefixLength)" } else { '-' }

  # Wi-Fi turned off: the cause when the ladder stops at net.1 or net.2 (no adapter, or the judged one has no connection)
  $wifiOff = @($S.WifiOff)
  $setWifiOff = {
    if (-not $wifiOff.Count) { return }
    $w = $wifiOff[0]
    Set-Cause $lad 'net-wifi-off' (L 'Wi-Fi is turned off' 'Wi-Fi är avstängt') `
      $(if ($w.Where -eq 'devmgr') { L "The Wi-Fi adapter $($w.Name) is disabled in Device Manager, and no other network is connected." "Wi-Fi-kortet $($w.Name) är inaktiverat i Enhetshanteraren, och inget annat nät är anslutet." } else { L "The Wi-Fi adapter $($w.Name) is turned off in Network Connections, and no other network is connected." "Wi-Fi-kortet $($w.Name) är avstängt i Nätverksanslutningar, och inget annat nät är anslutet." }) `
      $(if ($w.Where -eq 'devmgr') { L "Right-click Start > Device Manager > Network adapters > right-click $($w.Name) > Enable device." "Högerklicka på Start > Enhetshanteraren > Nätverkskort > högerklicka på $($w.Name) > Aktivera enhet." } else { L "Settings > Network & internet > Advanced network settings > Enable next to Wi-Fi." "Inställningar > Nätverk och internet > Avancerade nätverksinställningar > Aktivera vid Wi-Fi." })
  }

  # net.1
  $others = @($S.OtherAdapters)
  if (-not $A) {
    Set-Step $lad 'net.1' $T['net.1'] 'fail' -Raw (L 'No adapter that is present and not disabled.' 'Inget kort som finns och inte är avstängt.') `
      -Text (L 'No network adapter is enabled. Turn on Wi-Fi or connect a cable and check that airplane mode is off.' 'Ingen nätverksadapter är påslagen. Slå på Wi-Fi eller anslut en kabel och kolla att flygplansläget är av.') -PatternsChecked @('net-wifi-off')
    & $setWifiOff
    $stop = $true
  } else {
    $raw = (L "Judged: $name ($($A.InterfaceDescription))$(if ($null -ne $S.Metric) { ', default route metric ' + $S.Metric })" "Bedömt: $name ($($A.InterfaceDescription))$(if ($null -ne $S.Metric) { ', standardrutt med metric ' + $S.Metric })")
    if ($others.Count) { $raw += "`n" + (L 'Other adapters: ' 'Andra kort: ') + ($others -join '; ') }
    if (@($S.NoLinkRoutes).Count) { $raw += "`n" + (L "Skipped (default route but no link, e.g. a cable that was just pulled): " "Hoppades över (standardrutt men ingen länk, t.ex. en nyss utdragen kabel): ") + (@($S.NoLinkRoutes) -join ', ') }
    Set-Step $lad 'net.1' $T['net.1'] 'ok' -PatternsChecked @('net-wifi-off') -Raw $raw -Text (L "Using $name$(if ($S.IsWifi) { ' (Wi-Fi)' } else { '' })." "Använder $name$(if ($S.IsWifi) { ' (Wi-Fi)' } else { '' }).")
  }

  # net.2
  if ($stop) { Set-Step $lad 'net.2' $T['net.2'] 'not_tested' -Text $skip }
  elseif (-not $S.Connected) {
    Set-Step $lad 'net.2' $T['net.2'] 'fail' -Raw (L "$name is up but reports no connection." "$name är uppe men saknar anslutning.") `
      -Text $(if ($S.IsWifi) { (L 'Wi-Fi is on but not connected to a network. Choose a network in the Wi-Fi list.' 'Wi-Fi är på men inte anslutet till något nät. Välj ett nät i Wi-Fi-listan.') } else { (L "No cable or no link on $name. Check the cable and the wall socket." "Ingen kabel eller länk på $name. Kolla kabeln och vägguttaget.") }) -PatternsChecked @('net-wifi-off')
    & $setWifiOff
    $stop = $true
  }
  elseif ($S.IsWifi -and $null -ne $S.SignalPct -and $S.SignalPct -lt 50) {
    Set-Step $lad 'net.2' $T['net.2'] 'warn' -Raw "SSID $($S.Ssid), signal $($S.SignalPct) %" `
      -Text (L "Weak Wi-Fi signal ($($S.SignalPct) %) on the network $($S.Ssid). Causes choppy Teams calls and slow sync. Move closer to the access point or use a cable." "Svag Wi-Fi-signal ($($S.SignalPct) %) på nätet $($S.Ssid). Ger hackigt Teams och långsam synk. Sätt dig närmare accesspunkten eller använd kabel.")
  }
  else {
    Set-Step $lad 'net.2' $T['net.2'] 'ok' -Raw $(if ($S.IsWifi) { "SSID $($S.Ssid)$(if ($null -ne $S.SignalPct) { ', signal ' + $S.SignalPct + ' %' })" } else { $name }) `
      -Text $(if ($S.IsWifi) { (L "Connected to the Wi-Fi network $($S.Ssid)$(if ($null -ne $S.SignalPct) { ', signal ' + $S.SignalPct + ' %' })." "Ansluten till Wi-Fi-nätet $($S.Ssid)$(if ($null -ne $S.SignalPct) { ', signal ' + $S.SignalPct + ' %' }).") } else { (L 'Cable connected.' 'Kabel ansluten.') })
  }

  # net.3
  $p3 = @('net-ip-conflict', 'net-apipa', 'net-static-ip-wifi')
  if ($stop) { Set-Step $lad 'net.3' $T['net.3'] 'not_tested' -Text $skip -PatternsChecked $p3 }
  else {
    $raw = "$name`: IPv4 $ipRaw, AddressState $($S.AddressState), PrefixOrigin $($S.PrefixOrigin)"
    if ($S.Conflict4199Found) { $raw += "`n" + (L 'Event 4199 (address conflict), last 7 days: ' 'Händelse 4199 (adresskonflikt), senaste 7 dagarna: ') + $S.Conflict4199Text + $(if ($S.Conflict4199) { " <-> $($S.Conflict4199)" }) }
    $isApipa = ($ip -like '169.254.*')
    $dup = ($S.AddressState -eq 'Duplicate')
    $static = ($S.PrefixOrigin -eq 'Manual')
    $conflictCause = $null; $apipaCause = $null; $staticCause = $null
    if ($dup -or $S.Conflict4199Found) {
      $mac = if ($S.Conflict4199) { $S.Conflict4199 } else { '' }
      $conflictCause = @{ Title = (L 'IP address conflict' 'IP-adresskonflikt')
        Text = (L "Another device on the network uses the same IP address ($ip)$(if ($mac) { ", hardware address $mac" })." "En annan enhet på nätverket använder samma IP-adress ($ip)$(if ($mac) { ", maskinvaruadress $mac" }).")
        Fix = $(if ($static) { (L 'The computer has a fixed IP address. Switch the adapter to "Obtain an IP address automatically", or pick a free address and tell IT. If the address is reserved for a printer or server, the other device must be moved.' 'Datorn har en fast IP-adress. Ställ kortet på "Erhåll IP-adress automatiskt", eller välj en ledig adress och säg till IT. Är adressen reserverad för en skrivare eller server måste den andra enheten flyttas.') } else { (L 'Disconnect and reconnect to the network to get a new address. If it comes back: tell IT which device has the address.' 'Koppla från och anslut nätverket igen för att få en ny adress. Kommer felet tillbaka: tala om för IT vilken enhet som har adressen.') }) }
    }
    if ($isApipa) {
      $apipaCause = @{ Title = (L 'No IP address from the network (DHCP)' 'Ingen IP-adress från nätverket (DHCP)')
        Text = (L 'The computer did not get an IP address from the network (169.254.x.x).' 'Datorn fick ingen IP-adress från nätverket (169.254.x.x).')
        Fix = (L 'Disconnect and reconnect to Wi-Fi or the cable. Restart the router if others have problems too.' 'Koppla från och anslut Wi-Fi eller kabeln igen. Starta om routern om fler har problem.') }
    }
    if ($static -and $S.IsWifi) {
      $staticCause = @{ Title = (L 'Fixed IP address on Wi-Fi' 'Fast IP-adress på Wi-Fi')
        Text = (L "The Wi-Fi adapter has a fixed IP address ($ip). That is a common cause of problems when changing network." "Wi-Fi-kortet har en fast IP-adress ($ip). Det är en vanlig orsak till problem när man byter nät.")
        Fix = (L 'Set the Wi-Fi adapter to "Obtain an IP address automatically" (Settings > Network > Wi-Fi > the network > IP assignment > Automatic).' 'Ställ Wi-Fi-kortet på "Erhåll IP-adress automatiskt" (Inställningar > Nätverk > Wi-Fi > nätet > IP-tilldelning > Automatisk).') }
    }
    $hard = ($S.AddressState -ne 'Preferred') -or $isApipa -or (-not $ip)
    if ($hard -and -not $ip -and $S.ProbeResult -eq 'ok') {
      # no IPv4 address but the internet answers (IPv6-only network): not a failure
      Set-Step $lad 'net.3' $T['net.3'] 'n/a' -Raw $raw -PatternsChecked $p3 -Text (L 'No IPv4 address (IPv6 only?). Internet works.' 'Ingen IPv4-adress (bara IPv6?). Internet fungerar.')
    }
    elseif ($hard) {
      $txt = if ($conflictCause) { $conflictCause.Text } elseif ($apipaCause) { $apipaCause.Text }
             elseif (-not $ip) { (L 'The adapter has no IPv4 address.' 'Kortet har ingen IPv4-adress.') }
             else { (L "The IP address $ip is not valid (state $($S.AddressState))." "IP-adressen $ip är inte giltig (läge $($S.AddressState)).") }
      Set-Step $lad 'net.3' $T['net.3'] 'fail' -Raw $raw -PatternsChecked $p3 -Text $txt
      $stop = $true
      if ($conflictCause) { Set-Cause $lad 'net-ip-conflict' $conflictCause.Title $conflictCause.Text $conflictCause.Fix }
      elseif ($apipaCause) { Set-Cause $lad 'net-apipa' $apipaCause.Title $apipaCause.Text $apipaCause.Fix }
      elseif ($staticCause) { Set-Cause $lad 'net-static-ip-wifi' $staticCause.Title $staticCause.Text $staticCause.Fix }
    }
    elseif ($conflictCause -or $staticCause) {
      $c = if ($conflictCause) { $conflictCause } else { $staticCause }
      Set-Step $lad 'net.3' $T['net.3'] 'warn' -Raw $raw -PatternsChecked $p3 -Text $c.Text
      if ($conflictCause) { [void]$pending.Add(@('net-ip-conflict', $conflictCause)) }
      if ($staticCause) { [void]$pending.Add(@('net-static-ip-wifi', $staticCause)) }
    }
    else {
      Set-Step $lad 'net.3' $T['net.3'] 'ok' -Raw $raw -PatternsChecked $p3 -Text (L "Valid IP address $ip$(if ($S.PrefixOrigin -eq 'Manual') { ' (fixed)' } else { '' })." "Giltig IP-adress $ip$(if ($S.PrefixOrigin -eq 'Manual') { ' (fast)' } else { '' }).")
    }
  }

  # net.4
  $p4 = @('net-static-wrong-subnet')
  if ($stop) { Set-Step $lad 'net.4' $T['net.4'] 'not_tested' -Text $skip -PatternsChecked $p4 }
  elseif (-not $S.Gateway) {
    if ($S.ProbeResult -eq 'ok') {
      Set-Step $lad 'net.4' $T['net.4'] 'n/a' -PatternsChecked $p4 -Raw (L 'No IPv4 default gateway.' 'Ingen IPv4-standardgateway.') `
        -Text (L 'No IPv4 gateway (IPv6, VPN or container). Internet works.' 'Ingen IPv4-gateway (IPv6, VPN eller container). Internet fungerar.')
    } else {
      Set-Step $lad 'net.4' $T['net.4'] 'fail' -PatternsChecked $p4 -Raw (L 'No IPv4 default gateway.' 'Ingen IPv4-standardgateway.') `
        -Text (L 'The adapter has no gateway (router) to send traffic to. Check the network settings or reconnect.' 'Kortet har ingen gateway (router) att skicka trafik till. Kolla nätverksinställningarna eller anslut igen.')
      $stop = $true
    }
  }
  elseif ($S.GatewayMac -or $S.PingOk) {
    Set-Step $lad 'net.4' $T['net.4'] 'ok' -PatternsChecked $p4 -Raw "Gateway $($S.Gateway), MAC $(if ($S.GatewayMac) { $S.GatewayMac } else { '-' }), ping $(if ($S.PingOk) { 'ok' } else { 'not used' })" `
      -Text (L "The router $($S.Gateway) answers." "Routern $($S.Gateway) svarar.")
  }
  else {
    $raw = "Gateway $($S.Gateway), MAC -, ping $(if ($null -eq $S.PingOk) { 'not used' } else { 'no answer' })"
    Set-Step $lad 'net.4' $T['net.4'] 'fail' -PatternsChecked $p4 -Raw $raw `
      -Text (L "The router $($S.Gateway) does not answer (no hardware address in the ARP table and no ping reply)." "Routern $($S.Gateway) svarar inte (ingen maskinvaruadress i ARP-tabellen och inget pingsvar).")
    $stop = $true
    if ($S.PrefixOrigin -eq 'Manual' -and $ip -and -not (Test-SameSubnet $ip $S.PrefixLength $S.Gateway)) {
      Set-Cause $lad 'net-static-wrong-subnet' (L 'Wrongly configured fixed IP address' 'Fel inställd fast IP-adress') `
        (L "The fixed IP address $ipRaw and the router $($S.Gateway) are not on the same network." "Den fasta IP-adressen $ipRaw och routern $($S.Gateway) ligger inte i samma nät.") `
        (L 'Set the adapter to "Obtain an IP address automatically", or correct the address, subnet mask and gateway.' 'Ställ kortet på "Erhåll IP-adress automatiskt", eller rätta adress, nätmask och gateway.')
    }
  }

  # net.5
  $p5 = @('net-dns-fail')
  if ($stop) { Set-Step $lad 'net.5' $T['net.5'] 'not_tested' -Text $skip -PatternsChecked $p5 }
  elseif ($S.DnsOk) { Set-Step $lad 'net.5' $T['net.5'] 'ok' -PatternsChecked $p5 -Raw $S.DnsDetail -Text (L 'DNS works.' 'DNS fungerar.') }
  else {
    Set-Step $lad 'net.5' $T['net.5'] 'fail' -PatternsChecked $p5 -Raw $S.DnsDetail `
      -Text (L 'The computer cannot look up names (DNS). Then no websites or services work.' 'Datorn kan inte slå upp namn (DNS). Då fungerar inga webbsidor eller tjänster.')
    $stop = $true
    Set-Cause $lad 'net-dns-fail' (L 'DNS does not work' 'DNS fungerar inte') `
      (L 'No name lookup succeeds although the router answers. Websites and services cannot be reached by name.' 'Inget namnuppslag lyckas fast routern svarar. Webbsidor och tjänster går inte att nå med namn.') `
      (L 'Disconnect and reconnect to the network. If that does not help: contact IT.' 'Koppla från och anslut nätverket igen. Hjälper det inte: kontakta IT.')
  }

  # net.6
  $p6 = @('net-captive-portal')
  $s6ok = $false
  if ($stop) { Set-Step $lad 'net.6' $T['net.6'] 'not_tested' -Text $skip -PatternsChecked $p6 }
  elseif ($S.ProbeResult -eq 'ok') { $s6ok = $true; Set-Step $lad 'net.6' $T['net.6'] 'ok' -PatternsChecked $p6 -Raw $S.ProbeDetail -Text (L 'The internet answers.' 'Internet svarar.') }
  elseif ($S.ProbeResult -eq 'none' -and @($S.ServiceResults).Count -and -not @($S.ServiceResults | Where-Object { -not $_.Ok }).Count) {
    # the check addresses do not answer (port 80 or a proxy blocked), but the organization's services do: not a failure
    Set-Step $lad 'net.6' $T['net.6'] 'not_checked' -PatternsChecked $p6 -Raw ($S.ProbeDetail + "`n" + $S.ProxyText) `
      -Text (L 'The check addresses do not answer (port 80 or a proxy may be blocked).' 'Kontrolladresserna svarar inte (port 80 eller en proxy kan vara blockerad).')
    Add-NotChecked (L 'Internet check addresses' 'Kontrolladresser för internet') 'timeout' (L "The check addresses don't answer (port 80 or a proxy may be blocked); the organisation's services answer." 'Kontrolladresserna svarar inte (port 80 eller en proxy kan vara blockerad); organisationens tjänster svarar.')
  }
  elseif ($S.ProbeResult -eq 'portal' -and $S.ProxyOn) {
    Set-Step $lad 'net.6' $T['net.6'] 'warn' -PatternsChecked $p6 -Raw ($S.ProbeDetail + "`n" + $S.ProxyText) `
      -Text (L 'The check addresses answer, but not as expected. A proxy is set and can rewrite the answer, so this may be a false alarm.' 'Kontrolladresserna svarar, men inte som väntat. En proxy är inställd och kan skriva om svaret, så det kan vara falskt larm.')
  }
  elseif ($S.ProbeResult -eq 'portal') {
    Set-Step $lad 'net.6' $T['net.6'] 'fail' -PatternsChecked $p6 -Raw $S.ProbeDetail `
      -Text (L 'The network answers, but with a different page than expected. The network probably wants a sign-in in the browser.' 'Nätet svarar, men med en annan sida än väntat. Nätet vill troligen ha inloggning i webbläsaren.')
    $stop = $true
    Set-Cause $lad 'net-captive-portal' (L 'The Wi-Fi requires a sign-in in the browser' 'Wi-Fi kräver inloggning i webbläsaren') `
      (L 'The internet check got a different answer than expected, which is how sign-in pages (captive portals) on guest and hotel networks behave.' 'Internetkontrollen fick ett annat svar än väntat, vilket är så inloggningssidor (captive portal) på gäst- och hotellnät beter sig.') `
      (L 'Open a web browser and go to a plain http address (for example http://neverssl.com). Sign in on the page that appears.' 'Öppna en webbläsare och gå till en vanlig http-adress (till exempel http://neverssl.com). Logga in på sidan som visas.')
  }
  else {
    Set-Step $lad 'net.6' $T['net.6'] 'fail' -PatternsChecked $p6 -Raw $S.ProbeDetail `
      -Text (L 'No check address answers. The computer has no internet access although the router answers. Try another network (for example a phone hotspot).' 'Ingen kontrolladress svarar. Datorn har inte internet fast routern svarar. Testa ett annat nät (till exempel telefonens hotspot).')
    $stop = $true
  }

  # net.7
  $p7 = @('net-proxy-vpn')
  $svcs = @($S.ServiceResults)
  if ($stop) { Set-Step $lad 'net.7' $T['net.7'] 'not_tested' -Text $skip -PatternsChecked $p7 }
  elseif (-not $svcs.Count) { Set-Step $lad 'net.7' $T['net.7'] 'n/a' -PatternsChecked $p7 -Text (L 'No known services of the organization to test.' 'Inga kända tjänster hos organisationen att testa.') }
  else {
    $bad = @($svcs | Where-Object { -not $_.Ok })
    $raw = ($svcs | ForEach-Object { "$($_.Name) ($($_.Host)): $(if ($_.Ok) { 'OK' } else { (L 'UNREACHABLE' 'NÅS INTE') })" }) -join "`n"
    if (-not $bad.Count) { Set-Step $lad 'net.7' $T['net.7'] 'ok' -PatternsChecked $p7 -Raw $raw -Text (L 'All known services respond.' 'Alla kända tjänster svarar.') }
    else {
      $names = ($bad | ForEach-Object { $_.Name }) -join ', '
      Set-Step $lad 'net.7' $T['net.7'] 'fail' -PatternsChecked $p7 -Raw $raw `
        -Text ((L 'Cannot reach: ' 'Når inte: ') + $names + '. ' + (L 'Try another network (for example a phone hotspot). If it works there, the problem is in the network or firewall.' 'Testa ett annat nät (till exempel telefonens hotspot). Fungerar det där ligger felet i nätet eller brandväggen.'))
      $stop = $true
      if ($s6ok -and ($S.ProxyOn -or $S.VpnUp)) {
        $pvText = (@($S.ProxyText, $(if ($S.VpnUp) { (L 'VPN active: ' 'VPN aktiv: ') + $S.VpnText })) | Where-Object { $_ }) -join '. '
        Set-Cause $lad 'net-proxy-vpn' (L 'A proxy or VPN may be blocking the service' 'En proxy eller ett VPN kan blockera tjänsten') `
          ((L "The internet works but $names cannot be reached, and a proxy or VPN is active. " "Internet fungerar men $names går inte att nå, och en proxy eller ett VPN är aktivt. ") + $pvText) `
          (L 'Turn the VPN off (or use a network without proxy) and try again. If it works then, tell IT.' 'Stäng av VPN (eller använd ett nät utan proxy) och testa igen. Fungerar det då: säg till IT.')
      }
    }
  }

  # a cause found on a warning step is shown only when no step failed (a failing step's own cause comes first)
  if ($pending.Count) {
    $pc = $pending[0]
    if (-not $stop) { Set-Cause $lad $pc[0] $pc[1].Title $pc[1].Text $pc[1].Fix }
    elseif (-not $lad.Cause) {
      # a later step failed with no known pattern: keep the earlier hint as "may be related" in the unknown-cause text
      $ff = @($lad.Steps | Where-Object { $_.Status -eq 'fail' -and -not $_.Cheap }) | Select-Object -First 1
      if ($ff) { $ff.Text = ($ff.Text + ' ' + (L 'May be related: ' 'Kan hänga ihop: ') + $pc[1].Title + '.').Trim() }
    }
  }
  # direct cable to a D.A.G.A.G. box: a 169.254 address or no gateway is expected, so a break at net.3-net.7 is not a problem
  $ff = @($lad.Steps | Where-Object { $_.Status -eq 'fail' -and -not $_.Cheap }) | Select-Object -First 1
  if ($DirectCable -and $ff -and $ff.Id -match '^net\.[3-7]$' -and ($ip -like '169.254.*' -or -not $S.Gateway)) { $lad.Direct = $true }
  $lad
}

Invoke-Check (L 'Network and internet' 'Nätverk och internet') @('network','office','signin','all') {
  Save-Log 'ipconfig.txt' (ipconfig /all)
  $netState = Get-NetState
  $netLadder = Invoke-NetworkLadder $netState
  Complete-Ladder $netLadder
  $pv = @($netState.ProxyText, $(if ($netState.VpnUp) { (L 'VPN active: ' 'VPN aktiv: ') + $netState.VpnText })) | Where-Object { $_ }
  if ($pv.Count) { Add-Finding -Area (L 'Network' 'Nätverk') -Title (L 'Proxy or VPN' 'Proxy eller VPN') -Status Info -Tags @('network','office') -Weight 4 -Text ($pv -join '. ') -Fix (L 'If something does not work: try with the VPN turned off.' 'Om något inte fungerar: testa med VPN avstängt.') }
}

# ================================================================= PRINTERS
Invoke-Check (L 'Printers' 'Skrivare') @('printer','all') {
  $pr = @(Get-CimInstance Win32_Printer)
  $def = $pr | Where-Object Default | Select-Object -First 1
  $det = ($pr | ForEach-Object { (L "$($_.Name)$(if ($_.Default) {' [default]'}) - port $($_.PortName), status $($_.PrinterStatus), offline: $($_.WorkOffline)" "$($_.Name)$(if ($_.Default) {' [standard]'}) - port $($_.PortName), status $($_.PrinterStatus), offline: $($_.WorkOffline)") }) -join "`n"
  if (-not $pr.Count) { Add-Finding -Area (L 'Printers' 'Skrivare') -Title (L 'Installed printers' 'Installerade skrivare') -Status $(if ($Symptoms -contains 'printer') {'Error'} else {'Info'}) -Weight 8 -Tags @('printer') -Text (L 'No printers are installed.' 'Inga skrivare är installerade.') -Fix (L 'Settings > Bluetooth & devices > Printers & scanners > Add device.' 'Inställningar > Bluetooth och enheter > Skrivare och skannrar > Lägg till enhet.'); return }
  Add-Finding -Area (L 'Printers' 'Skrivare') -Title (L 'Installed printers' 'Installerade skrivare') -Status Info -Text (L "$($pr.Count) printer(s). Default: $($def.Name)" "$($pr.Count) skrivare. Standard: $($def.Name)") -Details $det
  $off = @($pr | Where-Object { $_.WorkOffline -and $_.Name -notmatch 'PDF|XPS|OneNote|Fax' })
  if ($off.Count) { Add-Finding -Area (L 'Printers' 'Skrivare') -Title (L 'Printers offline' 'Skrivare offline') -Status Warning -Weight 7 -Tags @('printer') -Text ("Offline: " + (($off | ForEach-Object Name) -join ', ')) -Fix (L 'Check that the printer is on and connected to the same network.' 'Kontrollera att skrivaren är på och ansluten till samma nätverk.') }
  $jobs = @(Get-CimInstance Win32_PrintJob)
  # JobStatus is localized; also match the Swedish word for error
  $stuck = @($jobs | Where-Object { $_.JobStatus -match 'Error|Fel|Blocked' -or ($Now - $_.TimeSubmitted).TotalMinutes -gt 30 })
  if ($stuck.Count) { Add-Finding -Area (L 'Printers' 'Skrivare') -Title (L 'Stuck print jobs' 'Utskrifter som fastnat') -Status Warning -Weight 8 -Tags @('printer') -Text (L "$($stuck.Count) print job(s) are stuck in the queue." "$($stuck.Count) utskrift(er) har fastnat i kön.") -Fix (L 'Open the print queue and cancel old jobs. Restart the computer and the printer.' 'Öppna skrivarkön och avbryt gamla utskrifter. Starta om datorn och skrivaren.') }
  foreach ($p in ($pr | Where-Object { $_.Name -notmatch 'PDF|XPS|OneNote|Fax' })) {
    $port = Get-PrinterPort -Name $p.PortName
    if ($port -and $port.PrinterHostAddress) {
      $h = $port.PrinterHostAddress
      # A dotted address that is not four numbers 0-255 (e.g. 10.1002.50, a typo) cannot reach the printer at all
      if ($h -match '^[\d.]+$' -and -not ($h -match '^\d{1,3}(\.\d{1,3}){3}$' -and @($h.Split('.') | Where-Object { [int]$_ -gt 255 }).Count -eq 0)) {
        Add-Finding -Area (L 'Printers' 'Skrivare') -Title (L "Printer address is not valid: $($p.Name)" "Skrivaradressen är ogiltig: $($p.Name)") -Status Error -Weight 9 -Tags @('printer') `
          -Text (L "The port uses $h, which is not a valid IP address (it needs four numbers 0-255, like 192.168.1.50). Nothing can be printed to it." "Porten använder $h, som inte är en giltig IP-adress (det ska vara fyra tal 0-255, t.ex. 192.168.1.50). Det går inte att skriva ut till den.") `
          -Fix (L 'Check the printer''s real address (printer menu or a configuration page) and correct the port: Printer properties > Ports > Configure port. Needs admin.' 'Kolla skrivarens riktiga adress (skrivarens meny eller en konfigurationssida) och rätta porten: Skrivaregenskaper > Portar > Konfigurera port. Kräver admin.')
        continue
      }
      # 010.001.002.050 is read as octal (8.1.2.40) by Windows itself, so the port may point at the wrong address
      if ($h -match '^\d{1,3}(\.\d{1,3}){3}$' -and $h -match '(^|\.)0\d') {
        $fixed = (($h.Split('.') | ForEach-Object { [int]$_ }) -join '.')
        $octal = try { [Net.IPAddress]::Parse($h).ToString() } catch { '?' }
        Add-Finding -Area (L 'Printers' 'Skrivare') -Title (L "Printer address with leading zeros: $($p.Name)" "Skrivaradress med inledande nollor: $($p.Name)") -Status Warning -Weight 8 -Tags @('printer') `
          -Text (L "The port uses $h. A number that starts with 0 is read as octal, so Windows may send the prints to $octal instead of $fixed." "Porten använder $h. Ett tal som börjar med 0 läses som oktalt, så Windows kan skicka utskrifterna till $octal i stället för $fixed.") `
          -Fix (L "Change the printer port to $fixed (Printer properties > Ports > Configure port). Needs admin." "Ändra skrivarporten till $fixed (Skrivaregenskaper > Portar > Konfigurera port). Kräver admin.")
        $h = $fixed
      }
      $reach = (Test-Tcp $h 9100 2000) -or (Test-Tcp $h 631 2000) -or (Test-Tcp $h 80 2000)
      if (-not $reach) { Add-Finding -Area (L 'Printers' 'Skrivare') -Title (L "Printer not responding: $($p.Name)" "Skrivaren svarar inte: $($p.Name)") -Status Error -Weight 9 -Tags @('printer') -Text (L "The printer at $h does not respond on the network." "Skrivaren på $h svarar inte på nätverket.") -Fix (L 'Check that the printer is on and connected. If it got a new IP address, the port needs updating (IT).' 'Kontrollera att skrivaren är på och ansluten. Har skrivaren fått ny IP-adress måste porten uppdateras (IT).') }
      else { Add-Finding -Area (L 'Printers' 'Skrivare') -Title (L "Printer responds: $($p.Name)" "Skrivaren svarar: $($p.Name)") -Status OK -Text (L "The printer at $h responds." "Skrivaren på $h svarar.") }
    }
  }
}

# ================================================================= OFFICE / TEAMS / ONEDRIVE
Invoke-Check (L 'Microsoft 365 apps' 'Microsoft 365-appar') @('office','all') {
  $c2r = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration'
  $channels = @{ '492350f6-3a01-4f97-b9c0-c7c6ddf67d60'=(L 'Current Channel' 'Aktuell kanal'); '64256afe-f5d9-4f86-8936-8840a6a4f5be'=(L 'Current Channel (Preview)' 'Aktuell kanal (förhandsversion)'); '55336b82-a18d-4dd6-b5f6-9e5095c314a6'=(L 'Monthly Enterprise Channel' 'Månatlig företagskanal'); '7ffbc6bf-bc32-4f92-8982-f9dd17fd3114'=(L 'Semi-Annual Enterprise Channel' 'Halvårskanal'); 'b8f9b850-328d-4355-9145-c59439a0c4cf'=(L 'Semi-Annual Enterprise Channel (Preview)' 'Halvårskanal (förhandsversion)'); '5440fd1f-7ecb-4221-8110-145efaa6372f'=(L 'Beta Channel' 'Beta') }
  if ($c2r) {
    $url = "$($c2r.UpdateChannel) $($c2r.CDNBaseUrl)"
    $ch = ($channels.Keys | Where-Object { $url -match $_ } | Select-Object -First 1)
    Add-Finding -Area 'Microsoft 365' -Title (L 'Office version and channel' 'Office-version och kanal') -Status Info -Text ("Version {0}, {1}." -f $c2r.VersionToReport, $(if ($ch) { $channels[$ch] } else { (L 'unknown channel' 'okänd kanal') }))
  } else { Add-Finding -Area 'Microsoft 365' -Title (L 'Office version and channel' 'Office-version och kanal') -Status Info -Text (L 'Microsoft 365 apps (Click-to-Run) were not found.' 'Microsoft 365-appar (Click-to-Run) hittades inte.') }

  $newTeams = "$env:LOCALAPPDATA\Packages\MSTeams_8wekyb3d8bbwe\LocalCache"
  $oldTeams = "$env:APPDATA\Microsoft\Teams"
  foreach ($t in @(@((L 'New Teams' 'Nya Teams'), $newTeams), @((L 'Classic Teams' 'Klassiska Teams'), $oldTeams))) {
    if (Test-Path $t[1]) {
      $size = (Get-ChildItem $t[1] -Recurse -File -Force | Measure-Object Length -Sum).Sum / 1MB
      $st = if ($size -gt 1500) {'Warning'} else {'Info'}
      $teamsId = if ($st -eq 'Warning') { $(if ($t[1] -eq $newTeams) { 'TEAMS_CACHE_LARGE_NEW' } else { 'TEAMS_CACHE_LARGE_CLASSIC' }) } else { '' }
      Add-Finding -Area 'Microsoft 365' -Title "$($t[0]): cache" -Status $st -Tags @('office') -Weight 5 -Id $teamsId -Text ((L 'The cache is {0:N0} MB.' 'Cachen är {0:N0} MB.') -f $size) `
        -Fix $(if ($st -eq 'Warning') { (L 'A large cache can cause odd errors in Teams. Quit Teams and clear the cache (Settings > Apps > Teams > Advanced options > Reset), after checking with IT.' 'Stor cache kan ge konstiga fel i Teams. Avsluta Teams och töm cachen (Inställningar > Appar > Teams > Avancerade alternativ > Återställ), efter avstämning med IT.') })
    }
  }
  if ((Test-Path $oldTeams) -and (Test-Path $newTeams)) { Add-Finding -Area 'Microsoft 365' -Title (L 'Classic Teams still installed' 'Gamla Teams finns kvar') -Status Info -Tags @('office') -Text (L 'Both classic and new Teams are present. Classic Teams is retired and can conflict.' 'Både klassiska och nya Teams finns. Klassiska Teams är avvecklat och kan krocka.') }

  $ost = @(Get-ChildItem "$env:LOCALAPPDATA\Microsoft\Outlook" -Filter *.ost)
  foreach ($o in $ost) {
    $gb = $o.Length / 1GB
    if ($gb -gt 40) { Add-Finding -Area 'Microsoft 365' -Title (L 'Outlook''s local data file is nearly full' 'Outlooks lokala fil är nästan full') -Status Warning -Weight 7 -Tags @('office','slow') -Text ((L '{0} is {1:N1} GB (the limit is 50 GB).' '{0} är {1:N1} GB (gränsen är 50 GB).') -f $o.Name, $gb) -Fix (L 'Keep less mail offline: File > Account Settings > select the account > move the slider down.' 'Minska hur mycket e-post som sparas offline: Arkiv > Kontoinställningar > välj kontot > dra ner reglaget.') }
  }

  # Work accounts are Business1, Business2, ...; OneDriveCommercial is set when a work account is signed in
  $od = Get-ChildItem 'HKCU:\Software\Microsoft\OneDrive\Accounts' | Where-Object { $_.PSChildName -like 'Business*' } |
        ForEach-Object { Get-ItemProperty $_.PSPath } | Where-Object { $_.UserEmail -or $_.UserFolder } | Select-Object -First 1
  if (-not $od -and $env:OneDriveCommercial) { $od = [pscustomobject]@{ UserEmail = (L 'work account' 'jobbkonto'); UserFolder = $env:OneDriveCommercial } }
  if ($od -and -not $od.UserEmail) { $od | Add-Member -NotePropertyName UserEmail -NotePropertyValue $od.UserFolder -Force }
  $odRun = Get-Process OneDrive
  if (-not $od.UserEmail) { Add-Finding -Area 'Microsoft 365' -Title (L 'OneDrive for work' 'OneDrive för jobbet') -Status Warning -Weight 6 -Tags @('office') -Only work_account -Text (L 'OneDrive is not signed in with a work account.' 'OneDrive är inte inloggat med jobbkontot.') -Fix (L 'Start OneDrive and sign in with your work email.' 'Starta OneDrive och logga in med jobbmejlen.') }
  elseif (-not $odRun) { Add-Finding -Area 'Microsoft 365' -Title (L 'OneDrive for work' 'OneDrive för jobbet') -Status Warning -Weight 7 -Tags @('office') -Text (L "OneDrive is signed in ($($od.UserEmail)) but not running, so nothing syncs." "OneDrive är inloggat ($($od.UserEmail)) men körs inte just nu, så inget synkas.") -Fix (L 'Start OneDrive from the Start menu.' 'Starta OneDrive från Start-menyn.') }
  else {
    $kfm = @()
    $us = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
    foreach ($f in 'Desktop','Personal') { $v = [Environment]::ExpandEnvironmentVariables("$($us.$f)"); if ($v -match 'OneDrive' -or ($od.UserFolder -and $v.StartsWith("$($od.UserFolder)", [StringComparison]::OrdinalIgnoreCase))) { $kfm += $f } }
    Add-Finding -Area 'Microsoft 365' -Title (L 'OneDrive for work' 'OneDrive för jobbet') -Status OK -Text ((L "Signed in as {0} and running. Backed up to OneDrive: {1}." "Inloggat som {0} och igång. Säkerhetskopieras till OneDrive: {1}.") -f $od.UserEmail, $(if ($kfm.Count) { ($kfm | ForEach-Object { @{ Desktop=(L 'Desktop' 'Skrivbord'); Personal=(L 'Documents' 'Dokument') }[$_] }) -join ', ' } else { (L 'no' 'nej') }))
  }
}

# ================================================================= SIGN-IN AND MANAGEMENT (ladder)
# Judges only what is stored on the computer (dsregcmd, Enrollments, scheduled tasks, event log, certificates). Whether the
# computer is compliant and what Conditional Access decides is settled in the cloud, so it is only listed under "Not checked".
Invoke-Check (L 'Sign-in and management' 'Inloggning och hantering') @('signin','office','all') {
  Save-Log 'dsregcmd.txt' $script:DsRegRaw
  $ds = $script:DsReg
  $idk = "$($script:Detected.identity)"; $mgmt = "$($script:Detected.management)"
  $mgmtNames = @{ intune='Intune'; jamf='Jamf'; kandji='Kandji'; workspace_one='Workspace ONE'; mosyle='Mosyle'; other=(L 'MDM (unknown vendor)' 'MDM (okänd leverantör)') }
  $mgmtName = $(if ($mgmtNames.ContainsKey($mgmt)) { $mgmtNames[$mgmt] } else { $mgmt })
  $script:Facts[(L 'Entra join' 'Entra-anslutning')] = "AzureAdJoined=$($ds['AzureAdJoined']), DomainJoined=$($ds['DomainJoined']), WorkplaceJoined=$($ds['WorkplaceJoined']), Tenant=$($ds['TenantName'])"
  $idLabels = @{ entra_joined=(L 'Entra joined' 'Entra-ansluten'); entra_registered=(L 'Entra registered' 'Entra-registrerad'); ad=(L 'domain (AD)' 'domän (AD)'); local=(L 'local account' 'lokalt konto')
                 microsoft_account=(L 'Microsoft account' 'Microsoft-konto'); google=(L 'Google account' 'Google-konto'); unknown=(L 'unknown account type' 'okänd kontotyp') }
  $idLabel = $(if ($idLabels.ContainsKey($idk)) { $idLabels[$idk] } else { $idk })
  $lad = New-Ladder 'identity' (L 'Sign-in and management' 'Inloggning och hantering') @('signin','office')

  # ---- id.1 account
  $t1 = L 'Signed-in account' 'Inloggat konto'
  if ($OtherUser) {
    Set-Step $lad 'id.1' $t1 'warn' (L "The tool runs as $RunAsUser, but $ConsoleUser is signed in. The results describe $RunAsUser, not the person with the problem." "Verktyget körs som $RunAsUser, men $ConsoleUser är inloggad. Resultaten gäller $RunAsUser, inte den som har problemet.") "RunAs=$RunAsUser; Console=$ConsoleUser; type=$idk" @('idm-wrong-account')
  } else {
    Set-Step $lad 'id.1' $t1 'ok' (L "Signed in as $RunAsUser ($idLabel)." "Inloggad som $RunAsUser ($idLabel).") "RunAs=$RunAsUser; type=$idk" @('idm-wrong-account')
  }

  # ---- id.2 joined to an organization
  $t2 = L 'Joined to an organization' 'Kopplad till en organisation'
  $raw2 = "AzureAdJoined=$($ds['AzureAdJoined']); DomainJoined=$($ds['DomainJoined']); WorkplaceJoined=$($ds['WorkplaceJoined']); Tenant=$($ds['TenantName'])"
  if ($mgmt -ne 'none' -and $idk -in 'local','unknown') {
    Set-Step $lad 'id.2' $t2 'fail' (L "The computer is managed ($mgmtName) but is neither joined to Entra or a domain nor registered with a work account." "Datorn hanteras ($mgmtName) men är varken ansluten till Entra eller en domän eller registrerad med ett jobbkonto.") $raw2 @('idm-intune-mdm-only')
    if ($mgmt -eq 'intune' -and $lad.Steps[$lad.Steps.Count - 1].Status -ne 'not_tested') {
      Set-Cause $lad 'idm-intune-mdm-only' (L 'Enrolled in Intune without a work account' 'Inskriven i Intune utan jobbkonto') `
        (L 'The computer is enrolled in Intune with "device management only". It is not joined to Entra and has no work account, so it is not counted as approved and sign-in to work apps can fail.' 'Datorn är inskriven i Intune via "endast enhetshantering". Den är varken ansluten till Entra eller har något jobbkonto, så den räknas inte som godkänd och inloggning i jobbappar kan misslyckas.') `
        (L 'Contact IT. The computer needs to be joined to Entra or have the work account added (Settings > Accounts > Access work or school).' 'Kontakta IT. Datorn behöver anslutas till Entra eller få jobbkontot tillagt (Inställningar > Konton > Åtkomst till arbete eller skola).')
    }
  } elseif ($idk -in 'local','unknown') {
    Set-Step $lad 'id.2' $t2 'n/a' (L 'The computer is not joined to an organization and not managed.' 'Datorn är inte kopplad till någon organisation och hanteras inte.') $raw2 @('idm-intune-mdm-only')
  } else {
    $hybrid = ($idk -eq 'entra_joined' -and $ds['DomainJoined'] -eq 'YES')
    $t2x = switch ($idk) {
      'entra_joined'     { $(if ($hybrid) { (L "Hybrid joined (Entra and domain). Tenant: $($ds['TenantName'])." "Hybridansluten (Entra och domän). Tenant: $($ds['TenantName']).") } else { (L "Joined to Entra. Tenant: $($ds['TenantName'])." "Ansluten till Entra. Tenant: $($ds['TenantName']).") }) }
      'entra_registered' { L 'Microsoft Entra registered: the work account is added under Access work or school (typical for personal devices and Windows Home).' 'Microsoft Entra-registrerad: jobbkontot är tillagt under Åtkomst till arbete eller skola (vanligt för privata datorer och Windows Home).' }
      'ad'               { L 'Joined to a domain (AD).' 'Ansluten till en domän (AD).' }
      default            { L "Account type: $idLabel." "Kontotyp: $idLabel." }
    }
    Set-Step $lad 'id.2' $t2 'ok' $t2x $raw2 @('idm-intune-mdm-only')
  }

  # ---- id.3 managed centrally. Only finished enrollments count as management; leftovers are the stale pattern.
  $t3 = L 'Managed centrally' 'Hanteras centralt'
  $stale = @()
  if ($mgmt -eq 'none') {
    $stale = @(Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Enrollments' | ForEach-Object { Get-ItemProperty $_.PSPath } | Where-Object { $_.ProviderID -eq 'MS DM Server' -and $_.EnrollmentState -ne 1 })
  }
  if ($mgmt -ne 'none') {
    $enrUpn = (@(Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Enrollments' | ForEach-Object { Get-ItemProperty $_.PSPath } | Where-Object { $_.EnrollmentState -eq 1 -and $_.UPN }) | Select-Object -First 1).UPN
    $enrTxt = $(if ($enrUpn) { (L "Enrolled as $enrUpn." "Registrerad med $enrUpn.") } elseif ($mgmt -eq 'intune') { (L 'Enrolled (device enrollment, no user).' 'Registrerad (enhetsregistrering utan användare).') } else { '' })
    Set-Step $lad 'id.3' $t3 'ok' ((L "Managed by $mgmtName$(if ($script:Detected.management_server) { ' (' + $script:Detected.management_server + ')' })." "Hanteras av $mgmtName$(if ($script:Detected.management_server) { ' (' + $script:Detected.management_server + ')' }).") + $(if ($enrTxt) { ' ' + $enrTxt })) "management=$mgmt; server=$($script:Detected.management_server)" @('idm-intune-stale')
  } elseif ($stale.Count) {
    Set-Step $lad 'id.3' $t3 'fail' (L 'An Intune enrollment was started but never finished (leftovers of a failed or removed enrollment).' 'En Intune-registrering påbörjades men blev aldrig klar (rester av en misslyckad eller borttagen registrering).') ("EnrollmentState=" + (($stale | ForEach-Object { "$($_.EnrollmentState)" }) -join ',')) @('idm-intune-stale')
    if ($lad.Steps[$lad.Steps.Count - 1].Status -ne 'not_tested') {
      Set-Cause $lad 'idm-intune-stale' (L 'Half-finished Intune enrollment' 'Halvfärdig Intune-inskrivning') `
        (L 'Only leftovers of an Intune enrollment were found (EnrollmentState is not 1). The computer is not managed even though it looks enrolled.' 'Bara rester av en Intune-inskrivning hittades (EnrollmentState är inte 1). Datorn hanteras inte trots att den ser inskriven ut.') `
        (L 'Settings > Accounts > Access work or school: remove the broken connection and enroll again, or ask IT.' 'Inställningar > Konton > Åtkomst till arbete eller skola: ta bort den trasiga anslutningen och registrera igen, eller fråga IT.')
    }
  } else {
    Set-Step $lad 'id.3' $t3 'n/a' (L 'No central management was found on the computer.' 'Ingen central hantering hittades på datorn.') 'management=none' @('idm-intune-stale')
  }

  # ---- id.4 management works locally (last sync, errors, expired device certificate)
  $t4 = L 'Management works locally' 'Hanteringen fungerar lokalt'
  if ($mgmt -eq 'none') {
    Set-Step $lad 'id.4' $t4 'n/a' (L 'No management, nothing to check.' 'Ingen hantering, inget att kontrollera.') '' @()
  } else {
    $tasks = @(Get-ScheduledTask -TaskPath '\Microsoft\Windows\EnterpriseMgmt\*' | Get-ScheduledTaskInfo | Where-Object { $_.LastRunTime -and $_.LastRunTime.Year -gt 2000 })
    $lastSync = ($tasks | Sort-Object LastRunTime | Select-Object -Last 1).LastRunTime
    if (-not $lastSync) {
      $ev = Get-WinEvent -LogName 'Microsoft-Windows-DeviceManagement-Enterprise-Diagnostics-Provider/Admin' -MaxEvents 1
      if ($ev) { $lastSync = $ev.TimeCreated }
    }
    $errs = @(Get-WinEvent -FilterHashtable @{ LogName='Microsoft-Windows-DeviceManagement-Enterprise-Diagnostics-Provider/Admin'; Level=2; StartTime=$Now.AddDays(-7) } -MaxEvents 100)
    $mdmCerts = @((@(Get-ChildItem Cert:\LocalMachine\My)) | Where-Object { $_.Issuer -match 'Intune|MDM' })
    $expired = @($mdmCerts | Where-Object { $_.NotAfter -lt $Now })
    $lines4 = @(); $raw4 = @(); $st4 = 'ok'
    $syncHours = $null
    if ($lastSync) {
      $syncHours = ($Now - $lastSync).TotalHours
      $raw4 += "LastSync=$($lastSync.ToString('yyyy-MM-dd HH:mm'))"
      $lines4 += ((L "Last sync/activity {0} ({1:N0} hours ago)." "Senaste synk/aktivitet {0} ({1:N0} timmar sedan).") -f $lastSync.ToString('yyyy-MM-dd HH:mm'), $syncHours)
    } elseif (-not $IsAdmin) {
      Add-NotChecked (L 'Last management sync' 'Senaste hanteringssynk') admin (L 'Could not read the last sync without admin.' 'Kunde inte läsa senaste synk utan admin.')
    } else { $lines4 += (L 'No sync was found.' 'Ingen synk hittades.') }
    if ($errs.Count) {
      $top = $errs | Group-Object Id | Sort-Object Count -Descending | Select-Object -First 5 | ForEach-Object { (L "Event $($_.Name) ($($_.Count)x): $((($_.Group[0].Message) -split "`r?`n")[0])" "Händelse $($_.Name) ($($_.Count) ggr): $((($_.Group[0].Message) -split "`r?`n")[0])") }
      $raw4 += $top
      $lines4 += (L "$($errs.Count) error events in the management log in the last 7 days. Some are common and harmless: compare with what the management portal shows." "$($errs.Count) felhändelser i hanteringsloggen senaste 7 dagarna. Några är vanliga och ofarliga: jämför med vad hanteringsportalen visar.")
    }
    if ($expired.Count) {
      $st4 = 'fail'
      $raw4 += ($expired | ForEach-Object { "$($_.Subject) - $(L 'expired' 'gick ut') $($_.NotAfter.ToString('yyyy-MM-dd'))" })
      $lines4 = @((L 'The management device certificate has expired, so the computer can no longer talk to the management system. It renews on sync; if that does not help the computer has to be re-enrolled (IT).' 'Hanteringens enhetscertifikat har gått ut, så datorn kan inte längre prata med hanteringssystemet. Det förnyas vid synk; hjälper det inte måste datorn registreras om (IT).')) + $lines4
    } elseif (($null -ne $syncHours -and $syncHours -gt 48) -or $errs.Count) { $st4 = 'warn' }
    if ($st4 -eq 'ok' -and -not $lines4.Count) { $lines4 = @(L 'No problems found locally.' 'Inga problem hittades lokalt.') }
    Set-Step $lad 'id.4' $t4 $st4 ($lines4 -join ' ') ($raw4 -join "`n") @()
    # logs and facts that stay from the old Intune check
    $areas = @(Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device' | Where-Object { $_.ValueCount -gt 0 } | ForEach-Object { $_.PSChildName })
    Add-Finding -Area (L 'Management' 'Hantering') -Title (L 'Policy areas applied on this computer (local)' 'Principområden som gäller på datorn (lokalt)') -Status Info -Text (L 'Settings areas that have values set on the computer. Compare with the policies in the management portal.' 'Inställningsområden som har värden satta på datorn. Jämför med principerna i hanteringsportalen.') -Details ($areas -join ', ')
    if ($IsAdmin -and $Anonymize) {
      Add-Finding -Area (L 'Management' 'Hantering') -Title (L 'MDM diagnostics' 'MDM-diagnostik') -Status Info -Text (L 'Not saved: the MDM diagnostics file is full of names and IDs that cannot be cleaned, so it is left out of an anonymized report.' 'Sparades inte: MDM-diagnostikfilen är full av namn och ID:n som inte går att tvätta, så den utelämnas ur en anonymiserad rapport.')
    } elseif ($IsAdmin) {
      $zip = Join-Path $LogDir (L 'MDMDiagnostics.zip' 'MDMDiagnostik.zip')
      Start-Process -FilePath "$env:WINDIR\System32\MdmDiagnosticsTool.exe" -ArgumentList "-area DeviceEnrollment;DeviceProvisioning;Autopilot -zip `"$zip`"" -Wait -WindowStyle Hidden
      Add-Finding -Area (L 'Management' 'Hantering') -Title (L 'MDM diagnostics' 'MDM-diagnostik') -Status Info -Text (L 'Full MDM diagnostics saved to logs\MDMDiagnostics.zip.' 'Fullständig MDM-diagnostik sparades i loggar\MDMDiagnostik.zip.')
    } else { Add-Finding -Area (L 'Management' 'Hantering') -Title (L 'MDM diagnostics' 'MDM-diagnostik') -Status Skipped -Admin -Text (L 'Full MDM diagnostics need admin.' 'Fullständig MDM-diagnostik kräver admin.') }
  }

  # ---- id.5 sign-in to the cloud (PRT for Entra joined, clock for everyone)
  $t5 = L 'Sign-in to the cloud works' 'Inloggningen mot molnet fungerar'
  $diff = $script:ClockDiff
  $clockBad = ($null -ne $diff -and [math]::Abs($diff) -gt 300)
  $clockWarn = ($null -ne $diff -and [math]::Abs($diff) -gt 60)
  $prt = "$($ds['AzureAdPrt'])"
  # the PRT belongs to the signed-in user; dsregcmd runs in this session, so another account's PRT is not judged (see not_checked)
  $noPrt = (-not $OtherUser -and $idk -eq 'entra_joined' -and $prt -eq 'NO')
  $devAuth = "$($ds['DeviceAuthStatus'])"
  $badDev = ($idk -eq 'entra_joined' -and $devAuth -and $devAuth -ne 'SUCCESS')
  $raw5 = @("AzureAdPrt=$prt"; $(if ($null -ne $diff) { "ClockDiff=${diff}s" }); $(if ($devAuth) { "DeviceAuthStatus=$devAuth" })) -join '; '
  $pats5 = @('idm-entra-no-prt', 'idm-clock-skew')
  # Without a network the cloud sign-in cannot work, so a missing PRT or a failed device check says nothing about Entra itself.
  # 0x?000023C = STATUS_NETWORK_UNREACHABLE; 0x80072EE2/EE7/EFD/EFE = timeout, name not resolved, cannot connect, connection aborted.
  $netL = @($script:Ladders | Where-Object { $_.Id -eq 'network' }) | Select-Object -First 1
  $netDown = [bool]($netL -and $netL.FailedAt -and $netL.FailedAt -ne 'net.7')
  $netCode = ($devAuth -match '(?i)0x[cd]000023c|0x80072e(e2|e7|fd|fe)')
  if ($netDown -and ($noPrt -or $badDev) -and -not $clockBad) {
    $why = L "The computer does not reach the network (Network fails at $($netL.FailedAt)), so the sign-in to the cloud could not be checked. Fix the network and run the tool again." "Datorn når inte nätet (Nätverk fallerar i $($netL.FailedAt)), så inloggningen mot molnet gick inte att kontrollera. Rätta nätverket och kör verktyget igen."
    Set-Step $lad 'id.5' $t5 'not_checked' $why $raw5 $pats5
    Add-NotChecked "id.5 $t5" no_network $why
  } elseif ($clockBad -or $noPrt -or $badDev) {
    $x = @()
    if ($clockBad) { $x += (L "The clock is $diff seconds off from Microsoft's servers." "Klockan skiljer $diff sekunder från Microsofts servrar.") }
    if ($noPrt) { $x += (L 'The computer has no valid sign-in token (PRT).' 'Datorn har ingen giltig inloggningstoken (PRT).') }
    if ($badDev -and $netCode) { $x += (L "DeviceAuthStatus: $devAuth. The computer did not reach Entra (the error code means the network could not be reached). Check the network, proxy and firewall." "DeviceAuthStatus: $devAuth. Datorn nådde inte Entra (felkoden betyder att nätet inte gick att nå). Kontrollera nätverk, proxy och brandvägg.") }
    elseif ($badDev) { $x += (L "DeviceAuthStatus: $devAuth. The device may have been deleted or disabled in Entra." "DeviceAuthStatus: $devAuth. Datorn kan vara borttagen eller inaktiverad i Entra.") }
    Set-Step $lad 'id.5' $t5 'fail' ($x -join ' ') $raw5 $pats5
    if ($lad.Steps[$lad.Steps.Count - 1].Status -ne 'not_tested') {
      if ($clockBad) {
        Set-Cause $lad 'idm-clock-skew' (L 'The clock is wrong' 'Klockan går fel') `
          (L "The clock is $diff seconds off from Microsoft's servers. A wrong clock causes strange errors with sign-in, MFA and certificates." "Datorns klocka skiljer sig $diff sekunder från Microsofts servrar. Fel tid ger konstiga fel vid inloggning, MFA och certifikat.") `
          (L 'Settings > Time & language > Date & time > turn on "Set time automatically" and click "Sync now".' 'Inställningar > Tid och språk > Datum och tid > slå på "Ange tid automatiskt" och klicka "Synkronisera nu".')
      }
      if ($noPrt) {
        Set-Cause $lad 'idm-entra-no-prt' (L 'No sign-in token (PRT)' 'Ingen inloggningstoken (PRT)') `
          (L 'The computer has no valid sign-in token (PRT). The user then has to sign in again and again, and Conditional Access may block them.' 'Datorn har ingen giltig inloggningstoken (PRT). Då måste användaren logga in om och om igen, och villkorsstyrd åtkomst kan blockera.') `
          (L 'Lock the computer (Win+L) and unlock with the password (not PIN). Restart. If that does not help: Settings > Accounts > Access work or school, and contact IT.' 'Lås datorn (Win+L) och lås upp med lösenord (inte PIN). Starta om. Hjälper det inte: Inställningar > Konton > Åtkomst till arbete eller skola, och kontakta IT.')
      }
    }
  } elseif ($clockWarn) {
    Set-Step $lad 'id.5' $t5 'warn' (L "The clock is $diff seconds off." "Klockan skiljer $diff sekunder.") $raw5 $pats5
  } elseif ($idk -in 'local','entra_registered') {
    Set-Step $lad 'id.5' $t5 'n/a' (L 'No cloud sign-in token is judged for this account type (the SSO/PRT fields do not apply).' 'Ingen molntoken bedöms för den här kontotypen (SSO/PRT-fälten gäller inte).') $raw5 $pats5
  } elseif ($OtherUser -and $idk -eq 'entra_joined') {
    Set-Step $lad 'id.5' $t5 'not_checked' (L "The sign-in token (PRT) belongs to the signed-in user, not to $RunAsUser, so it is not judged." "Inloggningstoken (PRT) tillhör den inloggade användaren, inte $RunAsUser, så den bedöms inte.") $raw5 $pats5
  } elseif ($idk -eq 'entra_joined' -and $prt -eq 'YES') {
    Set-Step $lad 'id.5' $t5 'ok' (L "The sign-in token (PRT) is valid. Last renewed: $($ds['AzureAdPrtUpdateTime'])." "Inloggningstoken (PRT) är giltig. Senast förnyad: $($ds['AzureAdPrtUpdateTime']).") $raw5 $pats5
  } else {
    Set-Step $lad 'id.5' $t5 'ok' (L 'Nothing points to a sign-in problem (no PRT status is reported for this account type).' 'Inget tyder på inloggningsproblem (ingen PRT-status rapporteras för den här kontotypen).') $raw5 $pats5
  }

  if ($mgmt -ne 'none') {
    Add-NotChecked (L 'Compliance and Conditional Access' 'Efterlevnad och villkorsstyrd åtkomst') cloud (L 'Decided in the cloud, check the management portal.' 'Avgörs i molnet, se hanteringsportalen.')
  }
  if ($OtherUser) {
    # the other user's own data is not judged; every step is also listed as unchecked for the person with the problem
    foreach ($stp in @($lad.Steps | Where-Object { $_.Id -ne 'id.1' })) {
      Add-NotChecked "$($stp.Id) $($stp.Title)" other_account (L "The tool runs as $RunAsUser, not as $ConsoleUser, so what is read per user describes the wrong person." "Verktyget körs som $RunAsUser, inte som $ConsoleUser, så det som läses per användare gäller fel person.")
    }
    # the wrong-account warning (shown first) is the ladder cause only when no step failed: a failing step keeps its own cause or unknown-cause finding
    if (-not @($lad.Steps | Where-Object { $_.Status -eq 'fail' }).Count) { Set-Cause $lad 'idm-wrong-account' (L 'Run as a different account' 'Körs som ett annat konto') $script:RunAsFinding.Text $script:RunAsFinding.Fix }
  }
  Complete-Ladder $lad
  if ($OtherUser) {   # the wrong-account step finding repeats the warning that is already pinned first
    foreach ($f1 in @($script:Findings | Where-Object { $_.Area -eq $lad.Title -and $_.Title -eq $t1 })) { [void]$script:CoveredFindings.Add($f1) }
  }
  if ($lad.Cause -and $lad.Cause.Pattern -eq 'idm-clock-skew' -and $script:ClockFinding) { [void]$script:CoveredFindings.Add($script:ClockFinding) }

  # Windows Hello face and fingerprint need the biometric device (and, for face, the IR camera); disabled in Device Manager they stop
  # working while the PIN still works, so "Hello is set up" alone is not OK.
  $helloOff = @($AllPnp | Where-Object { "$($_.ConfigManagerErrorCode)" -eq '22' -and ("$($_.PNPClass)" -eq 'Biometric' -or ("$($_.PNPClass)" -in 'Camera','Image' -and "$($_.Name)" -match '\bIR\b|Infrared')) })
  if ($helloOff.Count) {
    $hn = ($helloOff | ForEach-Object { "$($_.Name)" }) -join ', '
    Add-Finding -Area (L 'Sign-in' 'Inloggning') -Title (L 'Windows Hello face or fingerprint is turned off' 'Windows Hello med ansikte eller fingeravtryck är avstängt') -Status Warning -Weight 6 -Tags @('signin','camera') `
      -Text (L "Disabled in Device Manager: $hn. Sign-in with face or fingerprint does not work; the PIN still does." "Inaktiverat i Enhetshanteraren: $hn. Inloggning med ansikte eller fingeravtryck fungerar inte, men PIN-koden fungerar.") `
      -Fix (L 'Right-click Start > Device Manager > Biometric devices (and Cameras for the IR camera) > right-click the device > Enable device.' 'Högerklicka på Start > Enhetshanteraren > Biometriska enheter (och Kameror för IR-kameran) > högerklicka på enheten > Aktivera enhet.')
  }
  if ($ds['NgcSet'] -eq 'YES') { Add-Finding -Area (L 'Sign-in' 'Inloggning') -Title (L 'Windows Hello / PIN' 'Windows Hello / PIN') -Status OK -Text $(if ($helloOff.Count) { L 'Windows Hello is set up for this user (the PIN works; see the warning about face or fingerprint).' 'Windows Hello är konfigurerat för användaren (PIN-koden fungerar, se varningen om ansikte eller fingeravtryck).' } else { L 'Windows Hello (PIN, face or fingerprint) is set up for this user.' 'Windows Hello (PIN, ansikte eller fingeravtryck) är konfigurerat för användaren.' }) }
  elseif ($ds['NgcSet'] -eq 'NO') {
    Add-Finding -Area (L 'Sign-in' 'Inloggning') -Title (L 'Windows Hello / PIN' 'Windows Hello / PIN') -Status Info -Weight 3 -Tags @('signin') `
      -Text (L 'Windows Hello (PIN) is not set up for this user. If your organization requires it, sign-in prompts can keep coming back.' 'Windows Hello (PIN) är inte konfigurerat för användaren. Om organisationen kräver det kan inloggningsrutor fortsätta dyka upp.') `
      -Fix (L 'Settings > Accounts > Sign-in options > PIN (Windows Hello) > Set up.' 'Inställningar > Konton > Inloggningsalternativ > PIN-kod (Windows Hello) > Konfigurera.')
  }
}

Invoke-Check (L 'Expiring certificates' 'Certifikat som går ut') @('signin','network','all') {
  $certs = @(Get-ChildItem Cert:\CurrentUser\My) + @(Get-ChildItem Cert:\LocalMachine\My)
  $soon = @($certs | Where-Object { $_.NotAfter -lt $Now.AddDays(30) })
  if ($soon.Count) {
    $det = ($soon | ForEach-Object { (L "$($_.Subject) - issued by $($_.Issuer) - expires $($_.NotAfter.ToString('yyyy-MM-dd'))$(if ($_.NotAfter -lt $Now) {' (EXPIRED)'})" "$($_.Subject) - utfärdat av $($_.Issuer) - går ut $($_.NotAfter.ToString('yyyy-MM-dd'))$(if ($_.NotAfter -lt $Now) {' (UTGÅNGET)'})") }) -join "`n"
    $mdm = @($soon | Where-Object { $_.Issuer -match 'Intune|MDM' })
    Add-Finding -Area (L 'Sign-in' 'Inloggning') -Title (L 'Certificates about to expire' 'Certifikat som snart går ut') -Status Info -Weight 3 -Tags @('signin','network') `
      -Text ((L "{0} certificate(s) have expired or expire within 30 days{1}." "{0} certifikat har gått ut eller går ut inom 30 dagar{1}.") -f $soon.Count, $(if ($mdm.Count) {(L ', including the Intune device certificate' ', bland annat Intunes enhetscertifikat')})) -Details $det `
      -Fix $(if ($mdm.Count) {(L 'The Intune certificate renews on sync. Sync the computer; if that does not help it has to be re-enrolled (IT).' 'Intune-certifikatet förnyas vid synk. Synka datorn; hjälper det inte måste den registreras om (IT).')})
  } else { Add-Finding -Area (L 'Sign-in' 'Inloggning') -Title (L 'Certificates about to expire' 'Certifikat som snart går ut') -Status OK -Text (L 'No certificates expire within 30 days.' 'Inga certifikat går ut inom 30 dagar.') }
}

# ================================================================= SECURITY
Invoke-Check (L 'Security (Defender, firewall, encryption)' 'Säkerhet (Defender, brandvägg, kryptering)') @('all') {
  $mp = Get-MpComputerStatus
  if ($mp) {
    $st = if (-not $mp.RealTimeProtectionEnabled -or -not $mp.AntivirusEnabled) {'Error'} elseif ($mp.AntivirusSignatureAge -gt 3) {'Warning'} else {'OK'}
    Add-Finding -Area (L 'Security' 'Säkerhet') -Title 'Microsoft Defender Antivirus' -Status $st -Text ((L "Real-time protection: {0}. Virus definitions are {1} days old." "Realtidsskydd: {0}. Virusdefinitioner {1} dagar gamla.") -f $(if ($mp.RealTimeProtectionEnabled) {(L 'on' 'på')} else {(L 'OFF' 'AV')}), $mp.AntivirusSignatureAge) -Fix $(if ($st -ne 'OK') {(L 'Open Windows Security and check virus protection. Contact IT.' 'Öppna Windows-säkerhet och kontrollera virusskyddet. Kontakta IT.')})
  } else { Add-Finding -Area (L 'Security' 'Säkerhet') -Title 'Microsoft Defender Antivirus' -Status Info -Text (L 'Could not read Defender status (another antivirus?).' 'Kunde inte läsa Defender-status (annat antivirus?).') }
  $onb = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows Advanced Threat Protection\Status').OnboardingState
  $sense = Get-Svc 'Sense'
  Add-Finding -Area (L 'Security' 'Säkerhet') -Title (L 'Defender for Endpoint (onboarded)' 'Defender for Endpoint (onboardad)') -Status $(if ($onb -eq 1 -and $sense.Status -eq 'Running') {'OK'} else {'Info'}) -Text $(if ($onb -eq 1) {(L "Onboarded. Sense service: $($sense.Status)." "Onboardad. Tjänsten Sense: $($sense.Status).")} else {(L 'Not onboarded to Defender for Endpoint.' 'Inte onboardad i Defender for Endpoint.')})
  $fw = @(Get-NetFirewallProfile)
  $off = @($fw | Where-Object { -not $_.Enabled })
  Add-Finding -Area (L 'Security' 'Säkerhet') -Title (L 'Firewall' 'Brandvägg') -Status $(if ($off.Count) {'Warning'} else {'OK'}) -Text $(if ($off.Count) {(L "The firewall is off for: $(($off | ForEach-Object Name) -join ', ')." "Brandväggen är avstängd för: $(($off | ForEach-Object Name) -join ', ').")} else {(L 'The firewall is on for all profiles.' 'Brandväggen är på för alla profiler.')})
  if ($IsAdmin) {
    $bl = Get-BitLockerVolume -MountPoint 'C:'
    Add-Finding -Area (L 'Security' 'Säkerhet') -Title (L 'BitLocker on C:' 'BitLocker på C:') -Status $(if ($bl.ProtectionStatus -eq 'On') {'OK'} else {'Warning'}) -Text (L "Protection: $($bl.ProtectionStatus), encryption: $($bl.VolumeStatus) ($($bl.EncryptionPercentage) %)." "Skydd: $($bl.ProtectionStatus), kryptering: $($bl.VolumeStatus) ($($bl.EncryptionPercentage) %).")
    # Older computers start with legacy BIOS (not UEFI): then Confirm-SecureBootUEFI throws "not supported on this platform"
    try {
      $secBoot = Confirm-SecureBootUEFI -ErrorAction Stop
      Add-Finding -Area (L 'Security' 'Säkerhet') -Title (L 'Secure Boot' 'Säker start (Secure Boot)') -Status $(if ($secBoot) {'OK'} else {'Warning'}) -Text $(if ($secBoot) {(L 'On.' 'På.')} else {(L 'Off.' 'Av.')})
    } catch {
      if ($_.Exception -is [PlatformNotSupportedException] -or "$($_.Exception.Message)" -match 'not supported|0xC0000002') {
        Add-Finding -Area (L 'Security' 'Säkerhet') -Title (L 'Secure Boot' 'Säker start (Secure Boot)') -Status Info -Text (L 'The computer starts with legacy BIOS (not UEFI), so Secure Boot is not available. Windows 11 needs UEFI and Secure Boot.' 'Datorn startar med äldre BIOS (inte UEFI), så Secure Boot finns inte. Windows 11 kräver UEFI och Secure Boot.')
      } else {
        Add-Finding -Area (L 'Security' 'Säkerhet') -Title (L 'Secure Boot' 'Säker start (Secure Boot)') -Status Info -Text ((L 'Could not be read: ' 'Gick inte att läsa av: ') + $_.Exception.Message)
      }
    }
    $tpm = Get-Tpm
    Add-Finding -Area (L 'Security' 'Säkerhet') -Title (L 'TPM security chip' 'TPM-säkerhetskrets') -Status $(if ($tpm.TpmReady) {'OK'} else {'Warning'}) -Text (L "Present: $($tpm.TpmPresent), ready: $($tpm.TpmReady)." "Finns: $($tpm.TpmPresent), redo: $($tpm.TpmReady).")
  } else {
    $v = (New-Object -ComObject Shell.Application).NameSpace('C:').Self.ExtendedProperty('System.Volume.BitLockerProtection')
    $txt = switch ($v) { 1 {(L 'On' 'På')} 3 {(L 'Encrypting right now' 'Krypterar just nu')} 5 {(L 'Suspended' 'Pausad')} 2 {(L 'Off' 'Av')} default {(L 'Unknown' 'Okänt')} }
    Add-Finding -Area (L 'Security' 'Säkerhet') -Title (L 'BitLocker on C:' 'BitLocker på C:') -Status $(if ($v -eq 1) {'OK'} elseif ($v -eq 2) {'Warning'} else {'Info'}) -Text "BitLocker: $txt."
    Add-Finding -Area (L 'Security' 'Säkerhet') -Title (L 'Secure Boot and TPM' 'Secure Boot och TPM') -Status Skipped -Admin -Text (L 'Needs admin.' 'Kräver admin.')
  }
  # Microsoft's Secure Boot certificates from 2011 expired June-October 2026. Windows Update puts the 2023 ones in the firmware and
  # reports progress here (readable without admin). Without them the computer still starts, but gets no new start-up protection.
  $sbOn = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State'
  if ($env:firmware_type -ne 'Legacy' -and $sbOn -and [int]$sbOn.UEFISecureBootEnabled -eq 1) {
    $svc = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\Servicing'
    $cst = "$($svc.UEFICA2023Status)"
    $ttl = L 'Secure Boot certificates (2023)' 'Secure Boot-certifikat (2023)'
    $err = $(if ("$($svc.UEFICA2023Error)") { (L 'Error code from Windows: ' 'Felkod från Windows: ') + "$($svc.UEFICA2023Error)" })
    if ($cst -eq 'Updated') { Add-Finding -Area (L 'Security' 'Säkerhet') -Title $ttl -Status OK -Text (L 'The computer has the new 2023 Secure Boot certificates.' 'Datorn har de nya Secure Boot-certifikaten från 2023.') }
    elseif ($cst -eq 'InProgress') {
      Add-Finding -Area (L 'Security' 'Säkerhet') -Title $ttl -Status Info -Weight 2 -Details $err `
        -Text (L 'Windows is installing the new 2023 Secure Boot certificates.' 'Windows håller på att installera de nya Secure Boot-certifikaten från 2023.') `
        -Fix (L 'Restart the computer (sometimes twice) to finish.' 'Starta om datorn (ibland två gånger) för att slutföra.')
    } else {
      Add-Finding -Area (L 'Security' 'Säkerhet') -Title $ttl -Status Warning -Weight 4 -Details $err `
        -Text (L "Microsoft's Secure Boot certificates from 2011 expired in June-October 2026, and this computer has not got the 2023 ones yet. It still starts, but cannot get new protection for the start-up (for example against BlackLotus)." 'Microsofts Secure Boot-certifikat från 2011 gick ut i juni-oktober 2026, och datorn har inte fått de nya från 2023 än. Den startar ändå, men kan inte få nytt skydd för uppstarten (till exempel mot BlackLotus).') `
        -Fix (L 'Install all Windows updates and restart twice. If nothing changes, IT updates the BIOS/UEFI from the manufacturer.' 'Installera alla Windows-uppdateringar och starta om två gånger. Ändras inget uppdaterar IT BIOS/UEFI från tillverkaren.')
    }
  }
}

# ================================================================= BATTERY AND POWER
Invoke-Check (L 'Battery and sleep' 'Batteri och viloläge') @('slow','display','all') {
  if (-not $Batt.Count) { return }
  $xml = Join-Path $LogDir '.battery.xml'   # in the report folder, not a fixed name in TEMP that another program could put there
  powercfg /batteryreport /xml /output "$xml" | Out-Null
  if (-not $Anonymize) { powercfg /batteryreport /output (Join-Path $LogDir (L 'battery-report.html' 'batterirapport.html')) | Out-Null }   # holds the battery's serial number
  if (Test-Path $xml) {
    [xml]$b = Get-Content $xml -Raw
    foreach ($bt in @($b.BatteryReport.Batteries.Battery)) {
      if (-not [double]$bt.DesignCapacity) { continue }
      $health = [math]::Round(100 * [double]$bt.FullChargeCapacity / [double]$bt.DesignCapacity)
      $st = if ($health -lt 50) {'Error'} elseif ($health -lt 70) {'Warning'} else {'OK'}
      Add-Finding -Area (L 'Battery' 'Batteri') -Title (L 'Battery health' 'Batteriets hälsa') -Status $st -Tags @('slow') -Weight 5 -Text (L "The battery holds $health % of its original capacity (charge cycles: $($bt.CycleCount))." "Batteriet klarar $health % av sin ursprungliga kapacitet (laddcykler: $($bt.CycleCount)).") -Fix $(if ($st -ne 'OK') {(L 'The battery is worn. Contact IT about a replacement.' 'Batteriet är slitet. Kontakta IT om byte.')})
    }
    Remove-Item $xml
  }
  $plan = (powercfg /getactivescheme) -replace '^.*\(|\).*$', ''
  Add-Finding -Area (L 'Battery' 'Batteri') -Title (L 'Power plan' 'Energischema') -Status Info -Text (L "Active power plan: $plan. Charge now: $($Batt[0].EstimatedChargeRemaining) %." "Aktivt energischema: $plan. Laddning nu: $($Batt[0].EstimatedChargeRemaining) %.")
  $wake = powercfg /lastwake 2>$null
  Save-Log 'lastwake.txt' $wake
  Add-Finding -Area (L 'Battery' 'Batteri') -Title (L 'What last woke the computer' 'Vad som väckte datorn senast') -Status Info -Tags @('slow') -Weight 2 -Text (L 'If the battery drains in sleep, this shows what woke the computer.' 'Om batteriet tar slut i viloläge visar detta vad som väckte datorn.') -Details (($wake | Where-Object { $_ -match '\S' }) -join "`n")
  if ($IsAdmin -and $Anonymize) { Add-Finding -Area (L 'Battery' 'Batteri') -Title (L 'Sleep study' 'Vilostudie') -Status Info -Text (L 'Not saved in an anonymized report.' 'Sparas inte i en anonymiserad rapport.') }
  elseif ($IsAdmin) { powercfg /sleepstudy /output (Join-Path $LogDir (L 'sleepstudy.html' 'vilostudie.html')) | Out-Null; Add-Finding -Area (L 'Battery' 'Batteri') -Title (L 'Sleep study' 'Vilostudie') -Status Info -Text (L 'Sleep report saved to logs\sleepstudy.html.' 'Rapport om viloläge sparad i loggar\vilostudie.html.') }
  else { Add-Finding -Area (L 'Battery' 'Batteri') -Title (L 'Sleep study' 'Vilostudie (sleepstudy)') -Status Skipped -Admin -Text (L 'The sleep report needs admin.' 'Rapporten om viloläge kräver admin.') }
}

# ================================================================= PERFORMANCE
Invoke-Check (L 'What is using CPU and memory right now' 'Vad drar CPU och minne just nu') @('slow','all') {
  $cores = [Environment]::ProcessorCount
  $a = @{}; Get-Process | Where-Object CPU | ForEach-Object { $a[$_.Id] = $_.CPU }
  Start-Sleep -Seconds 3
  $cpu = Get-Process | Where-Object { $_.CPU -and $a.ContainsKey($_.Id) } | ForEach-Object {
    [pscustomobject]@{ Name=$_.ProcessName; Pct=[math]::Round(100 * ($_.CPU - $a[$_.Id]) / 3 / $cores, 1) } } |
    Group-Object Name | ForEach-Object { [pscustomobject]@{ Name=$_.Name; Pct=($_.Group | Measure-Object Pct -Sum).Sum } } | Sort-Object Pct -Descending | Select-Object -First 8
  $mem = Get-Process | Group-Object ProcessName | ForEach-Object { [pscustomobject]@{ Name=$_.Name; MB=[math]::Round(($_.Group | Measure-Object WorkingSet64 -Sum).Sum / 1MB) } } | Sort-Object MB -Descending | Select-Object -First 8
  $total = ($cpu | Measure-Object Pct -Sum).Sum
  $freePct = [math]::Round(100 * $OS.FreePhysicalMemory * 1KB / $CS.TotalPhysicalMemory)
  $det = (L "CPU (last 3 s):`n" "CPU (senaste 3 sek):`n") + (($cpu | ForEach-Object { "  $($_.Name): $($_.Pct) %" }) -join "`n") + (L "`n`nMemory:`n" "`n`nMinne:`n") + (($mem | ForEach-Object { "  $($_.Name): $($_.MB) MB" }) -join "`n")
  $st = if ($total -gt 80 -or $freePct -lt 10) {'Warning'} else {'OK'}
  Add-Finding -Area (L 'Performance' 'Prestanda') -Title (L 'Load right now' 'Belastning just nu') -Status $st -Weight 7 -Tags @('slow') -Text (L "Programs are using about $([math]::Round($total)) % of the CPU. Free memory: $freePct %. Top: $($cpu[0].Name) (CPU) and $($mem[0].Name) (memory)." "Program använder ca $([math]::Round($total)) % av processorn. Ledigt minne: $freePct %. Mest: $($cpu[0].Name) (CPU) och $($mem[0].Name) (minne).") -Details $det `
    -Fix $(if ($st -ne 'OK') {(L "Close programs you aren't using, especially $($cpu[0].Name)/$($mem[0].Name). Restart the computer." "Stäng program som inte används, särskilt $($cpu[0].Name)/$($mem[0].Name). Starta om datorn.")})
  $start = @(Get-CimInstance Win32_StartupCommand)
  Add-Finding -Area (L 'Performance' 'Prestanda') -Title (L 'Programs that start automatically' 'Program som startar automatiskt') -Status $(if ($start.Count -gt 15) {'Warning'} else {'Info'}) -Tags @('slow') -Text (L "$($start.Count) programs start automatically." "$($start.Count) program startar automatiskt.") -Details (($start | ForEach-Object { "$($_.Name) - $($_.Location)" }) -join "`n") -Fix $(if ($start.Count -gt 15) {(L 'Task Manager > Startup apps: disable what you do not need.' 'Aktivitetshanteraren > Autostart: inaktivera det som inte behövs.')})
}

# Last among the checks: the update search has been running in the background since the start
Invoke-Check (L 'Pending Windows updates' 'Väntande Windows-uppdateringar') @('audio','display','keys','all') {
  $last = Get-HotFix | Where-Object InstalledOn | Sort-Object InstalledOn | Select-Object -Last 1
  if ($last) {
    $age = ($Now - $last.InstalledOn).Days
    Add-Finding -Area (L 'Updates' 'Uppdateringar') -Title (L 'Last installed update' 'Senaste installerade uppdatering') -Status $(if ($age -gt 45) {'Warning'} else {'OK'}) -Tags @('slow') `
      -Text (L "The last update was installed $($last.InstalledOn.ToString('yyyy-MM-dd')) ($age days ago)." "Senaste uppdatering installerades $($last.InstalledOn.ToString('yyyy-MM-dd')) ($age dagar sedan).") -Fix $(if ($age -gt 45) {(L 'Settings > Windows Update > Check for updates.' 'Inställningar > Windows Update > Sök efter uppdateringar.')})
  }
  # the search started as a background job at the beginning (see $script:WuJob): 2 minutes in total, counted from its start
  $job = $script:WuJob
  $left = [math]::Max(1, 120 - [int]$script:WuClock.Elapsed.TotalSeconds)
  if ($job -and (Wait-Job $job -Timeout $left)) {
    $ups = @(Receive-Job $job)
    $drv = @($ups | Where-Object Driver)
    if ($ups.Count) {
      Add-Finding -Area (L 'Updates' 'Uppdateringar') -Title (L 'Pending updates' 'Väntande uppdateringar') -Status Warning -Weight $(if ($drv.Count) {9} else {6}) -Tags @('audio','display','keys','slow') `
        -Text ((L "{0} update(s) pending, of which {1} driver(s)." "{0} uppdatering(ar) väntar, varav {1} drivrutin(er).") -f $ups.Count, $drv.Count) -Details (($ups | ForEach-Object { $(if ($_.Driver) {(L '[Driver] ' '[Drivrutin] ')} else {''}) + $_.Title }) -join "`n") `
        -Fix (L 'Settings > Windows Update > Check for updates. Drivers are under Advanced options > Optional updates. Restart afterwards.' 'Inställningar > Windows Update > Sök efter uppdateringar. Drivrutiner finns under Avancerade alternativ > Valfria uppdateringar. Starta om efteråt.')
    } else { Add-Finding -Area (L 'Updates' 'Uppdateringar') -Title (L 'Pending updates' 'Väntande uppdateringar') -Status OK -Text (L 'No pending updates.' 'Inga väntande uppdateringar.') }
  } else {
    Add-Finding -Area (L 'Updates' 'Uppdateringar') -Title (L 'Pending updates' 'Väntande uppdateringar') -Status Info -Text (L 'The update search took too long and was stopped.' 'Sökningen efter uppdateringar tog för lång tid och avbröts.')
  }
  if ($job) { Remove-Job $job -Force }
}

# ================================================================= LOGS
Write-Host (L '   - Saving logs' '   - Sparar loggar') -ForegroundColor DarkGray
$script:Timeline | Sort-Object Time -Descending | ConvertTo-SafeCsvRow | Export-Csv (Join-Path $LogDir (L 'timeline.csv' 'tidslinje.csv')) -NoTypeInformation -Encoding UTF8
$Programs | Sort-Object DisplayName | ConvertTo-SafeCsvRow | Export-Csv (Join-Path $LogDir (L 'programs.csv' 'program.csv')) -NoTypeInformation -Encoding UTF8
$drivers = $null
if ($script:DrvJob -and (Wait-Job $script:DrvJob -Timeout 60)) { $drivers = @(Receive-Job $script:DrvJob | Select-Object DeviceName, DeviceClass, DriverVersion, DriverDate, Manufacturer) }
if ($script:DrvJob) { Remove-Job $script:DrvJob -Force }
if ($null -eq $drivers) { $drivers = Get-CimInstance Win32_PnPSignedDriver | Where-Object DeviceName | Select-Object DeviceName, DeviceClass, DriverVersion, @{n='DriverDate';e={if ($_.DriverDate) {([datetime]$_.DriverDate).ToString('yyyy-MM-dd')}}}, Manufacturer }
$drivers | Sort-Object DeviceClass, DeviceName | ConvertTo-SafeCsvRow | Export-Csv (Join-Path $LogDir (L 'drivers.csv' 'drivrutiner.csv')) -NoTypeInformation -Encoding UTF8
$script:Findings | Select-Object Area, Title, Status, Text, Fix, Admin | ConvertTo-SafeCsvRow | Export-Csv (Join-Path $LogDir (L 'results.csv' 'resultat.csv')) -NoTypeInformation -Encoding UTF8

# ================================================================= WHAT APPLIES TO THIS COMPUTER
# Some checks are about one kind of computer (Fn keys on a laptop, OneDrive with a work account). On another kind they are still
# shown, as Info with a short note, so nothing is hidden - unless the person picked a symptom the check is about.
$HasWorkAccount = ($script:Detected.identity -in 'entra_joined', 'entra_registered', 'ad') -or (@($script:Detected.cloud).Count -gt 0)
foreach ($f in $script:Findings) {
  if (-not $f.Only -or $f.Status -eq 'OK') { continue }
  $applies = switch ($f.Only) { 'laptop' { $IsLaptop } 'desktop' { -not $IsLaptop } 'work_account' { $HasWorkAccount } }
  if ($applies) { continue }
  $note = $(if ($f.OnlyNote) { $f.OnlyNote } else { switch ($f.Only) {
    'laptop'       { L 'Applies to laptops - this is a desktop computer.' 'Gäller bärbara datorer - det här är en stationär dator.' }
    'desktop'      { L 'Applies to desktop computers - this is a laptop.' 'Gäller stationära datorer - det här är en bärbar dator.' }
    'work_account' { L 'Applies to computers with a work account - this one has a local account without cloud services.' 'Gäller datorer med jobbkonto - den här har ett lokalt konto utan molntjänster.' }
  } })
  $keep = ($Symptoms -notcontains 'all') -and (@($f.KeepIfSymptom | Where-Object { $Symptoms -contains $_ }).Count -gt 0)
  if (-not $keep -and $f.Status -in 'Error', 'Warning') { $f.Status = 'Info' }
  $f.Text = "($note) $($f.Text)"; $f.NotApplicable = $true
}

# ================================================================= COMPARE WITH PREVIOUS RUN
$snap = [ordered]@{
  Time     = $Now.ToString('yyyy-MM-dd HH:mm')
  Windows  = "$($OS.Version).$($OS.BuildNumber)"
  BIOS     = "$($BIOS.SMBIOSBIOSVersion)"
  Display  = @(Get-CimInstance Win32_VideoController | ForEach-Object { "$($_.Name) $($_.DriverVersion)" })
  Programs = @($Programs | ForEach-Object { "$($_.DisplayName) $($_.DisplayVersion)" } | Sort-Object -Unique)
  Findings = @($script:Findings | Where-Object { $_.Status -in 'OK','Warning','Error' } | ForEach-Object { "$($_.Area): $($_.Title) = $($_.Status)" })
}
if ($Anonymize) {
  Get-AnonTokens
  $snap = Protect-Text ($snap | ConvertTo-Json -Depth 4) | ConvertFrom-Json   # compared with earlier anonymized runs, so the same codes
}
$histFile = Join-Path $HistDir (L "$NameBase.json" "$NameBase.sv.json")
$Changes = @(); $PrevTime = $null
if (Test-Path $histFile) {
  $prev = Get-Content $histFile -Raw -Encoding UTF8 | ConvertFrom-Json
  $PrevTime = $prev.Time
  if ($prev.Windows -ne $snap.Windows) { $Changes += "Windows: $($prev.Windows) -> $($snap.Windows)" }
  if ($prev.BIOS -ne $snap.BIOS) { $Changes += "BIOS: $($prev.BIOS) -> $($snap.BIOS)" }
  foreach ($k in 'Display', 'Programs', 'Findings') {
    $label = @{ Display=(L 'Graphics' 'Grafik'); Programs='Program'; Findings=(L 'Result' 'Resultat') }[$k]
    $old = @($prev.$k | Where-Object { $_ }); $new = @($snap.$k | Where-Object { $_ })
    foreach ($x in $new) { if ($old -notcontains $x) { $Changes += (L "$label NEW: $x" "$label NY: $x") } }
    foreach ($x in $old) { if ($new -notcontains $x) { $Changes += (L "$label GONE: $x" "$label BORTA: $x") } }
  }
}
$snap | ConvertTo-Json -Depth 4 | Out-File $histFile -Encoding utf8

# ================================================================= REPORT
$RunSeconds = [int][math]::Round($RunClock.Elapsed.TotalSeconds)
function Enc([string]$s) { [System.Net.WebUtility]::HtmlEncode($s) }
$rank = @{ 'Error'=3; 'Warning'=2; 'Skipped'=1; 'Info'=0; 'OK'=0 }
$AllFindings = @($script:Findings)
$nErr = @($AllFindings | Where-Object Status -eq 'Error').Count
$nWarn = @($AllFindings | Where-Object Status -eq 'Warning').Count
# A device error that a more specific finding already explains (Wi-Fi turned off, camera disabled, Windows Hello face or fingerprint)
# is not repeated among the likely causes; it stays under All checks.
$devPrefix = L 'Device with error: ' 'Enhet med fel: '
foreach ($df in @($AllFindings | Where-Object { "$($_.Title)".StartsWith($devPrefix) })) {
  $dn = "$($df.Title)".Substring($devPrefix.Length)
  if (@($AllFindings | Where-Object { -not [object]::ReferenceEquals($_, $df) -and $_.Status -in 'Error','Warning' -and -not "$($_.Title)".StartsWith($devPrefix) -and "$($_.Text)".Contains($dn) }).Count) { [void]$script:CoveredFindings.Add($df) }
}
function Test-Covered($f) { [bool]($script:CoveredFindings | Where-Object { [object]::ReferenceEquals($_, $f) }) }
$MaxCauses = if ($Symptoms.Count -gt 1) {5} else {3}
$relevantRest = @($AllFindings | Where-Object { $_.Status -in 'Error','Warning' -and -not (Test-Covered $_) -and ($Symptoms -contains 'all' -or ($_.Tags | Where-Object { $Symptoms -contains $_ })) } |
  Sort-Object @{e={$rank[$_.Status]};Descending=$true}, @{e={$_.Weight};Descending=$true})
# Order: the wrong-account warning (it changes how every per-user result should be read), then ladder causes, then the rest
$relevant = @()
foreach ($f in @(@($script:RunAsFinding) + @($script:PinnedFindings) + $relevantRest)) {
  if ($f -and $f.Status -in 'Error','Warning' -and -not ($relevant | Where-Object { [object]::ReferenceEquals($_, $f) })) { $relevant += $f }
}
$relevant = @($relevant | Select-Object -First $MaxCauses)
$overall = if ($nErr) {'Error'} elseif ($nWarn) {'Warning'} else {'OK'}
$overallText = @{ 'Error'=(L 'Problems found' 'Problem hittades'); 'Warning'=(L 'A few things to look at' 'Några saker att titta på'); 'OK'=(L 'No problems found' 'Inget fel hittades') }[$overall]

$sb = New-Object Text.StringBuilder
function W([string]$s) { [void]$sb.AppendLine($s) }
$statusLabel = @{ 'OK'='OK'; 'Info'='Info'; 'Warning'=(L 'Warning' 'Varning'); 'Error'=(L 'Error' 'Fel'); 'Skipped'=(L 'Needs admin' 'Kräver admin') }
$dot = ' &middot; '
$stepLabel = @{ 'ok'='OK'; 'fail'=(L 'Error' 'Fel'); 'warn'=(L 'Warning' 'Varning'); 'n/a'='n/a'; 'not_checked'=(L 'Not checked' 'Inte kontrollerat'); 'not_tested'=(L 'Not tested' 'Inte testat') }
$stepClass = @{ 'ok'='OK'; 'fail'='Error'; 'warn'='Warning'; 'n/a'='Info'; 'not_checked'='Info'; 'not_tested'='Info' }
function Pl([int]$n, [string]$one, [string]$many = '') { if ($n -eq 1) { "$n $one" } elseif ($many) { "$n $many" } else { "$n $($one)s" } }

W (L '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' '<!doctype html><html lang="sv"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">')
W (L "<title>Troubleshooting report $(Enc $Computer) $(Enc $Stamp)</title><style>" "<title>Felsökningsrapport $(Enc $Computer) $(Enc $Stamp)</title><style>")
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
.do{margin-top:8px;padding:8px 10px;background:var(--bg);border-radius:6px}.do b{display:block;font-size:12px;text-transform:uppercase;color:var(--mut)}
details{border-top:1px solid var(--line);padding:8px 0}details:first-child{border-top:0}summary{cursor:pointer;display:flex;gap:10px;align-items:center;list-style:none}
summary::-webkit-details-marker{display:none}summary .t{flex:1}pre{white-space:pre-wrap;word-break:break-word;background:var(--bg);padding:8px;border-radius:6px;font-size:12px;margin:8px 0 0}
table{width:100%;border-collapse:collapse;font-size:13px}td,th{text-align:left;padding:6px 8px;border-bottom:1px solid var(--line);vertical-align:top}
tr.hl td{background:var(--warnbg)}.facts td:first-child{color:var(--mut);width:160px}.counts span{margin-right:8px}
.lad td:first-child{width:36px;color:var(--mut)}.lad td:last-child{width:140px;text-align:right;white-space:nowrap}.lad tr.fail .pill{background:var(--card)}.lad .sid{color:var(--mut);font-size:12px;margin-left:6px}.lad .arrow{color:var(--err);font-weight:600;margin-top:2px}.lad tr.fail td{background:var(--errbg)}.related{margin-top:8px;color:var(--mut);font-size:13px}.related b{color:var(--warn)}
'@
W '</style></head><body><div class="wrap">'
W (L "<h1>Troubleshooting: $(Enc $Computer)</h1>" "<h1>Felsökning: $(Enc $Computer)</h1>")
W (L "<div class='mut'>$(Enc $Now.ToString('yyyy-MM-dd HH:mm'))$($dot)Checked for: <b>$(Enc $SymptomText)</b>$($dot)$(if ($IsLaptop) {'Laptop'} else {'Desktop computer'})$($dot)Run $(if ($IsAdmin) {'as admin'} else {'as a standard user'})$($dot)Windows$($dot)D.U.B.A.R. $ToolVersion</div>" "<div class='mut'>$(Enc $Now.ToString('yyyy-MM-dd HH:mm'))$($dot)Kontrollerat: <b>$(Enc $SymptomText)</b>$($dot)$(if ($IsLaptop) {'Bärbar dator'} else {'Stationär dator'})$($dot)Körd $(if ($IsAdmin) {'som admin'} else {'som vanlig användare'})$($dot)Windows$($dot)D.U.B.A.R. $ToolVersion</div>")
W (L "<div class='card hero'><span class='pill $overall' style='font-size:14px;padding:6px 14px'>$(Enc $overallText)</span><div class='counts mut'><span>$(Pl $nErr 'error')</span><span>$(Pl $nWarn 'warning')</span><span>$(@($AllFindings | Where-Object Status -eq 'OK').Count) OK</span></div></div>" "<div class='card hero'><span class='pill $overall' style='font-size:14px;padding:6px 14px'>$(Enc $overallText)</span><div class='counts mut'><span>$nErr fel</span><span>$(Pl $nWarn 'varning' 'varningar')</span><span>$(@($AllFindings | Where-Object Status -eq 'OK').Count) OK</span></div></div>")

W (L '<h2>Most likely cause</h2>' '<h2>Mest trolig orsak</h2>')
if ($relevant.Count) {
  foreach ($r in $relevant) {
    # "May be related: ..." is appended to the finding text; show it as its own line under the card instead of inside the text
    $relMark = L 'May be related: ' 'Kan hänga ihop: '
    $relAt = "$($r.Text)".IndexOf($relMark, [StringComparison]::Ordinal)
    $causeText = $(if ($relAt -ge 0) { "$($r.Text)".Substring(0, $relAt).Trim() } else { "$($r.Text)" })
    $relText = $(if ($relAt -ge 0) { "$($r.Text)".Substring($relAt + $relMark.Length).Trim() } else { '' })
    W "<div class='card cause $($r.Status)'><h3>$(Enc $r.Title) <span class='pill $($r.Status)'>$($statusLabel[$r.Status])</span></h3><div>$(Enc $causeText)</div>"
    if ($r.Fix) { W (L "<div class='do'><b>What to do</b>$(Enc $r.Fix)</div>" "<div class='do'><b>Gör så här</b>$(Enc $r.Fix)</div>") }
    if ($relText) { W "<div class='related'><b>$(Enc $relMark.Trim())</b> $(Enc $relText)</div>" }
    W '</div>'
  }
} else {
  W (L "<div class='card'>No problems were found that explain the symptom. Try this: restart the computer fully (Start &gt; Power &gt; Restart), test again, and run the tool with <b>Full check</b> or as admin for more checks.</div>" "<div class='card'>Inga fel hittades som förklarar symptomet. Prova: starta om datorn helt (Start &gt; Ström &gt; Starta om), testa igen och kör verktyget med <b>Full kontroll</b> eller som admin för fler kontroller.</div>")
}

if ($script:Ladders.Count) {
  W (L '<h2>Troubleshooting ladders</h2>' '<h2>Felsökningsstegar</h2>')
  foreach ($lad in $script:Ladders) {
    $causeTitle = ''
    if ($lad.FailedAt) {
      $fs = @($lad.Steps | Where-Object { $_.Id -eq $lad.FailedAt }) | Select-Object -First 1
      $causeTitle = $(if ($lad.Cause) { $lad.Cause.Title } else { L "Unknown cause in step $($fs.Id): $($fs.Title)" "Okänd orsak i steg $($fs.Id): $($fs.Title)" })
    }
    W "<div class='card lad'><div class='mut' style='font-weight:600;margin-bottom:4px'>$(Enc $lad.Title)</div><table>"
    $n = 0
    foreach ($st in $lad.Steps) {
      $n++
      $note = $(if ($st.Status -eq 'not_tested') { L 'Not tested (step above failed)' 'Inte testat (steget ovanför fallerade)' } else { $st.Text })
      $arrow = $(if ($st.Id -eq $lad.FailedAt -and $causeTitle) { "<div class='arrow'>&larr; $(Enc $causeTitle)</div>" })
      W "<tr$(if ($st.Id -eq $lad.FailedAt) { " class='fail'" })><td>$n</td><td>$(Enc $st.Title)<span class='sid'>$(Enc $st.Id)</span>$(if ($note) { "<div class='mut'>$(Enc $note)</div>" })$arrow</td><td><span class='pill $($stepClass[$st.Status])'>$($stepLabel[$st.Status])</span></td></tr>"
    }
    W '</table></div>'
  }
}

if ($PrevTime) {
  W (L "<h2>Changed since the previous run ($(Enc $PrevTime))</h2><div class='card'>" "<h2>Ändrat sedan förra körningen ($(Enc $PrevTime))</h2><div class='card'>")
  if ($Changes.Count) { W ('<details><summary><span class="t">' + (Pl $Changes.Count (L 'change' 'ändring') (L 'changes' 'ändringar')) + '</span></summary><pre>' + (Enc ($Changes -join "`n")) + '</pre></details>') } else { W (L 'No changes.' 'Inga ändringar.') }
  W '</div>'
}

W (L '<h2>All checks</h2>' '<h2>Alla kontroller</h2>')
foreach ($g in ($AllFindings | Group-Object Area)) {
  W "<div class='card'><div class='mut' style='font-weight:600;margin-bottom:4px'>$(Enc $g.Name)</div>"
  foreach ($f in ($g.Group | Sort-Object @{e={$rank[$_.Status]};Descending=$true})) {
    W "<details$(if ($f.Status -eq 'Error') {' open'})><summary><span class='pill $($f.Status)'>$($statusLabel[$f.Status])</span><span class='t'>$(Enc $f.Title)</span></summary><div style='margin-top:6px'>$(Enc $f.Text)</div>"
    if ($f.Fix) { W (L "<div class='do'><b>What to do</b>$(Enc $f.Fix)</div>" "<div class='do'><b>Gör så här</b>$(Enc $f.Fix)</div>") }
    if ($f.Details) { W "<pre>$(Enc $f.Details)</pre>" }
    W '</details>'
  }
  W '</div>'
}

W (L '<h2>What happened in the last 30 days</h2>' '<h2>Vad har hänt senaste 30 dagarna</h2>')
W (L "<div class='card'>$(if ($ProblemStart) {"<div class='mut'>Highlighted: events from 3 days before to 1 day after the problem started ($($ProblemStart.ToString('yyyy-MM-dd'))).</div>"})<details$(if ($ProblemStart) {' open'})><summary><span class='t'>$($script:Timeline.Count) events (updates, drivers, programs, crashes)</span></summary><table><tr><th>Time</th><th>Type</th><th>Event</th></tr>" "<div class='card'>$(if ($ProblemStart) {"<div class='mut'>Markerat: händelser 3 dagar före till 1 dag efter att problemet började ($($ProblemStart.ToString('yyyy-MM-dd'))).</div>"})<details$(if ($ProblemStart) {' open'})><summary><span class='t'>$($script:Timeline.Count) händelser (uppdateringar, drivrutiner, program, krascher)</span></summary><table><tr><th>Tid</th><th>Typ</th><th>Händelse</th></tr>")
foreach ($e in ($script:Timeline | Sort-Object Time -Descending | Select-Object -First 300)) {
  $hl = $ProblemStart -and $e.Time -ge $ProblemStart.AddDays(-3) -and $e.Time -le $ProblemStart.AddDays(2)
  W "<tr$(if ($hl) {" class='hl'"})><td>$($e.Time.ToString('yyyy-MM-dd HH:mm'))</td><td>$(Enc $e.Type)</td><td>$(Enc $e.Text)</td></tr>"
}
W '</table></details></div>'

W (L "<h2>About this computer</h2><div class='card'><table class='facts'>" "<h2>Om datorn</h2><div class='card'><table class='facts'>")
foreach ($k in $script:Facts.Keys) { W "<tr><td>$(Enc $k)</td><td>$(Enc $script:Facts[$k])</td></tr>" }
W '</table></div>'
W (L '<h2>Not checked</h2>' '<h2>Inte kontrollerat</h2>')
if ($script:NotChecked.Count) {
  W '<div class="card"><table>'
  foreach ($nc in $script:NotChecked) { W "<tr><td>$(Enc $nc.What)</td><td>$(Enc $nc.Text)</td></tr>" }
  W '</table></div>'
} else {
  W (L '<div class="card">Everything was checked.</div>' '<div class="card">Allt kontrollerades.</div>')
}
if ($Anonymize) {
  W (L "<p class='mut'>The tool only read the computer and changed nothing. Names, addresses and IDs in this report are replaced with codes. Text the tool could not recognise as a name (for example a printer named after a person) is kept: read the report before you share it. No passwords, personal files or browser history are collected.</p>" "<p class='mut'>Verktyget har bara läst av datorn och inte ändrat något. Namn, adresser och ID:n i rapporten är utbytta mot koder. Text som verktyget inte kunde känna igen som ett namn (till exempel en skrivare som heter som en person) finns kvar: läs rapporten innan du delar den. Inga lösenord, personliga filer eller webbhistorik samlas in.</p>")
} else {
  W (L "<p class='mut'>The tool only read the computer and changed nothing. The report contains the computer name, user name, serial number and IP addresses - handle the USB stick and the ZIP file accordingly. No passwords, personal files or browser history are collected.</p>" "<p class='mut'>Verktyget har bara läst av datorn och inte ändrat något. Rapporten innehåller datornamn, användarnamn, serienummer och IP-adresser - hantera USB-minnet och ZIP-filen därefter. Inga lösenord, personliga filer eller webbhistorik samlas in.</p>")
}
$slow = @($script:Timings | Where-Object { $_.Seconds -ge 1 } | Sort-Object Seconds -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Check) ($($_.Seconds) s)" })
W "<p class='mut'>$(L "Run time: $RunSeconds s" "Körtid: $RunSeconds s")$(if ($slow.Count) { Enc ((L '. Slowest: ' '. Långsammast: ') + ($slow -join ', ')) }) (D.U.B.A.R. $ToolVersion).</p>"
W '</div></body></html>'

$html = Join-Path $ReportDir (L 'report.html' 'rapport.html')
[IO.File]::WriteAllText($html, $sb.ToString(), (New-Object Text.UTF8Encoding($true)))

# Short text to paste into a chat message or ticket
$txt = @((L "Troubleshooting $Computer $($Now.ToString('yyyy-MM-dd HH:mm')) - checked for: $SymptomText" "Felsökning $Computer $($Now.ToString('yyyy-MM-dd HH:mm')) - kontrollerat: $SymptomText"), (L "Result: $overallText ($(Pl $nErr 'error'), $(Pl $nWarn 'warning'))" "Resultat: $overallText ($nErr fel, $(Pl $nWarn 'varning' 'varningar'))"), '')
foreach ($r in $relevant) { $txt += (L "* $($r.Status): $($r.Title) - $($r.Text)" "* $($statusLabel[$r.Status]): $($r.Title) - $($r.Text)"); if ($r.Fix) { $txt += (L "  What to do: $($r.Fix)" "  Gör så här: $($r.Fix)") } }
if (@($script:Ladders | Where-Object { $_.FailedAt }).Count) { $txt += '' }
foreach ($lad in @($script:Ladders | Where-Object { $_.FailedAt })) {
  $fs = @($lad.Steps | Where-Object { $_.Id -eq $lad.FailedAt }) | Select-Object -First 1
  $ct = $(if ($lad.Cause) { $lad.Cause.Title } else { L "Unknown cause in step $($fs.Id): $($fs.Title)" "Okänd orsak i steg $($fs.Id): $($fs.Title)" })
  $txt += (L "Ladder $($lad.Title): fails at $($lad.FailedAt) $([char]0x2013) $ct" "Stege $($lad.Title): fel i $($lad.FailedAt) $([char]0x2013) $ct")
}
$txt += (L "Not checked: $($script:NotChecked.Count)" "Inte kontrollerat: $($script:NotChecked.Count)")
$txt | Out-File (Join-Path $ReportDir (L 'summary.txt' 'sammanfattning.txt')) -Encoding utf8

$zipPath = Join-Path $ReportBase "$($NameBase)_$Stamp.zip"
# Machine-readable results, e.g. for a ticket system or a script that collects reports
$json = [ordered]@{
  tool = 'DUBAR'; version = $ToolVersion; language = $Lang; computer = $Computer; anonymized = [bool]$Anonymize; symptoms = $Symptoms; overall = $overall
  facts = $script:Facts
  most_likely_cause = @($relevant | ForEach-Object { $_.Title })
  findings = @($AllFindings | Sort-Object @{e={$rank[$_.Status]};Descending=$true}, @{e={$_.Weight};Descending=$true} | ForEach-Object {
    $jf = [ordered]@{ status=$_.Status; area=$_.Area; title=$_.Title; text=$_.Text; fix=$_.Fix; details=$_.Details; tags=@($_.Tags); weight=$_.Weight; needs_admin=$_.Admin; applies_to=$(if ($_.Only) { $_.Only } else { $null }); not_applicable=[bool]$_.NotApplicable }
    if ($_.Id) { $jf['id'] = $_.Id }
    $jf })
  detected = [ordered]@{
    identity = "$($script:Detected.identity)"; management = "$($script:Detected.management)"; device = $(if ($IsLaptop) { 'laptop' } else { 'desktop' })
    management_server = "$($script:Detected.management_server)"; cloud = @($script:Detected.cloud | ForEach-Object { "$_" })
  }
  ladders = @($script:Ladders | ForEach-Object {
    [ordered]@{
      id = $_.Id; title = $_.Title; failed_at = $_.FailedAt
      cause = $(if ($_.Cause) { [ordered]@{ pattern=$_.Cause.Pattern; title=$_.Cause.Title; text=$_.Cause.Text; fix=$_.Cause.Fix } } else { $null })
      unknown_cause = [bool]$_.UnknownCause
      related = @($_.Related | ForEach-Object { "$_" })
      steps = @($_.Steps | ForEach-Object { [ordered]@{ id=$_.Id; title=$_.Title; status=$_.Status; text=$_.Text; raw=$_.Raw; patterns_checked=@($_.PatternsChecked | ForEach-Object { "$_" }) } })
    } })
  not_checked = @($script:NotChecked | ForEach-Object { [ordered]@{ what=$_.What; reason=$_.Reason; text=$_.Text } })
  run_seconds = $RunSeconds
  timings = @($script:Timings | ForEach-Object { [ordered]@{ check = "$($_.Check)"; seconds = [double]$_.Seconds } })
}
[IO.File]::WriteAllText((Join-Path $ReportDir 'results.json'), ($json | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding($false)))

if ($Anonymize) {
  New-Item -ItemType Directory -Force -Path $FinalDir | Out-Null
  $notCopied = @(Copy-Anonymized $ReportDir $FinalDir)
  Remove-Item -LiteralPath $ReportDir -Recurse -Force -ErrorAction SilentlyContinue
  $ReportDir = $FinalDir
  $html = Join-Path $ReportDir (L 'report.html' 'rapport.html')
  if ($notCopied.Count) { Write-Host (L "  Left out of the anonymized report (cannot be cleaned): $($notCopied -join ', ')" "  Utelämnat ur den anonymiserade rapporten (går inte att tvätta): $($notCopied -join ', ')") -ForegroundColor DarkGray }
}
try { Compress-Archive -Path (Join-Path $ReportDir '*') -DestinationPath $zipPath -Force -ErrorAction Stop }
catch { $zipPath = (L "(could not create the ZIP: $($_.Exception.Message))" "(kunde inte skapa ZIP-filen: $($_.Exception.Message))") }

Write-Host ''
Write-Host (L "  Done: $overallText ($(Pl $nErr 'error'), $(Pl $nWarn 'warning'))" "  Klart: $overallText ($nErr fel, $(Pl $nWarn 'varning' 'varningar'))") -ForegroundColor $(if ($overall -eq 'Error') {'Red'} elseif ($overall -eq 'Warning') {'Yellow'} else {'Green'})
Write-Host (L "  Report: $html" "  Rapport: $html")
Write-Host (L "  ZIP to send: $zipPath" "  ZIP att skicka: $zipPath")
if (-not $WriteOk) { Write-Host (L '  NOTE: The report folder on the USB stick could not be used (not writable, or a link), so the report was saved on the desktop.' '  OBS: Rapportmappen på USB-minnet gick inte att använda (skrivskyddad eller en länk), så rapporten sparades på skrivbordet.') -ForegroundColor Yellow }
if (-not $NoOpen) {
  # Run as admin, Start-Process would start the browser as admin too. explorer.exe hands the file to the desktop, which is not elevated.
  if ($IsAdmin) { Start-Process -FilePath (Join-Path $env:WINDIR 'explorer.exe') -ArgumentList "`"$html`"" } else { Start-Process $html }
}
exit $(switch ($overall) { 'Error' {2} 'Warning' {1} default {0} })
