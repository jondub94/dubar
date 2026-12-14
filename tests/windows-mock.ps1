<#
  Regression tests for windows/Dubar.ps1 that run anywhere PowerShell 7 runs (Linux CI included).
  The Windows commands the tool reads from (CIM, registry, dsregcmd ...) are replaced by functions that return
  the data for a scenario, then the real script runs and results.json is checked.

  Run:  pwsh -NoProfile -File tests/windows-mock.ps1
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$tmp = Join-Path ([IO.Path]::GetTempPath()) "dubar-test-$PID"
New-Item -ItemType Directory -Force -Path (Join-Path $tmp 'windows') | Out-Null
# Copy of the tool with the current account replaced, so "runs as another account" can be tested off Windows
(Get-Content (Join-Path $root 'windows/Dubar.ps1') -Raw) -replace '\[Security\.Principal\.WindowsIdentity\]::GetCurrent\(\)\.Name', '$global:MockRunAs' -replace '(?m)^\$IsAdmin = .*$', '$IsAdmin = [bool]$global:MockAdmin' -replace 'function Test-Tcp\(', 'function Test-TcpReal(' -replace 'function Test-TcpMany\(', 'function Test-TcpManyReal(' `
  -replace "(?m)^\`$ToolDate = '([^']*)'", '$ToolDate = $(if ($global:Sc.ToolDate) { $global:Sc.ToolDate } else { ''$1'' })' `
  -replace "(?m)^\`$LifecycleUpdated = '([^']*)'", '$LifecycleUpdated = $(if ($global:Sc.LifecycleUpdated) { $global:Sc.LifecycleUpdated } else { ''$1'' })' |
  Set-Content (Join-Path $tmp 'windows/Dubar.ps1') -Encoding utf8BOM

function Invoke-Scenario([hashtable]$Sc, [string]$Lang = 'en') {
  $global:Sc = $Sc
  $global:MockRunAs = $(if ($Sc.RunAs) { $Sc.RunAs } else { 'AzureAD\Alex' })
  $global:MockAdmin = [bool]$Sc.Admin; $global:Started = New-Object System.Collections.ArrayList
  $env:COMPUTERNAME = 'TESTPC'; $env:USERDOMAIN = 'AzureAD'; $env:USERNAME = 'Alex'; $env:TEMP = $tmp; $env:WINDIR = $tmp
  $env:firmware_type = $(if ($Sc.Firmware) { $Sc.Firmware } else { 'UEFI' })
  $env:LOCALAPPDATA = Join-Path $tmp 'la'; $env:APPDATA = Join-Path $tmp 'ad'
  if ($Sc.OneDriveEnv) { $env:OneDriveCommercial = $Sc.OneDriveEnv } else { Remove-Item Env:OneDriveCommercial -ErrorAction SilentlyContinue }
  if (-not $Sc.KeepReports) { Remove-Item (Join-Path $tmp 'reports') -Recurse -Force -ErrorAction SilentlyContinue }
  $a = @{ Symptom = $(if ($Sc.Symptom) { $Sc.Symptom } else { 'all' }); Lang = $Lang; NoOpen = -not $Sc.Open }
  if ($Sc.Anonymize) { $a.Anonymize = $true }
  if ($Sc.DirectCable) { $a.DirectCable = $true }
  & (Join-Path $tmp 'windows/Dubar.ps1') @a *> $null
  $code = $LASTEXITCODE
  $dir = Get-ChildItem (Join-Path $tmp 'reports') -Directory | Where-Object Name -ne '_history' | Sort-Object LastWriteTime | Select-Object -Last 1
  $json = Get-Content (Join-Path $dir.FullName 'results.json') -Raw | ConvertFrom-Json
  [pscustomobject]@{ Exit = $code; Json = $json; Dir = $dir.FullName }
}

# ---------------------------------------------------------------- mocks
function global:Get-CimInstance { param([Parameter(Position = 0)]$ClassName, $Namespace, $Filter)
  switch ($ClassName) {
    'Win32_ComputerSystem'  { [pscustomobject]@{ Manufacturer = $(if ($global:Sc.Vendor) { $global:Sc.Vendor } else { 'LENOVO' }); Model = 'ThinkPad'; PartOfDomain = [bool]$global:Sc.Domain; TotalPhysicalMemory = 16GB; UserName = $global:Sc.Console } }
    'Win32_OperatingSystem' { $b = $(if ($global:Sc.OsBuild) { $global:Sc.OsBuild } else { '26200' }); [pscustomobject]@{ LastBootUpTime = (Get-Date).AddDays(-1); Caption = $(if ($global:Sc.OsCaption) { $global:Sc.OsCaption } else { 'Microsoft Windows 11 Pro' }); Version = "10.0.$b"; BuildNumber = $b; FreePhysicalMemory = 8000000 } }
    'Win32_Processor'       { [pscustomobject]@{ Name = $(if ($global:Sc.Cpu) { $global:Sc.Cpu } else { '11th Gen Intel(R) Core(TM) i5-1145G7 @ 2.60GHz' }) } }
    'Win32_Tpm'             { if ($global:Sc.Admin -and $global:Sc.TpmSpec) { [pscustomobject]@{ SpecVersion = $global:Sc.TpmSpec } } }
    'SoftwareLicensingProduct' { $global:Sc.Esu }
    'Win32_BIOS'            { [pscustomobject]@{ SMBIOSBIOSVersion = 'N1.0'; ReleaseDate = (Get-Date).AddYears($(if ($global:Sc.BiosYearsOld) { -$global:Sc.BiosYearsOld } else { -1 })); SerialNumber = 'TEST123' } }
    'Win32_SystemEnclosure' { [pscustomobject]@{ ChassisTypes = @($(if ($global:Sc.Chassis) { $global:Sc.Chassis } else { 10 })) } }   # 10 = notebook, 3 = desktop
    'Win32_Printer'         { if ($global:Sc.Printers) { $global:Sc.Printers } }
    'Win32_PrintJob'        { }
    'Win32_LogicalDisk'     { [pscustomobject]@{ FreeSpace = 200GB; Size = 500GB } }
    'Win32_PnPEntity'       { [pscustomobject]@{ Name = 'Realtek Audio'; PNPClass = 'MEDIA'; ConfigManagerErrorCode = 0; DeviceID = 'HDAUDIO\1' }; $global:Sc.PnpExtra }
    'Win32_SoundDevice'     { [pscustomobject]@{ Name = 'Realtek Audio'; Status = 'OK' } }
    'Win32_VideoController' { [pscustomobject]@{ Name = 'Intel Iris Xe'; DriverVersion = '31.0'; DriverDate = (Get-Date).AddMonths(-3); CurrentRefreshRate = $(if ($global:Sc.Hz) { $global:Sc.Hz[0] } else { 60 }); MaxRefreshRate = $(if ($global:Sc.Hz) { $global:Sc.Hz[1] } else { 60 }) } }
    # Memory modules: Ram = @(@{ Loc; Bank; Speed; Conf; Part }). Default: one healthy module running at its rated speed.
    'Win32_PhysicalMemory'  { foreach ($m in $(if ($global:Sc.Ram) { $global:Sc.Ram } else { @(@{ Loc = 'Controller0-ChannelA-DIMM0'; Bank = 'BANK 0'; Speed = 3200; Conf = 3200; Part = 'M471A2K43DB1-CWE' }) })) {
        [pscustomobject]@{ DeviceLocator = $m.Loc; BankLabel = $m.Bank; Speed = $m.Speed; ConfiguredClockSpeed = $m.Conf; Capacity = 16GB; Manufacturer = 'Corsair'; PartNumber = $m.Part } } }
  } }
