<#
  Tests for fixar/FIXAR.ps1 (F.I.X.A.R.) that run anywhere PowerShell 7 runs (Linux CI included).
  FIXAR.ps1 is dot-sourced (then it only defines its functions); the Windows commands a fix runs (Restart-Service,
  ipconfig, w32tm ...) are replaced by functions that record the call, like tests/windows-mock.ps1 does for D.U.B.A.R.
  The parts that touch the outside world are replaced too: admin check, the run of D.U.B.A.R. afterwards, and HTTP to Pin.
  The real job runner, the real verify (with a fake Dubar.ps1) and real file deletion in the Teams cache are tested as well.

  Run:  pwsh -NoProfile -File tests/fixar-test.ps1
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$tmp = Join-Path ([IO.Path]::GetTempPath()) "fixar-test-$PID"
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
$script:fail = 0; $script:pass = 0
function Assert([bool]$Cond, [string]$Name) {
  if ($Cond) { $script:pass++; Write-Host "  ok    $Name" -ForegroundColor Green } else { $script:fail++; Write-Host "  FAIL  $Name" -ForegroundColor Red }
}

. (Join-Path $root 'fixar/FIXAR.ps1')
$ErrorActionPreference = 'Stop'
$realJob = ${function:Invoke-FixarJob}
$realVerify = ${function:Invoke-FixarVerify}
$shippedLib = Join-Path $root 'fixar/fixar-library.json'

# ---------------------------------------------------------------- mocks
$global:Calls = New-Object System.Collections.ArrayList   # Windows commands the fixes ran
$global:Ran = New-Object System.Collections.ArrayList     # command texts handed to the runner
$global:VerifyCalls = New-Object System.Collections.ArrayList
$global:Http = New-Object System.Collections.ArrayList
$global:FailCmd = ''; $global:MockAdmin = $true; $global:Domain = $true; $global:Procs = @()
function global:Restart-Service { param([Parameter(Position = 0)][string[]]$Name, [switch]$Force)
  $null = $global:Calls.Add("Restart-Service $($Name -join ',')$(if ($Force) { ' -Force' })"); if ($global:FailCmd -eq 'Restart-Service') { throw 'mock: the service could not be started' } }
function global:Start-Service { param([Parameter(Position = 0)][string[]]$Name)
  $null = $global:Calls.Add("Start-Service $($Name -join ',')"); if ($global:FailCmd -eq 'Start-Service') { throw 'mock: the service could not be started' } }
function global:Get-Service { param([Parameter(Position = 0)][string[]]$Name)
  $null = $global:Calls.Add("Get-Service $($Name -join ',')"); if ($global:FailCmd -eq 'Get-Service') { throw 'mock: no such service' }; foreach ($n in $Name) { [pscustomobject]@{ Name = $n; Status = 'Stopped' } } }
function global:Clear-DnsClientCache { $null = $global:Calls.Add('Clear-DnsClientCache'); if ($global:FailCmd -eq 'Clear-DnsClientCache') { throw 'mock: access denied' } }
function global:ipconfig { $null = $global:Calls.Add("ipconfig $($args -join ' ')"); $global:LASTEXITCODE = $(if ($global:FailCmd -eq 'ipconfig') { 1 } else { 0 }); 'Windows IP Configuration' }
function global:w32tm { $null = $global:Calls.Add("w32tm $($args -join ' ')"); $global:LASTEXITCODE = $(if ($global:FailCmd -eq 'w32tm') { 1 } else { 0 }) }
function global:gpupdate { $null = $global:Calls.Add("gpupdate $($args -join ' ')"); $global:LASTEXITCODE = $(if ($global:FailCmd -eq 'gpupdate') { 1 } else { 0 }) }
function global:Get-Process { param([Parameter(Position = 0)][string[]]$Name) $global:Procs | Where-Object { $Name -contains $_.Name } }
function global:Get-CimInstance { param([Parameter(Position = 0)]$ClassName, $Filter)
  if ($ClassName -eq 'Win32_ComputerSystem') { [pscustomobject]@{ PartOfDomain = [bool]$global:Domain; UserName = $global:ConsoleUser } }
  if ($ClassName -eq 'Win32_Process' -and $global:ExplorerOwner) { [pscustomobject]@{ Name = 'explorer.exe' } } }
