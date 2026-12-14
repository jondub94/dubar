<#
  F.I.X.A.R. (Fix Issues X-plained After Review) - Windows
  Companion to D.U.B.A.R.: reads a D.U.B.A.R. report (results.json), finds the problems that have a known, safe fix
  in fixar-library.json, explains each fix and shows the exact command, and runs it ONLY after an explicit yes.
  Afterwards it runs D.U.B.A.R. again to check that the problem is gone.

  Three rules:
   1. Nothing runs without an explicit yes. Enter, anything else, a timeout = no.
   2. Only fixes with risk "low" can run. Other library entries are only shown as advice ("contact IT").
   3. D.A.G.A.G. (Pin) never runs anything. In D.A.G.A.G. mode Pin can only answer yes/no to a fix that
      F.I.X.A.R. itself proposed, identified by a one-time random nonce.
  Every command in the library is checked by a strict allow-list validator before anything runs (Test-FixarCommandText).

  Works in Windows PowerShell 5.1 (Windows 10/11). Contains Swedish text: the file MUST stay saved as UTF-8 with BOM.
  Exit code: 0 = nothing failed, 1 = a fix did not help or failed, 3 = bad input (report, library or arguments).
  -Check: 10 = nothing to fix, 11 = something can be fixed, 3 = bad input.
#>
param(
  # results.json from D.U.B.A.R., or its report folder. Default: the newest report in ..\reports on the stick.
  [string]$Report = '',
  # The fix library. Default: fixar-library.json next to this script.
  [string]$Library = '',
  # Language. Default: the language of the report.
  [ValidateSet('', 'en', 'sv')][string]$Lang = '',
  # Don't run D.U.B.A.R. again after a fix.
  [switch]$NoVerify,
  # TESTS ONLY: scripted answers instead of questions, e.g. "y,n". Missing answers count as no.
  [string]$Answers,
  # D.A.G.A.G. mode: the questions are answered on the D.A.G.A.G. box (Pin) instead of in this window.
  [string]$PinUrl = '',
  [string]$Token = '',
  # Where the log is written. Default: ..\reports\_fixar on the stick.
  [string]$LogDir = '',
  # Only check: read the report and the library and say what could be fixed, as one line of JSON. Never runs anything,
  # never needs admin. Exit code 10 = nothing to fix, 11 = something can be fixed, 3 = bad input.
  [switch]$Check,
  [switch]$Help
)

$script:FixarVersion = '1.0.0'
$script:FixarDir = $PSScriptRoot
$script:FixarToolRoot = Split-Path -Parent $PSScriptRoot
$script:FixarCommandTimeoutSec = 60      # a fix (and a capture or undo) that runs longer is stopped and counts as failed
$script:FixarAnswerTimeoutSec = 600      # D.A.G.A.G. mode: no answer within 10 minutes = no
$script:FixarPollMs = 2000               # D.A.G.A.G. mode: how often Pin is asked for the answer
$script:FixarHttpTimeoutSec = 15
$script:FixarPinBase = ''
$script:FixarPinToken = ''
$script:FixarAnswerQueue = $null
$script:FixarCheckMode = $false
$script:FixarStartupLog = ''        # fixar-startup.log: what happened at start, so a window that closes at once can be diagnosed
$script:FixarLastError = ''
$script:FixarPauseSec = 300         # D.A.G.A.G. mode: the window waits for Enter at most this long before it closes
$script:FixarPauseCount = 0
$script:Sv = $false
# Every user-facing string is written as (L 'English' 'Swedish'), like in D.U.B.A.R.
function L([string]$En, [string]$Sv) { if ($script:Sv) { $Sv } else { $En } }

$script:FixarSymptoms = @('audio', 'display', 'keys', 'network', 'printer', 'office', 'slow', 'signin', 'bluetooth', 'camera', 'all')
$script:FixarConditions = @('domain_joined', 'teams_closed', 'admin', 'console_user')
$script:FixarFields = @('id', 'matches', 'title', 'explain', 'warn', 'risk', 'admin', 'symptom', 'conditions', 'capture', 'command', 'undo')

# ---------------------------------------------------------------- the command validator (rule: allow-list only)
# AST node types a library command may contain. Everything else (script blocks, sub-expressions $( ), assignments,
# method calls, type literals, if/loops, pipeline chains, redirections ...) is rejected.
$script:FixarAllowedAst = @('ScriptBlockAst', 'NamedBlockAst', 'PipelineAst', 'CommandAst', 'CommandParameterAst',
  'StringConstantExpressionAst', 'ExpandableStringExpressionAst', 'VariableExpressionAst', 'ConstantExpressionAst', 'ArrayLiteralAst')
# The only variables a command may use
$script:FixarAllowedVars = @('env:LOCALAPPDATA', 'env:APPDATA', '_')
# Command names as they may be written -> the rule they follow. ".exe" only for the Windows programs.
$script:FixarCommandNames = @{
  'restart-service' = 'restart-service'; 'start-service' = 'start-service'; 'get-service' = 'get-service'
  'clear-dnsclientcache' = 'clear-dnsclientcache'; 'get-childitem' = 'get-childitem'; 'remove-item' = 'remove-item'; 'start-sleep' = 'start-sleep'
  'ipconfig' = 'ipconfig'; 'ipconfig.exe' = 'ipconfig'; 'w32tm' = 'w32tm'; 'w32tm.exe' = 'w32tm'; 'gpupdate' = 'gpupdate'; 'gpupdate.exe' = 'gpupdate'
}
# Per command: the parameters it may have (full names only, 'switch' or 'value'), how many positional values, and for the
# Windows programs the exact arguments. Set-Service is deliberately not here (changing the startup type is not low risk).
$script:FixarCommandRules = @{
  'restart-service'      = @{ Params = @{ 'Name' = 'value'; 'Force' = 'switch' }; Positional = 1; Service = $true }
  'start-service'        = @{ Params = @{ 'Name' = 'value' }; Positional = 1; Service = $true }
  'get-service'          = @{ Params = @{ 'Name' = 'value' }; Positional = 1; Service = $true }
  'clear-dnsclientcache' = @{ Params = @{}; Positional = 0 }
  'get-childitem'        = @{ Params = @{ 'Path' = 'value'; 'LiteralPath' = 'value'; 'Recurse' = 'switch'; 'Force' = 'switch'; 'File' = 'switch'; 'Directory' = 'switch' }; Positional = 1 }
  'remove-item'          = @{ Params = @{ 'Path' = 'value'; 'LiteralPath' = 'value'; 'Recurse' = 'switch'; 'Force' = 'switch' }; Positional = 1 }
  'start-sleep'          = @{ Params = @{ 'Seconds' = 'value' }; Positional = 1 }
  'ipconfig'             = @{ Native = @('/flushdns', '/release', '/renew', '/registerdns', '/all') }
  'w32tm'                = @{ Native = @('/resync', '/nowait', '/rediscover') }
  'gpupdate'             = @{ Native = @('/force', '/target:computer', '/target:user'); NativePattern = '^/wait:\d{1,3}$' }
}
# Remove-Item may only delete inside these two folders (the Teams caches)
$script:FixarTeamsRoots = @(
  @{ Var = 'LOCALAPPDATA'; Rest = '\Packages\MSTeams_8wekyb3d8bbwe\LocalCache'; Folder = 'LocalApplicationData' },
  @{ Var = 'APPDATA'; Rest = '\Microsoft\Teams'; Folder = 'ApplicationData' }
)

function Test-FixarUrl([string]$Value) {
  # URLs and network paths: a library command must never fetch anything or talk to another computer
  return ($Value -match '://' -or $Value -match '^(\\\\|//)' -or $Value -match '^(?i)(https?|ftps?|file|smb|ldaps?|wss?|mailto):')
}