function global:Get-Partition { param($DriveLetter) if ($global:Sc.DiskError) { throw $global:Sc.DiskError }; [pscustomobject]@{ DriveLetter = 'C'; DiskNumber = 0 } }
function global:Get-Disk { param($Number) [pscustomobject]@{ Number = 0; PartitionStyle = $(if ($global:Sc.DiskStyle) { $global:Sc.DiskStyle } else { 'GPT' }) } }
function global:Invoke-CimMethod { }
function global:Get-HotFix { }   # no installed updates; lets the timeline check run so driver events reach the report
function global:dsregcmd {
  "         AzureAdJoined : $(if ($global:Sc.Join -eq 'joined') {'YES'} else {'NO'})"
  "          DomainJoined : $(if ($global:Sc.Domain) {'YES'} else {'NO'})"
  "       WorkplaceJoined : $(if ($global:Sc.Join -eq 'registered') {'YES'} else {'NO'})"
  "            TenantName : Contoso"
  "            AzureAdPrt : $(if ($global:Sc.Prt) {'YES'} else {'NO'})"
  if ($global:Sc.DeviceAuth) { "      DeviceAuthStatus : $($global:Sc.DeviceAuth)" }
  if ($global:Sc.Ngc) { "               NgcSet : YES" }
}
function global:Get-ScheduledTask { param($TaskPath) if ($null -ne $global:Sc.SyncHoursAgo) { [pscustomobject]@{ TaskName = 'Schedule #1' } } }
function global:Get-ScheduledTaskInfo { param([Parameter(ValueFromPipeline)]$InputObject) process { if ($null -ne $global:Sc.SyncHoursAgo) { [pscustomobject]@{ LastRunTime = (Get-Date).AddHours(-$global:Sc.SyncHoursAgo) } } } }
function global:Get-ItemProperty { param([Parameter(Position = 0)]$Path)
  $p = "$Path"
  if ($p -like '*Enrollments\X') { return [pscustomobject]@{ ProviderID = $(if ($global:Sc.MdmProvider) { $global:Sc.MdmProvider } else { 'MS DM Server' }); EnrollmentState = $global:Sc.EnrollState; DiscoveryServiceFullURL = $(if ($global:Sc.ContainsKey('MdmUrl')) { $global:Sc.MdmUrl } else { 'https://enrollment.manage.microsoft.com/enrollmentserver/discovery.svc' }); UPN = 'alex@contoso.com' } }
  if ($p -like '*Group Policy\State\Machine\Extension-List*') { if ($null -ne $global:Sc.GpoDaysAgo) { $ft = (Get-Date).AddDays(-$global:Sc.GpoDaysAgo).ToFileTime(); return [pscustomobject]@{ EndTimeLo = [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]($ft -band 0xFFFFFFFFL)), 0); EndTimeHi = [int]($ft -shr 32) } }; return }
  if ($p -like '*SecureBoot\State') { return [pscustomobject]@{ UEFISecureBootEnabled = $(if ($global:Sc.ContainsKey('SecureBootOn')) { [int]$global:Sc.SecureBootOn } else { 1 }) } }
  if ($p -like '*UpgradeExperienceIndicators\*') { return $global:Sc.Appraiser }
  if ($p -like '*SecureBoot\Servicing') { if ($global:Sc.SbCert) { return [pscustomobject]@{ UEFICA2023Status = $global:Sc.SbCert } }; return }
  if ($p -like '*CurrentVersion\Uninstall*') { if ($global:Sc.Programs) { return $global:Sc.Programs }; return }
  if ($p -like '*ClickToRun\Configuration') { if ($global:Sc.C2R) { return [pscustomobject]@{ VersionToReport = '16.0' } }; return }
  if ($p -like '*OneDrive\Accounts\Business2') { return [pscustomobject]@{ UserEmail = 'alex@contoso.com'; UserFolder = 'C:\Users\Alex\OneDrive - Contoso' } }
  if ($p -like '*Internet Settings') { return [pscustomobject]@{ ProxyEnable = [int]((Get-MockNet).Proxy) } }
  if ($p -like '*User Shell Folders') { return [pscustomobject]@{ Desktop = 'C:\Users\Alex\OneDrive - Contoso\Desktop'; Personal = 'C:\Users\Alex\Documents' } }
}
function global:Get-ChildItem { param([Parameter(Position = 0)][string[]]$Path, [string[]]$LiteralPath, $Filter, [switch]$Recurse, [switch]$File, [switch]$Force, [switch]$Directory)
  $p = "$Path"
  if ($p -like '*\Enrollments') { if ($global:Sc.EnrollState) { return [pscustomobject]@{ PSPath = 'HKLM:\SOFTWARE\Microsoft\Enrollments\X' } }; return }
  if ($p -like '*UpgradeExperienceIndicators') { if ($global:Sc.Appraiser) { return [pscustomobject]@{ PSChildName = 'GE25H2'; PSPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\TargetVersionUpgradeExperienceIndicators\GE25H2' } }; return }
  if ($p -like '*OneDrive\Accounts') { if ($global:Sc.Business2) { return [pscustomobject]@{ PSChildName = 'Business2'; PSPath = 'HKCU:\Software\Microsoft\OneDrive\Accounts\Business2' } }; return }
  if ($p -like 'Cert:*LocalMachine*') { if ($global:Sc.MdmCert) { return [pscustomobject]@{ Subject = 'CN=Device'; Issuer = 'CN=Microsoft Intune MDM Device CA'; NotAfter = (Get-Date).AddDays($(if ($global:Sc.MdmCert -eq 'expired') { -3 } else { 300 })) } }; return }
  if ($p -match '^(HK|Cert:|C:\\)') { return }
  Microsoft.PowerShell.Management\Get-ChildItem @PSBoundParameters }
function global:Get-Process { param([Parameter(Position = 0)]$Name) if ($Name -eq 'OneDrive') { [pscustomobject]@{ Name = 'OneDrive' } } else { Microsoft.PowerShell.Management\Get-Process } }
# ---- network mocks: read from $global:Sc.Net (hashtable), healthy wired network when a scenario sets none.
# Keys: Media 'Wi-Fi'|'Ethernet', Origin 'Dhcp'|'Manual', State 'Preferred'|'Duplicate'|'Invalid', Ip, Prefix, Gateway,
# GatewayMac ('' = not resolved), Dns bool, Probe 'ok'|'portal'|'redirect' (Windows PowerShell 5.1: 302 returned plus a non-terminating error)|'redirect-throw' (PowerShell 7: terminating error with .Response)|'none', Proxy bool, Event4199 bool, ExtraAdapters array
# of ready-made adapter objects, Metric (interface metric of the main adapter), Ping bool, Signal (Wi-Fi %), NetshLang 'en'|'sv',
# Extra (hashtable: a second adapter listed FIRST, index 6; keys Media, Metric, Ip, State, Origin, Gateway), Unreachable
# (host names Test-Tcp refuses). Test-Tcp is mocked here: port 443 answers unless the host is in Unreachable, other ports do not. Extend here when a ladder step needs another cmdlet; all mocks take loose $args.
function global:Get-MockNet {
  $d = @{ Media = 'Ethernet'; Origin = 'Dhcp'; State = 'Preferred'; Ip = '10.0.0.20'; Prefix = 24; Gateway = '10.0.0.1'
          GatewayMac = '00-11-22-33-44-01'; Dns = $true; Probe = 'ok'; Proxy = $false; Event4199 = $false; ExtraAdapters = @(); Metric = 25; Status = 'Up'; Event4199Msg = $null; Ping = $false; Signal = $null; NetshLang = 'en'; Extra = $null; Unreachable = @() }
  if ($global:Sc -and $global:Sc.Net) { foreach ($k in $global:Sc.Net.Keys) { $d[$k] = $global:Sc.Net[$k] } }
  $d
}
function global:ipconfig { 'Windows IP Configuration' }
function global:Get-NetAdapter {
  $n = Get-MockNet
  $wifi = $n.Media -eq 'Wi-Fi'
  if ($n.Extra) {
    $xw = $n.Extra.Media -eq 'Wi-Fi'
    [pscustomobject]@{ Name = $n.Extra.Media; InterfaceDescription = 'Mock second adapter'; InterfaceIndex = 6; Status = 'Up'
                       MediaType = $(if ($xw) { 'Native 802.11' } else { '802.3' }); NdisPhysicalMedium = $(if ($xw) { 9 } else { 14 }); MediaConnectionState = $(if ($n.Extra.Link -eq 'Disconnected') { 'Disconnected' } else { 'Connected' }) }
  }
  [pscustomobject]@{ Name = $(if ($wifi) { 'Wi-Fi' } else { 'Ethernet' }); InterfaceDescription = 'Mock adapter'; InterfaceIndex = 5; Status = $n.Status
                     MediaType = $(if ($wifi) { 'Native 802.11' } else { '802.3' }); NdisPhysicalMedium = $(if ($wifi) { 9 } else { 14 }); MediaConnectionState = $(if ($n.Status -eq 'Up') { 'Connected' } else { 'Disconnected' }) }
  $n.ExtraAdapters
}
function global:Get-MockArg($a, [string]$Name) { for ($i = 0; $i -lt $a.Count - 1; $i++) { if ("$($a[$i])" -eq $Name) { return $a[$i + 1] } } }
function global:Get-NetIPAddress {
  $n = Get-MockNet
  if ("$(Get-MockArg $args '-InterfaceIndex')" -eq '6' -and $n.Extra) {
    $x = $n.Extra
    return [pscustomobject]@{ IPAddress = $x.Ip; PrefixLength = 24; AddressFamily = 'IPv4'; InterfaceIndex = 6; InterfaceAlias = $x.Media
                              AddressState = $(if ($x.State) { $x.State } else { 'Preferred' }); PrefixOrigin = $(if ($x.Origin) { $x.Origin } else { 'Dhcp' }); SuffixOrigin = 'Dhcp' }
  }
  [pscustomobject]@{ IPAddress = $n.Ip; PrefixLength = $n.Prefix; AddressFamily = 'IPv4'; InterfaceIndex = 5; InterfaceAlias = $n.Media
                     AddressState = $n.State; PrefixOrigin = $n.Origin; SuffixOrigin = $n.Origin }
}
function global:Get-NetIPConfiguration {
  $n = Get-MockNet
  [pscustomobject]@{ InterfaceIndex = 5; InterfaceAlias = $n.Media; IPv4Address = [pscustomobject]@{ IPAddress = $n.Ip; PrefixLength = $n.Prefix }
                     IPv4DefaultGateway = $(if ($n.Gateway) { [pscustomobject]@{ NextHop = $n.Gateway } }); DNSServer = [pscustomobject]@{ ServerAddresses = @($n.Gateway) } }
}
function global:Get-NetRoute {
  $n = Get-MockNet
  if ($n.Extra) { [pscustomobject]@{ DestinationPrefix = '0.0.0.0/0'; NextHop = $n.Extra.Gateway; RouteMetric = 0; InterfaceMetric = $n.Extra.Metric; InterfaceIndex = 6; AddressFamily = 'IPv4' } }
  if ($n.Gateway) { [pscustomobject]@{ DestinationPrefix = '0.0.0.0/0'; NextHop = $n.Gateway; RouteMetric = 0; InterfaceMetric = $n.Metric; InterfaceIndex = 5; AddressFamily = 'IPv4' } }
}
function global:Test-Connection { (Get-MockNet).Ping }
function global:Test-Tcp([string]$HostName, [int]$Port, [int]$Ms = 3000) { $port443 = ($Port -eq 443); $port443 -and ((Get-MockNet).Unreachable -notcontains $HostName) }
function global:Test-TcpMany([string[]]$HostNames, [int]$Port, [int]$Ms = 3000) { foreach ($h in $HostNames) { Test-Tcp $h $Port $Ms } }
function global:Get-NetNeighbor {
  $n = Get-MockNet
  if ($n.Gateway) { [pscustomobject]@{ IPAddress = $n.Gateway; LinkLayerAddress = $n.GatewayMac; State = $(if ($n.GatewayMac) { 'Reachable' } else { 'Incomplete' }); InterfaceIndex = 5 } }
}
function global:Resolve-DnsName {
  if ((Get-MockNet).Dns) { [pscustomobject]@{ Name = "$($args | Where-Object { $_ -is [string] -and $_ -notlike '-*' } | Select-Object -First 1)"; Type = 'A'; IPAddress = '192.0.2.10' } }
  else { throw 'DNS name does not exist' }
}
function global:Invoke-WebRequest {
  # Advanced function so -ErrorAction / -ErrorVariable behave like the real cmdlet. Probe 'redirect' is Windows PowerShell 5.1:
  # a 3xx with -MaximumRedirection 0 writes a NON-terminating error AND returns the response (-ErrorAction Stop would lose it).
  # 'redirect-throw' is PowerShell 7 / 4xx-5xx: a terminating error whose exception carries .Response.StatusCode.
  [CmdletBinding()] param([string]$Uri, [string]$Method, [switch]$UseBasicParsing, [int]$TimeoutSec, [int]$MaximumRedirection)
  $n = Get-MockNet
  $u = $Uri
  # the clock check: HEAD https://login.microsoftonline.com answers with a Date header that is ClockSkew seconds behind
  if ($Method -eq 'Head' -and $global:Sc.ContainsKey('ClockSkew')) { return [pscustomobject]@{ StatusCode = 200; Headers = @{ Date = [datetime]::UtcNow.AddSeconds(-$global:Sc.ClockSkew).ToString('r') } } }
  if ($n.Probe -eq 'none') { throw 'Unable to connect to the remote server' }
  if ($n.Probe -eq 'redirect') {
    $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new([Exception]::new('Maximum redirection count exceeded'), 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::InvalidOperation, $u))
    return [pscustomobject]@{ StatusCode = 302; Content = '' }
  }
  if ($n.Probe -eq 'redirect-throw') {
    $ex = [Exception]::new('Response status code does not indicate success: 302')
    $ex | Add-Member -NotePropertyName Response -NotePropertyValue ([pscustomobject]@{ StatusCode = 302 })
    throw $ex
  }
  if ($n.Probe -eq 'portal') { return [pscustomobject]@{ StatusCode = 200; Content = '<html><body>Please sign in to the Wi-Fi network</body></html>' } }
  if ($u -like '*msftconnecttest*') { [pscustomobject]@{ StatusCode = 200; Content = 'Microsoft Connect Test' } }
  elseif ($u -like '*captive.apple*') { [pscustomobject]@{ StatusCode = 200; Content = '<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>' } }
  else { [pscustomobject]@{ StatusCode = 204; Content = '' } }
}
function global:Get-WinEvent { param($FilterHashtable, $LogName, $MaxEvents, [Parameter(ValueFromRemainingArguments)]$Rest)
  # Only the Tcpip address-conflict query (Id 4199) gets an answer; timeline, crash and Intune log queries get nothing.
  $ids = @($FilterHashtable.Id) + @($FilterHashtable.ID)
  # WHEA hardware errors: Whea = @(@{ Id; Level; DaysAgo }). The timeline asks with Level 1,2 only, the WHEA check asks for all levels.
  if ("$($FilterHashtable.ProviderName)" -like '*WHEA*') {
    foreach ($w in @($global:Sc.Whea)) { if ($w -and (-not $FilterHashtable.Level -or @($FilterHashtable.Level) -contains $w.Level)) { [pscustomobject]@{ Id = $w.Id; Level = $w.Level; ProviderName = 'Microsoft-Windows-WHEA-Logger'; TimeCreated = (Get-Date).AddDays(-$w.DaysAgo); Message = "A hardware error has occurred (mock $($w.Id))." } } }
    return
  }
  # Routine noise in the timeline: a Defender definition update an hour before the run (must never be listed as "may be related")
  if ($global:Sc.NoiseEvent -and "$($FilterHashtable.ProviderName)" -like '*WindowsUpdateClient*' -and $ids -contains 19) { return [pscustomobject]@{ Id = 19; TimeCreated = (Get-Date).AddHours(-1); Properties = @([pscustomobject]@{ Value = 'Security Intelligence Update for Microsoft Defender Antivirus - KB2267602 (Version 1.463.279.0)' }) } }
  # Timeline driver installs (UserPnp 20001/20003): one event two hours before the run when the scenario asks for it
  # The USB stick DUBAR runs from adds a driver event of its own every run (must never be listed as "may be related")
  if ($global:Sc.NoiseEvent -and "$($FilterHashtable.ProviderName)" -like '*UserPnp*' -and ($ids -contains 20001 -or $ids -contains 20003)) { [pscustomobject]@{ Id = 20003; ProviderName = 'Microsoft-Windows-UserPnp'; TimeCreated = (Get-Date).AddMinutes(-30); Message = 'Driver Management has concluded the process to add Service WUDFWpdFs for Device Instance ID SWD\WPDBUSENUM\_??_USBSTOR#DISK&VEN_EXAMPLE&PROD_STICK with the following status: 0.' } }
  if ($global:Sc.DriverEvent -and "$($FilterHashtable.ProviderName)" -like '*UserPnp*' -and ($ids -contains 20001 -or $ids -contains 20003)) { return [pscustomobject]@{ Id = 20001; ProviderName = 'Microsoft-Windows-UserPnp'; TimeCreated = (Get-Date).AddHours(-2); Message = "Driver Management concluded the process to install driver netwifi.inf for Device Wi-Fi adapter." } }
  if ($global:Sc.MdmErrors -and "$($FilterHashtable.LogName)" -like '*DeviceManagement*' -and $FilterHashtable.Level -eq 2) { return [pscustomobject]@{ Id = 404; TimeCreated = (Get-Date).AddDays(-1); Message = 'MDM ConfigurationManager: Command failure status.' } }
  if ((Get-MockNet).Event4199 -and $ids -contains 4199) {
    [pscustomobject]@{ Id = 4199; ProviderName = 'Microsoft-Windows-Tcpip'; TimeCreated = (Get-Date).AddDays(-1)
                       Message = $(if ($null -ne (Get-MockNet).Event4199Msg) { (Get-MockNet).Event4199Msg } else { 'The system detected an address conflict for IP address 192.168.1.50 with the system having network hardware address 00-11-22-33-44-99.' }) }
  }
}
function global:netsh {
  $n = Get-MockNet
  $a = "$args"
  if ($a -like '*winhttp*') { if ($n.Proxy) { 'Current WinHTTP proxy settings:'; '    Proxy Server(s) :  proxy.example.com:8080' } else { 'Current WinHTTP proxy settings:'; '    Direct access (no proxy server).' } }
  elseif ($a -like '*wlan*') {
    if ($n.NetshLang -eq 'sv') { '    Namn                   : Wi-Fi'; '    SSID                   : TestNet'; '    Tillstånd              : ansluten'; if ($null -ne $n.Signal) { "    Signal                 : $($n.Signal) %" } }
    else { '    Name                   : Wi-Fi'; '    SSID                   : TestNet'; '    State                  : connected'; if ($null -ne $n.Signal) { "    Signal                 : $($n.Signal) %" } }
  }
}
function global:w32tm { 'Leap Indicator: 0(no warning)' }
function global:Read-Host { '' }
# Services: Services = @{ Spooler = @{ Status = 'Stopped'; StartType = 'Automatic' } }. Services not listed do not exist (no Windows services off Windows).
function global:Get-Service { param($Name, $ErrorAction) if ($Name -and $global:Sc.Services -and $global:Sc.Services.ContainsKey($Name)) { $x = $global:Sc.Services[$Name]; [pscustomobject]@{ Name = $Name; Status = $x.Status; StartType = $x.StartType } } }
function global:Get-AppxPackage { }
function global:Get-PrinterPort { param($Name) if ($global:Sc.PrinterPorts) { [pscustomobject]@{ Name = $Name; PrinterHostAddress = $global:Sc.PrinterPorts[$Name] } } }
# Security cmdlets: only with Security = $true, otherwise they are missing as before (the check then reports that it could not run)
function global:Get-MpComputerStatus { if (-not $global:Sc.Security) { throw 'not available' }; [pscustomobject]@{ RealTimeProtectionEnabled = $true; AntivirusEnabled = $true; AntivirusSignatureAge = 0 } }
function global:Get-NetFirewallProfile { if (-not $global:Sc.Security) { throw 'not available' }; [pscustomobject]@{ Name = 'Domain'; Enabled = $true } }
function global:Get-BitLockerVolume { param($MountPoint) [pscustomobject]@{ ProtectionStatus = 'Off'; VolumeStatus = 'FullyDecrypted'; EncryptionPercentage = 0 } }
function global:Confirm-SecureBootUEFI { param($ErrorAction) if ($global:Sc.LegacyBios) { throw [PlatformNotSupportedException]::new('Cmdlet not supported on this platform: 0xC0000002') }; $true }
function global:Get-Tpm { [pscustomobject]@{ TpmPresent = $true; TpmReady = $true } }
function global:Start-Process { param([Parameter(Position = 0)]$FilePath, $ArgumentList, $Verb, $WindowStyle, [switch]$Wait) [void]$global:Started.Add("$FilePath|$ArgumentList") }
# Background jobs: only the Windows Update search returns something, and only when a scenario has Updates
function global:Start-Job { param($ScriptBlock) if ("$ScriptBlock" -match 'Microsoft\.Update\.Session' -and $global:Sc.Updates) { [pscustomobject]@{ Kind = 'wu' } } }
function global:Wait-Job { param([Parameter(Position = 0)]$Job, $Timeout) $Job }
function global:Receive-Job { param([Parameter(Position = 0)]$Job) if ($Job.Kind -eq 'wu') { $global:Sc.Updates } }
function global:Remove-Job { }

# ---------------------------------------------------------------- tests
$script:fail = 0
function Assert([bool]$Cond, [string]$What) {
  if ($Cond) { Write-Host "  ok   $What" -ForegroundColor Green } else { Write-Host "  FAIL $What" -ForegroundColor Red; $script:fail++ }
}
function Get-Ladder($r, [string]$Id) { @($r.Json.ladders) | Where-Object { $_.id -eq $Id } | Select-Object -First 1 }
function Get-LadderStep($r, [string]$Id, [string]$Step) { @((Get-Ladder $r $Id).steps) | Where-Object { $_.id -eq $Step } | Select-Object -First 1 }
function Find($r, [string]$Title) { @($r.Json.findings | Where-Object { $_.title -eq $Title }) | Select-Object -First 1 }

Write-Host 'Scenario: Entra joined, enrolled, signed in to OneDrive (Business2)'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Business2 = $true }
Assert ($r.Exit -in 0, 1, 2) "exit code is 0-2 (was $($r.Exit))"
Assert (@($r.Json.findings).Count -ge 15) "results.json has every finding ($(@($r.Json.findings).Count))"
Assert ((Get-LadderStep $r 'identity' 'id.2').status -eq 'ok') 'joined computer is OK (id.2)'
Assert ((Get-LadderStep $r 'identity' 'id.3').status -eq 'ok' -and (Get-LadderStep $r 'identity' 'id.5').status -eq 'ok' -and $null -eq (Get-Ladder $r 'identity').failed_at) 'enrolled computer is OK (id.3) and has a PRT (id.5)'
Assert ((Find $r 'OneDrive for work').status -eq 'OK') 'OneDrive found under Business2'
Assert ((Find $r 'OneDrive for work').text -match 'Desktop') 'OneDrive names the folders that are backed up'
Assert (-not (Find $r 'Run as a different account')) 'no warning when run as the signed-in user'

Write-Host 'Scenario: Entra registered (Windows Home / personal), PRT not set'
$r = Invoke-Scenario @{ Join = 'registered'; EnrollState = 1; OneDriveEnv = 'C:\Users\Alex\OneDrive - Contoso' }
Assert ((Get-LadderStep $r 'identity' 'id.2').status -eq 'ok') 'registered computer is not reported as "not joined" (id.2 ok)'
Assert ((Get-LadderStep $r 'identity' 'id.5').status -eq 'n/a' -and $null -eq (Get-Ladder $r 'identity').failed_at) 'PRT is not judged on a registered computer (id.5 n/a)'
Assert ((Find $r 'OneDrive for work').status -eq 'OK') 'OneDrive found via OneDriveCommercial'

Write-Host 'Scenario: half-finished Intune enrollment, run as another account'
$r = Invoke-Scenario @{ Join = 'none'; EnrollState = 6; Console = 'AzureAD\Alex'; RunAs = 'PC\itadmin' }
Assert ((Get-LadderStep $r 'identity' 'id.3').status -eq 'fail' -and (Get-Ladder $r 'identity').cause.pattern -eq 'idm-intune-stale') 'unfinished enrollment is not OK: id.3 fails with idm-intune-stale'
Assert ((Find $r 'Run as a different account').status -eq 'Warning') 'warns when run as another account'
Assert ($r.Json.most_likely_cause -contains 'Run as a different account') '... and puts it among the most likely causes'
Assert ((Get-LadderStep $r 'identity' 'id.1').status -eq 'warn') 'wrong account: id.1 warns'

Write-Host 'Scenario: Swedish report'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1 } -Lang sv
Assert ($r.Json.language -eq 'sv') 'language is sv'
Assert (Test-Path (Join-Path $r.Dir 'rapport.html')) 'rapport.html written'
Assert (Test-Path (Join-Path $r.Dir 'sammanfattning.txt')) 'sammanfattning.txt written'