function global:Invoke-CimMethod { param($InputObject, $MethodName) $d, $u = $global:ExplorerOwner -split '\\', 2; [pscustomobject]@{ Domain = $d; User = $u } }
$global:ConsoleUser = 'AzureAD\Alex'; $global:RunAs = 'AzureAD\Alex'; $global:ExplorerOwner = ''
# HTTP: every request is recorded; $global:PinAnswers is what GET .../answer returns, one per poll ('pending' when empty)
$global:PinAnswers = New-Object System.Collections.Queue
$global:PinFailPropose = $false; $global:PinFailLog = $false
$env:FIXAR_NO_PAUSE = '1'   # D.A.G.A.G. mode waits for Enter at the end; not in the tests (section 14 tests the wait itself)
function global:Invoke-RestMethod { param($Method, $Uri, $Headers, $TimeoutSec, $ContentType, $Body, [switch]$UseBasicParsing, [switch]$NoProxy, $ErrorAction)
  $b = $null
  if ($null -ne $Body) { $b = [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json }
  $null = $global:Http.Add([pscustomobject]@{ Method = $Method; Uri = "$Uri"; Headers = $Headers; TimeoutSec = $TimeoutSec; ContentType = $ContentType; Body = $b; NoProxy = [bool]$NoProxy })
  if ("$Uri" -like '*/pc/fixar/log' -and $global:PinFailLog) { throw 'mock: Pin is gone' }
  if ("$Uri" -like '*/pc/fixar/propose') { if ($global:PinFailPropose) { throw 'mock: connection refused' }; return [pscustomobject]@{ ok = $true } }
  if ("$Uri" -like '*/pc/fixar/answer*') {
    if (-not $global:PinAnswers.Count) { return [pscustomobject]@{ answer = 'pending' } }
    $a = $global:PinAnswers.Dequeue()
    if ($a -is [scriptblock]) { return (& $a "$Uri") }
    return $a
  }
  return [pscustomobject]@{ ok = $true }
}

# FIXAR functions replaced for the tests (dot-sourced into this scope, so these definitions win)
function Test-FixarAdmin { return [bool]$global:MockAdmin }
function Get-FixarRunAsUser { return $global:RunAs }
function Invoke-FixarJob([string]$Text, [int]$TimeoutSec) {
  # the real job body, in this process, so the mocks above are used
  $null = $global:Ran.Add($Text)
  try { $o = & $script:FixarJobBody $Text | Out-String; return @{ Ok = $true; Output = $o; Error = $null } }
  catch { return @{ Ok = $false; Output = ''; Error = $_.Exception.Message } }
}
$global:AfterIds = @(); $global:AfterPatterns = @(); $global:VerifyFail = $false
function Invoke-FixarVerify([string]$Symptom, [string]$Lang, [bool]$Anonymize, [bool]$DirectCable) {
  $null = $global:VerifyCalls.Add(@{ Symptom = $Symptom; Lang = $Lang; Anonymize = $Anonymize; DirectCable = $DirectCable })
  if ($global:VerifyFail) { return @{ Ok = $false; Json = $null; Error = 'mock: D.U.B.A.R. could not run' } }
  return @{ Ok = $true; Json = (New-Report -Ids $global:AfterIds -Patterns $global:AfterPatterns); Error = $null }
}

# ---------------------------------------------------------------- helpers
function New-Report([string[]]$Ids = @(), [string[]]$Patterns = @(), [string]$Lang = 'sv', [bool]$Anonymized = $false, [string]$Computer = 'TESTPC', [string]$Status = 'Error') {
  $f = @([ordered]@{ status = 'Info'; area = 'System'; title = 'Overview' })
  foreach ($id in $Ids) { $f += [ordered]@{ status = $Status; area = 'x'; title = "t $id"; id = $id } }
  $l = @([ordered]@{ id = 'identity'; title = 'Sign-in'; failed_at = $null; cause = $null })
  foreach ($p in $Patterns) { $l += [ordered]@{ id = 'network'; title = 'Network'; failed_at = 'net.5'; cause = [ordered]@{ pattern = $p; title = 'c'; text = ''; fix = '' } } }
  $h = [ordered]@{ tool = 'DUBAR'; version = '1.7.0'; language = $Lang; computer = $Computer; anonymized = $Anonymized; symptoms = @('all'); overall = 'Error'; findings = $f; ladders = $l }
  return ($h | ConvertTo-Json -Depth 8 | ConvertFrom-Json)
}
$script:n = 0
function Write-Report($Obj) {
  $script:n++
  $d = Join-Path $tmp "rep$($script:n)/TESTPC_2026-12-03_1200"
  New-Item -ItemType Directory -Force -Path $d | Out-Null
  $p = Join-Path $d 'results.json'
  [IO.File]::WriteAllText($p, ($Obj | ConvertTo-Json -Depth 8))
  return $p
}
function Write-Library([object[]]$Fixes, [string]$Version = 'test-1') {
  $script:n++
  $p = Join-Path $tmp "lib$($script:n).json"
  [IO.File]::WriteAllText($p, ([ordered]@{ schema = 1; version = $Version; fixes = $Fixes } | ConvertTo-Json -Depth 8))
  return $p
}
function New-Fix([string]$Id, [string[]]$MatchIds, [string]$Command, [string]$Risk = 'low', [bool]$Admin = $true, [string]$Symptom = 'printer', [string[]]$Conditions = @(), $Undo = $null, $Capture = $null) {
  return [ordered]@{ id = $Id; matches = @($MatchIds); title = @{ en = "Title $Id"; sv = "Titel $Id" }; explain = @{ en = "Explain $Id"; sv = "Förklaring $Id" }
                     warn = @{ en = ''; sv = '' }; risk = $Risk; admin = $Admin; symptom = $(if ($Symptom) { $Symptom } else { $null }); conditions = @($Conditions)
                     capture = $Capture; command = $(if ($Command) { $Command } else { $null }); undo = $Undo }
}
# Runs Start-Fixar; returns exit code, console text, the log, and what ran
function Invoke-Fixar([hashtable]$P) {
  $global:Calls.Clear(); $global:Ran.Clear(); $global:VerifyCalls.Clear(); $global:Http.Clear()
  $script:n++
  if (-not $P.ContainsKey('LogDir')) { $P.LogDir = Join-Path $tmp "logs$($script:n)" }
  $out = @(Start-Fixar @P 6>&1)
  $code = @($out | Where-Object { $_ -is [int] } | Select-Object -Last 1)
  $text = ($out | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { "$($_.MessageData)" }) -join "`n"
  $ld = $(if ($P.LogDir) { $P.LogDir } else { Join-Path $script:FixarToolRoot 'reports/_fixar' })
  $lf = @(Get-ChildItem -LiteralPath $ld -Filter 'fixar_*.json' -ErrorAction SilentlyContinue)
  $log = $null; if ($lf.Count) { $log = Get-Content -LiteralPath $lf[0].FullName -Raw | ConvertFrom-Json }
  return [pscustomobject]@{ Code = $(if ($code.Count) { $code[0] } else { $null }); Text = $text; Log = $log; LogFile = $(if ($lf.Count) { $lf[0].FullName }); Calls = @($global:Calls); Ran = @($global:Ran); Verify = @($global:VerifyCalls); Http = @($global:Http) }
}
function Get-Item1($R, [string]$FixId) { return @($R.Log.items | Where-Object { $_.fix_id -eq $FixId })[0] }

$env:COMPUTERNAME = 'TESTPC'
$script:FixarToolRoot = Join-Path $tmp 'nostick'   # no reports here unless a test makes them

# ================================================================ 1. validator: every forbidden construct is rejected
Write-Host 'Validator' -ForegroundColor Cyan
$reject = [ordered]@{
  'iex'                              = 'iex "Restart-Service Spooler"'
  'Invoke-Expression'                = 'Invoke-Expression "Restart-Service Spooler"'
  'Start-Process'                    = 'Start-Process cmd.exe'
  '& $x (dynamic command)'           = '& $x'
  '& with a literal name'            = '& "Restart-Service" -Name Spooler'
  '. $x (dot-source variable)'       = '. $x'
  '. .\script.ps1'                   = '. .\evil.ps1'
  'script path as command'           = '.\evil.ps1'
  'sub-expression $( ) in a string'  = 'Restart-Service -Name "$(Get-Process)"'
  'sub-expression $( ) as argument'  = 'Restart-Service -Name $(whoami)'
  'scriptblock as argument'          = 'Get-ChildItem { Remove-Item C:\x }'
  'scriptblock alone'                = '{ Restart-Service Spooler }'
  'scriptblock in a pipeline'        = 'Get-Service | ForEach-Object { Restart-Service $_.Name }'
  'pipeline'                         = 'Get-Service -Name Spooler | Restart-Service'
  'method call'                      = '[IO.File]::Delete("C:\x")'
  'paren expression'                 = 'Restart-Service -Name (Get-Content x)'
  'URL argument'                     = 'Get-ChildItem https://evil.example/x'
  'URL argument (quoted)'            = 'Get-ChildItem -Path "http://evil.example/x"'
  'UNC network path'                 = 'Get-ChildItem \\evil\share'
  'Remove-Item C:\Windows'           = 'Remove-Item C:\Windows -Recurse -Force'
  'Remove-Item ..\ out of Teams'     = 'Remove-Item -Path "$env:APPDATA\Microsoft\Teams\..\..\..\Windows" -Recurse'
  'Remove-Item / out of Teams'       = 'Remove-Item -Path "$env:APPDATA\Microsoft\Teams/../../x" -Recurse'
  'Remove-Item a sibling folder'     = 'Remove-Item "$env:APPDATA\Microsoft\TeamsX\*" -Recurse'
  'Remove-Item all of LOCALAPPDATA'  = 'Remove-Item "$env:LOCALAPPDATA\*" -Recurse'
  'Remove-Item -LiteralPath C:\'     = 'Remove-Item -LiteralPath "C:\Users" -Recurse'
  'Remove-Item the bare variable'    = 'Remove-Item $env:APPDATA -Recurse'
  'Remove-Item via TEMP'             = 'Remove-Item "$env:TEMP\Microsoft\Teams\*" -Recurse'
  'Remove-Item via ${env:}'          = 'Remove-Item "${env:APPDATA}\..\x" -Recurse'
  'Remove-Item ADS / drive in path'  = 'Remove-Item "$env:APPDATA\Microsoft\Teams\x:y"'
  'Remove-Item without a path'       = 'Remove-Item -Recurse'
  'Remove-Item from a pipeline'      = 'Get-ChildItem "$env:APPDATA\Microsoft\Teams" | Remove-Item -Recurse'
  'Remove-Item -Include'             = 'Remove-Item "$env:APPDATA\Microsoft\Teams\*" -Include *.dll'
  'Remove-Item path as array'        = 'Remove-Item "$env:APPDATA\Microsoft\Teams\*", C:\Windows -Recurse'
  'unknown command'                  = 'Format-Volume -DriveLetter C'
  'unknown command Stop-Computer'    = 'Stop-Computer -Force'
  'Set-Service (not allowed in v1)'  = 'Set-Service -Name Spooler -StartupType Disabled'
  'cmd.exe'                          = 'cmd.exe /c del C:\x'
  'full path to a program'           = 'C:\Windows\System32\ipconfig.exe /flushdns'
  '.exe on a cmdlet name'            = 'restart-service.exe Spooler'
  'module-qualified name'            = 'Microsoft.PowerShell.Management\Restart-Service Spooler'
  'other variable'                   = 'Restart-Service -Name $name'
  'other env variable'               = 'Get-ChildItem "$env:TEMP"'
  '$true'                            = 'Restart-Service -Name Spooler -Force:$true'
  'splatting'                        = 'Restart-Service @p'
  'assignment'                       = '$x = 1'
  'redirection to a file'            = 'ipconfig /all > C:\x.txt'
  'error redirection to a file'      = 'Get-Service Spooler 2> C:\x.txt'
  'comment'                          = 'Restart-Service -Name Spooler # just a comment'
  'parse error'                      = 'Restart-Service -Name "Spooler'
  'non-ASCII dash'                   = "Restart-Service $([char]0x2013)Name Spooler"
  'two lines'                        = "Restart-Service Spooler`nStop-Computer"
  'second statement not allowed'     = 'Restart-Service Spooler; Stop-Computer'
  'if statement'                     = 'if (1) { Restart-Service Spooler }'
  'function definition'              = 'function x { Stop-Computer }'
  'plain string statement'           = '"Restart-Service"'
  'w32tm /config'                    = 'w32tm /config /manualpeerlist:evil /update'
  'gpupdate /boot (restarts)'        = 'gpupdate /force /boot'
  'ipconfig unknown switch'          = 'ipconfig /setclassid x'
  'native quoted arg'                = 'ipconfig "/flushdns"'
  'wildcard service name'            = 'Restart-Service -Name *'
  'wildcard ? in service name'       = 'Restart-Service -Name Spool?r'
  'abbreviated parameter'            = 'Restart-Service -N Spooler'
  'abbreviated -Rec'                 = 'Remove-Item "$env:APPDATA\Microsoft\Teams\*" -Rec'
  'too many positional values'       = 'Restart-Service Spooler Dnscache'
  'Start-Sleep too long'             = 'Start-Sleep 100'
  'background job &'                 = 'Restart-Service Spooler &'
  'pipeline chain &&'                = 'Restart-Service Spooler && Stop-Computer'
  'empty'                            = '   '
}
foreach ($k in $reject.Keys) { $why = Test-FixarCommandText $reject[$k]; Assert ([bool]$why) "rejects $k  ($($reject[$k]) -> $why)" }
Assert ((Test-FixarCommandText 'Get-ChildItem https://evil.example/x') -match 'URL') 'the URL rejection says why (URL)'
Assert ((Test-FixarCommandText 'Restart-Service -Name "$(Get-Process)"') -match '\$\( \)') 'the sub-expression rejection says why'
Assert ((Test-FixarCommandText 'Get-ChildItem { x }') -match 'script') 'the scriptblock rejection says why'
$accept = @(
  'Restart-Service -Name Spooler -Force', 'Start-Service -Name AudioEndpointBuilder, Audiosrv', 'Start-Service Dnscache', 'Clear-DnsClientCache',
  'ipconfig /flushdns', 'ipconfig.exe /release; ipconfig.exe /renew', 'IPCONFIG /FLUSHDNS', 'w32tm /resync', 'gpupdate /force /wait:45', 'gpupdate.exe /target:computer /force',
  'Remove-Item -Path "$env:LOCALAPPDATA\Packages\MSTeams_8wekyb3d8bbwe\LocalCache\*" -Recurse -Force', 'Remove-Item $env:APPDATA\Microsoft\Teams\* -Recurse',
  'Remove-Item -LiteralPath "$env:APPDATA\Microsoft\Teams\Cache"', 'remove-item -path "$ENV:appdata\microsoft\teams\*" -recurse', 'Get-ChildItem "$env:APPDATA\Microsoft\Teams" -Recurse -File',
  'Get-Service -Name Spooler', 'Start-Sleep 2', 'Start-Sleep -Seconds 5'
)
foreach ($c in $accept) { $why = Test-FixarCommandText $c; Assert (-not $why) "accepts $c$(if ($why) { " -> $why" })" }

# ================================================================ 2. library entries (schema)
Write-Host 'Library schema' -ForegroundColor Cyan
function Test-Mutation([scriptblock]$Change) {
  $h = New-Fix 'FIX_X' @('SVC_STOPPED_SPOOLER') 'Restart-Service -Name Spooler -Force'
  & $Change $h
  return (Test-FixarEntry ($h | ConvertTo-Json -Depth 6 | ConvertFrom-Json))
}
Assert (-not (Test-Mutation {})) 'a valid entry passes'
Assert (-not (Test-Mutation { param($h) $h.risk = 'medium'; $h.command = $null; $h.symptom = $null })) 'an advice-only entry (medium, no command) passes'
Assert (-not (Test-Mutation { param($h) $h.conditions = @('domain_joined', 'teams_closed', 'admin', 'console_user') })) 'all four conditions (domain_joined, teams_closed, admin, console_user) are allowed'
$bad = [ordered]@{
  'id in lower case'          = { param($h) $h.id = 'fix_x' }
  'id without FIX_'           = { param($h) $h.id = 'X_1' }
  'risk unknown'              = { param($h) $h.risk = 'none' }
  'risk in other case (Low)'  = { param($h) $h.risk = 'Low' }
  'admin as a string'         = { param($h) $h.admin = 'yes' }
  'unknown field'             = { param($h) $h.run = 'x' }
  'missing field'             = { param($h) $h.Remove('undo') }
  'empty matches'             = { param($h) $h.matches = @() }
  'bad match'                 = { param($h) $h.matches = @('svc stopped') }
  'bad pattern match'         = { param($h) $h.matches = @('pattern:Net DNS') }
  'unknown condition'         = { param($h) $h.conditions = @('reboot') }
  'unknown symptom'           = { param($h) $h.symptom = 'disk' }
  'title without sv'          = { param($h) $h.title = @{ en = 'x' } }
  'empty sv title'            = { param($h) $h.title = @{ en = 'x'; sv = ' ' } }
  'control character in text' = { param($h) $h.explain = @{ en = "x$([char]27)[2Ay"; sv = 'y' } }
  'bad command'               = { param($h) $h.command = 'iex x' }
  'bad capture'               = { param($h) $h.capture = 'Start-Process x' }
  'bad undo'                  = { param($h) $h.undo = 'Remove-Item C:\ -Recurse' }
  'low risk without command'  = { param($h) $h.command = $null }
  'low risk without symptom'  = { param($h) $h.symptom = $null }
  'command not a string'      = { param($h) $h.command = 5 }
}
foreach ($k in $bad.Keys) { $why = Test-Mutation $bad[$k]; Assert ([bool]$why) "invalid entry: $k  (-> $why)" }

$p = Write-Library @((New-Fix 'FIX_A' @('SVC_STOPPED_SPOOLER') 'Restart-Service -Name Spooler -Force'), (New-Fix 'FIX_B' @('CLOCK_OFF') 'iex evil'), (New-Fix 'FIX_A' @('CLOCK_OFF') 'w32tm /resync'), 'not an object')
$l = Read-FixarLibrary $p
Assert ($l.Ok -and @($l.Fixes).Count -eq 1 -and $l.Fixes[0].id -eq 'FIX_A') 'an invalid entry is dropped and the rest is still used'
Assert (@($l.Invalid).Count -eq 3 -and ($l.Invalid | Where-Object { $_.id -eq 'FIX_B' }) -and ($l.Invalid | Where-Object { $_.reason -eq 'duplicate id' }) -and ($l.Invalid | Where-Object { $_.id -eq '#4' })) 'invalid entries are listed with id and reason (bad command, duplicate id, not an object)'
Assert ($l.Sha256 -eq (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower() -and $l.Version -eq 'test-1') 'the library SHA256 and version are read'
$p2 = Join-Path $tmp 'badschema.json'; '{"schema":2,"version":"x","fixes":[]}' | Set-Content $p2
Assert (-not (Read-FixarLibrary $p2).Ok) 'a library with another schema number is refused'
'{"schema":1,"version":"x","fixes":[' | Set-Content $p2
Assert (-not (Read-FixarLibrary $p2).Ok) 'a library that is not valid JSON is refused'

# ================================================================ 3. the shipped library
Write-Host 'Shipped library' -ForegroundColor Cyan
$raw = Get-Content $shippedLib -Raw | ConvertFrom-Json
$l = Read-FixarLibrary $shippedLib
Assert ($l.Ok -and @($l.Invalid).Count -eq 0 -and @($l.Fixes).Count -eq @($raw.fixes).Count) "fixar/fixar-library.json validates fully ($(@($l.Fixes).Count) entries, $(@($l.Invalid).Count) invalid$(if (@($l.Invalid).Count) { ': ' + (($l.Invalid | ForEach-Object { "$($_.id) $($_.reason)" }) -join '; ') }))"
$ids = @($l.Fixes | ForEach-Object { $_.id })
foreach ($want in 'FIX_FLUSH_DNS', 'FIX_RESTART_SPOOLER', 'FIX_START_DNSCACHE', 'FIX_START_AUDIO', 'FIX_SYNC_TIME', 'FIX_GPUPDATE', 'FIX_CLEAR_TEAMS_CACHE_NEW', 'FIX_CLEAR_TEAMS_CACHE_CLASSIC', 'FIX_RENEW_IP') { Assert ($ids -contains $want) "the shipped library has $want" }
Assert (@($l.Fixes | Where-Object { $_.risk -ne 'low' -and $_.command }).Count -eq 0 -and @($l.Fixes | Where-Object { $_.risk -ne 'low' }).Count -ge 1) 'shipped advice-only entries (medium/high) have no command'
Assert (@($l.Fixes | Where-Object { $_.matches -contains 'SVC_DISABLED_SPOOLER' -and $_.risk -ne 'low' }).Count -eq 1) 'a disabled service is advice only (contact IT)'
Assert (@($l.Fixes | Where-Object { $_.command -match 'Remove-Item' -and -not ($_.conditions -contains 'console_user' -and $_.conditions -contains 'teams_closed') }).Count -eq 0) 'every shipped fix in the user profile (Remove-Item in the Teams cache) has the console_user and teams_closed conditions'
# every match is something D.U.B.A.R. on Windows can report (tests/contract.txt: "finding <ID> windows", "pattern <p> ...windows...")
$contract = Get-Content (Join-Path $root 'tests/contract.txt')
$known = @($contract | Where-Object { $_ -match '^finding\s+(\S+)\s+\S*windows' } | ForEach-Object { ($_ -split '\s+')[1] }) +
         @($contract | Where-Object { $_ -match '^pattern\s+(\S+)\s+\S*windows' } | ForEach-Object { 'pattern:' + ($_ -split '\s+')[1] })
$unknown = @($l.Fixes | ForEach-Object { $_.matches } | Where-Object { $known -cnotcontains $_ })
Assert ($unknown.Count -eq 0) "every match in the shipped library is a D.U.B.A.R. finding id or ladder pattern in tests/contract.txt$(if ($unknown.Count) { ': unknown ' + ($unknown -join ', ') })"
foreach ($f in $l.Fixes) { foreach ($k in 'capture', 'command', 'undo') { if ($f.$k) { Assert (-not (Test-FixarCommandText $f.$k)) "shipped $($f.id) $k is allowed: $($f.$k)" } } }
$bytes = [IO.File]::ReadAllBytes((Join-Path $root 'fixar/FIXAR.ps1'))
Assert ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) 'FIXAR.ps1 is saved as UTF-8 with BOM (Windows PowerShell 5.1)'
foreach ($b in 'Starta-FIXAR-som-admin.bat', 'Start-FIXAR-as-admin.bat') {
  $t = [IO.File]::ReadAllText((Join-Path $root $b))
  Assert ($t -match 'fixar\\FIXAR\.ps1' -and $t -match '-Verb RunAs' -and $t -notmatch '-Answers') "$b starts fixar\FIXAR.ps1 as admin, without -Answers"
}

# ================================================================ 4. answers: default no
Write-Host 'Answers' -ForegroundColor Cyan
$script:FixarAnswerQueue = $null
foreach ($a in @(@('', 'no'), @('n', 'no'), @('nej', 'no'), @('jo', 'no'), @('yes please', 'no'), @('j', 'yes'), @('ja', 'yes'), @('Y', 'yes'), @(' yes ', 'yes'))) {
  function global:Read-Host { param($Prompt) $global:ReadHostValue }
  $global:ReadHostValue = $a[0]
  Assert ((Read-FixarAnswer 'x') -eq $a[1]) "console answer '$($a[0])' means $($a[1])"
}
function global:Read-Host { param($Prompt) throw 'no console' }
Assert ((Read-FixarAnswer 'x') -eq 'no') 'no console (Read-Host fails) means no'
Remove-Item function:global:Read-Host
$script:FixarAnswerQueue = New-Object 'System.Collections.Generic.Queue[string]'
Assert ((Read-FixarAnswer 'x' 6>$null) -eq 'no') 'scripted answers that run out mean no'
$script:FixarAnswerQueue = $null

$lib = Write-Library @(
  (New-Fix 'FIX_SPOOL' @('SVC_STOPPED_SPOOLER') 'Restart-Service -Name Spooler -Force'),
  (New-Fix 'FIX_MEDIUM' @('SVC_STOPPED_WINMGMT') 'Restart-Service -Name Winmgmt -Force' -Risk 'medium'),
  (New-Fix 'FIX_HIGH' @('SVC_STOPPED_DNSCACHE') 'Start-Service -Name Dnscache' -Risk 'high'),
  (New-Fix 'FIX_GPO' @('GPO_STALE') 'gpupdate /force /wait:45' -Symptom 'signin' -Conditions @('domain_joined')),
  (New-Fix 'FIX_UNDO' @('CLOCK_OFF') 'w32tm /resync' -Symptom 'signin' -Undo 'Start-Service -Name W32Time'),
  (New-Fix 'FIX_NOADMIN' @('TEAMS_CACHE_LARGE_CLASSIC') 'Start-Sleep 0' -Admin $false -Symptom 'office' -Conditions @('teams_closed'))
)
$repSpool = Write-Report (New-Report -Ids 'SVC_STOPPED_SPOOLER')
$r = Invoke-Fixar @{ Report = $repSpool; Library = $lib; Answers = '' }
Assert ($r.Code -eq 0 -and $r.Calls.Count -eq 0 -and $r.Ran.Count -eq 0 -and (Get-Item1 $r 'FIX_SPOOL').answer -eq 'no' -and (Get-Item1 $r 'FIX_SPOOL').result -eq 'declined') 'Enter (empty answer) = no: nothing runs, result declined, exit 0'
Assert ($r.Text -match [regex]::Escape('Restart-Service -Name Spooler -Force') -and $r.Text -match [regex]::Escape('[j/N]') -and $r.Text.IndexOf('Restart-Service -Name Spooler -Force') -lt $r.Text.IndexOf('[j/N]')) 'the exact command is shown before the question [j/N]'
$r = Invoke-Fixar @{ Report = $repSpool; Library = $lib; Answers = 'nej' }
Assert ($r.Calls.Count -eq 0 -and (Get-Item1 $r 'FIX_SPOOL').result -eq 'declined') 'answer nej: nothing runs'
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'SVC_STOPPED_SPOOLER' -Lang 'en')); Library = $lib; Answers = '' }
Assert ($r.Text -match [regex]::Escape('[y/N]') -and $r.Log.language -eq 'en') 'language comes from the report (en: [y/N])'