function Test-FixarTeamsPath($ValueAst) {
  $bad = L 'Remove-Item may only delete inside the Teams cache folders' 'Remove-Item får bara ta bort inuti Teams cachemappar'
  if ($ValueAst.GetType().Name -ne 'ExpandableStringExpressionAst' -or $ValueAst.NestedExpressions.Count -ne 1) { return $bad }
  $v = $ValueAst.Value
  foreach ($root in $script:FixarTeamsRoots) {
    $prefix = '$env:' + $root.Var + $root.Rest
    if ($v.Length -lt $prefix.Length -or $v.Substring(0, $prefix.Length) -ne $prefix) { continue }
    $rest = $v.Substring($prefix.Length)
    if ($rest -and -not $rest.StartsWith('\')) { continue }   # "...\TeamsOther" is another folder
    if ($rest -match '\.\.|/|:|`|\$|"|''|\[|\]') { return $bad }
    $nv = $ValueAst.NestedExpressions[0]
    if ($nv.GetType().Name -ne 'VariableExpressionAst' -or $nv.VariablePath.UserPath -ne "env:$($root.Var)") { return $bad }
    return $null
  }
  return $bad
}

function Test-FixarValue([string]$Cmd, $ValueAst) {
  $items = @($ValueAst)
  if ($ValueAst.GetType().Name -eq 'ArrayLiteralAst') { $items = @($ValueAst.Elements) }
  foreach ($it in $items) {
    $tn = $it.GetType().Name
    if ($tn -notin 'StringConstantExpressionAst', 'ExpandableStringExpressionAst', 'ConstantExpressionAst') { return (L "value not allowed: $($it.Extent.Text)" "värdet är inte tillåtet: $($it.Extent.Text)") }
    if ($Cmd -eq 'remove-item') { $r = Test-FixarTeamsPath $it; if ($r) { return $r }; continue }
    if ($tn -eq 'ExpandableStringExpressionAst' -and $Cmd -ne 'get-childitem') { return (L "variables are only allowed in paths: $($it.Extent.Text)" "variabler får bara finnas i sökvägar: $($it.Extent.Text)") }
    if ($script:FixarCommandRules[$Cmd].Service -and "$($it.Value)" -notmatch '^[A-Za-z0-9_.-]{1,80}$') { return (L "not a plain service name (no wildcards): $($it.Extent.Text)" "inte ett enkelt tjänstnamn (inga jokertecken): $($it.Extent.Text)") }
    if ($Cmd -eq 'start-sleep' -and -not ($tn -eq 'ConstantExpressionAst' -and $it.Value -is [int] -and $it.Value -ge 0 -and $it.Value -le 30)) { return (L 'Start-Sleep takes 0-30 seconds' 'Start-Sleep tar 0-30 sekunder') }
  }
  return $null
}

function Test-FixarCommandAst($Cmd) {
  if ("$($Cmd.InvocationOperator)" -ne 'Unknown') { return (L '& and . (call operators) are not allowed' '& och . (anropsoperatorer) är inte tillåtna') }
  if ($Cmd.Redirections.Count) { return (L 'redirection (>) is not allowed' 'omdirigering (>) är inte tillåten') }
  $els = $Cmd.CommandElements
  $first = $els[0]
  if ($first.GetType().Name -ne 'StringConstantExpressionAst' -or "$($first.StringConstantType)" -ne 'BareWord') { return (L 'the command name must be written out' 'kommandonamnet måste stå utskrivet') }
  $name = $first.Value.ToLowerInvariant()
  if (-not $script:FixarCommandNames.ContainsKey($name)) { return (L "command not allowed: $($first.Value)" "kommandot är inte tillåtet: $($first.Value)") }
  $key = $script:FixarCommandNames[$name]
  $rule = $script:FixarCommandRules[$key]
  if ($rule.Native) {
    for ($i = 1; $i -lt $els.Count; $i++) {
      $e = $els[$i]
      $ok = ($e.GetType().Name -eq 'StringConstantExpressionAst' -and "$($e.StringConstantType)" -eq 'BareWord' -and
             (($rule.Native -contains $e.Value.ToLowerInvariant()) -or ($rule.NativePattern -and $e.Value -match $rule.NativePattern)))
      if (-not $ok) { return (L "argument not allowed for $($first.Value): $($e.Extent.Text)" "argumentet är inte tillåtet för $($first.Value): $($e.Extent.Text)") }
    }
    return $null
  }
  $positional = 0; $paths = 0
  for ($i = 1; $i -lt $els.Count; $i++) {
    $e = $els[$i]
    if ($e.GetType().Name -eq 'CommandParameterAst') {
      $kind = $null
      foreach ($k in $rule.Params.Keys) { if ($k -eq $e.ParameterName) { $kind = $rule.Params[$k] } }
      if (-not $kind) { return (L "parameter -$($e.ParameterName) is not allowed for $($first.Value) (write full parameter names)" "parametern -$($e.ParameterName) är inte tillåten för $($first.Value) (skriv hela parameternamn)") }
      if ($kind -eq 'switch') {
        if ($e.Argument) { return (L "write -$($e.ParameterName) without a value" "skriv -$($e.ParameterName) utan värde") }
        continue
      }
      $val = $e.Argument
      if (-not $val) {
        $i++
        if ($i -ge $els.Count -or $els[$i].GetType().Name -eq 'CommandParameterAst') { return (L "-$($e.ParameterName) needs a value" "-$($e.ParameterName) behöver ett värde") }
        $val = $els[$i]
      }
      $r = Test-FixarValue $key $val; if ($r) { return $r }
      $paths++
    } else {
      $positional++
      if ($positional -gt $rule.Positional) { return (L "too many values for $($first.Value): $($e.Extent.Text)" "för många värden till $($first.Value): $($e.Extent.Text)") }
      $r = Test-FixarValue $key $e; if ($r) { return $r }
      $paths++
    }
  }
  if ($key -eq 'remove-item' -and $paths -lt 1) { return (L 'Remove-Item needs a path inside a Teams cache folder' 'Remove-Item behöver en sökväg inuti en Teams cachemapp') }
  return $null
}

# Returns $null when the command text is allowed, otherwise the reason it is not.
function Test-FixarCommandText([string]$Text) {
  if ([string]::IsNullOrWhiteSpace($Text)) { return (L 'empty command' 'tomt kommando') }
  if ($Text.Length -gt 300) { return (L 'the command is longer than 300 characters' 'kommandot är längre än 300 tecken') }
  # One line of plain ASCII: what is shown on the screen is exactly what runs (no look-alike letters, no hidden control characters)
  if ($Text -cnotmatch '^[\x20-\x7E]+$') { return (L 'only plain characters (ASCII) on one line are allowed' 'bara vanliga tecken (ASCII) på en rad är tillåtna') }
  $tokens = $null; $errs = $null
  try { $ast = [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errs) } catch { return (L "could not be parsed: $($_.Exception.Message)" "kunde inte tolkas: $($_.Exception.Message)") }
  if ($errs -and $errs.Count) { return (L "parse error: $($errs[0].Message)" "tolkningsfel: $($errs[0].Message)") }
  if (@($tokens | Where-Object { "$($_.Kind)" -eq 'Comment' }).Count) { return (L 'comments are not allowed' 'kommentarer är inte tillåtna') }
  if ($ast.ParamBlock -or $ast.BeginBlock -or $ast.ProcessBlock -or $ast.DynamicParamBlock -or -not $ast.EndBlock -or $ast.EndBlock.Traps) { return (L 'only plain commands are allowed' 'bara enkla kommandon är tillåtna') }
  $nodes = @($ast.FindAll({ $true }, $true))
  foreach ($n in $nodes) {
    $t = $n.GetType().Name
    if ($script:FixarAllowedAst -notcontains $t) {
      if ($t -eq 'ScriptBlockExpressionAst') { return (L "script blocks { } are not allowed: $($n.Extent.Text)" "skriptblock { } är inte tillåtna: $($n.Extent.Text)") }
      if ($t -eq 'SubExpressionAst') { return (L "sub-expressions `$( ) are not allowed: $($n.Extent.Text)" "underuttryck `$( ) är inte tillåtna: $($n.Extent.Text)") }
      return (L "not allowed ($t): $($n.Extent.Text)" "inte tillåtet ($t): $($n.Extent.Text)")
    }
    if ($t -eq 'ScriptBlockAst' -and -not [object]::ReferenceEquals($n, $ast)) { return (L 'script blocks are not allowed' 'skriptblock är inte tillåtna') }
    if ($t -eq 'NamedBlockAst' -and -not [object]::ReferenceEquals($n, $ast.EndBlock)) { return (L 'only plain commands are allowed' 'bara enkla kommandon är tillåtna') }
    if ($t -eq 'PipelineAst' -and $n.PSObject.Properties['Background'] -and $n.Background) { return (L 'background jobs (&) are not allowed' 'bakgrundsjobb (&) är inte tillåtna') }
    if ($t -eq 'VariableExpressionAst') {
      if ($n.Splatted) { return (L "splatting is not allowed: $($n.Extent.Text)" "splatting är inte tillåtet: $($n.Extent.Text)") }
      $vn = $n.VariablePath.UserPath
      if (-not ($script:FixarAllowedVars | Where-Object { $_ -eq $vn })) { return (L "variable not allowed: $($n.Extent.Text)" "variabeln är inte tillåten: $($n.Extent.Text)") }
    }
    if ($t -eq 'StringConstantExpressionAst' -or $t -eq 'ExpandableStringExpressionAst') {
      if (Test-FixarUrl $n.Value) { return (L "URLs and network paths are not allowed: $($n.Extent.Text)" "URL:er och nätverkssökvägar är inte tillåtna: $($n.Extent.Text)") }
    }
  }
  $statements = @($ast.EndBlock.Statements)
  if ($statements.Count -lt 1 -or $statements.Count -gt 5) { return (L 'one to five commands, separated by ;' 'ett till fem kommandon, åtskilda med ;') }
  foreach ($st in $statements) {
    if ($st.GetType().Name -ne 'PipelineAst') { return (L "only plain commands are allowed: $($st.Extent.Text)" "bara enkla kommandon är tillåtna: $($st.Extent.Text)") }
    if ($st.PipelineElements.Count -ne 1) { return (L 'pipelines (|) are not allowed' 'pipelines (|) är inte tillåtna') }
    if ($st.PipelineElements[0].GetType().Name -ne 'CommandAst') { return (L "only plain commands are allowed: $($st.Extent.Text)" "bara enkla kommandon är tillåtna: $($st.Extent.Text)") }
    $r = Test-FixarCommandAst $st.PipelineElements[0]
    if ($r) { return $r }
  }
  if (@($nodes | Where-Object { $_.GetType().Name -eq 'CommandAst' }).Count -ne $statements.Count) { return (L 'nested commands are not allowed' 'nästlade kommandon är inte tillåtna') }
  return $null
}

# ---------------------------------------------------------------- the library
# A JSON object (from ConvertFrom-Json), not a string, number, list or null
function Test-FixarIsObject($X) { return ($null -ne $X -and $X -is [System.Management.Automation.PSCustomObject]) }

function Test-FixarTextObject($Obj, [bool]$Required) {
  if (-not (Test-FixarIsObject $Obj)) { return 'not an {"en","sv"} object' }
  $names = @($Obj.PSObject.Properties | ForEach-Object { $_.Name })
  if ($names.Count -ne 2 -or $names -cnotcontains 'en' -or $names -cnotcontains 'sv') { return 'must have exactly "en" and "sv"' }
  foreach ($k in 'en', 'sv') {
    $v = $Obj.$k
    if ($v -isnot [string]) { return "`"$k`" is not a string" }
    if ($Required -and -not $v.Trim()) { return "`"$k`" is empty" }
    if ($v.Length -gt 1000) { return "`"$k`" is longer than 1000 characters" }
    # control characters (ANSI escape codes ...) could repaint the console and hide the real command
    if ($v -match '\p{Cc}') { return "`"$k`" contains control characters" }
  }
  return $null
}

# Returns $null when the library entry is valid, otherwise the reason (the entry is then not used).
function Test-FixarEntry($Fix) {
  if (-not (Test-FixarIsObject $Fix)) { return 'not an object' }
  $names = @($Fix.PSObject.Properties | ForEach-Object { $_.Name })
  foreach ($n in $names) { if ($script:FixarFields -cnotcontains $n) { return "unknown field '$n'" } }
  foreach ($n in $script:FixarFields) { if ($names -cnotcontains $n) { return "missing field '$n'" } }
  if ($Fix.id -isnot [string] -or $Fix.id -cnotmatch '^FIX_[A-Z0-9_]+$') { return 'id must match ^FIX_[A-Z0-9_]+$' }
  if ($Fix.matches -isnot [array] -or $Fix.matches.Count -lt 1) { return 'matches must be a non-empty list' }
  foreach ($m in $Fix.matches) {
    if ($m -isnot [string] -or ($m -cnotmatch '^[A-Z][A-Z0-9_]*$' -and $m -cnotmatch '^pattern:[a-z0-9][a-z0-9-]*$')) { return "bad match '$m' (finding id or pattern:<ladder pattern>)" }
  }
  foreach ($k in 'title', 'explain') { $r = Test-FixarTextObject $Fix.$k $true; if ($r) { return "$($k): $r" } }
  $r = Test-FixarTextObject $Fix.warn $false; if ($r) { return "warn: $r" }
  if ($Fix.risk -isnot [string] -or @('low', 'medium', 'high') -cnotcontains $Fix.risk) { return 'risk must be low, medium or high' }
  if ($Fix.admin -isnot [bool]) { return 'admin must be true or false' }
  if ($null -ne $Fix.symptom -and ($Fix.symptom -isnot [string] -or $script:FixarSymptoms -cnotcontains $Fix.symptom)) { return "symptom must be one of: $($script:FixarSymptoms -join ' ')" }
  if ($Fix.conditions -isnot [array]) { return 'conditions must be a list' }
  foreach ($c in $Fix.conditions) { if ($c -isnot [string] -or $script:FixarConditions -cnotcontains $c) { return "unknown condition '$c'" } }
  foreach ($k in 'capture', 'command', 'undo') {
    $v = $Fix.$k
    if ($null -eq $v) { continue }
    if ($v -isnot [string]) { return "$k must be a string or null" }
    $r = Test-FixarCommandText $v
    if ($r) { return "$($k): $r" }
  }
  if ($Fix.risk -ceq 'low') {
    if ($null -eq $Fix.command) { return 'a low-risk fix needs a command' }
    if ($null -eq $Fix.symptom -or $Fix.symptom -eq 'all') { return 'a low-risk fix needs a symptom (not all) so it can be checked afterwards' }
  }
  return $null
}

function Read-FixarLibrary([string]$Path) {
  $res = @{ Ok = $false; Error = ''; Path = $Path; Version = ''; Sha256 = ''; Fixes = @(); Invalid = @() }
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { $res.Error = (L "The fix library was not found: $Path" "Fixbiblioteket hittades inte: $Path"); return $res }
  try { $bytes = [IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $Path).ProviderPath) } catch { $res.Error = $_.Exception.Message; return $res }
  # The hash is of the same bytes that are parsed (the file cannot change in between)
  $sha = [Security.Cryptography.SHA256]::Create()
  $res.Sha256 = -join ($sha.ComputeHash($bytes) | ForEach-Object { $_.ToString('x2') })
  $sha.Dispose()
  $skip = 0
  if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $skip = 3 }
  $text = [Text.Encoding]::UTF8.GetString($bytes, $skip, $bytes.Length - $skip)
  try { $lib = $text | ConvertFrom-Json -ErrorAction Stop } catch { $res.Error = (L "The fix library is not valid JSON: $($_.Exception.Message)" "Fixbiblioteket är inte giltig JSON: $($_.Exception.Message)"); return $res }
  if (-not (Test-FixarIsObject $lib)) { $res.Error = (L 'The fix library must be a JSON object' 'Fixbiblioteket måste vara ett JSON-objekt'); return $res }
  if (-not ($lib.schema -is [int] -or $lib.schema -is [long]) -or $lib.schema -ne 1) { $res.Error = (L 'The fix library has an unknown schema (expected 1)' 'Fixbiblioteket har ett okänt schema (väntade 1)'); return $res }
  if ($lib.version -isnot [string] -or $lib.version -notmatch '^[\x21-\x7E]{1,40}$') { $res.Error = (L 'The fix library has no valid version' 'Fixbiblioteket saknar giltig version'); return $res }
  if ($lib.fixes -isnot [array]) { $res.Error = (L 'The fix library has no list of fixes' 'Fixbiblioteket har ingen lista med fixar'); return $res }
  $res.Version = $lib.version
  $seen = @{}
  $valid = New-Object System.Collections.ArrayList
  $invalid = New-Object System.Collections.ArrayList
  $i = 0
  foreach ($f in $lib.fixes) {
    $i++
    $id = "#$i"
    if ((Test-FixarIsObject $f) -and $f.PSObject.Properties['id'] -and $f.id -is [string] -and $f.id -match '^[\x21-\x7E]{1,80}$') { $id = $f.id }
    $why = Test-FixarEntry $f
    if (-not $why -and $seen.ContainsKey($f.id)) { $why = 'duplicate id' }
    if ($why) { $null = $invalid.Add([ordered]@{ id = $id; reason = $why }); continue }
    $seen[$f.id] = $true
    $null = $valid.Add($f)
  }
  $res.Fixes = @($valid)
  $res.Invalid = @($invalid)
  $res.Ok = $true
  return $res
}

# ---------------------------------------------------------------- the report
function Find-FixarNewestReport {
  $bases = @(Join-Path $script:FixarToolRoot 'reports')
  $desk = ''
  try { $desk = [Environment]::GetFolderPath('Desktop') } catch {}
  # D.U.B.A.R. saves on the desktop when the stick is read-only
  if ($desk) { $bases += (Join-Path $desk 'Dubar-reports'); $bases += (Join-Path $desk 'Dubar-rapporter') }
  $all = foreach ($b in $bases) {
    if (-not (Test-Path -LiteralPath $b -PathType Container)) { continue }
    Get-ChildItem -LiteralPath $b -Directory -ErrorAction SilentlyContinue | Where-Object { -not $_.Name.StartsWith('_') } | ForEach-Object {
      $f = Join-Path $_.FullName 'results.json'
      if (Test-Path -LiteralPath $f -PathType Leaf) { Get-Item -LiteralPath $f }
    }
  }
  $newest = @($all | Sort-Object LastWriteTime | Select-Object -Last 1)
  if ($newest.Count) { return $newest[0].FullName }
  return $null
}

# Finding ids with status Warning/Error, and ladder causes as "pattern:<pattern>"
function Get-FixarReportKeys($Json) {
  $keys = New-Object System.Collections.Generic.List[string]
  foreach ($f in @($Json.findings)) {
    if (-not (Test-FixarIsObject $f) -or -not $f.PSObject.Properties['id']) { continue }
    if (("$($f.status)" -ceq 'Warning' -or "$($f.status)" -ceq 'Error') -and $f.id -is [string] -and $f.id -cmatch '^[A-Z][A-Z0-9_]*$' -and -not $keys.Contains($f.id)) { $keys.Add($f.id) }
  }
  foreach ($l in @($Json.ladders)) {
    if (-not (Test-FixarIsObject $l) -or -not $l.PSObject.Properties['cause'] -or -not (Test-FixarIsObject $l.cause)) { continue }
    $p = $l.cause.pattern
    if ($p -is [string] -and $p -cmatch '^[a-z0-9][a-z0-9-]*$' -and -not $keys.Contains("pattern:$p")) { $keys.Add("pattern:$p") }
  }
  return , $keys.ToArray()
}

# ---------------------------------------------------------------- overridable pieces (tests replace these)
function Test-FixarAdmin {
  try { return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch { return $false }
}

# The account F.I.X.A.R. runs as, e.g. AzureAD\Alex ('' when it cannot be read)
function Get-FixarRunAsUser {
  try { return "$([Security.Principal.WindowsIdentity]::GetCurrent().Name)" } catch { return '' }
}

# The person signed in at the screen. UserName is empty over Remote Desktop, then the owner of explorer.exe (as D.U.B.A.R. does).
function Get-FixarConsoleUser {
  $u = ''
  try { $u = "$((Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).UserName)" } catch {}
  if (-not $u) {
    try {
      $ex = @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop) | Select-Object -First 1
      if ($ex) { $o = Invoke-CimMethod -InputObject $ex -MethodName GetOwner -ErrorAction Stop; if ($o.User) { $u = "$($o.Domain)\$($o.User)" } }
    } catch {}
  }
  return $u
}

# Returns $null when the condition holds, otherwise why not (shown to the user)
function Test-FixarCondition([string]$Name) {
  switch ($Name) {
    'console_user' {
      # A fix in the user's profile (the Teams cache) must run as that user. Started as admin with another account
      # (an IT admin typing their own account), %LOCALAPPDATA% is the admin's profile, not the user's.
      $me = Get-FixarRunAsUser
      $them = Get-FixarConsoleUser
      if (-not $me -or -not $them) { return (L 'could not tell who is signed in at the screen, so a fix in the user''s profile is not run' 'kunde inte avgöra vem som är inloggad vid skärmen, så en fix i användarens profil körs inte') }
      if ($me -ne $them) { return (L "F.I.X.A.R. runs as $me but $them is signed in $([char]0x2013) the Teams cache belongs to $them. Run F.I.X.A.R. as $them." "F.I.X.A.R. körs som $me men $them är inloggad $([char]0x2013) Teams-cachen tillhör $them. Kör F.I.X.A.R. som $them.") }
      return $null
    }
    'domain_joined' {
      try { $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop } catch { return (L 'could not read whether the computer is in a domain' 'kunde inte läsa om datorn är med i en domän') }
      if (-not $cs.PartOfDomain) { return (L 'the computer is not in a domain, so there is no group policy to fetch' 'datorn är inte med i en domän, så det finns inga grupprinciper att hämta') }
      return $null
    }
    'teams_closed' {
      # F.I.X.A.R. never closes Teams itself: the person may be in a meeting
      $p = @(Get-Process -Name 'ms-teams', 'Teams' -ErrorAction SilentlyContinue)
      if ($p.Count) { return (L 'Teams is running. Quit Teams first (right-click the Teams icon at the bottom right > Quit), then run F.I.X.A.R. again.' 'Teams är igång. Avsluta Teams först (högerklicka på Teams-ikonen nere till höger > Avsluta) och kör sedan F.I.X.A.R. igen.') }
      return $null
    }
    'admin' {
      if (-not (Test-FixarAdmin)) { return (L 'needs admin' 'kräver admin') }
      return $null
    }
  }
  return (L "unknown condition $Name" "okänt villkor $Name")
}

# The code that runs a (validated) library command. Runs in a separate job so it can be stopped after the timeout.
$script:FixarJobBody = {
  param([string]$CommandText)
  $ErrorActionPreference = 'Stop'
  # Windows programs (ipconfig, w32tm, gpupdate) only from the Windows folder, never from a folder earlier in PATH
  if ($env:SystemRoot) { $env:PATH = "$env:SystemRoot\System32;$env:SystemRoot;$env:SystemRoot\System32\WindowsPowerShell\v1.0" }
  $global:LASTEXITCODE = 0
  $out = & ([scriptblock]::Create($CommandText)) | Out-String
  if ($global:LASTEXITCODE) { throw "exit code $($global:LASTEXITCODE). $out".Trim() }
  $out
}

function Invoke-FixarJob([string]$Text, [int]$TimeoutSec) {
  $job = Start-Job -ScriptBlock $script:FixarJobBody -ArgumentList $Text
  try {
    if (-not (Wait-Job -Job $job -Timeout $TimeoutSec)) {
      Stop-Job -Job $job
      return @{ Ok = $false; Output = ''; Error = (L "stopped after $TimeoutSec seconds (timeout)" "stoppades efter $TimeoutSec sekunder (tog för lång tid)") }
    }
    $jerr = $null
    $out = Receive-Job -Job $job -ErrorAction SilentlyContinue -ErrorVariable jerr | Out-String
    if ($job.State -eq 'Failed' -or $jerr) {
      $msg = $(if ($jerr) { "$($jerr[0])" } else { "$($job.ChildJobs[0].JobStateInfo.Reason.Message)" })
      return @{ Ok = $false; Output = $out; Error = $msg }
    }
    return @{ Ok = $true; Output = $out; Error = $null }
  } finally { Remove-Job -Job $job -Force -ErrorAction SilentlyContinue }
}

# Deletes a folder tree without following links: a junction inside is removed as a link, never what it points to
function Remove-FixarTree([string]$Path) {
  try { $attr = [IO.File]::GetAttributes($Path) } catch { return }
  if ($attr -band [IO.FileAttributes]::ReparsePoint) {
    if ($attr -band [IO.FileAttributes]::Directory) { [IO.Directory]::Delete($Path, $false) } else { [IO.File]::Delete($Path) }
    return
  }
  if ($attr -band [IO.FileAttributes]::Directory) {
    foreach ($c in [IO.Directory]::GetFileSystemEntries($Path)) { Remove-FixarTree $c }
    [IO.Directory]::Delete($Path, $false)
  } else { [IO.File]::SetAttributes($Path, [IO.FileAttributes]::Normal); [IO.File]::Delete($Path) }
}

# Runs D.U.B.A.R. again for one symptom. A copy of Dubar.ps1 runs in a new temp folder so the report lands there:
# the original report and the reports folder on the stick are not touched.
# Returns @{ Ok; Json; Error }.
function Invoke-FixarVerify([string]$Symptom, [string]$Lang, [bool]$Anonymize, [bool]$DirectCable) {
  $src = Join-Path (Join-Path $script:FixarToolRoot 'windows') 'Dubar.ps1'
  if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { return @{ Ok = $false; Json = $null; Error = (L "D.U.B.A.R. was not found: $src" "D.U.B.A.R. hittades inte: $src") } }
  $tmp = Join-Path ([IO.Path]::GetTempPath()) ('fixar-verify-' + [IO.Path]::GetRandomFileName())
  $fs = $null
  try {
    $win = Join-Path $tmp 'windows'
    New-Item -ItemType Directory -Path $win -Force -ErrorAction Stop | Out-Null
    $copy = Join-Path $win 'Dubar.ps1'
    $bytes = [IO.File]::ReadAllBytes($src)
    [IO.File]::WriteAllBytes($copy, $bytes)
    # Keep the copy open read-only while it runs: nobody can change or swap it between the check and the run
    $fs = [IO.File]::Open($copy, 'Open', 'Read', 'Read')
    $sha = [Security.Cryptography.SHA256]::Create()
    $same = ([BitConverter]::ToString($sha.ComputeHash($fs)) -eq [BitConverter]::ToString($sha.ComputeHash($bytes)))
    $sha.Dispose()
    if (-not $same) { return @{ Ok = $false; Json = $null; Error = (L 'the copy of D.U.B.A.R. changed before it ran' 'kopian av D.U.B.A.R. ändrades innan den kördes') } }
    $exe = 'pwsh'
    if ($env:OS -eq 'Windows_NT') { $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' }
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $copy, '-Symptom', $Symptom, '-NoOpen', '-Lang', $Lang)
    if ($Anonymize) { $a += '-Anonymize' }
    if ($DirectCable) { $a += '-DirectCable' }
    & $exe @a *> $null
    $code = $LASTEXITCODE
    $fs.Dispose(); $fs = $null
    if ($code -gt 2) { return @{ Ok = $false; Json = $null; Error = (L "D.U.B.A.R. stopped with exit code $code" "D.U.B.A.R. avslutades med felkod $code") } }
    $rep = Join-Path $tmp 'reports'
    $dir = @(Get-ChildItem -LiteralPath $rep -Directory -ErrorAction SilentlyContinue | Where-Object { -not $_.Name.StartsWith('_') } | Sort-Object LastWriteTime | Select-Object -Last 1)
    if (-not $dir.Count -or -not (Test-Path -LiteralPath (Join-Path $dir[0].FullName 'results.json'))) { return @{ Ok = $false; Json = $null; Error = (L 'D.U.B.A.R. wrote no results.json' 'D.U.B.A.R. skrev ingen results.json') } }
    $json = [IO.File]::ReadAllText((Join-Path $dir[0].FullName 'results.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
    return @{ Ok = $true; Json = $json; Error = $null }
  } catch {
    return @{ Ok = $false; Json = $null; Error = $_.Exception.Message }
  } finally {
    if ($fs) { $fs.Dispose() }
    try { Remove-FixarTree $tmp } catch {}
  }
}

# HTTP to D.A.G.A.G. (Pin). The token goes in the X-Dagag-Token header; bodies are JSON.
function Invoke-FixarHttp([string]$Method, [string]$Uri, $Body) {
  $p = @{ Method = $Method; Uri = $Uri; Headers = @{ 'X-Dagag-Token' = $script:FixarPinToken }; TimeoutSec = $script:FixarHttpTimeoutSec; UseBasicParsing = $true; ErrorAction = 'Stop' }
  if ($PSVersionTable.PSVersion.Major -ge 7) { $p.NoProxy = $true }
  if ($null -ne $Body) {
    $p.ContentType = 'application/json; charset=utf-8'
    $p.Body = [Text.Encoding]::UTF8.GetBytes(($Body | ConvertTo-Json -Depth 8 -Compress))
  }
  return (Invoke-RestMethod @p)
}

# ---------------------------------------------------------------- D.A.G.A.G. mode
function New-FixarNonce {
  $b = New-Object byte[] 16
  $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
  $rng.GetBytes($b); $rng.Dispose()
  return (-join ($b | ForEach-Object { $_.ToString('x2') }))
}

function Test-FixarPinUrl([string]$Url) {
  $u = $null
  if (-not [Uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$u)) { return $null }
  if ($u.Scheme -ne 'http' -and $u.Scheme -ne 'https') { return $null }
  if ($u.UserInfo -or $u.Query -or $u.Fragment -or ($u.AbsolutePath -ne '/')) { return $null }
  return "$($u.Scheme)://$($u.Authority)"
}

# What Pin answered: 'yes' only for exactly "yes" for our nonce; 'pending' = ask again; everything else 'no'
function Get-FixarPinAnswerValue($Response, [string]$Nonce) {
  if ($null -eq $Response) { return 'pending' }
  $v = $null
  if ($Response -is [string]) { $v = $Response }
  elseif ((Test-FixarIsObject $Response) -and $Response.PSObject.Properties['answer']) {
    if ($Response.PSObject.Properties['nonce'] -and -not ($Response.nonce -is [string] -and $Response.nonce -ceq $Nonce)) { return 'no' }
    $v = $Response.answer
  } else { return 'no' }
  if ($null -eq $v -or ($v -is [string] -and ($v -ceq '' -or $v -ceq 'pending'))) { return 'pending' }
  if ($v -is [string] -and $v -ceq 'yes') { return 'yes' }
  return 'no'
}

function Request-FixarPinAnswer($Fix, [string]$Title, [string]$Explain, [string]$Command) {
  $nonce = New-FixarNonce
  $body = [ordered]@{
    nonce = $nonce; fix_id = $Fix.id; title = $Title; explain = $Explain; warn = (Get-FixarText $Fix.warn)
    risk = $Fix.risk; admin = [bool]$Fix.admin; command = $Command
  }
  try { $null = Invoke-FixarHttp 'POST' "$($script:FixarPinBase)/pc/fixar/propose" $body }
  catch { return @{ Answer = 'no'; Nonce = $nonce; Error = (L "D.A.G.A.G. did not take the proposal: $($_.Exception.Message)" "D.A.G.A.G. tog inte emot förslaget: $($_.Exception.Message)") } }
  Send-FixarStatus 'waiting_answer' ((L 'Waiting for your answer on D.A.G.A.G.: ' 'Väntar på ditt svar i D.A.G.A.G.: ') + $Title)
  Write-Host (L '  No answer within 10 minutes = no.' '  Inget svar inom 10 minuter = nej.') -ForegroundColor DarkGray
  # The token goes only in the X-Dagag-Token header (never in the URL, so it stays out of access logs)
  $uri = "$($script:FixarPinBase)/pc/fixar/answer?nonce=$nonce"
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $fails = 0
  while ($sw.Elapsed.TotalSeconds -lt $script:FixarAnswerTimeoutSec) {
    try { $r = Invoke-FixarHttp 'GET' $uri $null; $fails = 0 }
    catch {
      $fails++
      if ($fails -ge 5) { return @{ Answer = 'no'; Nonce = $nonce; Error = (L "lost contact with D.A.G.A.G.: $($_.Exception.Message)" "tappade kontakten med D.A.G.A.G.: $($_.Exception.Message)") } }
      Start-Sleep -Milliseconds $script:FixarPollMs
      continue
    }
    $a = Get-FixarPinAnswerValue $r $nonce
    if ($a -ne 'pending') { return @{ Answer = $a; Nonce = $nonce; Error = $null } }
    Start-Sleep -Milliseconds $script:FixarPollMs
  }
  return @{ Answer = 'timeout'; Nonce = $nonce; Error = $null }
}

function Send-FixarPinLog($Body) {
  try { $null = Invoke-FixarHttp 'POST' "$($script:FixarPinBase)/pc/fixar/log" $Body }
  catch { Write-Host (L "  Could not send the result to D.A.G.A.G.: $($_.Exception.Message)" "  Kunde inte skicka resultatet till D.A.G.A.G.: $($_.Exception.Message)") -ForegroundColor Yellow }
}

# ---------------------------------------------------------------- console
function Get-FixarText($Obj) { if ($script:Sv) { return "$($Obj.sv)" } else { return "$($Obj.en)" } }

function Get-FixarRiskText([string]$Risk) {
  switch ($Risk) { 'low' { return (L 'low' 'låg') } 'medium' { return (L 'medium' 'medel') } 'high' { return (L 'high' 'hög') } }
  return $Risk
}

function Get-FixarResultText([string]$Result) {
  switch ($Result) {
    'fixed' { return (L 'fixed' 'fixat') }
    'still_there' { return (L 'ran, but the problem is still there' 'kördes, men problemet finns kvar') }
    'failed' { return (L 'failed' 'misslyckades') }
    'skipped' { return (L 'skipped' 'hoppades över') }
    'declined' { return (L 'not run (no)' 'kördes inte (nej)') }
    'not_allowed' { return (L 'advice only, IT does this' 'bara råd, IT gör det här') }
  }
  return $Result
}

# Asks yes/no in the console. Enter, anything but y/yes/j/ja, or no console = no.
function Read-FixarAnswer([string]$Prompt) {
  $a = ''
  if ($null -ne $script:FixarAnswerQueue) {
    if ($script:FixarAnswerQueue.Count) { $a = $script:FixarAnswerQueue.Dequeue() }
    Write-Host ("  $Prompt $a   " + (L '(scripted answer from -Answers)' '(svar från -Answers)')) -ForegroundColor Magenta
  } else {
    try { $a = Read-Host "  $Prompt" } catch { $a = '' }
  }
  if ("$a".Trim() -match '^(?i)(y|yes|j|ja)$') { return 'yes' }
  return 'no'
}

function Show-FixarProposal($Fix, [string[]]$Hits, [string]$Heading, [string]$Title, [string]$Explain, [string]$Command) {
  Write-Host ''
  Write-Host ('  ' + ('-' * 64)) -ForegroundColor DarkGray
  Write-Host "  $Heading $Title" -ForegroundColor Cyan
  Write-Host ('  ' + (L 'What it does: ' 'Vad den gör: ') + $Explain)
  $w = Get-FixarText $Fix.warn
  if ($w) { Write-Host ('  ' + (L 'Note: ' 'Obs: ') + $w) -ForegroundColor Yellow }
  Write-Host ('  ' + (L 'Risk: ' 'Risk: ') + (Get-FixarRiskText $Fix.risk) + '    ' + (L 'Needs admin: ' 'Kräver admin: ') + $(if ($Fix.admin) { L 'yes' 'ja' } else { L 'no' 'nej' }))
  if ($Hits.Count) { Write-Host ('  ' + (L 'Found by D.U.B.A.R.: ' 'Hittat av D.U.B.A.R.: ') + ($Hits -join ', ')) -ForegroundColor DarkGray }
  if ($Command) {
    Write-Host ('  ' + (L 'Exact command that will run:' 'Exakt kommando som körs:'))
    Write-Host "      $Command" -ForegroundColor White
  }
}

# Yes/no for one command: from the console, or from Pin in D.A.G.A.G. mode. Returns @{ Answer; Nonce; Error }.
function Get-FixarConsent($Fix, [string]$Title, [string]$Explain, [string]$Command, [string]$Prompt) {
  if ($script:FixarPinBase) { return (Request-FixarPinAnswer $Fix $Title $Explain $Command) }
  return @{ Answer = (Read-FixarAnswer $Prompt); Nonce = $null; Error = $null }
}

# ---------------------------------------------------------------- safety checks right before a command runs
function Get-FixarRemoveTargets([string]$Text) {
  $tokens = $null; $errs = $null
  $ast = [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errs)
  $cmds = $ast.FindAll({ param($n) $n.GetType().Name -eq 'CommandAst' }, $true)
  foreach ($c in $cmds) {
    if ($c.GetCommandName() -ne 'Remove-Item') { continue }
    foreach ($s in $c.FindAll({ param($n) $n.GetType().Name -eq 'ExpandableStringExpressionAst' }, $true)) {
      foreach ($root in $script:FixarTeamsRoots) {
        $prefix = '$env:' + $root.Var + $root.Rest
        if ($s.Value.Length -ge $prefix.Length -and $s.Value.Substring(0, $prefix.Length) -eq $prefix) {
          @{ Root = $root; Rest = $s.Value.Substring($prefix.Length) }
        }
      }
    }
  }
}

function Find-FixarLink([string]$Dir) {
  try { $entries = ([IO.DirectoryInfo]$Dir).GetFileSystemInfos() } catch { return "$Dir ($($_.Exception.Message))" }
  foreach ($e in $entries) {
    if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $e.FullName }
    if ($e.Attributes -band [IO.FileAttributes]::Directory) { $r = Find-FixarLink $e.FullName; if ($r) { return $r } }
  }
  return $null
}

# Remove-Item in the Teams cache: the folder must be the user's own (environment variable not redirected) and contain no
# links (junctions). Run as admin, Remove-Item -Recurse in Windows PowerShell 5.1 can follow a junction and delete what it
# points to, for example C:\Windows.
function Test-FixarRemoveSafety([string]$Text) {
  foreach ($t in @(Get-FixarRemoveTargets $Text)) {
    $root = $t.Root
    $envVal = [Environment]::GetEnvironmentVariable($root.Var)
    if (-not $envVal -or -not [IO.Path]::IsPathRooted($envVal)) { return (L "%$($root.Var)% is not set" "%$($root.Var)% är inte satt") }
    $known = ''
    try { $known = [Environment]::GetFolderPath($root.Folder) } catch {}
    if ($known -and $envVal.TrimEnd('\', '/') -ne $known.TrimEnd('\', '/')) { return (L "%$($root.Var)% does not point to the user's own folder ($known)" "%$($root.Var)% pekar inte på användarens egen mapp ($known)") }
    $cur = $envVal
    foreach ($part in (($root.Rest + $t.Rest) -split '\\' | Where-Object { $_ })) {
      if ($part -match '[*?]') { break }
      $cur = [IO.Path]::Combine($cur, $part)
      $attr = $null
      try { $attr = [IO.File]::GetAttributes($cur) } catch {}
      if ($null -ne $attr -and ($attr -band [IO.FileAttributes]::ReparsePoint)) { return (L "the Teams folder is a link (junction): $cur" "Teams-mappen är en länk (junction): $cur") }
    }
    if ([IO.Directory]::Exists($cur)) {
      $l = Find-FixarLink $cur
      if ($l) { return (L "there is a link (junction) in the Teams folder: $l" "det finns en länk (junction) i Teams-mappen: $l") }
    }
  }
  return $null
}

# Runs one validated command (fix, capture or undo). Returns @{ Ok; Output; Error }.
function Invoke-FixarCommand($Fix, [string]$Text) {
  # Rule 2 again, right before running: only low risk, only text that passes the validator now
  if ($Fix.risk -cne 'low') { return @{ Ok = $false; Output = ''; Error = (L 'only low-risk fixes may run' 'bara fixar med låg risk får köras') } }
  $why = Test-FixarCommandText $Text
  if ($why) { return @{ Ok = $false; Output = ''; Error = (L "not run, the command is not allowed: $why" "kördes inte, kommandot är inte tillåtet: $why") } }
  $why = Test-FixarRemoveSafety $Text
  if ($why) { return @{ Ok = $false; Output = ''; Error = (L "not run: $why" "kördes inte: $why") } }
  return (Invoke-FixarJob $Text $script:FixarCommandTimeoutSec)
}

# ---------------------------------------------------------------- one fix
function Invoke-FixarItem($Fix, [string[]]$Hits, [int]$Index, [int]$Total, $Ctx) {
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $item = [ordered]@{
    fix_id = $Fix.id; matches = @($Hits); answer = $null; result = $null; error = $null
    started = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz'); seconds = 0; verified = $false; nonce = $null; undo = $null
  }
  $title = Get-FixarText $Fix.title
  $explain = Get-FixarText $Fix.explain
  Show-FixarProposal $Fix $Hits ("[$Index/$Total]") $title $explain $Fix.command
  $done = {
    param($ItemResult, $ItemError)
    $item.result = $ItemResult; $item.error = $ItemError; $item.seconds = [math]::Round($sw.Elapsed.TotalSeconds, 1)
  }
  if ($Fix.risk -cne 'low' -or -not $Fix.command) { & $done 'not_allowed' $null; return $item }   # never happens: the caller only passes low
  if (($Fix.admin -or ($Fix.conditions -contains 'admin')) -and -not $Ctx.IsAdmin) {
    Write-Host ('  ' + (L 'Skipped: this fix needs admin. Start F.I.X.A.R. as administrator (Start-FIXAR-as-admin.bat).' 'Hoppar över: fixen kräver admin. Starta F.I.X.A.R. som administratör (Starta-FIXAR-som-admin.bat).')) -ForegroundColor Yellow
    & $done 'skipped' (L 'needs admin' 'kräver admin'); return $item
  }
  foreach ($c in @($Fix.conditions)) {
    if ($c -eq 'admin') { continue }
    $why = Test-FixarCondition $c
    if ($why) {
      Write-Host ('  ' + (L 'Skipped: ' 'Hoppar över: ') + $why) -ForegroundColor Yellow
      & $done 'skipped' $why; return $item
    }
  }
  if ($script:FixarPinBase -and ($Hits -contains 'pattern:net-apipa')) {
    $why = L 'would cut the cable connection to D.A.G.A.G.' 'skulle bryta kabelanslutningen till D.A.G.A.G.'
    Write-Host ('  ' + (L 'Skipped: ' 'Hoppar över: ') + $why) -ForegroundColor Yellow
    & $done 'skipped' $why; return $item
  }

  # Rule 1: an explicit yes, nothing else
  $c = Get-FixarConsent $Fix $title $explain $Fix.command (L 'Run this fix? [y/N]' 'Kör den här fixen? [j/N]')
  $item.nonce = $c.Nonce
  $item.answer = $c.Answer
  if ($c.Answer -ne 'yes') {
    if ($c.Error) { Write-Host "  $($c.Error)" -ForegroundColor Yellow }
    Write-Host ('  ' + (L 'Not run. Nothing was changed.' 'Kördes inte. Inget har ändrats.')) -ForegroundColor DarkGray
    & $done 'declined' $c.Error; return $item
  }

  Send-FixarStatus 'running' ((L 'Running the fix: ' 'Kör fixen: ') + $title)
  if ($Fix.capture) {
    Write-Host ('  ' + (L 'Saving how things look before: ' 'Sparar hur det ser ut före: ') + $Fix.capture) -ForegroundColor DarkGray
    $cap = Invoke-FixarCommand $Fix $Fix.capture
    if (-not $cap.Ok) {
      Write-Host ('  ' + (L 'Could not save the state before, so the fix was not run: ' 'Kunde inte spara läget före, så fixen kördes inte: ') + $cap.Error) -ForegroundColor Yellow
      & $done 'skipped' ((L 'capture failed: ' 'sparandet av läget före misslyckades: ') + $cap.Error); return $item
    }
    if ($Ctx.LogBase -and -not $Ctx.Anonymized) {
      try { [IO.File]::WriteAllText("$($Ctx.LogBase)_$($Fix.id)_before.txt", $cap.Output, (New-Object Text.UTF8Encoding($false))) } catch {}
    }
  }

  Write-Host ('  ' + (L 'Running ...' 'Kör ...'))
  $run = Invoke-FixarCommand $Fix $Fix.command
  $result = 'fixed'; $err = $null
  if (-not $run.Ok) {
    $result = 'failed'; $err = $run.Error
    Write-Host ('  ' + (L 'The fix failed: ' 'Fixen misslyckades: ') + $run.Error) -ForegroundColor Red
  } elseif ($Ctx.NoVerify) {
    Write-Host ('  ' + (L 'Done. Not checked afterwards (-NoVerify).' 'Klart. Kontrollerades inte efteråt (-NoVerify).')) -ForegroundColor Green
  } else {
    Send-FixarStatus 'verifying' (L "Checking with D.U.B.A.R. that it helped$([char]0x2026)" "Kontrollerar med D.U.B.A.R. att det hjälpte$([char]0x2026)")
    Write-Host ('  ' + (L 'Checking with D.U.B.A.R. that the problem is gone (can take a minute) ...' 'Kontrollerar med D.U.B.A.R. att problemet är borta (kan ta en minut) ...')) -ForegroundColor DarkGray
    $v = Invoke-FixarVerify $Fix.symptom $Ctx.Lang $Ctx.Anonymized ([bool]$script:FixarPinBase)
    if (-not $v.Ok) {
      $err = (L 'could not check afterwards: ' 'kunde inte kontrollera efteråt: ') + $v.Error
      Write-Host ('  ' + (L 'The fix ran, but could not be checked: ' 'Fixen kördes, men kunde inte kontrolleras: ') + $v.Error) -ForegroundColor Yellow
    } else {
      $after = Get-FixarReportKeys $v.Json
      $left = @($Hits | Where-Object { $after -ccontains $_ })
      if ($left.Count) {
        $result = 'still_there'; $err = (L 'still found: ' 'finns kvar: ') + ($left -join ', ')
        Write-Host ('  ' + (L 'The fix ran, but D.U.B.A.R. still finds the problem: ' 'Fixen kördes, men D.U.B.A.R. hittar fortfarande problemet: ') + ($left -join ', ')) -ForegroundColor Red
      } else {
        $item.verified = $true
        Write-Host ('  ' + (L 'Fixed. D.U.B.A.R. no longer finds the problem.' 'Fixat. D.U.B.A.R. hittar inte längre problemet.')) -ForegroundColor Green
      }
    }
  }

  if ($result -eq 'still_there' -or $result -eq 'failed') {
    if ($Fix.undo) {
      $uTitle = (L 'Undo: ' 'Ångra: ') + $title
      $uExplain = L 'The fix did not help. This puts back what it changed.' 'Fixen hjälpte inte. Det här återställer det den ändrade.'
      Show-FixarProposal $Fix @() (L '[undo]' '[ångra]') $uTitle $uExplain $Fix.undo
      $uc = Get-FixarConsent $Fix $uTitle $uExplain $Fix.undo (L 'Undo the fix? [y/N]' 'Ångra fixen? [j/N]')
      $item.undo = [ordered]@{ answer = $uc.Answer; result = 'declined'; error = $uc.Error; nonce = $uc.Nonce }
      if ($uc.Answer -eq 'yes') {
        $u = Invoke-FixarCommand $Fix $Fix.undo
        if ($u.Ok) { $item.undo.result = 'done'; Write-Host ('  ' + (L 'Undone.' 'Ångrat.')) -ForegroundColor Green }
        else { $item.undo.result = 'failed'; $item.undo.error = $u.Error; Write-Host ('  ' + (L 'The undo failed: ' 'Ångra misslyckades: ') + $u.Error) -ForegroundColor Red }
      }
    }
    Write-Host ('  ' + (L 'Stop here and contact IT. Show them the log from F.I.X.A.R. and the D.U.B.A.R. report.' 'Stoppa här och kontakta IT. Visa dem loggen från F.I.X.A.R. och rapporten från D.U.B.A.R.')) -ForegroundColor Red
  }
  & $done $result $err
  return $item
}

function Initialize-FixarLogDir([string]$Dir) {
  $cands = @()
  if ($Dir) { $cands += $Dir } else {
    $cands += (Join-Path (Join-Path $script:FixarToolRoot 'reports') '_fixar')
    try { $d = [Environment]::GetFolderPath('Desktop'); if ($d) { $cands += (Join-Path $d (L 'Fixar-logs' 'Fixar-loggar')) } } catch {}
  }
  foreach ($c in $cands) {
    try {
      # A junction in place of the log folder could send the log, written as admin, somewhere else on the computer
      foreach ($p in @((Split-Path -Parent $c), $c)) {
        if ($p -and (Test-Path -LiteralPath $p) -and ((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'link' }
      }
      New-Item -ItemType Directory -Force -Path $c -ErrorAction Stop | Out-Null
      return (Resolve-Path -LiteralPath $c).ProviderPath
    } catch { continue }
  }
  return $null
}

function Show-FixarHelp {
  Write-Host @'
Usage: FIXAR.ps1 [-Report <results.json or report folder>] [-Library <fixar-library.json>] [-Lang en|sv] [-NoVerify]
                 [-PinUrl http://169.254.x.x:port -Token <token>] [-LogDir <folder>] [-Check]

  F.I.X.A.R. reads a D.U.B.A.R. report and offers fixes for the problems it found. Every fix is explained, the exact
  command is shown, and it runs only if you answer yes (Enter = no). Afterwards D.U.B.A.R. checks the problem again.

  -Report    default: the newest D.U.B.A.R. report in the reports folder on the stick
  -Library   default: fixar-library.json next to FIXAR.ps1
  -Lang      default: the language of the report
  -NoVerify  don't run D.U.B.A.R. again after a fix
  -PinUrl, -Token  D.A.G.A.G. mode: the yes/no is given on the D.A.G.A.G. box instead of in this window
  -LogDir    default: reports\_fixar on the stick (fixar-startup.log goes here too, otherwise to %TEMP%)
  -Check     only check: one line of JSON {"fixable","needs_admin","advice","invalid"}; runs nothing, needs no admin.
             Exit code 10 = nothing to fix, 11 = something can be fixed, 3 = bad input.
  -Answers   TESTS ONLY: scripted answers, e.g. "y,n"

Exit code: 0 = nothing failed, 1 = a fix failed or did not help, 3 = bad input.
In D.A.G.A.G. mode every step is shown on the screen and sent to D.A.G.A.G., and the window waits for Enter at the end.
'@
}

# ---------------------------------------------------------------- main
function Invoke-FixarMain {
  param([string]$Report = '', [string]$Library = '', [string]$Lang = '', [switch]$NoVerify, [string]$Answers,
        [string]$PinUrl = '', [string]$Token = '', [string]$LogDir = '', [switch]$Check, [switch]$Help)
  $uiSv = $false
  try { $uiSv = ((Get-UICulture).TwoLetterISOLanguageName -eq 'sv') } catch {}
  $script:Sv = $(if ($Lang) { $Lang -eq 'sv' } else { $uiSv })
  if ($Help) { Show-FixarHelp; return 0 }

  # ---- arguments
  if ($PinUrl -or $Token) {
    $base = Test-FixarPinUrl $PinUrl
    if (-not $base) { return (Stop-FixarInput (L "-PinUrl must look like http://169.254.1.1:8080 (no path): '$PinUrl'" "-PinUrl ska se ut som http://169.254.1.1:8080 (utan sökväg): '$PinUrl'")) }
    if ($Token -notmatch '^[\x21-\x7E]{8,512}$') { return (Stop-FixarInput (L 'D.A.G.A.G. mode needs -Token (the token shown on D.A.G.A.G.).' 'D.A.G.A.G.-läget behöver -Token (token som visas i D.A.G.A.G.).')) }
    $script:FixarPinBase = $base; $script:FixarPinToken = $Token
    if ($PSVersionTable.PSVersion.Major -lt 7) { try { [Net.WebRequest]::DefaultWebProxy = New-Object Net.WebProxy } catch {} }   # straight to Pin, never via a proxy
    if ($PSBoundParameters.ContainsKey('Answers')) { return (Stop-FixarInput (L '-Answers cannot be used in D.A.G.A.G. mode: the answers come from D.A.G.A.G.' '-Answers går inte att använda i D.A.G.A.G.-läget: svaren kommer från D.A.G.A.G.')) }
  }
  if (-not $Check) {
    Send-FixarStatus 'starting' (L 'F.I.X.A.R. is starting.' 'F.I.X.A.R. startar.')
    Send-FixarStatus 'checking' (L 'Reading the D.U.B.A.R. report and the fix library.' 'Läser rapporten från D.U.B.A.R. och fixbiblioteket.')
  }
  if ($PSBoundParameters.ContainsKey('Answers')) {
    $script:FixarAnswerQueue = New-Object 'System.Collections.Generic.Queue[string]'
    foreach ($a in ("$Answers" -split ',')) { $script:FixarAnswerQueue.Enqueue($a.Trim()) }
  }

  # ---- report
  $reportPath = $Report
  if (-not $reportPath) { $reportPath = Find-FixarNewestReport }
  elseif (Test-Path -LiteralPath $reportPath -PathType Container) { $reportPath = Join-Path $reportPath 'results.json' }
  if (-not $reportPath -or -not (Test-Path -LiteralPath $reportPath -PathType Leaf)) {
    return (Stop-FixarInput (L 'No D.U.B.A.R. report found. Run D.U.B.A.R. first, or give the report with -Report.' 'Hittade ingen rapport från D.U.B.A.R. Kör D.U.B.A.R. först, eller ange rapporten med -Report.'))
  }
  $reportPath = (Resolve-Path -LiteralPath $reportPath).ProviderPath
  try { $rep = [IO.File]::ReadAllText($reportPath, [Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop } catch { $rep = $null }
  if (-not (Test-FixarIsObject $rep) -or "$($rep.tool)" -ne 'DUBAR' -or -not $rep.PSObject.Properties['findings']) {
    return (Stop-FixarInput (L "This is not a readable D.U.B.A.R. results.json: $reportPath" "Det här är ingen läsbar results.json från D.U.B.A.R.: $reportPath"))
  }
  if (-not $Lang) { $script:Sv = $(if ("$($rep.language)" -eq 'sv' -or "$($rep.language)" -eq 'en') { "$($rep.language)" -eq 'sv' } else { $uiSv }) }
  $lang2 = $(if ($script:Sv) { 'sv' } else { 'en' })
  $anon = ($rep.PSObject.Properties['anonymized'] -and $rep.anonymized -eq $true)
  if (-not $anon -and $env:COMPUTERNAME -and $rep.computer -and "$($rep.computer)" -ne $env:COMPUTERNAME) {
    return (Stop-FixarInput (L "The report is from another computer ($($rep.computer)). Run D.U.B.A.R. on this computer first." "Rapporten är från en annan dator ($($rep.computer)). Kör D.U.B.A.R. på den här datorn först."))
  }
  $repVer = $null
  if (-not $Check -and [version]::TryParse("$($rep.version)", [ref]$repVer) -and $repVer -lt [version]'1.7') {
    Write-Host (L "  The report is from D.U.B.A.R. $($rep.version). F.I.X.A.R. needs 1.7 or later for most fixes." "  Rapporten är från D.U.B.A.R. $($rep.version). F.I.X.A.R. behöver 1.7 eller senare för de flesta fixarna.") -ForegroundColor Yellow
  }
  $age = (Get-Date) - (Get-Item -LiteralPath $reportPath).LastWriteTime
  if (-not $Check -and $age.TotalHours -gt 24) { Write-Host ((L '  The report is {0:N0} days old. Running D.U.B.A.R. again first gives a fresher picture.' '  Rapporten är {0:N0} dagar gammal. Kör gärna D.U.B.A.R. igen först, så blir bilden färskare.') -f $age.TotalDays) -ForegroundColor Yellow }

  # ---- library
  if (-not $Library) { $Library = Join-Path $script:FixarDir 'fixar-library.json' }
  $lib = Read-FixarLibrary $Library
  if (-not $lib.Ok) { return (Stop-FixarInput $lib.Error) }

  # ---- match
  $keys = Get-FixarReportKeys $rep
  $runnable = New-Object System.Collections.ArrayList
  $advice = New-Object System.Collections.ArrayList
  foreach ($f in $lib.Fixes) {
    $hits = @($f.matches | Where-Object { $keys -ccontains $_ })
    if (-not $hits.Count) { continue }
    if ($f.risk -ceq 'low') { $null = $runnable.Add(@{ Fix = $f; Hits = $hits }) } else { $null = $advice.Add(@{ Fix = $f; Hits = $hits }) }
  }
  # What can really be offered: in D.A.G.A.G. mode renewing the IP is never proposed (it would cut the cable to Pin)
  $offer = @($runnable | Where-Object { -not ($script:FixarPinBase -and ($_.Hits -contains 'pattern:net-apipa')) })
  $offerText = $(if ($offer.Count -eq 1) { L '1 fix can be done.' '1 fix kan göras.' } else { (L '{0} fixes can be done.' '{0} fixar kan göras.') -f $offer.Count })

  if ($Check) {
    $res = [ordered]@{ fixable = $offer.Count; needs_admin = [bool](@($offer | Where-Object { $_.Fix.admin -or ($_.Fix.conditions -contains 'admin') }).Count)
                       advice = $advice.Count; invalid = @($lib.Invalid).Count }
    if ($offer.Count) { Send-FixarStatus 'proposals' $offerText } else { Send-FixarStatus 'nothing_to_fix' (L 'Nothing to fix automatically.' 'Inget att fixa automatiskt.') }
    [Console]::Out.WriteLine(($res | ConvertTo-Json -Compress))
    if ($offer.Count) { return 11 } else { return 10 }
  }

  $isAdmin = [bool](Test-FixarAdmin)
  $computer = $(if ($anon) { "$($rep.computer)" } elseif ($env:COMPUTERNAME) { $env:COMPUTERNAME } else { "$($rep.computer)" })
  $logDirFull = Initialize-FixarLogDir $LogDir
  $logBase = $null
  if ($logDirFull) {
    $safe = ($computer -replace '[^A-Za-z0-9_-]', '_')
    $stamp = (Get-Date).ToString('yyyy-MM-dd_HHmmss')
    $logBase = Join-Path $logDirFull "fixar_$($safe)_$stamp"
    $n = 2
    while (Test-Path -LiteralPath "$logBase.json") { $logBase = Join-Path $logDirFull "fixar_$($safe)_$stamp-$n"; $n++ }
  }

  Write-Host ''
  Write-Host (L '  F.I.X.A.R. - fixes for what D.U.B.A.R. found' '  F.I.X.A.R. - fixar för det som D.U.B.A.R. hittade') -ForegroundColor Cyan
  Write-Host (L '  Nothing runs unless you answer yes. Enter = no.' '  Inget körs om du inte svarar ja. Enter = nej.') -ForegroundColor DarkGray
  Write-Host ''
  Write-Host ('  ' + (L 'Report: ' 'Rapport: ') + $reportPath)
  Write-Host ('  ' + (L 'Fix library: version ' 'Fixbibliotek: version ') + $lib.Version + ', SHA256 ' + $lib.Sha256)
  if ($script:FixarPinBase) { Write-Host ('  ' + (L 'D.A.G.A.G. mode: the answers are given on ' 'D.A.G.A.G.-läge: svaren ges i ') + $script:FixarPinBase) -ForegroundColor Cyan }
  if (-not $isAdmin) { Write-Host (L '  Running without admin: fixes that need admin are skipped.' '  Körs utan admin: fixar som kräver admin hoppas över.') -ForegroundColor DarkGray }
  foreach ($bad in $lib.Invalid) { Write-Host ('  ' + (L 'Invalid entry in the library (not used): ' 'Ogiltig post i biblioteket (används inte): ') + "$($bad.id) - $($bad.reason)") -ForegroundColor Yellow }

  $log = [ordered]@{
    tool = 'F.I.X.A.R.'; version = $script:FixarVersion; computer = $computer
    started = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz'); finished = $null
    mode = $(if ($script:FixarPinBase) { 'dagag' } else { 'console' }); language = $lang2; admin = $isAdmin
    report_path = $(if ($anon) { Join-Path (Split-Path -Leaf (Split-Path -Parent $reportPath)) 'results.json' } else { $reportPath })
    report_version = "$($rep.version)"; anonymized = [bool]$anon
    library = [ordered]@{ version = $lib.Version; sha256 = $lib.Sha256 }
    invalid_entries = @($lib.Invalid)
    items = @()
    exit_code = 0
  }
  $ctx = @{ IsAdmin = $isAdmin; Lang = $lang2; Anonymized = [bool]$anon; NoVerify = [bool]$NoVerify; LogBase = $logBase }
  $items = New-Object System.Collections.ArrayList

  if ($offer.Count) { Send-FixarStatus 'proposals' $offerText } else { Send-FixarStatus 'nothing_to_fix' (L 'Nothing to fix automatically.' 'Inget att fixa automatiskt.') }
  if (-not $runnable.Count) {
    Write-Host ''
    Write-Host (L '  Nothing to fix automatically.' '  Inget att fixa automatiskt.') -ForegroundColor Green
  } else {
    Write-Host ''
    if ($runnable.Count -eq 1) { Write-Host (L '  1 fix can be tried. You decide.' '  1 fix kan provas. Du bestämmer.') }
    else { Write-Host ((L '  {0} fixes can be tried. You decide on each one.' '  {0} fixar kan provas. Du bestämmer för var och en.') -f $runnable.Count) }
  }
  $stopped = $false
  $i = 0
  foreach ($r in $runnable) {
    $i++
    if ($stopped) {
      $null = $items.Add([ordered]@{ fix_id = $r.Fix.id; matches = @($r.Hits); answer = $null; result = 'skipped'; error = (L 'not tried: an earlier fix did not help' 'provades inte: en tidigare fix hjälpte inte')
                                     started = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz'); seconds = 0; verified = $false; nonce = $null; undo = $null })
      continue
    }
    $it = Invoke-FixarItem $r.Fix $r.Hits $i $runnable.Count $ctx
    $null = $items.Add($it)
    if ($it.nonce) { Send-FixarPinLog ([ordered]@{ type = 'result'; nonce = $it.nonce; fix_id = $it.fix_id; result = $it.result; error = $it.error }) }
    if ($it.result -eq 'still_there' -or $it.result -eq 'failed') { $stopped = $true }
  }

  if ($advice.Count) {
    Write-Host ''
    Write-Host (L '  Advice (F.I.X.A.R. does not do these, contact IT):' '  Råd (F.I.X.A.R. gör inte de här, kontakta IT):') -ForegroundColor Cyan
    foreach ($r in $advice) {
      Write-Host ('  * ' + (Get-FixarText $r.Fix.title) + ' (' + ($r.Hits -join ', ') + ')')
      Write-Host ('    ' + (Get-FixarText $r.Fix.explain)) -ForegroundColor DarkGray
      $null = $items.Add([ordered]@{ fix_id = $r.Fix.id; matches = @($r.Hits); answer = $null; result = 'not_allowed'; error = $null
                                     started = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz'); seconds = 0; verified = $false; nonce = $null; undo = $null })
    }
  }

  $code = 0
  if (@($items | Where-Object { $_.result -eq 'still_there' -or $_.result -eq 'failed' }).Count) { $code = 1 }
  $log.items = @($items)
  $log.finished = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz')
  $log.exit_code = $code

  # ---- summary and log
  Write-Host ''
  Write-Host (L '  Summary' '  Sammanfattning') -ForegroundColor Cyan
  $txt = @("F.I.X.A.R. $($script:FixarVersion) - $($log.started)", ((L 'Report: ' 'Rapport: ') + $log.report_path), ((L 'Fix library: version ' 'Fixbibliotek: version ') + "$($lib.Version), SHA256 $($lib.Sha256)"), '')
  foreach ($bad in $lib.Invalid) { $txt += ((L 'Invalid entry (not used): ' 'Ogiltig post (används inte): ') + "$($bad.id) - $($bad.reason)") }
  if (-not $items.Count) { $txt += (L 'Nothing to fix automatically.' 'Inget att fixa automatiskt.') }
  foreach ($it in $items) {
    $f = @($lib.Fixes | Where-Object { $_.id -eq $it.fix_id })[0]
    $line = "* $(Get-FixarText $f.title) ($($it.fix_id)): $(Get-FixarResultText $it.result)"
    if ($it.error) { $line += " - $($it.error)" }
    $txt += $line
    Write-Host "  $line" -ForegroundColor $(switch ($it.result) { 'fixed' { 'Green' } 'still_there' { 'Red' } 'failed' { 'Red' } default { 'Gray' } })
  }
  if ($logBase) {
    try {
      [IO.File]::WriteAllText("$logBase.json", ($log | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding($false)))
      [IO.File]::WriteAllText("$logBase.txt", (($txt -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding($true)))
      Write-Host ('  ' + (L 'Log: ' 'Logg: ') + "$logBase.json")
    } catch { Write-Host (L "  Could not write the log: $($_.Exception.Message)" "  Kunde inte skriva loggen: $($_.Exception.Message)") -ForegroundColor Yellow }
  } else { Write-Host (L '  Could not create a log folder; no log was written.' '  Kunde inte skapa en loggmapp; ingen logg skrevs.') -ForegroundColor Yellow }
  if ($script:FixarPinBase) { Send-FixarPinLog ([ordered]@{ type = 'final'; log = $log }) }
  if ($code) { Write-Host (L '  Something did not work. Stop here and contact IT.' '  Något fungerade inte. Stoppa här och kontakta IT.') -ForegroundColor Red }
  $nFixed = @($items | Where-Object { $_.result -eq 'fixed' }).Count
  $nBad = @($items | Where-Object { $_.result -eq 'still_there' -or $_.result -eq 'failed' }).Count
  Send-FixarStatus 'done' ((L 'Done. Fixed: {0}. Did not work: {1}. Not run: {2}.' 'Klart. Fixat: {0}. Fungerade inte: {1}. Kördes inte: {2}.') -f $nFixed, $nBad, ($items.Count - $nFixed - $nBad))
  return $code
}

# Bad input (exit 3): the reason is shown, kept for the error status and the startup log
function Stop-FixarInput([string]$Message) {
  $script:FixarLastError = $Message
  if ($script:FixarCheckMode) { try { [Console]::Error.WriteLine("F.I.X.A.R.: $Message") } catch {} }
  else { Write-Host "  $Message" -ForegroundColor Red }
  return 3
}

function Write-FixarStartupLog([string]$Line) {
  if (-not $script:FixarStartupLog) { return }
  try { [IO.File]::AppendAllText($script:FixarStartupLog, ((Get-Date).ToString('yyyy-MM-ddTHH:mm:ss') + "  $Line`r`n"), (New-Object Text.UTF8Encoding($false))) } catch {}
}

function Initialize-FixarStartupLog([string]$Dir, $Bound) {
  $script:FixarStartupLog = ''
  try {
    if (-not $Dir) { $Dir = [IO.Path]::GetTempPath() }
    New-Item -ItemType Directory -Force -Path $Dir -ErrorAction Stop | Out-Null
    $f = Join-Path $Dir 'fixar-startup.log'
    # never write through a link (written as admin)
    if ((Test-Path -LiteralPath $f) -and ((Get-Item -LiteralPath $f -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { return }
    [IO.File]::WriteAllText($f, '', (New-Object Text.UTF8Encoding($false)))
    $script:FixarStartupLog = $f
  } catch { return }
  $p = foreach ($k in $Bound.Keys) {
    $v = $Bound[$k]
    if ($k -eq 'Token') { "-Token ***" } elseif ($v -is [switch] -or $v -is [bool]) { "-$k" } else { "-$k '$v'" }
  }
  Write-FixarStartupLog "F.I.X.A.R. $($script:FixarVersion) starting. PowerShell $($PSVersionTable.PSVersion), admin: $([bool](Test-FixarAdmin)), user: $(Get-FixarRunAsUser)"
  Write-FixarStartupLog "script: $PSCommandPath"
  Write-FixarStartupLog "parameters: $($p -join ' ')"
}

# A status event: always in the startup log; in D.A.G.A.G. mode also big on the screen and sent to Pin.
# Sending must never stop F.I.X.A.R.
function Send-FixarStatus([string]$Stage, [string]$Text) {
  if ($Text.Length -gt 200) { $Text = $Text.Substring(0, 197) + '...' }
  Write-FixarStartupLog "status $($Stage): $Text"
  if (-not $script:FixarPinBase) { return }
  if (-not $script:FixarCheckMode) {
    $color = $(switch ($Stage) { 'error' { 'Red' } 'done' { 'Green' } default { 'Cyan' } })
    Write-Host ''
    Write-Host ('  ' + ('=' * 64)) -ForegroundColor $color
    Write-Host "  >>  $Text" -ForegroundColor $color
    Write-Host ('  ' + ('=' * 64)) -ForegroundColor $color
  }
  try { $null = Invoke-FixarHttp 'POST' "$($script:FixarPinBase)/pc/fixar/log" ([ordered]@{ type = 'status'; stage = $Stage; text = $Text }) }
  catch { Write-FixarStartupLog "could not send status $($Stage): $($_.Exception.Message)" }
}

# D.A.G.A.G. mode: the window never closes by itself at once. Waits for Enter, at most 5 minutes.
function Wait-FixarClose {
  $script:FixarPauseCount++
  if ($env:FIXAR_NO_PAUSE -eq '1') { return }
  Write-Host ''
  Write-Host (L '  Press Enter to close (the window closes by itself after 5 minutes).' '  Tryck Enter för att stänga (fönstret stängs av sig självt efter 5 minuter).') -ForegroundColor Cyan
  $sw = [Diagnostics.Stopwatch]::StartNew()
  try {
    while ($sw.Elapsed.TotalSeconds -lt $script:FixarPauseSec) {
      if ([Console]::KeyAvailable) { if ([Console]::ReadKey($true).Key -eq 'Enter') { return } }
      else { Start-Sleep -Milliseconds 200 }
    }
  } catch {}   # no keyboard (input redirected): nobody to wait for
}

function Start-Fixar {
  param([string]$Report = '', [string]$Library = '', [string]$Lang = '', [switch]$NoVerify, [string]$Answers,
        [string]$PinUrl = '', [string]$Token = '', [string]$LogDir = '', [switch]$Check, [switch]$Help)
  $ErrorActionPreference = 'Stop'
  $ProgressPreference = 'SilentlyContinue'
  try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
  $script:FixarPinBase = ''; $script:FixarPinToken = ''; $script:FixarAnswerQueue = $null
  $script:FixarCheckMode = [bool]$Check; $script:FixarLastError = ''
  try { $script:Sv = $(if ($Lang) { $Lang -eq 'sv' } else { (Get-UICulture).TwoLetterISOLanguageName -eq 'sv' }) } catch { $script:Sv = $false }
  Initialize-FixarStartupLog $LogDir $PSBoundParameters
  $failed = $false
  try { $code = Invoke-FixarMain @PSBoundParameters }
  catch {
    $failed = $true
    $script:FixarLastError = "$($_.Exception.Message)"
    Write-FixarStartupLog "ERROR: $($_.Exception.Message) $($_.ScriptStackTrace -replace '\r?\n', ' | ')"
    if ($Check) { try { [Console]::Error.WriteLine("F.I.X.A.R.: $($_.Exception.Message)") } catch {}; $code = 3 }
    else { Write-Host (L "  F.I.X.A.R. stopped because of an error: $($_.Exception.Message)" "  F.I.X.A.R. stoppade på grund av ett fel: $($_.Exception.Message)") -ForegroundColor Red; $code = 1 }
  }
  if ($failed -or $code -eq 3) {
    Send-FixarStatus 'error' ((L 'Error: ' 'Fel: ') + $script:FixarLastError)
    if (($PinUrl -or $Token) -and -not $Check) {
      Write-Host ''
      Write-Host (L '  F.I.X.A.R. could not continue. Nothing more was run.' '  F.I.X.A.R. kunde inte fortsätta. Inget mer kördes.') -ForegroundColor Red
      Write-Host ('  ' + $script:FixarLastError) -ForegroundColor Red
      if ($script:FixarStartupLog) { Write-Host ('  ' + (L 'Details: ' 'Detaljer: ') + $script:FixarStartupLog) -ForegroundColor DarkGray }
    }
  }
  Write-FixarStartupLog "exit code $code"
  if (($PinUrl -or $Token) -and -not $Check) { Wait-FixarClose }
  return $code
}

# Dot-sourced (the tests): only define the functions
if ($MyInvocation.InvocationName -eq '.') { return }
try { $exitCode = Start-Fixar @PSBoundParameters }
catch { Write-Host "  F.I.X.A.R.: $($_.Exception.Message)" -ForegroundColor Red; $exitCode = 1 }
exit $exitCode