Write-Host 'Scenario: ladder framework, empty run'
$r = Invoke-Scenario @{ Symptom = 'printer'; Join = 'joined'; Prt = $true; EnrollState = 1 }
Assert (@($r.Json.ladders).Count -eq 0) 'framework: empty run writes no ladders'
Assert ($r.Json.PSObject.Properties.Name -contains 'not_checked') 'framework: results.json has not_checked'
Assert ($r.Json.PSObject.Properties.Name -contains 'detected') 'framework: results.json has detected'
& python3 -c "import json,sys,jsonschema; jsonschema.validate(json.load(open(sys.argv[1], encoding='utf-8')), json.load(open(sys.argv[2], encoding='utf-8')))" (Join-Path $r.Dir 'results.json') (Join-Path $root 'docs/results.schema.json') 2>$null
Assert ($LASTEXITCODE -eq 0) 'framework: results.json validates against docs/results.schema.json'

Write-Host 'Scenario: network ladder (red until the ladders are built)'
# Duplicate address on Wi-Fi with a static IP: stops at net.3 with a known cause
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Net = @{ Media = 'Wi-Fi'; Origin = 'Manual'; State = 'Duplicate'; Ip = '192.168.1.50'; Prefix = 24; Gateway = '192.168.1.1'; GatewayMac = ''; Dns = $false; Probe = 'none'; Proxy = $false; Event4199 = $true } }
Assert ((Get-Ladder $r 'network').failed_at -eq 'net.3') 'IP conflict: network fails at net.3'
Assert ((Get-Ladder $r 'network').cause.pattern -eq 'net-ip-conflict') 'IP conflict: cause is net-ip-conflict'
Assert ($r.Json.most_likely_cause[0] -eq (Get-Ladder $r 'network').cause.title) 'IP conflict: cause is first in most_likely_cause'
Assert ((Get-LadderStep $r 'network' 'net.4').status -eq 'not_tested') 'IP conflict: net.4 not tested after net.3 fails'
# Report sections: ladders, "May be related" and "Not checked" (the IP conflict case with a driver install two hours earlier)
$ipConflict = @{ Join = 'joined'; Prt = $true; EnrollState = 1; DriverEvent = $true; Net = @{ Media = 'Wi-Fi'; Origin = 'Manual'; State = 'Duplicate'; Ip = '192.168.1.50'; Prefix = 24; Gateway = '192.168.1.1'; GatewayMac = ''; Dns = $false; Probe = 'none'; Proxy = $false; Event4199 = $true } }
foreach ($lang in 'en', 'sv') {
  $r = Invoke-Scenario $ipConflict -Lang $lang
  # Enc writes non-ASCII as numeric entities (&#246;), so compare against the decoded text
  $h = [Net.WebUtility]::HtmlDecode([IO.File]::ReadAllText((Join-Path $r.Dir $(if ($lang -eq 'en') { 'report.html' } else { 'rapport.html' })), [Text.Encoding]::UTF8))
  $sm = [IO.File]::ReadAllText((Join-Path $r.Dir $(if ($lang -eq 'en') { 'summary.txt' } else { 'sammanfattning.txt' })), [Text.Encoding]::UTF8)
  if ($lang -eq 'en') {
    Assert ($h -match 'Troubleshooting ladders' -and $h -match 'May be related' -and $h -match '<h2>Not checked</h2>' -and $h -notmatch 'caused') 'report: ladder section, related and not_checked are in report.html'
    Assert ($h -match 'Not tested \(step above failed\)') 'report: steps after the failed one say Not tested (step above failed)'
    Assert ($sm -match 'fails at net\.3' -and $sm -match 'Not checked: \d+') 'report: summary.txt has the failed ladder and the Not checked count'
  } else {
    Assert ($h -match 'Felsökningsstegar' -and $h -match 'Kan hänga ihop' -and $h -match '<h2>Inte kontrollerat</h2>' -and $h -notmatch 'orsakade') 'rapport: stegar, kan hänga ihop och inte kontrollerat finns i rapport.html'
    Assert ($h -match 'Inte testat \(steget ovanför fallerade\)') 'rapport: steg efter det fallerade säger Inte testat'
    Assert ($sm -match 'fel i net\.3' -and $sm -match 'Inte kontrollerat: \d+') 'rapport: sammanfattning.txt har stegen och antalet'
  }
  $iL = $h.IndexOf('<h2>' + $(if ($lang -eq 'en') { 'Troubleshooting ladders' } else { 'Felsökningsstegar' })); $iC = $h.IndexOf('class=''card cause'); $iN = $h.IndexOf('<h2>' + $(if ($lang -eq 'en') { 'Not checked' } else { 'Inte kontrollerat' })); $iA = $h.IndexOf('<h2>' + $(if ($lang -eq 'en') { 'About this computer' } else { 'Om datorn' }))
  Assert ($iC -ge 0 -and $iC -lt $iL -and $iL -lt $h.IndexOf('<h2>' + $(if ($lang -eq 'en') { 'All checks' } else { 'Alla kontroller' })) -and $iA -lt $iN) "report ($lang): section order is cause, ladders ... About this computer, Not checked"
  $rel = $(if ($lang -eq 'en') { 'May be related' } else { 'Kan hänga ihop' })
  Assert (([regex]::Matches($h.Substring(0, $iL), [regex]::Escape($rel))).Count -eq 1) "report ($lang): the related line is shown once under the cause card"
}
# A real run: Wi-Fi disabled in Device Manager, the dock's Ethernet has no cable, and dsregcmd reports the network error 0xd000023c
$wifiDm = @{ Join = 'joined'; Prt = $true; EnrollState = 1; DeviceAuth = 'FAILED. Error: 0xd000023c'; NoiseEvent = $true; DriverEvent = $true
  PnpExtra = @([pscustomobject]@{ Name = 'Intel(R) Wi-Fi 6 AX201 160MHz'; PNPClass = 'Net'; ConfigManagerErrorCode = 22; DeviceID = 'PCI\WIFI' })
  # a device disabled in Device Manager also shows as Disabled in Get-NetAdapter (seen on Windows 11)
  Net = @{ Media = 'Ethernet'; Status = 'Disconnected'
    ExtraAdapters = @([pscustomobject]@{ Name = 'Wi-Fi'; InterfaceDescription = 'Intel(R) Wi-Fi 6 AX201 160MHz'; InterfaceIndex = 7; Status = 'Disabled'; MediaType = 'Native 802.11'; NdisPhysicalMedium = 9; MediaConnectionState = 'Disconnected' }) } }
foreach ($lang in 'en', 'sv') {
  $r = Invoke-Scenario $wifiDm -Lang $lang
  $nl = Get-Ladder $r 'network'
  Assert ($nl.failed_at -eq 'net.2' -and $nl.cause.pattern -eq 'net-wifi-off') "wifi off ($lang): network fails at net.2 with net-wifi-off, not an unknown cause"
  Assert ($nl.cause.text -match 'AX201' -and $nl.cause.fix -match $(if ($lang -eq 'en') { 'Enable device' } else { 'Aktivera enhet' })) "wifi off ($lang): the cause names the adapter and how to enable it in Device Manager"
  Assert ($r.Json.most_likely_cause[0] -eq $nl.cause.title) "wifi off ($lang): Wi-Fi is turned off is the most likely cause"
  Assert ((Get-LadderStep $r 'identity' 'id.5').status -eq 'not_checked') "wifi off ($lang): id.5 is not checked without a network (not a failure)"
  Assert (@($r.Json.not_checked | Where-Object { $_.reason -eq 'no_network' }).Count -eq 1) "wifi off ($lang): not_checked lists id.5 with reason no_network"
  Assert (-not @($r.Json.findings | Where-Object { $_.text -match 'deleted or disabled in Entra|borttagen eller inaktiverad' }).Count) "wifi off ($lang): no finding blames Entra"
  Assert (-not (@($nl.related) -join ' ').Contains('KB2267602') -and (@($nl.related) -join ' ') -match 'netwifi\.inf') "wifi off ($lang): related lists the Wi-Fi driver, not the Defender definition update"
  Assert ((@($nl.related) -join ' ') -notmatch 'USBSTOR') "wifi off ($lang): the USB stick's own driver event is not listed as related"
  Assert ($nl.cause.text -match $(if ($lang -eq 'en') { 'Device Manager' } else { 'Enhetshanteraren' }) -and $nl.cause.text -notmatch 'Network Connections|Nätverksanslutningar') "wifi off ($lang): disabled in Device Manager wins over the Disabled status in Get-NetAdapter"
  Assert ((Get-LadderStep $r 'network' 'net.2').text -match 'Ethernet') "wifi off ($lang): net.2 names the adapter without a cable"
  $dev = @($r.Json.findings | Where-Object { $_.title -match '^(Device with error|Enhet med fel): Intel' })
  Assert ($dev.Count -eq 1 -and -not @($r.Json.most_likely_cause | Where-Object { $_ -match 'AX201' -and $_ -ne $nl.cause.title }).Count) "wifi off ($lang): the Device Manager error for the Wi-Fi adapter is listed under All checks but not repeated among the likely causes"
  & python3 -c "import json,sys,jsonschema; jsonschema.validate(json.load(open(sys.argv[1], encoding='utf-8')), json.load(open(sys.argv[2], encoding='utf-8')))" (Join-Path $r.Dir 'results.json') (Join-Path $root 'docs/results.schema.json') 2>$null
  Assert ($LASTEXITCODE -eq 0) "wifi off ($lang): results.json validates against docs/results.schema.json"
}
# Only the network symptom: the likely causes then have room for the Device Manager error, which the Wi-Fi cause already explains
$r = Invoke-Scenario ($wifiDm + @{ Symptom = 'network' })
Assert (@($r.Json.findings | Where-Object { $_.title -match '^Device with error: Intel' }).Count -eq 1 -and -not @($r.Json.most_likely_cause | Where-Object { $_ -match '^Device with error' }).Count) 'wifi off (network only): the Device Manager error is under All checks, not repeated among the likely causes'
# Windows Hello face recognition and the IR camera disabled in Device Manager, Hello (PIN) set up: face sign-in is a warning, not OK
foreach ($lang in 'en', 'sv') {
  $r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Ngc = $true; Symptom = 'signin'
    PnpExtra = @([pscustomobject]@{ Name = 'Facial Recognition (Windows Hello) Software Device'; PNPClass = 'Biometric'; ConfigManagerErrorCode = 22; DeviceID = 'SWD\FACE' },
                 [pscustomobject]@{ Name = 'Surface IR Camera Front'; PNPClass = 'Camera'; ConfigManagerErrorCode = 22; DeviceID = 'USB\IRCAM' }) } -Lang $lang
  $hf = @($r.Json.findings | Where-Object { $_.title -match 'face or fingerprint is turned off|ansikte eller fingeravtryck är avstängt' }) | Select-Object -First 1
  Assert ($hf -and $hf.status -eq 'Warning' -and $hf.text -match 'Facial Recognition' -and $hf.text -match 'IR Camera') "hello ($lang): face recognition and IR camera disabled give a Windows Hello warning naming both"
  Assert ($r.Json.most_likely_cause -contains $hf.title) "hello ($lang): the warning is among the likely causes for a sign-in problem"
  $dev = @($r.Json.findings | Where-Object { $_.title -match '^(Device with error|Enhet med fel): Facial' })
  Assert ($dev.Count -eq 1 -and -not @($r.Json.most_likely_cause | Where-Object { $_ -match 'Facial Recognition' }).Count) "hello ($lang): the Device Manager error for the same device is listed under All checks but not repeated among the likely causes"
}
# Wi-Fi turned off in Network Connections (Status Disabled), no cable
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Net = @{ Media = 'Ethernet'; Status = 'Disconnected'
  ExtraAdapters = @([pscustomobject]@{ Name = 'Wi-Fi'; InterfaceDescription = 'Intel(R) Wi-Fi 6 AX201 160MHz'; InterfaceIndex = 7; Status = 'Disabled'; MediaType = 'Native 802.11'; NdisPhysicalMedium = 9; MediaConnectionState = 'Disconnected' }) } }