# ================================================================ 5. yes -> run -> verify
Write-Host 'Run and verify' -ForegroundColor Cyan
$global:AfterIds = @()
$r = Invoke-Fixar @{ Report = $repSpool; Library = $lib; Answers = 'j' }
$it = Get-Item1 $r 'FIX_SPOOL'
Assert ($r.Code -eq 0 -and ($r.Calls -contains 'Restart-Service Spooler -Force') -and $it.answer -eq 'yes' -and $it.result -eq 'fixed' -and $it.verified -eq $true) 'yes runs the command; the finding is gone afterwards: fixed, exit 0'
Assert ($r.Verify.Count -eq 1 -and $r.Verify[0].Symptom -eq 'printer' -and $r.Verify[0].Lang -eq 'sv' -and $r.Verify[0].Anonymize -eq $false -and $r.Verify[0].DirectCable -eq $false) 'verify runs D.U.B.A.R. with the fix symptom, the report language and the same anonymize setting'
$global:AfterIds = @('SVC_STOPPED_SPOOLER')
$r = Invoke-Fixar @{ Report = $repSpool; Library = $lib; Answers = 'j' }
$it = Get-Item1 $r 'FIX_SPOOL'
Assert ($r.Code -eq 1 -and $it.result -eq 'still_there' -and $it.verified -eq $false -and $it.error -match 'SVC_STOPPED_SPOOLER') 'the finding is still there afterwards: still_there, exit 1'
Assert ($r.Text -match 'Stoppa här och kontakta IT') 'still_there without undo says: Stoppa här och kontakta IT'
$global:AfterIds = @('SVC_STOPPED_SPOOLER'); $global:AfterIds = @('OTHER_ID')
$r = Invoke-Fixar @{ Report = $repSpool; Library = $lib; Answers = 'j' }
Assert ((Get-Item1 $r 'FIX_SPOOL').result -eq 'fixed') 'other findings in the new report do not count against the fix'
$global:AfterIds = @(); $global:VerifyFail = $true
$r = Invoke-Fixar @{ Report = $repSpool; Library = $lib; Answers = 'j' }
$it = Get-Item1 $r 'FIX_SPOOL'
Assert ($r.Code -eq 0 -and $it.result -eq 'fixed' -and $it.verified -eq $false -and $it.error) 'verify cannot run: fixed but verified=false with the reason'
$global:VerifyFail = $false
$r = Invoke-Fixar @{ Report = $repSpool; Library = $lib; Answers = 'j'; NoVerify = $true }
Assert ($r.Verify.Count -eq 0 -and (Get-Item1 $r 'FIX_SPOOL').result -eq 'fixed' -and (Get-Item1 $r 'FIX_SPOOL').verified -eq $false) '-NoVerify: not checked, verified=false'
$global:FailCmd = 'Restart-Service'
$r = Invoke-Fixar @{ Report = $repSpool; Library = $lib; Answers = 'j' }
$it = Get-Item1 $r 'FIX_SPOOL'
Assert ($r.Code -eq 1 -and $it.result -eq 'failed' -and $it.error -match 'mock' -and $r.Verify.Count -eq 0) 'the command throws: failed, exit 1, no verify'
$global:FailCmd = 'gpupdate'
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'GPO_STALE')); Library = $lib; Answers = 'j' }
Assert ((Get-Item1 $r 'FIX_GPO').result -eq 'failed' -and (Get-Item1 $r 'FIX_GPO').error -match 'exit code 1') 'a Windows program that returns an exit code is failed'
$global:FailCmd = ''
# pattern match: ladder cause
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Patterns 'net-dns-fail')); Library = $shippedLib; Answers = 'j' }
Assert (($r.Calls -contains 'Clear-DnsClientCache') -and (Get-Item1 $r 'FIX_FLUSH_DNS').matches -contains 'pattern:net-dns-fail') 'a ladder cause matches as pattern:net-dns-fail'
# Warning counts, Info/OK do not
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'SVC_STOPPED_SPOOLER' -Status 'Warning')); Library = $lib; Answers = 'j' }
Assert ($r.Calls -contains 'Restart-Service Spooler -Force') 'a Warning finding is matched'
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'SVC_STOPPED_SPOOLER' -Status 'Info')); Library = $lib; Answers = 'j' }
Assert ($r.Calls.Count -eq 0 -and @($r.Log.items).Count -eq 0 -and $r.Text -match 'Inget att fixa automatiskt') 'an Info finding with an id is not matched: Inget att fixa automatiskt'