Assert ((Get-Ladder $r 'network').cause.pattern -eq 'net-wifi-off' -and (Get-Ladder $r 'network').cause.fix -match 'Advanced network settings') 'wifi off: disabled in Network Connections gives net-wifi-off with the Settings path'
# Device auth fails with the network error code while the network ladder is fine (a proxy or firewall in the way): no Entra blame
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; DeviceAuth = 'FAILED. Error: 0xd000023c' }
$s5 = Get-LadderStep $r 'identity' 'id.5'
Assert ($s5.status -eq 'fail' -and $s5.text -match 'did not reach Entra' -and $s5.text -notmatch 'deleted or disabled') 'identity: network error code in DeviceAuthStatus is explained as network, not as a deleted device'
# A real deleted/disabled device keeps the Entra explanation
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; DeviceAuth = 'FAILED. Device is either disabled or deleted' }
Assert ((Get-LadderStep $r 'identity' 'id.5').text -match 'deleted or disabled in Entra') 'identity: other DeviceAuthStatus failures still point to Entra'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Symptom = 'printer' }
$h = [IO.File]::ReadAllText((Join-Path $r.Dir 'report.html'), [Text.Encoding]::UTF8)
Assert ($h -match 'Everything was checked\.' -and $h -notmatch 'Troubleshooting ladders') 'report: empty Not checked says Everything was checked, no ladder section without ladders'
# Unknown fault in net.3 (invalid address, no known pattern)
$ok = @{ Join = 'joined'; Prt = $true; EnrollState = 1 }
$r = Invoke-Scenario ($ok + @{ Net = @{ Media = 'Ethernet'; Origin = 'Dhcp'; State = 'Invalid'; Ip = '10.0.0.20'; Prefix = 24; Gateway = '10.0.0.1'; GatewayMac = '00-11-22-33-44-01'; Dns = $true; Probe = 'ok'; Proxy = $false; Event4199 = $false } })
Assert ((Get-Ladder $r 'network').unknown_cause -eq $true) 'unknown fault gives unknown_cause'
Assert ($r.Json.most_likely_cause[0] -like 'Unknown cause in step net.3*') 'unknown fault is named by step'
# Login page without and with a proxy
$portal = @{ Media = 'Wi-Fi'; Origin = 'Dhcp'; State = 'Preferred'; Ip = '10.0.0.20'; Prefix = 24; Gateway = '10.0.0.1'; GatewayMac = '00-11-22-33-44-01'; Dns = $true; Probe = 'portal'; Event4199 = $false }
$r1 = Invoke-Scenario ($ok + @{ Net = ($portal + @{ Proxy = $false }) })
$r2 = Invoke-Scenario ($ok + @{ Net = ($portal + @{ Proxy = $true }) })
Assert ((Get-Ladder $r1 'network').cause.pattern -eq 'net-captive-portal') 'portal without proxy is captive portal'
Assert ((Get-LadderStep $r2 'network' 'net.6').status -eq 'warn' -and -not (Get-Ladder $r2 'network').cause) 'portal behind proxy is only a warning'

Write-Host 'Scenario: network ladder, Review Focus'
function Merge-Net([hashtable]$A, [hashtable]$B) { $m = @{} + $A; foreach ($k in $B.Keys) { $m[$k] = $B[$k] }; $m }
$base = @{ Media = 'Ethernet'; Origin = 'Dhcp'; State = 'Preferred'; Ip = '10.0.0.20'; Prefix = 24; Gateway = '10.0.0.1'; GatewayMac = '00-11-22-33-44-01'; Dns = $true; Probe = 'ok'; Proxy = $false; Event4199 = $false }
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Metric = 10; Extra = @{ Media = 'Wi-Fi'; Metric = 50; Ip = '192.168.1.77'; State = 'Duplicate'; Origin = 'Manual'; Gateway = '192.168.1.1' } }) })
$s1 = Get-LadderStep $r 'network' 'net.1'
Assert ($s1.raw -match 'Ethernet' -and $s1.raw -match 'Wi-Fi') 'two adapters: net.1 raw names both adapters'
Assert ((Get-Ladder $r 'network').failed_at -eq $null -and -not (Get-Ladder $r 'network').cause) 'two adapters: the ladder judges the adapter with the default route (Ethernet), not the Wi-Fi listed first'
Assert ((Get-LadderStep $r 'network' 'net.3').raw -match '10\.0\.0\.20') 'two adapters: net.3 reads the Ethernet address'
# lower metric on Wi-Fi flips the judgement to Wi-Fi
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Metric = 90; Extra = @{ Media = 'Wi-Fi'; Metric = 20; Ip = '192.168.1.77'; State = 'Duplicate'; Origin = 'Manual'; Gateway = '192.168.1.1' } }) })
Assert ((Get-Ladder $r 'network').failed_at -eq 'net.3' -and (Get-Ladder $r 'network').cause.pattern -eq 'net-ip-conflict') 'two adapters: lowest metric wins, Wi-Fi judged when it has the default route'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Origin = 'Manual' }) })
Assert ((Get-LadderStep $r 'network' 'net.3').status -eq 'ok' -and -not (Get-Ladder $r 'network').cause) 'static IP on Ethernet is ok'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Media = 'Wi-Fi'; Origin = 'Manual' }) })
Assert ((Get-LadderStep $r 'network' 'net.3').status -eq 'warn' -and (Get-Ladder $r 'network').cause.pattern -eq 'net-static-ip-wifi') 'static IP on Wi-Fi is a warning with net-static-ip-wifi'
Assert ($null -eq (Get-Ladder $r 'network').failed_at) 'static IP on Wi-Fi: ladder does not fail'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Gateway = ''; GatewayMac = '' }) })
Assert ((Get-LadderStep $r 'network' 'net.4').status -eq 'n/a' -and $null -eq (Get-Ladder $r 'network').failed_at) 'no IPv4 gateway but probes ok: net.4 n/a, ladder not failed'
Assert ((Get-LadderStep $r 'network' 'net.6').status -eq 'ok') 'no IPv4 gateway but probes ok: net.6 ok'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Origin = 'Manual'; Ip = '192.168.5.20'; Gateway = '10.0.0.1'; GatewayMac = ''; Probe = 'none' }) })
Assert ((Get-Ladder $r 'network').failed_at -eq 'net.4' -and (Get-Ladder $r 'network').cause.pattern -eq 'net-static-wrong-subnet') 'static IP with gateway outside the subnet: net-static-wrong-subnet'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Gateway = '10.0.0.1'; GatewayMac = ''; Ping = $true }) })
Assert ((Get-LadderStep $r 'network' 'net.4').status -eq 'ok') 'gateway without MAC but ping answers: net.4 ok'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Dns = $false }) })
Assert ((Get-Ladder $r 'network').failed_at -eq 'net.5' -and (Get-Ladder $r 'network').cause.pattern -eq 'net-dns-fail') 'DNS fail: net.5 with net-dns-fail'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Ip = '169.254.7.7'; Gateway = ''; GatewayMac = ''; Probe = 'none' }) })
Assert ((Get-Ladder $r 'network').failed_at -eq 'net.3' -and (Get-Ladder $r 'network').cause.pattern -eq 'net-apipa') 'APIPA address: net-apipa'
# Direct cable to a D.A.G.A.G. box (-DirectCable): an APIPA address and no DHCP, gateway or internet are expected
$apipaNet = Merge-Net $base @{ Ip = '169.254.7.7'; Gateway = ''; GatewayMac = ''; Probe = 'none'; Dns = $false }
$r = Invoke-Scenario ($ok + @{ DirectCable = $true; Net = $apipaNet })
$dl = Get-Ladder $r 'network'
Assert ($dl.failed_at -eq 'net.3' -and (Get-LadderStep $r 'network' 'net.3').status -eq 'fail') 'direct cable + APIPA: the ladder still shows where it breaks (net.3 fail)'
$dn = @($r.Json.findings | Where-Object { $_.area -eq 'Network' -and $_.title -ne 'Proxy or VPN' })
Assert ($dn.Count -ge 2 -and -not @($dn | Where-Object { $_.status -in 'Error', 'Warning' }).Count -and -not @($dn | Where-Object { $_.status -ne 'Info' }).Count) 'direct cable + APIPA: every network finding is Info, no Error or Warning'
Assert (@($dn | Where-Object { $_.text -like '(Direct cable to D.A.G.A.G.: no DHCP or internet is expected.)*' }).Count -eq $dn.Count) 'direct cable + APIPA: the findings start with the direct-cable note'
Assert (-not @($r.Json.most_likely_cause | Where-Object { $_ -match 'IP address|Unknown cause|DHCP' }).Count) 'direct cable + APIPA: not in most_likely_cause'
$r2 = Invoke-Scenario ($ok + @{ DirectCable = $true; Symptom = 'network'; Net = $apipaNet })
Assert ($r2.Exit -eq 0 -and $r2.Json.overall -eq 'OK') "direct cable + APIPA (network only): overall is OK, exit 0 (was $($r2.Exit), $($r2.Json.overall))"
$r2 = Invoke-Scenario ($ok + @{ DirectCable = $true; Symptom = 'network'; Net = $apipaNet }) 'sv'
Assert (@($r2.Json.findings | Where-Object { $_.text -like '(Direktkabel till D.A.G.A.G.: ingen DHCP eller internet är väntat.)*' }).Count -ge 2) 'direct cable (sv): the note is Swedish'
$r2 = Invoke-Scenario ($ok + @{ DirectCable = $true; Symptom = 'network'; Net = (Merge-Net $base @{ Gateway = ''; GatewayMac = ''; Probe = 'none'; Dns = $false }) })
Assert ((Get-Ladder $r2 'network').failed_at -eq 'net.4' -and $r2.Exit -eq 0) 'direct cable + address but no gateway: net.4 break is Info, exit 0'
$r2 = Invoke-Scenario ($ok + @{ DirectCable = $true; Symptom = 'network'; Net = (Merge-Net $base @{ Status = 'Down' }) })
Assert ((Get-Ladder $r2 'network').failed_at -eq 'net.2' -and $r2.Exit -eq 2) 'direct cable but no cable (net.2): still an Error'
$r2 = Invoke-Scenario ($ok + @{ DirectCable = $true; Symptom = 'network'; Net = (Merge-Net $base @{ Dns = $false }) })
Assert ((Get-Ladder $r2 'network').failed_at -eq 'net.5' -and $r2.Exit -eq 2) 'direct cable with a normal address and gateway: a DNS failure is still an Error'
$r = Invoke-Scenario ($ok + @{ Net = $apipaNet })
Assert ((Get-Ladder $r 'network').failed_at -eq 'net.3' -and $r.Json.most_likely_cause[0] -eq (Get-Ladder $r 'network').cause.title -and @($r.Json.findings | Where-Object { $_.area -eq 'Network' -and $_.status -eq 'Error' }).Count -ge 1) 'without -DirectCable an APIPA address is unchanged: Error and first among the likely causes'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Event4199 = $true; Ip = '192.168.1.50' }) })
Assert ((Get-LadderStep $r 'network' 'net.3').status -eq 'warn' -and (Get-Ladder $r 'network').cause.pattern -eq 'net-ip-conflict') 'event 4199 for the current IP: warning with net-ip-conflict'
Assert ((Get-Ladder $r 'network').cause.text -match '00-11-22-33-44-99') 'event 4199: cause names the other MAC address'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Event4199 = $true }) })
Assert (-not (Get-Ladder $r 'network').cause) 'event 4199 for another IP address is not this computer''s conflict'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Proxy = $true; Unreachable = @('login.microsoftonline.com') }) })
Assert ((Get-Ladder $r 'network').failed_at -eq 'net.7' -and (Get-Ladder $r 'network').cause.pattern -eq 'net-proxy-vpn') 'service unreachable behind proxy: net-proxy-vpn at net.7'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Unreachable = @('login.microsoftonline.com') }) })
Assert ((Get-Ladder $r 'network').failed_at -eq 'net.7' -and (Get-Ladder $r 'network').unknown_cause) 'service unreachable without proxy: unknown cause at net.7'
$r = Invoke-Scenario (@{ Join = 'none'; RunAs = 'TESTPC\alex'; Net = $base })
Assert ((Get-LadderStep $r 'network' 'net.7').status -eq 'n/a') 'no known cloud service: net.7 n/a'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Media = 'Wi-Fi'; Signal = 30 }) })
Assert ((Get-LadderStep $r 'network' 'net.2').status -eq 'warn' -and $null -eq (Get-Ladder $r 'network').failed_at) 'weak Wi-Fi signal: net.2 warn'
# Swedish Windows: netsh text is Swedish, verdicts are identical
$en = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Media = 'Wi-Fi'; Signal = 80; NetshLang = 'en' }) })
$sv = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Media = 'Wi-Fi'; Signal = 80; NetshLang = 'sv' }) }) -Lang sv
$stEn = (@((Get-Ladder $en 'network').steps) | ForEach-Object { "$($_.id)=$($_.status)" }) -join ','
$stSv = (@((Get-Ladder $sv 'network').steps) | ForEach-Object { "$($_.id)=$($_.status)" }) -join ','
Assert ($stEn -eq $stSv -and $stEn -match 'net\.2=ok') "Swedish netsh output does not change the verdict ($stSv)"
$sv2 = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Media = 'Wi-Fi'; Signal = 30; NetshLang = 'sv' }) }) -Lang sv
Assert ((Get-LadderStep $sv2 'network' 'net.2').status -eq 'warn' -and (Get-LadderStep $sv2 'network' 'net.2').text -match 'TestNet') 'Swedish netsh: signal and SSID still read'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Media = 'Wi-Fi'; Origin = 'Manual'; State = 'Duplicate'; Dns = $false; Probe = 'none'; Gateway = '10.0.0.1'; GatewayMac = ''; Event4199 = $true; Ip = '10.0.0.20' }) })
Assert ($r.Json.most_likely_cause[0] -eq (Get-Ladder $r 'network').cause.title -and @($r.Json.most_likely_cause | Where-Object { $_ -eq 'Valid IP address' }).Count -eq 0) 'ladder with a cause: its step finding is not repeated in most_likely_cause'