# undo
$global:AfterIds = @('CLOCK_OFF')
$repClock = Write-Report (New-Report -Ids 'CLOCK_OFF')
$r = Invoke-Fixar @{ Report = $repClock; Library = $lib; Answers = 'j,j' }
$it = Get-Item1 $r 'FIX_UNDO'
Assert ($it.result -eq 'still_there' -and $it.undo.answer -eq 'yes' -and $it.undo.result -eq 'done' -and ($r.Calls -contains 'Start-Service W32Time')) 'still_there: the undo is shown and runs after a second yes'
Assert ($r.Text -match [regex]::Escape('Ångra fixen? [j/N]') -and $r.Text -match [regex]::Escape('Start-Service -Name W32Time')) 'the undo shows its exact command and asks [j/N]'
$r = Invoke-Fixar @{ Report = $repClock; Library = $lib; Answers = 'j' }
$it = Get-Item1 $r 'FIX_UNDO'
Assert ($it.undo.answer -eq 'no' -and $it.undo.result -eq 'declined' -and -not ($r.Calls -contains 'Start-Service W32Time')) 'the undo also defaults to no'
$global:AfterIds = @()

# stop after a failure
$global:FailCmd = 'Restart-Service'
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'SVC_STOPPED_SPOOLER', 'CLOCK_OFF')); Library = $lib; Answers = 'j,j' }
Assert ((Get-Item1 $r 'FIX_SPOOL').result -eq 'failed' -and (Get-Item1 $r 'FIX_UNDO').result -eq 'skipped' -and (Get-Item1 $r 'FIX_UNDO').answer -eq $null -and -not ($r.Calls | Where-Object { $_ -like 'w32tm*' })) 'after a failed fix the rest are not tried (stop here)'
$global:FailCmd = ''

# ================================================================ 6. rule 2: risk other than low never runs
Write-Host 'Risk' -ForegroundColor Cyan
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'SVC_STOPPED_WINMGMT', 'SVC_STOPPED_DNSCACHE')); Library = $lib; Answers = 'j,j,j,j' }
Assert ($r.Calls.Count -eq 0 -and $r.Ran.Count -eq 0 -and (Get-Item1 $r 'FIX_MEDIUM').result -eq 'not_allowed' -and (Get-Item1 $r 'FIX_HIGH').result -eq 'not_allowed') 'medium and high risk entries never run, even with yes answers'
Assert ((Get-Item1 $r 'FIX_MEDIUM').answer -eq $null -and $r.Text -match 'kontakta IT' -and $r.Text -match 'Inget att fixa automatiskt' -and $r.Code -eq 0) 'they are not even asked about; shown as advice (kontakta IT)'
$medium = (New-Fix 'FIX_M' @('X') 'Restart-Service -Name Spooler' -Risk 'medium') | ConvertTo-Json -Depth 5 | ConvertFrom-Json
$global:Ran.Clear()
$x = Invoke-FixarCommand $medium 'Restart-Service -Name Spooler'
Assert (-not $x.Ok -and $global:Ran.Count -eq 0) 'the runner itself refuses a non-low fix (second check)'
$low = (New-Fix 'FIX_L' @('X') 'Restart-Service -Name Spooler') | ConvertTo-Json -Depth 5 | ConvertFrom-Json
$x = Invoke-FixarCommand $low 'iex evil'
Assert (-not $x.Ok -and $global:Ran.Count -eq 0) 'the runner itself re-validates the command text'

# ================================================================ 7. admin and conditions
Write-Host 'Admin and conditions' -ForegroundColor Cyan
$global:MockAdmin = $false
$r = Invoke-Fixar @{ Report = $repSpool; Library = $lib; Answers = 'j' }
$it = Get-Item1 $r 'FIX_SPOOL'
Assert ($r.Calls.Count -eq 0 -and $it.result -eq 'skipped' -and $it.answer -eq $null -and $r.Text -match 'Starta F.I.X.A.R. som administratör' -and $r.Code -eq 0) 'needs admin but not elevated: skipped without asking, Starta F.I.X.A.R. som administratör'
$global:MockAdmin = $true
$global:Domain = $false
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'GPO_STALE')); Library = $lib; Answers = 'j' }
Assert ($r.Calls.Count -eq 0 -and (Get-Item1 $r 'FIX_GPO').result -eq 'skipped' -and (Get-Item1 $r 'FIX_GPO').error -match 'domän') 'domain_joined not met: skipped with the reason'
$global:Domain = $true
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'GPO_STALE')); Library = $lib; Answers = 'j' }
Assert (($r.Calls -contains 'gpupdate /force /wait:45') -and (Get-Item1 $r 'FIX_GPO').result -eq 'fixed') 'domain_joined met: gpupdate runs'
$global:Procs = @([pscustomobject]@{ Name = 'ms-teams' })
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'TEAMS_CACHE_LARGE_CLASSIC')); Library = $lib; Answers = 'j' }
Assert ($r.Ran.Count -eq 0 -and (Get-Item1 $r 'FIX_NOADMIN').result -eq 'skipped' -and $r.Text -match 'Avsluta Teams först') 'teams_closed not met: skipped and the person is asked to quit Teams (it is never killed)'
$global:Procs = @(); $global:MockAdmin = $false
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'TEAMS_CACHE_LARGE_CLASSIC')); Library = $lib; Answers = 'j' }
Assert ($r.Ran.Count -eq 1 -and (Get-Item1 $r 'FIX_NOADMIN').result -eq 'fixed') 'a fix without admin runs without admin'
$global:MockAdmin = $true

# ================================================================ 8. Teams cache: real deletion, and links are refused
Write-Host 'Teams cache' -ForegroundColor Cyan
$env:XDG_DATA_HOME = Join-Path $tmp 'la'; $env:XDG_CONFIG_HOME = Join-Path $tmp 'ad'
New-Item -ItemType Directory -Force -Path $env:XDG_DATA_HOME, $env:XDG_CONFIG_HOME | Out-Null   # GetFolderPath returns '' for a folder that does not exist
$env:LOCALAPPDATA = [Environment]::GetFolderPath('LocalApplicationData'); $env:APPDATA = [Environment]::GetFolderPath('ApplicationData')
$cache = Join-Path $env:LOCALAPPDATA 'Packages/MSTeams_8wekyb3d8bbwe/LocalCache'
function New-Cache { Remove-Item (Join-Path $tmp 'la/Packages') -Recurse -Force -ErrorAction SilentlyContinue; New-Item -ItemType Directory -Force -Path (Join-Path $cache 'sub') | Out-Null; 'x' | Set-Content (Join-Path $cache 'a.txt'); 'y' | Set-Content (Join-Path $cache 'sub/b.txt') }
$repTeams = Write-Report (New-Report -Ids 'TEAMS_CACHE_LARGE_NEW')
New-Cache
$r = Invoke-Fixar @{ Report = $repTeams; Library = $shippedLib; Answers = 'j' }
Assert ((Get-Item1 $r 'FIX_CLEAR_TEAMS_CACHE_NEW').result -eq 'fixed' -and (Test-Path $cache) -and @(Get-ChildItem $cache -Force).Count -eq 0) 'shipped FIX_CLEAR_TEAMS_CACHE_NEW empties LocalCache and keeps the folder'
New-Cache
$r = Invoke-Fixar @{ Report = $repTeams; Library = $shippedLib; Answers = '' }
Assert ((Test-Path (Join-Path $cache 'a.txt')) -and (Get-Item1 $r 'FIX_CLEAR_TEAMS_CACHE_NEW').result -eq 'declined') 'answer no: the cache is untouched'
$victim = Join-Path $tmp 'victim'; New-Item -ItemType Directory -Force -Path $victim | Out-Null; 'keep' | Set-Content (Join-Path $victim 'important.txt')
New-Cache; New-Item -ItemType SymbolicLink -Path (Join-Path $cache 'sub/link') -Target $victim | Out-Null
$r = Invoke-Fixar @{ Report = $repTeams; Library = $shippedLib; Answers = 'j' }
Assert ((Get-Item1 $r 'FIX_CLEAR_TEAMS_CACHE_NEW').result -eq 'failed' -and (Get-Item1 $r 'FIX_CLEAR_TEAMS_CACHE_NEW').error -match 'junction' -and (Test-Path (Join-Path $victim 'important.txt')) -and (Test-Path (Join-Path $cache 'a.txt'))) 'a link inside the cache: nothing is deleted (failed, reason junction)'
Remove-Item (Join-Path $tmp 'la/Packages') -Recurse -Force
New-Item -ItemType Directory -Force -Path (Split-Path $cache -Parent) | Out-Null
New-Item -ItemType SymbolicLink -Path $cache -Target $victim | Out-Null
$r = Invoke-Fixar @{ Report = $repTeams; Library = $shippedLib; Answers = 'j' }
Assert ((Get-Item1 $r 'FIX_CLEAR_TEAMS_CACHE_NEW').result -eq 'failed' -and (Test-Path (Join-Path $victim 'important.txt'))) 'LocalCache itself a link: nothing is deleted'
Remove-Item (Join-Path $tmp 'la/Packages') -Recurse -Force
New-Cache
$env:LOCALAPPDATA = Join-Path $tmp 'elsewhere'
$r = Invoke-Fixar @{ Report = $repTeams; Library = $shippedLib; Answers = 'j' }
Assert ((Get-Item1 $r 'FIX_CLEAR_TEAMS_CACHE_NEW').result -eq 'failed' -and (Test-Path (Join-Path $cache 'a.txt'))) '%LOCALAPPDATA% pointing somewhere else: refused'
$env:LOCALAPPDATA = [Environment]::GetFolderPath('LocalApplicationData')
$ad = Join-Path $env:APPDATA 'Microsoft/Teams'; New-Item -ItemType Directory -Force -Path $ad | Out-Null; 'x' | Set-Content (Join-Path $ad 'c.txt')
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'TEAMS_CACHE_LARGE_CLASSIC')); Library = $shippedLib; Answers = 'j' }
Assert ((Get-Item1 $r 'FIX_CLEAR_TEAMS_CACHE_CLASSIC').result -eq 'fixed' -and (Test-Path $ad) -and @(Get-ChildItem $ad -Force).Count -eq 0) 'shipped FIX_CLEAR_TEAMS_CACHE_CLASSIC empties AppData\Roaming\Microsoft\Teams'
# console_user: run as another account (an IT admin's) than the one signed in -> the cache is not touched
New-Cache
$global:RunAs = 'CONTOSO\itadmin'
$r = Invoke-Fixar @{ Report = $repTeams; Library = $shippedLib; Answers = 'j' }
$it = Get-Item1 $r 'FIX_CLEAR_TEAMS_CACHE_NEW'
Assert ($it.result -eq 'skipped' -and $it.answer -eq $null -and $r.Ran.Count -eq 0 -and (Test-Path (Join-Path $cache 'a.txt'))) 'console_user: F.I.X.A.R. runs as another account than the signed-in user: skipped, not asked, cache untouched'
Assert ($it.error -eq "F.I.X.A.R. körs som CONTOSO\itadmin men AzureAD\Alex är inloggad $([char]0x2013) Teams-cachen tillhör AzureAD\Alex. Kör F.I.X.A.R. som AzureAD\Alex." -and $r.Text -match 'Teams-cachen tillhör AzureAD') "console_user: the reason names both accounts ($($it.error))"
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'TEAMS_CACHE_LARGE_NEW' -Lang 'en')); Library = $shippedLib; Answers = 'y' }
Assert ((Get-Item1 $r 'FIX_CLEAR_TEAMS_CACHE_NEW').error -like 'F.I.X.A.R. runs as CONTOSO\itadmin but AzureAD\Alex is signed in*the Teams cache belongs to AzureAD\Alex*') 'console_user: the reason in English'
$global:RunAs = 'azuread\ALEX'
$r = Invoke-Fixar @{ Report = $repTeams; Library = $shippedLib; Answers = 'j' }
Assert ((Get-Item1 $r 'FIX_CLEAR_TEAMS_CACHE_NEW').result -eq 'fixed' -and -not (Test-Path (Join-Path $cache 'a.txt'))) 'console_user: the names are compared without regard to case'
New-Cache
$global:RunAs = 'AzureAD\Alex'; $global:ConsoleUser = ''; $global:ExplorerOwner = 'AzureAD\Alex'
$r = Invoke-Fixar @{ Report = $repTeams; Library = $shippedLib; Answers = 'j' }
Assert ((Get-Item1 $r 'FIX_CLEAR_TEAMS_CACHE_NEW').result -eq 'fixed') 'console_user: no console UserName (Remote Desktop): the owner of explorer.exe is used'
New-Cache
$global:ExplorerOwner = ''
$r = Invoke-Fixar @{ Report = $repTeams; Library = $shippedLib; Answers = 'j' }
Assert ((Get-Item1 $r 'FIX_CLEAR_TEAMS_CACHE_NEW').result -eq 'skipped' -and (Test-Path (Join-Path $cache 'a.txt'))) 'console_user: nobody can be found signed in: skipped'
$global:RunAs = ''; $global:ConsoleUser = 'AzureAD\Alex'
$r = Invoke-Fixar @{ Report = $repTeams; Library = $shippedLib; Answers = 'j' }
Assert ((Get-Item1 $r 'FIX_CLEAR_TEAMS_CACHE_NEW').result -eq 'skipped' -and (Test-Path (Join-Path $cache 'a.txt'))) 'console_user: the own account cannot be read: skipped'
$global:RunAs = 'AzureAD\Alex'
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'SVC_STOPPED_SPOOLER')); Library = $shippedLib; Answers = 'j' }
Assert ((Get-Item1 $r 'FIX_RESTART_SPOOLER').result -eq 'fixed') 'a fix without console_user (the print spooler) does not care which account runs it'