Write-Host 'Scenario: network ladder, fix round 1'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Media = 'Wi-Fi'; Probe = 'redirect' }) })
Assert ((Get-Ladder $r 'network').cause.pattern -eq 'net-captive-portal' -and (Get-LadderStep $r 'network' 'net.6').status -eq 'fail') 'probe 302 is a sign-in page, not offline'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Media = 'Wi-Fi'; Probe = 'redirect-throw' }) })
Assert ((Get-Ladder $r 'network').cause.pattern -eq 'net-captive-portal') 'probe 302 thrown with .Response (PowerShell 7) is also a sign-in page'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Status = 'Disconnected'; Gateway = ''; GatewayMac = ''; Probe = 'none'; Dns = $false }) })
Assert ((Get-LadderStep $r 'network' 'net.1').status -eq 'ok' -and (Get-Ladder $r 'network').failed_at -eq 'net.2') 'unplugged cable fails at net.2'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Media = 'Wi-Fi'; Origin = 'Manual'; GatewayMac = ''; Probe = 'none' }) })
$l = Get-Ladder $r 'network'
Assert ($l.failed_at -eq 'net.4' -and $l.unknown_cause -and $r.Json.most_likely_cause[0] -match 'Unknown cause in step net.4') 'static IP on Wi-Fi + dead gateway: unknown cause at net.4'
Assert (@($r.Json.findings | Where-Object { $_.title -like 'Unknown cause in step net.4*' -and $_.text -match 'May be related: Fixed IP address on Wi-Fi' }).Count -eq 1) 'static IP on Wi-Fi + dead gateway keeps the static-IP hint (May be related)'
$r = Invoke-Scenario ($ok + @{ Symptom = 'network'; Net = (Merge-Net $base @{ Media = 'Wi-Fi'; Origin = 'Manual'; GatewayMac = ''; Probe = 'none' }) })
Assert (@($r.Json.most_likely_cause) -contains 'Valid IP address') 'static IP warn finding stays eligible for most_likely_cause (not covered)'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Probe = 'none'; Proxy = $true }) })
$l = Get-Ladder $r 'network'
Assert ((Get-LadderStep $r 'network' 'net.6').status -eq 'not_checked' -and $null -eq $l.failed_at -and (Get-LadderStep $r 'network' 'net.7').status -eq 'ok') 'probes blocked by proxy but services answer gives net.6 not_checked, ladder not failed'
Assert (@($r.Json.not_checked | Where-Object { $_.reason -eq 'timeout' }).Count -ge 1) 'probes blocked by proxy: listed in not_checked'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Probe = 'none'; Proxy = $true; Unreachable = @('login.microsoftonline.com') }) })
Assert ((Get-Ladder $r 'network').failed_at -eq 'net.6') 'probes blocked and a service fails too: net.6 fails'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Event4199 = $true; Event4199Msg = 'The system detected an address conflict with the system having network hardware address 00-11-22-33-44-99.' }) })
Assert (-not (Get-Ladder $r 'network').cause -and (Get-LadderStep $r 'network' 'net.3').status -eq 'ok') '4199 without readable IP alone is not a conflict'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Event4199 = $true; Event4199Msg = 'The system detected an address conflict with the system having network hardware address 00-11-22-33-44-99.'; State = 'Duplicate' }) })
Assert ((Get-Ladder $r 'network').cause.pattern -eq 'net-ip-conflict') '4199 without readable IP plus Duplicate is a conflict'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Gateway = ''; GatewayMac = ''; Probe = 'portal' }) })
Assert ((Get-LadderStep $r 'network' 'net.4').status -eq 'fail') 'no IPv4 gateway with a sign-in page is not "internet works"'
$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Dns = $false; Probe = 'ok' }) })
Assert ((Get-LadderStep $r 'network' 'net.6').status -eq 'not_tested') 'DNS fails: probes are not run, net.6 not tested'

$r = Invoke-Scenario ($ok + @{ Net = (Merge-Net $base @{ Probe = 'none' }) })
Assert ((Get-LadderStep $r 'network' 'net.6').status -eq 'not_checked' -and $null -eq (Get-Ladder $r 'network').failed_at -and @($r.Json.not_checked | Where-Object { $_.reason -eq 'timeout' }).Count -ge 1) 'port 80 blocked but services answer gives net.6 not_checked'

Write-Host 'Scenario: identity ladder'
$okj = @{ Join = 'joined'; Prt = $true; EnrollState = 1 }
$r = Invoke-Scenario @{ Join = 'none'; EnrollState = 1 }
$l = Get-Ladder $r 'identity'
Assert ($l.failed_at -eq 'id.2' -and $l.cause.pattern -eq 'idm-intune-mdm-only') 'identity: Alex case (MDM only) fails at id.2 with idm-intune-mdm-only'
Assert ((Get-LadderStep $r 'identity' 'id.3').status -eq 'not_tested') 'identity: id.3 not tested after id.2 fails'
Assert ($r.Json.most_likely_cause[0] -eq $l.cause.title) 'identity: Alex cause is first in most_likely_cause'
$r = Invoke-Scenario @{ Join = 'registered'; EnrollState = 1 }
Assert ($null -eq (Get-Ladder $r 'identity').failed_at -and (@((Get-Ladder $r 'identity').steps | ForEach-Object { $_.status }) -join ',') -eq 'ok,ok,ok,ok,n/a') 'identity: registered + Intune passes (ok,ok,ok,ok,n/a)'
$r = Invoke-Scenario @{ Join = 'none'; EnrollState = 6 }
Assert ((Get-Ladder $r 'identity').failed_at -eq 'id.3' -and (Get-Ladder $r 'identity').cause.pattern -eq 'idm-intune-stale') 'identity: stale enrollment fails at id.3'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $false; EnrollState = 1 }
Assert ((Get-Ladder $r 'identity').failed_at -eq 'id.5' -and (Get-Ladder $r 'identity').cause.pattern -eq 'idm-entra-no-prt') 'identity: joined without PRT fails at id.5'
$r = Invoke-Scenario ($okj + @{ ClockSkew = 700 })
Assert ((Get-Ladder $r 'identity').failed_at -eq 'id.5' -and (Get-Ladder $r 'identity').cause.pattern -eq 'idm-clock-skew') 'identity: clock 700 s off fails at id.5 with idm-clock-skew'
Assert (@($r.Json.most_likely_cause | Where-Object { $_ -match 'clock|Clock' }).Count -eq 1) 'identity: the clock is named once among the likely causes (ladder cause, not the clock finding too)'
Assert ((Find $r 'Clock is correct').status -eq 'Error') 'identity: the clock check keeps its own finding'
$r = Invoke-Scenario ($okj + @{ ClockSkew = 100 })
Assert ((Get-LadderStep $r 'identity' 'id.5').status -eq 'warn' -and $null -eq (Get-Ladder $r 'identity').failed_at) 'identity: clock 100 s off warns at id.5'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $false; EnrollState = 1; ClockSkew = 700 }
Assert ((Get-Ladder $r 'identity').cause.pattern -eq 'idm-clock-skew') 'identity: clock skew is named before the missing PRT'
$r = Invoke-Scenario $okj
Assert (@($r.Json.not_checked | Where-Object { $_.what -eq 'Compliance and Conditional Access' -and $_.reason -eq 'cloud' }).Count -eq 1) 'identity: compliance is always in not_checked with reason cloud'
$rs = Invoke-Scenario $okj -Lang sv
Assert (@($rs.Json.not_checked | Where-Object { $_.what -eq 'Efterlevnad och villkorsstyrd åtkomst' }).Count -eq 1) 'identity: compliance entry follows the language'
Assert ((Find $r 'Computer is compliant') -eq $null -and $r.Json.findings.Count -gt 0 -and -not ($r.Json.findings | Where-Object { $_.text -match 'compliant' -and $_.status -eq 'OK' })) 'identity: DUBAR never says the computer is compliant'
$r = Invoke-Scenario @{ Join = 'none'; RunAs = 'TESTPC\alex' }
Assert (@($r.Json.not_checked | Where-Object { $_.what -like 'Compliance*' }).Count -eq 0 -and (Get-LadderStep $r 'identity' 'id.3').status -eq 'n/a' -and (Get-LadderStep $r 'identity' 'id.4').status -eq 'n/a') 'identity: no management gives n/a and no compliance entry'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Console = 'AzureAD\Alex'; RunAs = 'PC\itadmin' }
$l = Get-Ladder $r 'identity'
Assert ((Get-LadderStep $r 'identity' 'id.1').status -eq 'warn' -and $l.cause.pattern -eq 'idm-wrong-account') 'identity: wrong account warns at id.1 with idm-wrong-account'
Assert ($r.Json.most_likely_cause[0] -eq 'Run as a different account' -and @($r.Json.most_likely_cause | Where-Object { $_ -eq 'Run as a different account' }).Count -eq 1) 'identity: wrong account is first cause and not repeated'
Assert (@($r.Json.most_likely_cause | Where-Object { $_ -eq 'Signed-in account' }).Count -eq 0) 'identity: the id.1 step finding is not repeated among the likely causes'
Assert (@($r.Json.not_checked | Where-Object { $_.reason -eq 'other_account' }).Count -ge 4) 'identity: wrong account puts id.2-id.5 in not_checked with reason other_account'
$r = Invoke-Scenario @{ Join = 'none'; EnrollState = 1; Console = 'AzureAD\Alex'; RunAs = 'PC\itadmin' }
Assert ($r.Json.most_likely_cause[0] -eq 'Run as a different account' -and (Get-Ladder $r 'identity').cause.pattern -eq 'idm-intune-mdm-only') 'identity: wrong account stays first even when a step has its own cause'
Assert (@($r.Json.most_likely_cause | Where-Object { $_ -eq 'Signed-in account' }).Count -eq 0) 'identity: wrong account + step cause: id.1 finding still not repeated'
$r = Invoke-Scenario ($okj + @{ SyncHoursAgo = 2; MdmCert = 'expired'; Console = 'AzureAD\Alex'; RunAs = 'PC\itadmin' })
$l = Get-Ladder $r 'identity'
Assert ($l.failed_at -eq 'id.4' -and $l.cause.pattern -ne 'idm-wrong-account' -and $l.unknown_cause -eq $true) 'wrong account + expired MDM cert still shows the id.4 failure'
Assert ($r.Json.most_likely_cause[0] -eq 'Run as a different account' -and @($r.Json.most_likely_cause | Where-Object { $_ -like 'Unknown cause in step id.4*' }).Count -eq 1) 'wrong account + expired MDM cert: unknown cause in id.4 follows the wrong-account warning'
$r = Invoke-Scenario ($okj + @{ Symptom = 'signin'; SyncHoursAgo = 100; Console = 'AzureAD\Alex'; RunAs = 'PC\itadmin' })
Assert (@($r.Json.most_likely_cause | Where-Object { $_ -eq 'Management works locally' }).Count -eq 1) 'wrong account + stale sync: the id.4 warning stays among the likely causes'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $false; EnrollState = 1; Console = 'AzureAD\Alex'; RunAs = 'PC\itadmin' }
Assert ((Get-Ladder $r 'identity').cause.pattern -ne 'idm-entra-no-prt' -and (Get-LadderStep $r 'identity' 'id.5').status -ne 'fail') 'wrong account on joined PC without PRT does not blame the PRT'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $false; EnrollState = 1; ClockSkew = 700; Console = 'AzureAD\Alex'; RunAs = 'PC\itadmin' }
Assert ((Get-Ladder $r 'identity').cause.pattern -eq 'idm-clock-skew') 'wrong account: clock skew still fails id.5'
$r = Invoke-Scenario $okj
Assert ((Get-LadderStep $r 'identity' 'id.3').text -match 'alex@contoso\.com') 'identity: id.3 names the enrollment UPN'
$r = Invoke-Scenario ($okj + @{ SyncHoursAgo = 100 })
Assert ((Get-LadderStep $r 'identity' 'id.4').status -eq 'warn') 'identity: last sync older than 48 h warns at id.4'
$r = Invoke-Scenario ($okj + @{ SyncHoursAgo = 2 })
Assert ((Get-LadderStep $r 'identity' 'id.4').status -eq 'ok') 'identity: recent sync is ok at id.4'
$r = Invoke-Scenario ($okj + @{ SyncHoursAgo = 2; MdmErrors = $true })
Assert ((Get-LadderStep $r 'identity' 'id.4').status -eq 'warn') 'identity: MDM errors in the last 7 days warn at id.4'
$r = Invoke-Scenario ($okj + @{ SyncHoursAgo = 2; MdmCert = 'expired' })
Assert ((Get-Ladder $r 'identity').failed_at -eq 'id.4') 'identity: expired MDM certificate fails id.4'
$r = Invoke-Scenario ($okj + @{ SyncHoursAgo = 2; MdmCert = 'valid' })
Assert ((Get-LadderStep $r 'identity' 'id.4').status -eq 'ok') 'identity: valid MDM certificate is ok'
$r = Invoke-Scenario ($okj + @{ Domain = $true })
Assert ((Get-LadderStep $r 'identity' 'id.2').text -match 'Hybrid') 'identity: hybrid joined is named in id.2'
& python3 -c "import json,sys,jsonschema; jsonschema.validate(json.load(open(sys.argv[1], encoding='utf-8')), json.load(open(sys.argv[2], encoding='utf-8')))" (Join-Path $r.Dir 'results.json') (Join-Path $root 'docs/results.schema.json') 2>$null
Assert ($LASTEXITCODE -eq 0) 'identity: results.json validates against docs/results.schema.json'

Write-Host 'Scenario: detection of identity, management and cloud'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; C2R = $true }
Assert ($r.Json.detected.identity -eq 'entra_joined' -and $r.Json.detected.management -eq 'intune') 'detect: joined + Intune'
Assert (@($r.Json.detected.cloud) -contains 'm365') 'detect: joined + Office gives m365'
$r = Invoke-Scenario @{ Join = 'registered'; EnrollState = 1 }
Assert ($r.Json.detected.identity -eq 'entra_registered' -and $r.Json.detected.management -eq 'intune') 'detect: registered + Intune'
Assert (@($r.Json.detected.cloud) -contains 'm365') 'detect: registered gives m365'
$r = Invoke-Scenario @{ Join = 'none'; RunAs = 'TESTPC\alex' }
Assert ($r.Json.detected.identity -eq 'local' -and $r.Json.detected.management -eq 'none' -and @($r.Json.detected.cloud).Count -eq 0) 'detect: local account, no management'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; MdmUrl = 'https://mdm.example.net/discovery.svc' }
Assert ($r.Json.detected.management -eq 'other' -and $r.Json.detected.management_server -eq 'mdm.example.net') 'detect: unknown MDM server shows as other'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; MdmUrl = 'mdm.example.net/x' }
Assert ($r.Json.detected.management -eq 'other' -and $r.Json.detected.management_server -eq 'mdm.example.net/x') 'detect: malformed MDM URL still counts as managed (other)'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; MdmUrl = ''; MdmProvider = 'AcmeMDM' }
Assert ($r.Json.detected.management -eq 'other' -and $r.Json.detected.management_server -eq 'AcmeMDM') 'detect: finished enrollment without URL shows ProviderID as other'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 6 }
Assert ($r.Json.detected.management -eq 'none') 'detect: unfinished enrollment is not management'

Write-Host 'Scenario: security hardening (1.3.1)'
$evil = @([pscustomobject]@{ DisplayName = '=HYPERLINK("http://example.invalid","x")'; DisplayVersion = '1.0'; Publisher = '-Evil'; InstallDate = $null },
          [pscustomobject]@{ DisplayName = 'Normal App'; DisplayVersion = '2.0'; Publisher = 'Contoso'; InstallDate = $null })
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Symptom = 'slow'; Programs = $evil }
$csv = Get-Content (Join-Path $r.Dir 'logs/programs.csv') -Raw
Assert ($csv -match [regex]::Escape('"''=HYPERLINK(') -and $csv -match [regex]::Escape('"''-Evil"') -and $csv -match '"Normal App"') 'programs.csv: a formula gets a leading apostrophe, normal names are unchanged'
Assert (-not (Select-String -Path (Join-Path $root 'windows/Dubar.ps1') -Pattern 'env:TEMP' -SimpleMatch -Quiet)) 'nothing is written to a fixed name in TEMP'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Symptom = 'audio'; Open = $true }
Assert (@($global:Started).Count -eq 1 -and $global:Started[0] -like '*report.html|' -and $global:Started[0] -notlike '*explorer*') 'standard user: the report opens directly'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Symptom = 'audio'; Open = $true; Admin = $true }
$open = @($global:Started | Where-Object { $_ -like '*report.html*' })
Assert ($open.Count -eq 1 -and $open[0] -like '*explorer.exe|"*report.html"') 'as admin: the report opens through explorer.exe, not in an elevated browser'
# a link in place of reports/ (a junction on an NTFS stick) is not followed
Remove-Item (Join-Path $tmp 'reports') -Recurse -Force -ErrorAction SilentlyContinue
$else = Join-Path $tmp 'elsewhere'; $home2 = Join-Path $tmp 'home'
New-Item -ItemType Directory -Force -Path $else, (Join-Path $home2 'Desktop') | Out-Null
New-Item -ItemType SymbolicLink -Path (Join-Path $tmp 'reports') -Target $else | Out-Null
$oldHome = $env:HOME; $env:HOME = $home2; $global:Sc = @{ Join = 'joined'; Prt = $true; EnrollState = 1 }; $global:MockAdmin = $false
& (Join-Path $tmp 'windows/Dubar.ps1') -Symptom audio -Lang en -NoOpen *> $null
$env:HOME = $oldHome
Assert (-not (Get-ChildItem $else -Force) -and (Test-Path (Join-Path $home2 'Desktop/Dubar-reports'))) 'a link in place of reports/ is not followed; the report goes to the desktop'
[IO.File]::Delete((Join-Path $tmp 'reports'))

Write-Host 'Scenario: checks adapted to the kind of computer (1.4)'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Chassis = 3 }
$sif = Find $r 'Lenovo System Interface Foundation'
Assert ($r.Json.detected.device -eq 'desktop') 'desktop: detected.device is desktop'
Assert ($sif.status -eq 'Info' -and $sif.text -like '(Applies to laptops - this is a desktop computer.)*' -and $sif.not_applicable -and $sif.applies_to -eq 'laptop') 'desktop: missing Fn-key software is Info with a note, not an error'
Assert (@($r.Json.most_likely_cause) -notcontains 'Lenovo System Interface Foundation') 'desktop: Fn-key software is not among the likely causes'
Assert ((Find $r 'Camera found').status -eq 'Info' -and (Find $r 'Camera found').text -like '(A desktop computer has no camera of its own*') 'desktop: no camera is Info with a note about webcams'
Assert ((Find $r 'Fn lock').text -like '(Applies to laptops*') 'desktop: the Fn lock hint carries the note'
Assert ((Find $r 'Not restarted in a long time').status -eq 'OK') 'desktop: uptime check still runs'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Chassis = 3; Symptom = 'camera' }
Assert ((Find $r 'Camera found').status -eq 'Warning' -and (Find $r 'Camera found').text -like '(A desktop computer has no camera*') 'desktop with symptom camera: no camera stays a warning, with the note'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1 }
$sif = Find $r 'Lenovo System Interface Foundation'
Assert ($r.Json.detected.device -eq 'laptop' -and $sif.status -eq 'Error' -and -not $sif.not_applicable -and $sif.text -notlike '(*') 'laptop: missing Fn-key software is still an error, without a note'
Assert ((Find $r 'Camera found').status -eq 'Error') 'laptop: no camera is still an error'
$r = Invoke-Scenario @{ Join = 'none'; RunAs = 'TESTPC\alex' }
Assert ((Find $r 'OneDrive for work').status -eq 'Info' -and (Find $r 'OneDrive for work').text -like '(Applies to computers with a work account*') 'local account without cloud: OneDrive for work is Info with a note'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1 }
Assert ((Find $r 'OneDrive for work').status -eq 'Warning') 'work account: OneDrive not signed in is still a warning'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1 }
Assert ((Find $r 'Installed printers').status -eq 'Info') 'no printers when printing is not the problem: Info'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Symptom = 'printer' }
Assert ((Find $r 'Installed printers').status -eq 'Error') 'no printers with symptom printer: Error'
& python3 -c "import json,sys,jsonschema; jsonschema.validate(json.load(open(sys.argv[1], encoding='utf-8')), json.load(open(sys.argv[2], encoding='utf-8')))" (Join-Path $r.Dir 'results.json') (Join-Path $root 'docs/results.schema.json') 2>$null
Assert ($LASTEXITCODE -eq 0) 'results.json with applies_to validates against the schema'

Write-Host 'Scenario: printer port with leading zeros, legacy BIOS'
$pr = @([pscustomobject]@{ Name = 'Brother Color'; PortName = 'IP_010.001.002.050'; Default = $true; PrinterStatus = 3; WorkOffline = $false })
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Symptom = 'printer'; Printers = $pr; PrinterPorts = @{ 'IP_010.001.002.050' = '010.001.002.050' } }
$lz = Find $r 'Printer address with leading zeros: Brother Color'
Assert ($lz.status -eq 'Warning' -and $lz.text -match '8\.1\.2\.40' -and $lz.fix -match '10\.1\.2\.50') 'leading zeros: warns that 010.001.002.050 is read as 8.1.2.40 and gives the fixed address'
Assert ((Find $r 'Printer not responding: Brother Color').text -match ' 10\.1\.2\.50 ') 'leading zeros: the printer is tested at 10.1.2.50, not the octal address'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Admin = $true; Security = $true; LegacyBios = $true }
Assert ((Find $r 'Secure Boot').status -eq 'Info' -and (Find $r 'Secure Boot').text -match 'legacy BIOS') 'legacy BIOS: Secure Boot is Info and says why'
Assert ((Find $r 'TPM security chip').status -eq 'OK') 'legacy BIOS: the TPM check still runs'
Assert (-not (@($r.Json.findings) | Where-Object { $_.title -like "The check 'Security*could not run" })) 'legacy BIOS: the security check does not stop'

Write-Host 'Scenario: findings from the second round of real runs (1.4.1)'
# Windows Home and other unmanaged computers have an enrollment called "Deploy Authority": it is Windows' own, not management
$r = Invoke-Scenario @{ Join = 'none'; RunAs = 'TESTPC\alex'; EnrollState = 1; MdmProvider = 'Deploy Authority'; MdmUrl = '' }
Assert ($r.Json.detected.management -eq 'none' -and $null -eq (Get-Ladder $r 'identity').failed_at) 'Deploy Authority enrollment is not management (no "managed but not joined" error)'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; MdmProvider = 'Cloud Authority'; MdmUrl = '' }
Assert ($r.Json.detected.management -eq 'none') 'Cloud Authority enrollment is not management either'
# Ethernet cable just pulled: its default route (metric 5) is still there, but Wi-Fi works
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Symptom = 'network'; Net = @{ Media = 'Wi-Fi'; Signal = 59; Metric = 55; Extra = @{ Media = 'Ethernet'; Metric = 5; Link = 'Disconnected'; Ip = '169.254.1.1'; Gateway = '10.0.0.1' } } }
$n1 = Get-LadderStep $r 'network' 'net.1'
Assert ($null -eq (Get-Ladder $r 'network').failed_at -and $n1.text -match 'Wi-Fi' -and $n1.raw -match 'Skipped .*Ethernet') 'a pulled cable with a leftover route: the working Wi-Fi is judged and the ladder does not fail'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Symptom = 'network'; Net = @{ Media = 'Wi-Fi'; Signal = 59; Metric = 55; Extra = @{ Media = 'Ethernet'; Metric = 5; Ip = '10.0.0.30'; Gateway = '10.0.0.1' } } }
Assert ((Get-LadderStep $r 'network' 'net.1').text -match 'Ethernet') 'with a link on both, the lowest metric (Ethernet) is still judged'
# a printer port that is not a valid address
$pr = @([pscustomobject]@{ Name = 'Brother PS'; PortName = 'IP_10.1002.50'; Default = $true; PrinterStatus = 3; WorkOffline = $false })
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Symptom = 'printer'; Printers = $pr; PrinterPorts = @{ 'IP_10.1002.50' = '10.1002.50' } }
Assert ((Find $r 'Printer address is not valid: Brother PS').status -eq 'Error' -and -not (Find $r 'Printer not responding: Brother PS')) 'invalid printer address 10.1002.50: says it is invalid instead of "not responding"'
$pr = @([pscustomobject]@{ Name = 'Brother OK'; PortName = 'IP_10.1.2.51'; Default = $true; PrinterStatus = 3; WorkOffline = $false })
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Symptom = 'printer'; Printers = $pr; PrinterPorts = @{ 'IP_10.1.2.51' = '10.1.2.51' } }
Assert (-not (Find $r 'Printer address is not valid: Brother OK') -and -not (Find $r 'Printer address with leading zeros: Brother OK')) 'a normal printer address gives no address warning'
# HP desktop: the driver tool is still recommended, but without the sentence about Fn keys
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Chassis = 3; Vendor = 'HP' }
$hpsa = Find $r 'HP Support Assistant / Image Assistant'
Assert ($hpsa.status -eq 'Warning' -and $hpsa.text -notmatch 'Fn keys') 'HP desktop: missing HP Support Assistant is a warning without the Fn-key sentence'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Vendor = 'HP' }
Assert ((Find $r 'HP Support Assistant / Image Assistant').text -match 'Fn keys') 'HP laptop: the Fn-key sentence is still there'