# ================================================================ 9. every shipped low fix with its finding
Write-Host 'Shipped fixes end to end' -ForegroundColor Cyan
$cases = @(
  @{ Ids = @('SVC_STOPPED_SPOOLER'); Fix = 'FIX_RESTART_SPOOLER'; Want = @('Get-Service Spooler', 'Restart-Service Spooler -Force') },
  @{ Ids = @('SVC_STOPPED_DNSCACHE'); Fix = 'FIX_START_DNSCACHE'; Want = @('Start-Service Dnscache') },
  @{ Ids = @('SVC_STOPPED_AUDIOENDPOINTBUILDER'); Fix = 'FIX_START_AUDIO'; Want = @('Start-Service AudioEndpointBuilder,Audiosrv') },
  @{ Ids = @('CLOCK_OFF'); Fix = 'FIX_SYNC_TIME'; Want = @('Start-Service W32Time', 'w32tm /resync') },
  @{ Ids = @('GPO_STALE'); Fix = 'FIX_GPUPDATE'; Want = @('gpupdate /force /wait:45') },
  @{ Patterns = @('net-apipa'); Fix = 'FIX_RENEW_IP'; Want = @('ipconfig /all', 'ipconfig /release', 'ipconfig /renew') }
)
foreach ($c in $cases) {
  $r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids $c.Ids -Patterns $c.Patterns)); Library = $shippedLib; Answers = 'j' }
  $ok = (Get-Item1 $r $c.Fix).result -eq 'fixed'
  foreach ($w in $c.Want) { if ($r.Calls -notcontains $w) { $ok = $false } }
  Assert $ok "$($c.Fix) runs $($c.Want -join ' + ') (got: $($r.Calls -join ' | '))"
}
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'SVC_STOPPED_AUDIOSRV', 'SVC_STOPPED_AUDIOENDPOINTBUILDER')); Library = $shippedLib; Answers = 'j' }
Assert (@($r.Log.items).Count -eq 1 -and @((Get-Item1 $r 'FIX_START_AUDIO').matches).Count -eq 2) 'one fix matching two findings is asked about once, with both ids'
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'SVC_STOPPED_SPOOLER')); Library = $shippedLib; Answers = 'j' }
Assert ((Test-Path ($r.LogFile -replace '\.json$', '_FIX_RESTART_SPOOLER_before.txt'))) 'capture output is saved next to the log'
$global:FailCmd = 'Get-Service'
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'SVC_STOPPED_SPOOLER')); Library = $shippedLib; Answers = 'j' }
Assert ((Get-Item1 $r 'FIX_RESTART_SPOOLER').result -eq 'skipped' -and -not ($r.Calls | Where-Object { $_ -like 'Restart-Service*' })) 'capture fails: the fix is not run (skipped)'
$global:FailCmd = ''
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'SVC_STOPPED_SPOOLER' -Anonymized $true -Computer 'PC-7F3A')); Library = $shippedLib; Answers = 'j' }
Assert (-not (Test-Path ($r.LogFile -replace '\.json$', '_FIX_RESTART_SPOOLER_before.txt')) -and $r.Log.computer -eq 'PC-7F3A' -and $r.Verify[0].Anonymize -eq $true -and $r.Log.report_path -notmatch [regex]::Escape($tmp)) 'anonymized report: the code as computer, no capture file, no full path, verify anonymized too'
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'SVC_DISABLED_SPOOLER')); Library = $shippedLib; Answers = 'j' }
Assert ($r.Ran.Count -eq 0 -and (Get-Item1 $r 'FIX_REC_SERVICE_DISABLED').result -eq 'not_allowed' -and $r.Text -match 'Inget att fixa automatiskt' -and $r.Text -match 'Kontakta IT') 'a disabled service: Inget att fixa automatiskt + the advice (Kontakta IT)'

# ================================================================ 10. log shape
Write-Host 'Log' -ForegroundColor Cyan
$global:AfterIds = @()
$badLib = Write-Library @((New-Fix 'FIX_SPOOL' @('SVC_STOPPED_SPOOLER') 'Restart-Service -Name Spooler -Force'), (New-Fix 'FIX_EVIL' @('CLOCK_OFF') 'Start-Process calc'))
$r = Invoke-Fixar @{ Report = $repSpool; Library = $badLib; Answers = 'j' }
$top = @($r.Log.PSObject.Properties | ForEach-Object { $_.Name })
$wantTop = @('tool', 'version', 'computer', 'started', 'finished', 'mode', 'language', 'admin', 'report_path', 'report_version', 'anonymized', 'library', 'invalid_entries', 'items', 'exit_code')
Assert (($top -join ',') -eq ($wantTop -join ',')) "log top-level fields: $($top -join ', ')"
$itemKeys = @($r.Log.items[0].PSObject.Properties | ForEach-Object { $_.Name })
Assert (($itemKeys -join ',') -eq 'fix_id,matches,answer,result,error,started,seconds,verified,nonce,undo') "log item fields: $($itemKeys -join ', ')"
Assert ($r.Log.tool -eq 'F.I.X.A.R.' -and $r.Log.version -eq $script:FixarVersion -and $r.Log.computer -eq 'TESTPC' -and $r.Log.mode -eq 'console' -and $r.Log.exit_code -eq 0 -and $r.Log.report_path -eq (Resolve-Path $repSpool).ProviderPath) 'log: tool F.I.X.A.R., version, computer, mode, exit code, report path'
Assert ($r.Log.library.version -eq 'test-1' -and $r.Log.library.sha256 -eq (Get-FileHash $badLib -Algorithm SHA256).Hash.ToLower()) 'log: library version and SHA256'
Assert (@($r.Log.invalid_entries).Count -eq 1 -and $r.Log.invalid_entries[0].id -eq 'FIX_EVIL' -and $r.Text -match 'Ogiltig post') 'log and screen: the invalid entry (ogiltig post) is listed'
Assert ($r.Log.items[0].matches -is [array] -and $r.Log.items[0].seconds -is [double] -or $r.Log.items[0].seconds -is [long] -or $r.Log.items[0].seconds -is [decimal]) 'log: matches is a list, seconds a number'
Assert ($r.Text -match [regex]::Escape($r.Log.library.sha256)) 'the library SHA256 is shown on screen'
Assert ((Test-Path ($r.LogFile -replace '\.json$', '.txt')) -and (Get-Content ($r.LogFile -replace '\.json$', '.txt') -Raw) -match 'FIX_SPOOL') 'a short text summary is written next to the log'

# ================================================================ 11. bad input = exit 3
Write-Host 'Bad input' -ForegroundColor Cyan
$r = Invoke-Fixar @{ Report = (Join-Path $tmp 'nope/results.json'); Library = $lib; Answers = '' }
Assert ($r.Code -eq 3) 'missing report: exit 3'
$np = Join-Path $tmp 'notdubar.json'; '{"tool":"OTHER"}' | Set-Content $np
Assert ((Invoke-Fixar @{ Report = $np; Library = $lib; Answers = '' }).Code -eq 3) 'not a D.U.B.A.R. report: exit 3'
Assert ((Invoke-Fixar @{ Report = $repSpool; Library = (Join-Path $tmp 'nolib.json'); Answers = '' }).Code -eq 3) 'missing library: exit 3'
Assert ((Invoke-Fixar @{ Report = $repSpool; Library = $p2; Answers = '' }).Code -eq 3) 'broken library: exit 3'
$r = Invoke-Fixar @{ Report = (Write-Report (New-Report -Ids 'SVC_STOPPED_SPOOLER' -Computer 'OTHERPC')); Library = $lib; Answers = 'j' }
Assert ($r.Code -eq 3 -and $r.Calls.Count -eq 0) 'a report from another computer: exit 3, nothing runs'
# report folder instead of results.json, and the default report
$r = Invoke-Fixar @{ Report = (Split-Path $repSpool -Parent); Library = $lib; Answers = '' }
Assert ($r.Code -eq 0 -and @($r.Log.items).Count -eq 1) '-Report can be the report folder'
$stick = Join-Path $tmp 'stick1'; $script:FixarToolRoot = $stick
foreach ($d in 'TESTPC_2026-12-01_0900', 'TESTPC_2026-12-03_1000', '_fixar', '_history') { New-Item -ItemType Directory -Force -Path (Join-Path $stick "reports/$d") | Out-Null }
(New-Report -Ids 'CLOCK_OFF') | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $stick 'reports/TESTPC_2026-12-01_0900/results.json')
Start-Sleep -Milliseconds 50
(New-Report -Ids 'SVC_STOPPED_SPOOLER') | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $stick 'reports/TESTPC_2026-12-03_1000/results.json')
Start-Sleep -Milliseconds 50
'{"tool":"x"}' | Set-Content (Join-Path $stick 'reports/_fixar/results.json')
Assert ((Find-FixarNewestReport) -eq (Join-Path $stick 'reports/TESTPC_2026-12-03_1000/results.json')) 'default report: the newest D.U.B.A.R. report, folders starting with _ ignored'
$r = Invoke-Fixar @{ Library = $lib; Answers = ''; LogDir = '' }
Assert ($r.Code -eq 0 -and (Test-Path (Join-Path $stick 'reports/_fixar/fixar_TESTPC_*.json'))) 'default log folder: reports\_fixar on the stick'
$script:FixarToolRoot = Join-Path $tmp 'nostick'

# ================================================================ 12. real job runner (timeout) and real verify
Write-Host 'Real job runner and verify' -ForegroundColor Cyan
$sw = [Diagnostics.Stopwatch]::StartNew()
$x = & $realJob 'Start-Sleep 5' 1
Assert (-not $x.Ok -and $sw.Elapsed.TotalSeconds -lt 4.5) "a command that runs past the timeout is stopped and failed ($([math]::Round($sw.Elapsed.TotalSeconds,1)) s: $($x.Error))"
$x = & $realJob 'Start-Sleep 0' 30
Assert ($x.Ok) "a command that finishes in time is ok in a real job$(if (-not $x.Ok) { ': ' + $x.Error })"
$x = & $realJob 'Restart-Service -Name NoSuchServiceAnywhere' 30
Assert (-not $x.Ok -and $x.Error) 'an error inside the job is reported as failed'

$stick = Join-Path $tmp 'stick2'; $script:FixarToolRoot = $stick
New-Item -ItemType Directory -Force -Path (Join-Path $stick 'windows'), (Join-Path $stick 'reports/TESTPC_orig') | Out-Null
'{"orig":true}' | Set-Content (Join-Path $stick 'reports/TESTPC_orig/results.json')
$argsFile = Join-Path $tmp 'fake-dubar-args.txt'
@'
param([string]$Symptom = '', [string]$Lang = '', [switch]$NoOpen, [switch]$Anonymize, [switch]$DirectCable)
"$Symptom|$Lang|$NoOpen|$Anonymize|$DirectCable|$PSScriptRoot" | Set-Content $env:FAKE_DUBAR_ARGS
$d = Join-Path (Split-Path -Parent $PSScriptRoot) 'reports/TESTPC_2026-12-03_1201'
New-Item -ItemType Directory -Force -Path $d | Out-Null
$f = @($env:FAKE_DUBAR_IDS -split ',' | Where-Object { $_ } | ForEach-Object { @{ status = 'Error'; area = 'a'; title = 't'; id = $_ } })
@{ tool = 'DUBAR'; version = '1.7.0'; language = $Lang; computer = 'TESTPC'; findings = $f; ladders = @() } | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $d 'results.json')
exit [int]$env:FAKE_DUBAR_EXIT
'@ | Set-Content (Join-Path $stick 'windows/Dubar.ps1')
$env:FAKE_DUBAR_ARGS = $argsFile; $env:FAKE_DUBAR_IDS = 'SVC_STOPPED_SPOOLER'; $env:FAKE_DUBAR_EXIT = '1'
$before = @(Get-ChildItem ([IO.Path]::GetTempPath()) -Filter 'fixar-verify-*' -ErrorAction SilentlyContinue).Count
$v = & $realVerify 'printer' 'sv' $true $true
$a = (Get-Content $argsFile -Raw).Trim() -split '\|'
Assert ($v.Ok -and (Get-FixarReportKeys $v.Json) -contains 'SVC_STOPPED_SPOOLER') 'real verify: runs Dubar.ps1 and reads the new results.json'
Assert ($a[0] -eq 'printer' -and $a[1] -eq 'sv' -and $a[2] -eq 'True' -and $a[3] -eq 'True' -and $a[4] -eq 'True') "real verify: passes -Symptom, -Lang, -NoOpen, -Anonymize, -DirectCable ($($a[0..4] -join ' '))"
Assert ($a[5] -notlike "$stick*" -and @(Get-ChildItem (Join-Path $stick 'reports')).Count -eq 1 -and (Get-Content (Join-Path $stick 'reports/TESTPC_orig/results.json') -Raw) -match 'orig') 'real verify: runs a copy in a temp folder; the reports on the stick are untouched'
Assert (@(Get-ChildItem ([IO.Path]::GetTempPath()) -Filter 'fixar-verify-*' -ErrorAction SilentlyContinue).Count -eq $before) 'real verify: the temp folder is removed afterwards'
$env:FAKE_DUBAR_EXIT = '3'
Assert (-not (& $realVerify 'printer' 'en' $false $false).Ok) 'real verify: D.U.B.A.R. exit code 3 means it could not check'
$script:FixarToolRoot = Join-Path $tmp 'nostick'
Assert (-not (& $realVerify 'printer' 'en' $false $false).Ok) 'real verify: no Dubar.ps1 means it could not check'

# ================================================================ 13. D.A.G.A.G. mode (mocked HTTP)
Write-Host 'D.A.G.A.G. mode' -ForegroundColor Cyan
$script:FixarPollMs = 10; $script:FixarAnswerTimeoutSec = 600
$pin = @{ PinUrl = 'http://169.254.10.1:8080/'; Token = 'tok-ABCDEFGH-1234' }
$global:PinAnswers.Clear(); $global:PinAnswers.Enqueue([pscustomobject]@{ answer = 'pending' }); $global:PinAnswers.Enqueue({ param($u) [pscustomobject]@{ answer = 'yes'; nonce = ([regex]::Match($u, 'nonce=([0-9a-f]+)').Groups[1].Value) } })
$r = Invoke-Fixar ($pin + @{ Report = $repSpool; Library = $lib })
$prop = @($r.Http | Where-Object { $_.Uri -like '*/pc/fixar/propose' })
$gets = @($r.Http | Where-Object { $_.Method -eq 'GET' })
$logs = @($r.Http | Where-Object { $_.Uri -like '*/pc/fixar/log' })
$it = Get-Item1 $r 'FIX_SPOOL'
Assert ($r.Code -eq 0 -and $it.result -eq 'fixed' -and $it.answer -eq 'yes' -and ($r.Calls -contains 'Restart-Service Spooler -Force')) 'Pin answers pending, then yes: the fix runs'
Assert ($prop.Count -eq 1 -and $prop[0].Method -eq 'POST' -and $prop[0].Uri -eq 'http://169.254.10.1:8080/pc/fixar/propose') 'POST {PinUrl}/pc/fixar/propose'
$pk = @($prop[0].Body.PSObject.Properties | ForEach-Object { $_.Name })
Assert (($pk -join ',') -eq 'nonce,fix_id,title,explain,warn,risk,admin,command') "proposal body fields: $($pk -join ', ')"
$b = $prop[0].Body
Assert ($b.nonce -cmatch '^[0-9a-f]{32}$' -and $b.fix_id -eq 'FIX_SPOOL' -and $b.title -eq 'Titel FIX_SPOOL' -and $b.risk -eq 'low' -and $b.admin -eq $true -and $b.command -eq 'Restart-Service -Name Spooler -Force') 'proposal: 128-bit hex nonce, fix id, texts in the report language, exact command'
Assert ($prop[0].Headers['X-Dagag-Token'] -eq 'tok-ABCDEFGH-1234' -and $prop[0].ContentType -like 'application/json*' -and $prop[0].TimeoutSec -gt 0 -and $prop[0].NoProxy) 'X-Dagag-Token header, JSON body, a timeout, no proxy'
Assert ($gets.Count -eq 2 -and $gets[0].Uri -eq "http://169.254.10.1:8080/pc/fixar/answer?nonce=$($b.nonce)" -and $gets[0].Headers['X-Dagag-Token'] -eq 'tok-ABCDEFGH-1234') 'GET {PinUrl}/pc/fixar/answer?nonce=<hex> with the token in the X-Dagag-Token header, until an answer'
Assert (@($r.Http | Where-Object { $_.Uri -match 'tok-ABCDEFGH' -or $_.Uri -match 'token' }).Count -eq 0 -and @($r.Http | Where-Object { $_.Headers['X-Dagag-Token'] -ne 'tok-ABCDEFGH-1234' }).Count -eq 0) 'the token is never in a URL, and every request carries the X-Dagag-Token header'
Assert ($it.nonce -eq $b.nonce -and $r.Log.mode -eq 'dagag') 'the nonce is in the log item; mode dagag'
$res = @($logs | Where-Object { $_.Body.type -eq 'result' }); $fin = @($logs | Where-Object { $_.Body.type -eq 'final' })
Assert ($res.Count -eq 1 -and (($res[0].Body.PSObject.Properties.Name) -join ',') -eq 'type,nonce,fix_id,result,error' -and $res[0].Body.nonce -eq $b.nonce -and $res[0].Body.result -eq 'fixed') 'POST /pc/fixar/log {type:result, nonce, fix_id, result, error}'
Assert ($fin.Count -eq 1 -and $fin[0].Body.log.tool -eq 'F.I.X.A.R.' -and @($fin[0].Body.log.items).Count -eq 1) 'POST /pc/fixar/log {type:final, log} at the end'
Assert ($r.Verify[0].DirectCable -eq $true) 'verify in D.A.G.A.G. mode runs D.U.B.A.R. with -DirectCable'