Write-Host 'Scenario: Windows version without support (1.5)'
# Builds are chosen so the expected status never changes with the date the test runs
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; OsCaption = 'Microsoft Windows 11 IoT Enterprise LTSC'; OsBuild = '26100' }
$ws = Find $r 'Windows support'
Assert ($ws.status -eq 'OK' -and $ws.text -match '2034-10-10') 'Windows 11 IoT Enterprise LTSC 2024: supported, with its end date'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; OsCaption = 'Microsoft Windows 11 Home'; OsBuild = '22631' }
$ws = Find $r 'Windows support'
Assert ($ws.status -eq 'Warning' -and $ws.text -match '23H2' -and $ws.text -match '2025-11-11' -and $ws.fix -match 'Windows Update') 'Windows 11 Home 23H2: out of support, fix is the next version via Windows Update'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; OsCaption = 'Microsoft Windows 11 Enterprise'; OsBuild = '22000' }
Assert ((Find $r 'Windows support').text -match '2024-10-08') 'Enterprise uses the longer Enterprise/Education date'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; OsBuild = '99999' }
Assert ((Find $r 'Windows support').status -eq 'Info') 'a build newer than the table is Info, not a warning'
# Windows 10 on a computer that meets the Windows 11 requirements
$tpm2 = [pscustomobject]@{ Name = 'Trusted Platform Module 2.0'; PNPClass = 'SecurityDevices'; ConfigManagerErrorCode = 0; DeviceID = 'ACPI\MSFT0101\1' }
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; OsCaption = 'Microsoft Windows 10 Pro'; OsBuild = '19045'; PnpExtra = $tpm2; Cpu = 'Intel(R) Core(TM) i5-8250U CPU @ 1.60GHz' }
$ws = Find $r 'Windows support'
Assert ($ws.status -eq 'Warning' -and $ws.text -match 'Windows 10' -and $ws.text -match 'can be upgraded' -and $ws.details -match 'TPM 2.0: yes') 'Windows 10 on capable hardware: warning that says it can be upgraded'
# Windows 10 on an old computer: legacy BIOS, no TPM, 4th-generation Intel
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; OsCaption = 'Microsoft Windows 10 Pro'; OsBuild = '19045'; Firmware = 'Legacy'; SecureBootOn = 0; Cpu = 'Intel(R) Core(TM) i5-4590 CPU @ 3.30GHz' }
$ws = Find $r 'Windows support'
Assert ($ws.status -eq 'Warning' -and $ws.text -match 'cannot run Windows 11' -and $ws.details -match 'TPM 2.0: no' -and $ws.details -match 'UEFI: no' -and $ws.details -match 'CPU: probably not') 'Windows 10 on old hardware: says it cannot be upgraded and why'
# UEFI computer with Secure Boot turned off and a TPM: only a BIOS setting is missing
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; OsCaption = 'Microsoft Windows 10 Pro'; OsBuild = '19045'; SecureBootOn = 0; PnpExtra = $tpm2; Cpu = 'Intel(R) Core(TM) i7-10510U CPU' }
Assert ((Find $r 'Windows support').fix -match 'BIOS') 'Secure Boot off on UEFI: the fix says it can be turned on in the BIOS settings'
# Windows' own compatibility check wins over the tool's estimate
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; OsCaption = 'Microsoft Windows 10 Pro'; OsBuild = '19045'; PnpExtra = $tpm2; Appraiser = [pscustomobject]@{ UpgEx = 'Red'; RedReason = 'CpuFms' } }
$ws = Find $r 'Windows support'
Assert ($ws.text -match 'cannot run Windows 11' -and $ws.details -match "Windows' own check" -and $ws.details -match 'processor') "Windows' own compatibility check (RedReason CpuFms) is used and explained"
# Windows 10 with a paid Extended Security Updates license
$esu = [pscustomobject]@{ Name = 'Windows(R), Client-ESU-Year2 add-on for Pro'; LicenseStatus = 1; PartialProductKey = 'ABCDE' }
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; OsCaption = 'Microsoft Windows 10 Pro'; OsBuild = '19045'; PnpExtra = $tpm2; Esu = $esu }
$ws = Find $r 'Windows support'
if ((Get-Date).Date -le [datetime]'2027-10-12') { Assert ($ws.status -eq 'Info' -and $ws.text -match 'ESU' -and $ws.text -match '2027-10-12') 'Windows 10 with an ESU year 2 license: Info that says until when it gets security updates' }
else { Assert ($ws.status -eq 'Warning') 'Windows 10 with an expired ESU year 2 license: warning again' }
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; OsCaption = 'Microsoft Windows 10 Pro'; OsBuild = '19045' } 'sv'
Assert ((Find $r 'Windows-support').status -eq 'Warning') 'Swedish report: Windows-support'

Write-Host 'Scenario: anonymized report (1.5)'
$anonNet = @{ Media = 'Wi-Fi'; Signal = 70; Ip = '192.168.77.20'; Gateway = '192.168.77.1'; GatewayMac = '3C-52-82-AA-BB-CC' }
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Anonymize = $true; Business2 = $true; OneDriveEnv = 'C:\Users\Alex\OneDrive - Fabrikam'; Net = $anonNet }
$code = "$($r.Json.computer)"
Assert ($r.Json.anonymized -eq $true -and $code -match '^pc-[0-9a-f]{6}$') "anonymized: results.json has anonymized=true and a code instead of the computer name ($code)"
Assert ((Split-Path -Leaf $r.Dir) -like "$($code)_*" -and @(Get-ChildItem (Join-Path $tmp 'reports') -Filter "$($code)_*.zip").Count -eq 1) 'anonymized: folder and ZIP are named after the code'
$leak = @()
foreach ($f in @(Microsoft.PowerShell.Management\Get-ChildItem (Join-Path $tmp 'reports') -Recurse -File -Force | Where-Object { $_.Extension -ne '.zip' -and $_.Name -ne '.anon-key' })) {
  $t = Get-Content -LiteralPath $f.FullName -Raw
  foreach ($w in 'TESTPC', 'Alex', 'TEST123', '192.168.77.20', '192.168.77.1', '3C-52-82-AA-BB-CC', 'alex@contoso.com', 'Fabrikam') { if ($t -match [regex]::Escape($w) -or $f.Name -match [regex]::Escape($w)) { $leak += "$($f.Name): $w" } }
}
Assert (-not $leak.Count) "anonymized: no computer name, user, serial number, IP, MAC, e-mail or organisation left in any file ($($leak -join '; '))"
$jt = Get-Content (Join-Path $r.Dir 'results.json') -Raw
Assert ($jt -match 'lan-([0-9a-f]{6})\.20' -and $jt -match "lan-$($Matches[1])\.1\b") 'anonymized: the IP and the gateway keep their last number and share the network code (same network still visible)'
$stage = @(Microsoft.PowerShell.Management\Get-ChildItem ([IO.Path]::GetTempPath()) -Directory -Filter 'dubar-build-*')
Assert (-not $stage.Count) 'anonymized: the private build folder in TEMP is removed'
$r2 = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Anonymize = $true; Net = $anonNet; KeepReports = $true }
Assert ("$($r2.Json.computer)" -eq $code -and (Test-Path (Join-Path $tmp "reports/_history/$code.json"))) 'anonymized: a second run gets the same code and its history file is named after the code'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1 }
Assert ($r.Json.anonymized -eq $false -and $r.Json.computer -eq 'TESTPC') 'not anonymized: computer name as before'
# Protect-Text on its own: what must change and what must stay
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'windows/Dubar.ps1'), [ref]$null, [ref]$null)
foreach ($fn in $ast.FindAll({ param($x) $x -is [Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -in 'Get-Pseudo', 'Protect-Text' }, $true)) { . ([scriptblock]::Create($fn.Extent.Text)) }
$script:AnonHmac = New-Object Security.Cryptography.HMACSHA256 (, [Text.Encoding]::UTF8.GetBytes('test-key-test-key-test-key-test-key'))
$script:AnonTokens = @([pscustomobject]@{ Value = 'Åsa'; Code = 'user-aaaaaa' })
$in = 'Driver 31.0.101.4502, Windows 10.0.26200.1, path C:\Users\x, printer \\PRINTSRV01\Brother, DNS 8.8.8.8, self 169.254.3.4, mask 255.255.255.0, tenant 3f2504e0-4f89-11d3-9a0c-0305e82c3301, ipv6 fe80::1c2b:3a4d:5e6f:7a8b%12, HTML &#197;sa, public 81.2.3.4, end of sentence 192.168.5.9. Next, octal 010.001.002.050, at 09:30:15'
$out = Protect-Text $in
Assert ($out -match '31\.0\.101\.4502' -and $out -match '10\.0\.26200\.1' -and $out -match 'C:\\Users\\x' -and $out -match '8\.8\.8\.8' -and $out -match '169\.254\.3\.4' -and $out -match '255\.255\.255\.0' -and $out -match '09:30:15') "Protect-Text keeps versions, drive paths, public DNS, self-assigned addresses, masks and times ($out)"
Assert ($out -notmatch 'PRINTSRV01|3f2504e0|fe80|197;sa|81\.2\.3\.4|010\.001|192\.168\.5\.9' -and $out -match '\\\\server-[0-9a-f]{6}\\Brother' -and $out -match 'user-aaaaaa' -and $out -match 'lan-[0-9a-f]{6}\.50') "Protect-Text replaces server, tenant ID, IPv6, HTML-encoded names, public and octal addresses"

Write-Host 'Scenario: newest platform changes (1.5)'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; OsBuild = '26300' }
$ws = Find $r 'Windows support'
Assert ($ws.text -match '26H2' -and $ws.text -match '2028-10-10' -and ((Get-Date) -gt [datetime]'2028-10-10' -or $ws.status -ne 'Warning')) 'Windows 11 26H2 (build 26300) is known, with its end date'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; OsBuild = '26500' }
$ws = Find $r 'Windows support'
Assert ($ws.status -eq 'Info' -and $ws.text -match 'does not know') 'a build the tool does not know (newer than every ended version) is Info, never "out of support"'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; OsCaption = 'Microsoft Windows 11 IoT Enterprise LTSC'; OsBuild = '26100'; LifecycleUpdated = '2020-01-01' }
$ws = Find $r 'Windows support'
Assert ($ws.status -eq 'Info' -and $ws.text -match 'list of support dates is from 2020-01-01') 'support dates older than 18 months: Info that says the list may be out of date'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; ToolDate = '2020-01-01' }
Assert ((Find $r 'This D.U.B.A.R. is old').status -eq 'Info') 'a copy of DUBAR older than a year says so'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1 }
Assert (-not (Find $r 'This D.U.B.A.R. is old')) 'a new copy of DUBAR says nothing about its age'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Admin = $true; Security = $true; SbCert = 'NotStarted' }
Assert ((Find $r 'Secure Boot certificates (2023)').status -eq 'Warning') 'Secure Boot 2023 certificates not installed: warning'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Admin = $true; Security = $true; SbCert = 'Updated' }
Assert ((Find $r 'Secure Boot certificates (2023)').status -eq 'OK') 'Secure Boot 2023 certificates installed: OK'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Admin = $true; Security = $true; LegacyBios = $true; Firmware = 'Legacy'; SecureBootOn = 0 }
Assert (-not (Find $r 'Secure Boot certificates (2023)')) 'legacy BIOS: no Secure Boot certificate finding'

Write-Host 'Scenario: speed and run time (1.5)'
$upd = @([pscustomobject]@{ Title = 'Intel - Display - 31.0.101.5000'; Driver = $true }, [pscustomobject]@{ Title = '2026-11 Cumulative Update'; Driver = $false })
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Updates = $upd }
$pu = Find $r 'Pending updates'
Assert ($pu.status -eq 'Warning' -and $pu.text -match '^2 update' -and $pu.text -match '1 driver') 'the Windows Update search started at the beginning is collected at the end (2 pending, 1 driver)'
Assert ($r.Json.run_seconds -ge 0 -and @($r.Json.timings).Count -ge 10 -and (@($r.Json.timings | Where-Object { $_.check -eq 'Basic computer info' }).Count -eq 1)) 'results.json has run_seconds and the time of every check'
$html = Get-Content (Join-Path $r.Dir 'report.html') -Raw
Assert ($html -match 'Run time: \d+ s' -and $html -match 'handle the USB stick') 'the report ends with the run time and the normal privacy note'
$r = Invoke-Scenario @{ Join = 'joined'; Prt = $true; EnrollState = 1; Anonymize = $true }
$html = Get-Content (Join-Path $r.Dir 'report.html') -Raw
Assert ($html -match 'replaced with codes' -and $html -notmatch 'handle the USB stick') 'anonymized: the privacy note says names are replaced, not that they are in the report'

Write-Host 'Scenario: memory, display, WHEA, BIOS, chipset, partition style'
$ok2 = @{ Join = 'joined'; Prt = $true; EnrollState = 1 }
$desk = $ok2 + @{ Chassis = 3 }
$r = Invoke-Scenario $ok2
Assert (-not @($r.Json.findings | Where-Object { $_.status -in 'Warning', 'Error' -and $_.title -match 'Memory|memory|Screen runs|Hardware errors|BIOS is old|chipset|Chipset' }).Count) 'defaults: no new warnings from the memory, display, WHEA, BIOS or chipset checks'
Assert ((Find $r 'Memory speed').status -eq 'OK' -and (Find $r 'Refresh rate').status -eq 'OK' -and (Find $r 'Hardware errors reported by Windows').status -eq 'OK') 'defaults: memory speed, refresh rate and WHEA are OK'
foreach ($lang in 'en', 'sv') {
  $en = ($lang -eq 'en')
  # RAM runs 2133 but the part number says 3200 (Corsair CMK32GX4M2B3200C16): XMP is off
  $r = Invoke-Scenario ($desk + @{ Ram = @(@{ Loc = 'DIMM_A2'; Bank = 'BANK 1'; Speed = 2133; Conf = 2133; Part = 'CMK32GX4M2B3200C16' }, @{ Loc = 'DIMM_B2'; Bank = 'BANK 3'; Speed = 2133; Conf = 2133; Part = 'CMK32GX4M2B3200C16' }) }) -Lang $lang
  $f = @($r.Json.findings | Where-Object { $_.title -match $(if ($en) { 'slower than it is rated' } else { 'långsammare än det är märkt' }) }) | Select-Object -First 1
  Assert ($f -and $f.status -eq 'Warning' -and $f.text -match '2133' -and $f.text -match '3200' -and $f.text -match 'XMP' -and $f.fix -match 'BIOS') "ram ($lang): 2133 MHz with a 3200 part number is a warning that names XMP and the BIOS"
  Assert (@($r.Json.findings | Where-Object { $_.title -match 'same channel|samma kanal' }).Count -eq 0 -and (Find $r $(if ($en) { 'Memory channels' } else { 'Minneskanaler' })).status -eq 'OK') "ram ($lang): A2 + B2 is dual channel, OK"
  # Two sticks on channel A
  $r = Invoke-Scenario ($desk + @{ Ram = @(@{ Loc = 'DIMM_A1'; Bank = 'BANK 0'; Speed = 3200; Conf = 3200; Part = 'X' }, @{ Loc = 'DIMM_A2'; Bank = 'BANK 1'; Speed = 3200; Conf = 3200; Part = 'X' }) }) -Lang $lang
  $f = @($r.Json.findings | Where-Object { $_.title -match 'same channel|samma kanal' }) | Select-Object -First 1
  Assert ($f -and $f.status -eq 'Warning' -and $f.fix -match $(if ($en) { 'other channel' } else { 'andra kanalen' }) -and $f.fix -match 'A2') "ram ($lang): DIMM_A1 + DIMM_A2 on a desktop is a single-channel warning"
  # 60 Hz while the graphics card reports 144 Hz
  $r = Invoke-Scenario ($desk + @{ Hz = @(60, 144) }) -Lang $lang
  $f = @($r.Json.findings | Where-Object { $_.title -match 'Screen runs at 60 Hz|Skärmen kör 60 Hz' }) | Select-Object -First 1
  Assert ($f -and $f.status -eq 'Warning' -and $f.text -match '144' -and $f.fix -match 'DisplayPort') "display ($lang): 60 Hz with up to 144 Hz is a warning that mentions the cable"
  # WHEA: one fatal (Level 1) and one corrected (Level 3)
  $r = Invoke-Scenario ($ok2 + @{ Whea = @(@{ Id = 18; Level = 1; DaysAgo = 1 }, @{ Id = 19; Level = 3; DaysAgo = 2 }) }) -Lang $lang
  $f = Find $r $(if ($en) { 'Hardware errors reported by Windows' } else { 'Hårdvarufel rapporterade av Windows' })
  Assert ($f.status -eq 'Warning' -and $f.text -match 'XMP' -and $f.details -match 'Id 18') "whea ($lang): a fatal hardware error is a warning that mentions XMP, details list the event"
  $csv = Get-Content (Join-Path $r.Dir (Join-Path $(if ($en) { 'logs' } else { 'loggar' }) $(if ($en) { 'timeline.csv' } else { 'tidslinje.csv' }))) -Raw
  Assert ($csv -match 'WHEA') "whea ($lang): the fatal error is in the timeline"
  # BIOS from 5 years ago
  $r = Invoke-Scenario ($ok2 + @{ BiosYearsOld = 5 }) -Lang $lang
  $f = Find $r $(if ($en) { 'BIOS is old' } else { 'BIOS är gammal' })
  Assert ($f.status -eq 'Info' -and $f.text -match 'D\.U\.B\.A\.R\.' -and $f.fix -match 'XMP') "bios ($lang): a 5 year old BIOS is an Info tip that mentions D.U.B.A.R. and XMP"
  # Ryzen without any AMD chipset driver
  $r = Invoke-Scenario ($ok2 + @{ Cpu = 'AMD Ryzen 5 5600X 6-Core Processor' }) -Lang $lang
  $f = @($r.Json.findings | Where-Object { $_.title -match 'AMD chipset driver not found|AMD:s chipsetdrivrutin hittades inte' }) | Select-Object -First 1
  Assert ($f -and $f.status -eq 'Info' -and $f.fix -match 'amd\.com') "chipset ($lang): Ryzen without an AMD chipset driver is an Info tip that names amd.com"
}
$r = Invoke-Scenario ($ok2 + @{ Cpu = 'AMD Ryzen 5 5600X 6-Core Processor'; PnpExtra = @([pscustomobject]@{ Name = 'AMD PSP 11.0 Device'; PNPClass = 'System'; ConfigManagerErrorCode = 0; DeviceID = 'ACPI\AMDI0030' }) })
Assert ((Find $r 'Chipset driver').status -eq 'OK') 'chipset: Ryzen with an AMD PSP driver is OK'
$r = Invoke-Scenario ($ok2 + @{ Whea = @(@{ Id = 19; Level = 3; DaysAgo = 1 }) })
Assert ((Find $r 'Hardware errors reported by Windows').status -eq 'Info') 'whea: only corrected errors are Info, not a warning'
$r = Invoke-Scenario ($desk + @{ Ram = @(@{ Loc = 'DIMM 1'; Bank = 'BANK 0'; Speed = 3200; Conf = 3200; Part = 'X' }, @{ Loc = 'DIMM 2'; Bank = 'BANK 1'; Speed = 3200; Conf = 3200; Part = 'X' }) })
Assert ((Find $r 'Memory channels').status -eq 'Info' -and (Find $r 'Memory channels').details -match 'DIMM 1') 'ram: unclear slot names give Info with the slot names, not a warning'
$r = Invoke-Scenario ($ok2 + @{ Ram = @(@{ Loc = 'DIMM_A1'; Bank = ''; Speed = 2133; Conf = 2133; Part = 'CMK32GX4M2B3200C16' }, @{ Loc = 'DIMM_A2'; Bank = ''; Speed = 2133; Conf = 2133; Part = 'CMK32GX4M2B3200C16' }) })
Assert (-not @($r.Json.findings | Where-Object { $_.status -eq 'Warning' -and $_.title -match 'slower than|same channel' }).Count -and -not (Find $r 'Memory channels')) 'ram: a laptop never gets a memory speed or channel warning'
# Windows 10, Legacy boot from an MBR disk: the support text names MBR and mbr2gpt
$legacy = $ok2 + @{ OsBuild = '19045'; OsCaption = 'Microsoft Windows 10 Pro'; Firmware = 'Legacy'; LegacyBios = $true; SecureBootOn = 0; DiskStyle = 'MBR'; PnpExtra = @([pscustomobject]@{ Name = 'Trusted Platform Module 2.0'; PNPClass = 'SecurityDevices'; ConfigManagerErrorCode = 0; DeviceID = 'ACPI\MSFT0101' }) }
foreach ($lang in 'en', 'sv') {
  $r = Invoke-Scenario $legacy -Lang $lang
  $ws = Find $r $(if ($lang -eq 'en') { 'Windows support' } else { 'Windows-support' })
  Assert ($ws.status -eq 'Warning' -and $ws.text -match 'MBR' -and $ws.text -match 'Legacy' -and $ws.fix -match 'mbr2gpt /validate /allowFullOS' -and $ws.fix -match 'mbr2gpt /convert /allowFullOS' -and $ws.fix -match 'CSM' -and $ws.details -match 'MBR') "win11 ($lang): Legacy + MBR on Windows 10 explains MBR, mbr2gpt and CSM, and the details show the partition style"
}
$legacyErr = $legacy.Clone(); $legacyErr.DiskError = 'Access denied'; $r = Invoke-Scenario $legacyErr
$ws = Find $r 'Windows support'
Assert ($ws.status -eq 'Warning' -and $ws.details -match 'not checked' -and $ws.fix -notmatch 'mbr2gpt') 'win11: when the disk cannot be read it says not checked and gives no mbr2gpt advice'
$legacyGpt = $legacy.Clone(); $legacyGpt.DiskStyle = 'GPT'; $r = Invoke-Scenario $legacyGpt
Assert ((Find $r 'Windows support').fix -notmatch 'mbr2gpt') 'win11: Legacy boot with a GPT disk gets no mbr2gpt advice'
& python3 -c "import json,sys,jsonschema; jsonschema.validate(json.load(open(sys.argv[1], encoding='utf-8')), json.load(open(sys.argv[2], encoding='utf-8')))" (Join-Path $r.Dir 'results.json') (Join-Path $root 'docs/results.schema.json') 2>$null
Assert ($LASTEXITCODE -eq 0) 'new checks: results.json validates against docs/results.schema.json'

Write-Host 'Scenario: stable finding ids for F.I.X.A.R. (1.7)'
$base17 = @{ Join = 'joined'; Prt = $true; EnrollState = 1; ClockSkew = 2 }
function M17([hashtable]$Extra) { $h = $base17.Clone(); foreach ($k in $Extra.Keys) { $h[$k] = $Extra[$k] }; $h }
function Get-Ids($r) { @($r.Json.findings | Where-Object { $_.PSObject.Properties.Name -contains 'id' } | ForEach-Object { $_.id }) }
$r = Invoke-Scenario (M17 @{ Services = @{ Spooler = @{ Status = 'Stopped'; StartType = 'Automatic' } } })
$f = @($r.Json.findings | Where-Object { $_.id -eq 'SVC_STOPPED_SPOOLER' })
Assert ($f.Count -eq 1 -and $f[0].status -eq 'Error') 'ids: a stopped Spooler has the id SVC_STOPPED_SPOOLER'
$r = Invoke-Scenario (M17 @{ Services = @{ Spooler = @{ Status = 'Stopped'; StartType = 'Disabled' }; wuauserv = @{ Status = 'Stopped'; StartType = 'Disabled' }; BITS = @{ Status = 'Stopped'; StartType = 'Disabled' }; Dnscache = @{ Status = 'Running'; StartType = 'Automatic' } } })
$ids = Get-Ids $r
Assert (($ids -contains 'SVC_DISABLED_SPOOLER') -and ($ids -contains 'SVC_DISABLED_WUAUSERV') -and ($ids -contains 'SVC_DISABLED_BITS') -and -not ($ids -contains 'SVC_STOPPED_SPOOLER') -and -not ($ids | Where-Object { $_ -like '*DNSCACHE' })) 'ids: disabled services have SVC_DISABLED_* (also WUAUSERV, BITS), a running service has none'
$r = Invoke-Scenario (M17 @{ Services = @{ Spooler = @{ Status = 'Running'; StartType = 'Automatic' }; Dnscache = @{ Status = 'Stopped'; StartType = 'Automatic' }; Audiosrv = @{ Status = 'Stopped'; StartType = 'Automatic' }; AudioEndpointBuilder = @{ Status = 'Stopped'; StartType = 'Automatic' }; Winmgmt = @{ Status = 'Stopped'; StartType = 'Automatic' } } })
$ids = Get-Ids $r
Assert (($ids -contains 'SVC_STOPPED_DNSCACHE') -and ($ids -contains 'SVC_STOPPED_AUDIOSRV') -and ($ids -contains 'SVC_STOPPED_AUDIOENDPOINTBUILDER') -and ($ids -contains 'SVC_STOPPED_WINMGMT') -and -not ($ids -contains 'SVC_STOPPED_SPOOLER')) 'ids: the other stopped services have their SVC_STOPPED_* ids'
$r = Invoke-Scenario (M17 @{ Services = @{ Spooler = @{ Status = 'Running'; StartType = 'Automatic' } } })
Assert (-not (Get-Ids $r | Where-Object { $_ -like 'SVC_*' })) 'ids: healthy services have no id'
$r = Invoke-Scenario (M17 @{ ClockSkew = 600 })
$f = @($r.Json.findings | Where-Object { $_.id -eq 'CLOCK_OFF' })
Assert ($f.Count -eq 1 -and $f[0].status -eq 'Error') 'ids: a clock 10 minutes off has CLOCK_OFF (Error)'
$r = Invoke-Scenario (M17 @{ ClockSkew = 100 })
$f = @($r.Json.findings | Where-Object { $_.id -eq 'CLOCK_OFF' })
Assert ($f.Count -eq 1 -and $f[0].status -eq 'Warning') 'ids: a clock 100 seconds off has CLOCK_OFF (Warning)'
$r = Invoke-Scenario $base17
Assert (-not (Get-Ids $r | Where-Object { $_ -eq 'CLOCK_OFF' })) 'ids: a correct clock has no CLOCK_OFF'
# Group Policy
$r = Invoke-Scenario (M17 @{ Domain = $true; GpoDaysAgo = 20 })
$f = @($r.Json.findings | Where-Object { $_.id -eq 'GPO_STALE' })
Assert ($f.Count -eq 1 -and $f[0].status -eq 'Warning' -and $f[0].text -match '20 days' -and ($f[0].tags -contains 'signin') -and ($f[0].tags -contains 'office') -and ($f[0].tags -contains 'network')) 'ids: domain joined with 20 day old Group Policy gives the GPO_STALE warning with tags signin, office, network'
$r = Invoke-Scenario (M17 @{ Domain = $true; GpoDaysAgo = 1 })
Assert (-not (Get-Ids $r | Where-Object { $_ -eq 'GPO_STALE' }) -and (Find $r 'Group Policy is up to date').status -eq 'OK') 'ids: domain joined with fresh Group Policy has no GPO_STALE (OK)'
$r = Invoke-Scenario (M17 @{ GpoDaysAgo = 40 })
Assert (-not (Get-Ids $r | Where-Object { $_ -eq 'GPO_STALE' }) -and -not (Find $r 'Group Policy is up to date')) 'ids: not domain joined gives no Group Policy finding at all'
$r = Invoke-Scenario (M17 @{ Domain = $true })
Assert ((Find $r 'Group Policy is up to date').status -eq 'Info' -and -not (Get-Ids $r | Where-Object { $_ -eq 'GPO_STALE' })) 'ids: domain joined but time unreadable is Info without an id'
# Teams cache: a sparse file reports the size without using the disk
foreach ($case in @(@('NEW', 'Packages/MSTeams_8wekyb3d8bbwe/LocalCache'), @('CLASSIC', 'Microsoft/Teams'))) {
  $base = if ($case[0] -eq 'NEW') { Join-Path $tmp 'la' } else { Join-Path $tmp 'ad' }
  $dir = Join-Path $base $case[1]
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $fs = [IO.File]::Create((Join-Path $dir 'big.bin')); $fs.SetLength(1700MB); $fs.Dispose()
  $r = Invoke-Scenario $base17
  Remove-Item (Join-Path $tmp 'la'), (Join-Path $tmp 'ad') -Recurse -Force -ErrorAction SilentlyContinue
  $f = @($r.Json.findings | Where-Object { $_.id -eq "TEAMS_CACHE_LARGE_$($case[0])" })
  Assert ($f.Count -eq 1 -and $f[0].status -eq 'Warning' -and @(Get-Ids $r | Where-Object { $_ -like 'TEAMS_CACHE_LARGE_*' }).Count -eq 1) "ids: a large $($case[0].ToLower()) Teams cache has TEAMS_CACHE_LARGE_$($case[0]) and only that one"
}
$dir = Join-Path $tmp 'la/Packages/MSTeams_8wekyb3d8bbwe/LocalCache'; New-Item -ItemType Directory -Force -Path $dir | Out-Null
Set-Content (Join-Path $dir 'small.txt') 'x'
$r = Invoke-Scenario $base17
Remove-Item (Join-Path $tmp 'la') -Recurse -Force -ErrorAction SilentlyContinue
Assert ((Find $r 'New Teams: cache').status -eq 'Info' -and -not (Get-Ids $r | Where-Object { $_ -like 'TEAMS_*' })) 'ids: a small Teams cache is Info with no id'
# a scenario with every id validates against the schema; ids match the pattern; findings without an id have no "id" key
$r = Invoke-Scenario (M17 @{ ClockSkew = 600; Domain = $true; GpoDaysAgo = 20; Services = @{ Spooler = @{ Status = 'Stopped'; StartType = 'Automatic' } } })
& python3 -c "import json,sys,jsonschema; jsonschema.validate(json.load(open(sys.argv[1], encoding='utf-8')), json.load(open(sys.argv[2], encoding='utf-8')))" (Join-Path $r.Dir 'results.json') (Join-Path $root 'docs/results.schema.json') 2>$null
Assert ($LASTEXITCODE -eq 0) 'ids: results.json with ids validates against docs/results.schema.json'
Assert (@($r.Json.findings | Where-Object { $_.PSObject.Properties.Name -contains 'id' -and $_.id -notmatch '^[A-Z][A-Z0-9_]*$' }).Count -eq 0 -and @($r.Json.findings | Where-Object { -not ($_.PSObject.Properties.Name -contains 'id') }).Count -gt 0) 'ids: ids match the pattern and findings without one have no id key'
$sch = Get-Content (Join-Path $root 'docs/results.schema.json') -Raw | ConvertFrom-Json
Assert ($r.Json.version -eq '1.8.0') 'ids: the tool version is 1.8.0'

Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
if ($script:fail) { Write-Host "$script:fail test(s) failed" -ForegroundColor Red; exit 1 }
Write-Host 'All tests passed' -ForegroundColor Green