foreach ($ans in @('Yes', 'yes ', 'YES', 'ja', 'j', 'true', 'ok', 'no')) {
  $global:PinAnswers.Clear(); $global:PinAnswers.Enqueue([pscustomobject]@{ answer = $ans })
  $r = Invoke-Fixar ($pin + @{ Report = $repSpool; Library = $lib })
  Assert ($r.Calls.Count -eq 0 -and (Get-Item1 $r 'FIX_SPOOL').result -eq 'declined') "Pin answer '$ans' is not exactly yes: nothing runs"
}
$global:PinAnswers.Clear(); $global:PinAnswers.Enqueue([pscustomobject]@{ answer = $true })
$r = Invoke-Fixar ($pin + @{ Report = $repSpool; Library = $lib })
Assert ($r.Calls.Count -eq 0) 'Pin answer true (boolean) is not "yes": nothing runs'
$global:PinAnswers.Clear(); $global:PinAnswers.Enqueue([pscustomobject]@{ answer = 'yes'; nonce = '00000000000000000000000000000000' })
$r = Invoke-Fixar ($pin + @{ Report = $repSpool; Library = $lib })
Assert ($r.Calls.Count -eq 0 -and (Get-Item1 $r 'FIX_SPOOL').answer -eq 'no') 'yes for another nonce: nothing runs'
$global:PinAnswers.Clear(); $global:PinAnswers.Enqueue([pscustomobject]@{ status = 'yes' })
$r = Invoke-Fixar ($pin + @{ Report = $repSpool; Library = $lib })
Assert ($r.Calls.Count -eq 0) 'a reply without an answer field: nothing runs'
$global:PinAnswers.Clear(); $global:PinAnswers.Enqueue('yes')
$r = Invoke-Fixar ($pin + @{ Report = $repSpool; Library = $lib })
Assert (($r.Calls -contains 'Restart-Service Spooler -Force')) 'a plain text reply "yes" counts as yes'
$global:PinAnswers.Clear(); $global:PinAnswers.Enqueue({ param($u) [pscustomobject]@{ answer = 'yes'; nonce = ([regex]::Match($u, 'nonce=([0-9a-f]+)').Groups[1].Value); command = 'Stop-Computer -Force'; fix_id = 'FIX_OTHER' } })
$r = Invoke-Fixar ($pin + @{ Report = $repSpool; Library = $lib })
Assert ($r.Ran.Count -eq 1 -and $r.Ran[0] -eq 'Restart-Service -Name Spooler -Force') 'rule 3: a command (or other fix id) in Pin''s reply is ignored; only the proposed library command runs'
$global:PinAnswers.Clear()
$script:FixarAnswerTimeoutSec = 1
$r = Invoke-Fixar ($pin + @{ Report = $repSpool; Library = $lib })
Assert ($r.Calls.Count -eq 0 -and (Get-Item1 $r 'FIX_SPOOL').answer -eq 'timeout' -and (Get-Item1 $r 'FIX_SPOOL').result -eq 'declined') 'no answer before the timeout = no'
$script:FixarAnswerTimeoutSec = 600
$global:PinFailPropose = $true
$r = Invoke-Fixar ($pin + @{ Report = $repSpool; Library = $lib })
Assert ($r.Calls.Count -eq 0 -and (Get-Item1 $r 'FIX_SPOOL').answer -eq 'no' -and @($r.Http | Where-Object { $_.Method -eq 'GET' }).Count -eq 0) 'Pin cannot be reached: no, nothing runs'
$global:PinFailPropose = $false
$global:PinAnswers.Clear()
$global:PinAnswers.Enqueue({ param($u) [pscustomobject]@{ answer = 'yes'; nonce = ([regex]::Match($u, 'nonce=([0-9a-f]+)').Groups[1].Value) } })
$global:PinAnswers.Enqueue({ param($u) [pscustomobject]@{ answer = 'yes'; nonce = ([regex]::Match($u, 'nonce=([0-9a-f]+)').Groups[1].Value) } })
$r = Invoke-Fixar ($pin + @{ Report = (Write-Report (New-Report -Ids 'SVC_STOPPED_SPOOLER', 'GPO_STALE')); Library = $lib })
$nonces = @($r.Http | Where-Object { $_.Uri -like '*/propose' } | ForEach-Object { $_.Body.nonce })
Assert ($nonces.Count -eq 2 -and $nonces[0] -ne $nonces[1]) 'every proposal gets its own nonce'
$global:PinAnswers.Clear(); $global:PinAnswers.Enqueue([pscustomobject]@{ answer = 'yes' })
$r = Invoke-Fixar ($pin + @{ Report = (Write-Report (New-Report -Patterns 'net-apipa')); Library = $shippedLib })
Assert ($r.Calls.Count -eq 0 -and @($r.Http | Where-Object { $_.Uri -like '*/propose' }).Count -eq 0 -and (Get-Item1 $r 'FIX_RENEW_IP').result -eq 'skipped') 'D.A.G.A.G. mode: renewing the IP (would cut the cable to Pin) is not proposed'
$global:PinAnswers.Clear()
$global:AfterIds = @('CLOCK_OFF')
$global:PinAnswers.Enqueue({ param($u) [pscustomobject]@{ answer = 'yes'; nonce = ([regex]::Match($u, 'nonce=([0-9a-f]+)').Groups[1].Value) } })
$global:PinAnswers.Enqueue({ param($u) [pscustomobject]@{ answer = 'yes'; nonce = ([regex]::Match($u, 'nonce=([0-9a-f]+)').Groups[1].Value) } })
$r = Invoke-Fixar ($pin + @{ Report = $repClock; Library = $lib })
$props = @($r.Http | Where-Object { $_.Uri -like '*/propose' })
Assert ($props.Count -eq 2 -and $props[1].Body.command -eq 'Start-Service -Name W32Time' -and $props[1].Body.title -like 'Ångra:*' -and $props[1].Body.nonce -ne $props[0].Body.nonce -and (Get-Item1 $r 'FIX_UNDO').undo.result -eq 'done') 'undo in D.A.G.A.G. mode is a new proposal (Ångra:, the undo command, a new nonce)'
$global:AfterIds = @()
Assert ((Invoke-Fixar ($pin + @{ Report = $repSpool; Library = $lib; Answers = 'j' })).Code -eq 3) '-Answers together with -PinUrl: exit 3'
foreach ($u in 'http://169.254.1.1:8080/pc/x', 'ftp://169.254.1.1', 'http://user:pw@169.254.1.1', 'http://169.254.1.1/?a=1', 'not a url') {
  Assert ((Invoke-Fixar @{ PinUrl = $u; Token = 'tok-ABCDEFGH-1234'; Report = $repSpool; Library = $lib }).Code -eq 3) "bad -PinUrl '$u': exit 3"
}
Assert ((Invoke-Fixar @{ PinUrl = 'http://169.254.1.1:8080'; Report = $repSpool; Library = $lib }).Code -eq 3) '-PinUrl without -Token: exit 3'
Assert ((Invoke-Fixar @{ PinUrl = 'http://169.254.1.1:8080'; Token = "a b`r`nX-Evil: 1"; Report = $repSpool; Library = $lib }).Code -eq 3) 'a token with spaces or line breaks: exit 3'

# ================================================================ 14. -Check, status events, never closing silently
Write-Host '-Check' -ForegroundColor Cyan
# Runs Start-Fixar -Check and captures what it writes to stdout ([Console]::Out)
function Invoke-FixarCheck([hashtable]$P) {
  $global:Calls.Clear(); $global:Ran.Clear(); $global:VerifyCalls.Clear(); $global:Http.Clear()
  $script:n++
  if (-not $P.ContainsKey('LogDir')) { $P.LogDir = Join-Path $tmp "logs$($script:n)" }
  $before = $script:FixarPauseCount
  $sw = New-Object IO.StringWriter; $old = [Console]::Out
  [Console]::SetOut($sw)
  try { $out = @(Start-Fixar @P -Check 6>&1) } finally { [Console]::SetOut($old) }
  $code = @($out | Where-Object { $_ -is [int] } | Select-Object -Last 1)
  $info = @($out | Where-Object { $_ -is [System.Management.Automation.InformationRecord] })
  $lines = @("$sw" -split "`r?`n" | Where-Object { $_ })
  return [pscustomobject]@{ Code = $(if ($code.Count) { $code[0] } else { $null }); Lines = $lines; Info = $info; Http = @($global:Http); Calls = @($global:Calls); Ran = @($global:Ran)
                            Verify = @($global:VerifyCalls); LogDir = $P.LogDir; Paused = $script:FixarPauseCount - $before }
}
$c = Invoke-FixarCheck @{ Report = $repSpool; Library = $lib }
Assert ($c.Code -eq 11 -and $c.Lines.Count -eq 1 -and $c.Lines[0] -ceq '{"fixable":1,"needs_admin":true,"advice":0,"invalid":0}') "-Check with a fixable finding: exit 11 and exactly one JSON line ($($c.Lines -join ' | '))"
Assert ($c.Calls.Count -eq 0 -and $c.Ran.Count -eq 0 -and $c.Verify.Count -eq 0 -and $c.Info.Count -eq 0 -and -not (Test-Path (Join-Path $c.LogDir 'fixar_*.json'))) '-Check runs nothing, asks nothing, prints nothing else and writes no fix log'
$global:MockAdmin = $false
$c = Invoke-FixarCheck @{ Report = (Write-Report (New-Report -Ids 'TEAMS_CACHE_LARGE_CLASSIC')); Library = $lib }
Assert ($c.Code -eq 11 -and $c.Lines[0] -ceq '{"fixable":1,"needs_admin":false,"advice":0,"invalid":0}') "-Check without admin works; needs_admin false for a fix without admin ($($c.Lines[0]))"
$global:MockAdmin = $true
$c = Invoke-FixarCheck @{ Report = (Write-Report (New-Report)); Library = $lib }
Assert ($c.Code -eq 10 -and $c.Lines[0] -ceq '{"fixable":0,"needs_admin":false,"advice":0,"invalid":0}') "-Check with nothing to fix: exit 10 ($($c.Lines[0]))"
$c = Invoke-FixarCheck @{ Report = (Write-Report (New-Report -Ids 'SVC_STOPPED_WINMGMT', 'SVC_STOPPED_DNSCACHE')); Library = $lib }
Assert ($c.Code -eq 10 -and $c.Lines[0] -ceq '{"fixable":0,"needs_admin":false,"advice":2,"invalid":0}') "-Check: advice-only entries are not fixable, they count as advice ($($c.Lines[0]))"
$c = Invoke-FixarCheck @{ Report = $repSpool; Library = $badLib }
Assert ($c.Code -eq 11 -and $c.Lines[0] -ceq '{"fixable":1,"needs_admin":true,"advice":0,"invalid":1}') "-Check counts invalid library entries ($($c.Lines[0]))"
$c = Invoke-FixarCheck @{ Report = (Join-Path $tmp 'nope/results.json'); Library = $lib }
Assert ($c.Code -eq 3 -and $c.Lines.Count -eq 0 -and $c.Info.Count -eq 0) '-Check with bad input: exit 3 and nothing on stdout'
$repApipa = Write-Report (New-Report -Patterns 'net-apipa')
$c = Invoke-FixarCheck @{ Report = $repApipa; Library = $shippedLib }
Assert ($c.Code -eq 11 -and $c.Lines[0] -ceq '{"fixable":1,"needs_admin":true,"advice":0,"invalid":0}') '-Check in console mode: renewing the IP counts'
$c = Invoke-FixarCheck ($pin + @{ Report = $repApipa; Library = $shippedLib })
Assert ($c.Code -eq 10 -and $c.Lines[0] -ceq '{"fixable":0,"needs_admin":false,"advice":0,"invalid":0}') "-Check in D.A.G.A.G. mode: renewing the IP is not counted (exit 10, $($c.Lines[0]))"
Assert ($c.Http.Count -eq 1 -and $c.Http[0].Uri -eq 'http://169.254.10.1:8080/pc/fixar/log' -and (($c.Http[0].Body.PSObject.Properties.Name) -join ',') -eq 'type,stage,text' -and $c.Http[0].Body.type -eq 'status' -and $c.Http[0].Body.stage -eq 'nothing_to_fix' -and $c.Http[0].Body.text -eq 'Inget att fixa automatiskt.' -and $c.Paused -eq 0 -and $c.Info.Count -eq 0) '-Check in D.A.G.A.G. mode: one status POST {type:status, stage:nothing_to_fix, text}, no pause, nothing printed'
$c = Invoke-FixarCheck ($pin + @{ Report = (Write-Report (New-Report -Ids 'SVC_STOPPED_SPOOLER', 'GPO_STALE', 'CLOCK_OFF')); Library = $shippedLib })
Assert ($c.Code -eq 11 -and $c.Http.Count -eq 1 -and $c.Http[0].Body.stage -eq 'proposals' -and $c.Http[0].Body.text -eq '3 fixar kan göras.' -and @($c.Http | Where-Object { $_.Uri -like '*propose*' }).Count -eq 0) "-Check in D.A.G.A.G. mode with fixes: status proposals '3 fixar kan göras.', nothing proposed"
$global:PinFailLog = $true
$c = Invoke-FixarCheck ($pin + @{ Report = $repSpool; Library = $lib })
Assert ($c.Code -eq 11 -and $c.Lines.Count -eq 1) '-Check: a status POST that fails does not stop it'
$global:PinFailLog = $false

Write-Host 'Status events' -ForegroundColor Cyan
function Get-Statuses($R) { return @($R.Http | Where-Object { $_.Uri -like '*/pc/fixar/log' -and $_.Body.type -eq 'status' } | ForEach-Object { $_.Body }) }
$global:AfterIds = @()
$global:PinAnswers.Clear(); $global:PinAnswers.Enqueue([pscustomobject]@{ answer = 'pending' }); $global:PinAnswers.Enqueue('yes')
$p0 = $script:FixarPauseCount
$r = Invoke-Fixar ($pin + @{ Report = $repSpool; Library = $lib })
$st = Get-Statuses $r
Assert ((($st | ForEach-Object { $_.stage }) -join ',') -eq 'starting,checking,proposals,waiting_answer,running,verifying,done') "status order for one fix: $(($st | ForEach-Object { $_.stage }) -join ', ')"
Assert ($st[2].text -eq '1 fix kan göras.' -and $st[3].text -eq 'Väntar på ditt svar i D.A.G.A.G.: Titel FIX_SPOOL' -and $st[4].text -eq 'Kör fixen: Titel FIX_SPOOL' -and $st[5].text -eq "Kontrollerar med D.U.B.A.R. att det hjälpte$([char]0x2026)" -and $st[6].text -eq 'Klart. Fixat: 1. Fungerade inte: 0. Kördes inte: 0.') "status texts in the report language ($(($st | ForEach-Object { $_.text }) -join ' / '))"
Assert (@($st | Where-Object { (($_.PSObject.Properties.Name) -join ',') -ne 'type,stage,text' -or $_.text.Length -gt 200 }).Count -eq 0) 'every status body is exactly {type, stage, text} with text up to 200 characters'
$order = @($r.Http | ForEach-Object { if ($_.Body.type -eq 'status') { "s:$($_.Body.stage)" } elseif ($_.Uri -like '*propose') { 'propose' } elseif ($_.Method -eq 'GET') { 'get' } else { "l:$($_.Body.type)" } }) -join ','
Assert ($order -eq 's:starting,s:checking,s:proposals,propose,s:waiting_answer,get,get,s:running,s:verifying,l:result,l:final,s:done') "status events interleave with proposal, polls and logs: $order"
Assert ($r.Text -match '>>  Kör fixen: Titel FIX_SPOOL' -and $r.Text -match '>>  Klart\.' -and $script:FixarPauseCount -eq $p0 + 1) 'D.A.G.A.G. mode prints every stage big on the screen and pauses once at the end'
$global:PinAnswers.Clear()
$r = Invoke-Fixar ($pin + @{ Report = (Write-Report (New-Report)); Library = $lib })
Assert ((((Get-Statuses $r) | ForEach-Object { $_.stage }) -join ',') -eq 'starting,checking,nothing_to_fix,done' -and $r.Code -eq 0) 'nothing to fix: starting, checking, nothing_to_fix, done'
$r = Invoke-Fixar @{ Report = $repSpool; Library = $lib; Answers = '' }
Assert ($r.Http.Count -eq 0 -and $r.Text -notmatch '>>') 'console mode sends no status events and prints no stage banners'
$global:PinFailLog = $true
$global:PinAnswers.Clear(); $global:PinAnswers.Enqueue('yes')
$r = Invoke-Fixar ($pin + @{ Report = $repSpool; Library = $lib })
Assert ($r.Code -eq 0 -and (Get-Item1 $r 'FIX_SPOOL').result -eq 'fixed') 'status (and log) POSTs that fail never stop the tool'
$global:PinFailLog = $false

Write-Host 'Errors and pause' -ForegroundColor Cyan
$p0 = $script:FixarPauseCount
# no report yet, so the language is -Lang (or the Windows display language)
$r = Invoke-Fixar ($pin + @{ Report = (Join-Path $tmp 'nope/results.json'); Library = $lib; Lang = 'sv' })
$st = Get-Statuses $r
Assert ($r.Code -eq 3 -and ((($st | ForEach-Object { $_.stage }) -join ',') -eq 'starting,checking,error') -and $st[2].text -eq 'Fel: Hittade ingen rapport från D.U.B.A.R. Kör D.U.B.A.R. först, eller ange rapporten med -Report.') "exit 3 after the token is known: stage error with the reason ($($st[-1].text))"
Assert ($r.Text -match 'F.I.X.A.R. kunde inte fortsätta' -and $script:FixarPauseCount -eq $p0 + 1) 'exit 3 in D.A.G.A.G. mode: a summary on screen and the pause'
$r = Invoke-Fixar ($pin + @{ Report = (Write-Report (New-Report -Ids 'SVC_STOPPED_SPOOLER' -Computer 'OTHERPC')); Library = $lib })
Assert ($r.Code -eq 3 -and (Get-Statuses $r)[-1].stage -eq 'error' -and (Get-Statuses $r)[-1].text -match 'annan dator') 'a report from another computer in D.A.G.A.G. mode: stage error'
$p0 = $script:FixarPauseCount
$r = Invoke-Fixar @{ PinUrl = 'http://169.254.1.1:8080/x'; Token = 'tok-ABCDEFGH-1234'; Report = $repSpool; Library = $lib }
Assert ($r.Code -eq 3 -and $r.Http.Count -eq 0 -and $script:FixarPauseCount -eq $p0 + 1) 'a bad -PinUrl: exit 3, nothing sent (no valid Pin), but the window still pauses'
$savedKeys = ${function:Get-FixarReportKeys}
function Get-FixarReportKeys { throw ('boom ' + ('x' * 300)) }
$ld = Join-Path $tmp 'logs-crash'
$r = Invoke-Fixar ($pin + @{ Report = $repSpool; Library = $lib; LogDir = $ld })
${function:Get-FixarReportKeys} = $savedKeys
$st = Get-Statuses $r
Assert ($r.Code -eq 1 -and $st[-1].stage -eq 'error' -and $st[-1].text -like 'Fel: boom xxx*' -and $st[-1].text.Length -eq 200) 'an unexpected error: exit 1, stage error with the message (cut to 200 characters)'
Assert ($r.Text -match 'F.I.X.A.R. stoppade på grund av ett fel: boom' -and $r.Text -match 'Inget mer kördes') 'an unexpected error is shown on screen'
$sl = Get-Content (Join-Path $ld 'fixar-startup.log') -Raw
Assert ($sl -match 'ERROR: boom' -and $sl -match 'exit code 1') 'fixar-startup.log has the error and the exit code'
$ld = Join-Path $tmp 'logs-startup'
$global:PinAnswers.Clear(); $global:PinAnswers.Enqueue('yes')
$r = Invoke-Fixar ($pin + @{ Report = $repSpool; Library = $lib; LogDir = $ld })
$sl = Get-Content (Join-Path $ld 'fixar-startup.log') -Raw
Assert ($sl -match 'F\.I\.X\.A\.R\. 1\.\d+\.\d+ starting' -and $sl -match "-PinUrl 'http://169.254.10.1:8080/'" -and $sl -match '-Token \*\*\*' -and $sl -notmatch 'tok-ABCDEFGH' -and $sl -match 'status starting' -and $sl -match 'status done' -and $sl -match 'exit code 0') 'fixar-startup.log in -LogDir: parameters (token redacted), every stage, exit code'
$env:TMPDIR = Join-Path $tmp 'tmpdir'; New-Item -ItemType Directory -Force -Path $env:TMPDIR | Out-Null
Initialize-FixarStartupLog '' @{ Token = 'secret-token-1' }
Assert ($script:FixarStartupLog -eq (Join-Path ([IO.Path]::GetTempPath()) 'fixar-startup.log') -and $script:FixarStartupLog -like "$env:TMPDIR*" -and (Get-Content $script:FixarStartupLog -Raw) -notmatch 'secret-token') 'without -LogDir, fixar-startup.log goes to %TEMP%'
Remove-Item Env:TMPDIR
$script:FixarStartupLog = ''
$p0 = $script:FixarPauseCount
$null = Invoke-Fixar @{ Report = $repSpool; Library = $lib; Answers = '' }
Assert ($script:FixarPauseCount -eq $p0) 'console mode does not pause (the start files keep the window open)'
$sw = [Diagnostics.Stopwatch]::StartNew()
$t = @(Wait-FixarClose 6>&1)
Assert ($sw.Elapsed.TotalSeconds -lt 1 -and -not ($t | Where-Object { "$_" -match 'Tryck Enter' })) 'FIXAR_NO_PAUSE=1: the pause is skipped'
Remove-Item Env:FIXAR_NO_PAUSE
$script:FixarPauseSec = 1; $script:Sv = $true
$sw = [Diagnostics.Stopwatch]::StartNew()
$t = @(Wait-FixarClose 6>&1)
Assert ($sw.Elapsed.TotalSeconds -lt 3 -and ($t | Where-Object { "$_" -match 'Tryck Enter för att stänga' })) "without FIXAR_NO_PAUSE: 'Tryck Enter för att stänga' and it closes by itself after the limit ($([math]::Round($sw.Elapsed.TotalSeconds,1)) s)"
$env:FIXAR_NO_PAUSE = '1'; $script:FixarPauseSec = 300

# ================================================================ CI step
$ci = Get-Content (Join-Path $root '.github/workflows/ci.yml') -Raw
Assert ($ci -match [regex]::Escape('./tests/fixar-test.ps1')) 'CI runs tests/fixar-test.ps1'

Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ''
if ($script:fail) { Write-Host "$script:fail of $($script:pass + $script:fail) test(s) failed" -ForegroundColor Red; exit 1 }
Write-Host "All $($script:pass) tests passed" -ForegroundColor Green
