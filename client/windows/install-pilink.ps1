<#
.SYNOPSIS
  PiLink stealth client for Windows.

.DESCRIPTION
  Installs WireGuard and wstunnel, turns your PiLink config (pilink-<name>.conf from
  add-client.sh) into a Windows-ready tunnel and imports it into the WireGuard app.
  After that you connect and disconnect with the normal WireGuard app.

  Easiest way to run it: double-click Install-PiLink.cmd next to this file.
  Full guide: docs/windows.md

.PARAMETER Config
  Path to your pilink-<name>.conf. If omitted, a file picker opens.

.PARAMETER Name
  Tunnel name shown in the WireGuard app. Default: PiLink

.PARAMETER Uninstall
  Removes everything this script installed (the WireGuard app itself stays).

.PARAMETER NoTest
  Skip the connection test at the end.
#>
[CmdletBinding()]
param(
  [string]$Config,
  [string]$Name = 'PiLink',
  [switch]$Uninstall,
  [switch]$NoTest
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest is very slow with the progress bar on PS 5.1
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# --- Settings ---------------------------------------------------------------
$InstallDir    = Join-Path $env:ProgramFiles 'PiLink'
$LogDir        = Join-Path $env:ProgramData 'PiLink'
$TaskName      = 'PiLink wstunnel'
$WgDir         = Join-Path $env:ProgramFiles 'WireGuard'
$WgExe         = Join-Path $WgDir 'wireguard.exe'
$WgConfDir     = Join-Path $WgDir 'Data\Configurations'
$WstunnelMajor = 11       # keep in step with the server (it only auto-updates within one major version)
$LocalPort     = 51820    # wstunnel listens on 127.0.0.1:51820, WireGuard sends there
# wstunnel looks up the server with DNS-over-HTTPS at one of these, which stays outside the tunnel.
# Otherwise it could only resolve the server through the tunnel it is supposed to carry.
$DohServers    = @(
  @{ Ip = '9.9.9.9'; Sni = 'dns.quad9.net' },
  @{ Ip = '1.1.1.1'; Sni = 'cloudflare-dns.com' }
)

# --- Helpers ----------------------------------------------------------------
function Say([string]$m)  { Write-Host "==> $m" -ForegroundColor Cyan }
function Ok([string]$m)   { Write-Host "    $m" -ForegroundColor Green }
function Warn([string]$m) { Write-Host "!!  $m" -ForegroundColor Yellow }

function Ask-YesNo([string]$Question, [bool]$Default = $true) {
  $hint = if ($Default) { '[Y/n]' } else { '[y/N]' }
  while ($true) {
    $a = (Read-Host "$Question $hint").Trim().ToLower()
    if ($a -eq '') { return $Default }
    if ($a -in @('y', 'yes', 'j', 'ja')) { return $true }
    if ($a -in @('n', 'no', 'nein')) { return $false }
  }
}

function Test-Admin {
  $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
  return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Only SYSTEM and Administrators may read the folder: it holds the private key and the secret path.
function Protect-Folder([string]$Path) {
  New-Item -ItemType Directory -Force -Path $Path | Out-Null
  & icacls.exe $Path /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Could not set permissions on $Path" }
}

function ConvertTo-UInt32([string]$Ip) {
  $b = ([Net.IPAddress]::Parse($Ip)).GetAddressBytes()
  [Array]::Reverse($b)
  return [uint64][BitConverter]::ToUInt32($b, 0)
}

function ConvertFrom-UInt32([uint64]$N) {
  $b = [BitConverter]::GetBytes([uint32]$N)
  [Array]::Reverse($b)
  return (New-Object Net.IPAddress (, $b)).ToString()
}

# 0.0.0.0/0 minus the given single addresses, as a list of CIDR prefixes.
# This is how the tunnel carries all IPv4 traffic except wstunnel's own connection.
function Get-AllExcept([string[]]$Exclude) {
  $nets = @([pscustomobject]@{ Base = [uint64]0; Len = 0 })
  foreach ($ipStr in $Exclude) {
    $ip = ConvertTo-UInt32 $ipStr
    $next = @()
    foreach ($n in $nets) {
      $base = [uint64]$n.Base; $len = [int]$n.Len
      $size = [uint64][math]::Pow(2, 32 - $len)
      if ($ip -lt $base -or $ip -ge ($base + $size)) { $next += $n; continue }
      while ($len -lt 32) {              # split in halves, keep the half without $ip
        $len++
        $half = [uint64][math]::Pow(2, 32 - $len)
        if ($ip -lt ($base + $half)) {
          $next += [pscustomobject]@{ Base = $base + $half; Len = $len }
        } else {
          $next += [pscustomobject]@{ Base = $base; Len = $len }
          $base = $base + $half
        }
      }                                  # what is left is $ip/32 itself: dropped
    }
    $nets = $next
  }
  return @($nets | Sort-Object { [uint64]$_.Base } | ForEach-Object { '{0}/{1}' -f (ConvertFrom-UInt32 $_.Base), $_.Len })
}

function Stop-Wstunnel {
  if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
    Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
  }
  $exe = Join-Path $InstallDir 'wstunnel.exe'
  Get-Process -Name wstunnel -ErrorAction SilentlyContinue |
    Where-Object { $_.Path -eq $exe } | Stop-Process -Force -ErrorAction SilentlyContinue
  Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*run-wstunnel.cmd*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

function Get-TunnelService([string]$TunnelName) {
  return Get-Service -Name "WireGuardTunnel`$$TunnelName" -ErrorAction SilentlyContinue
}

function Disconnect-Tunnel([string]$TunnelName) {
  if ((Get-TunnelService $TunnelName) -and (Test-Path $WgExe)) {
    & $WgExe /uninstalltunnelservice $TunnelName | Out-Null
    for ($i = 0; $i -lt 20 -and (Get-TunnelService $TunnelName); $i++) { Start-Sleep -Milliseconds 500 }
  }
}

# --- Uninstall --------------------------------------------------------------
function Invoke-Uninstall {
  $nameFile = Join-Path $InstallDir 'tunnel-name.txt'
  if (Test-Path $nameFile) { $script:Name = (Get-Content $nameFile -Raw).Trim() }
  Say "Removing PiLink (tunnel '$Name')"
  Disconnect-Tunnel $Name
  Stop-Wstunnel
  if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
  }
  foreach ($f in @("$Name.conf.dpapi", "$Name.conf")) {
    $p = Join-Path $WgConfDir $f
    if (Test-Path $p) { Remove-Item -Force $p }
  }
  foreach ($d in @($InstallDir, $LogDir)) {
    if (Test-Path $d) { Remove-Item -Recurse -Force $d }
  }
  Ok 'Done. The WireGuard app itself is still installed; remove it in Settings > Apps if you no longer need it.'
}

# --- Install steps ----------------------------------------------------------
function Select-ConfigFile {
  try {
    Add-Type -AssemblyName System.Windows.Forms
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Title = 'Select your PiLink config (pilink-<name>.conf)'
    $dlg.Filter = 'WireGuard config (*.conf)|*.conf|All files (*.*)|*.*'
    $dl = Join-Path $env:USERPROFILE 'Downloads'
    if (Test-Path $dl) { $dlg.InitialDirectory = $dl }
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { return $dlg.FileName }
  } catch { }
  return (Read-Host 'Path to your pilink-<name>.conf').Trim('"', ' ')
}

function Install-WireGuardApp {
  if (Test-Path $WgExe) { Ok 'WireGuard is already installed'; return }
  Say 'WireGuard is not installed yet'
  if (-not (Ask-YesNo 'Install the official WireGuard app now?')) {
    throw 'WireGuard is required. Install it from https://www.wireguard.com/install/ and run this again.'
  }
  if (Get-Command winget.exe -ErrorAction SilentlyContinue) {
    & winget.exe install --id WireGuard.WireGuard --exact --silent --accept-source-agreements --accept-package-agreements
  }
  if (-not (Test-Path $WgExe)) {
    $inst = Join-Path $env:TEMP 'wireguard-installer.exe'
    Invoke-WebRequest -Uri 'https://download.wireguard.com/windows-client/wireguard-installer.exe' -OutFile $inst -UseBasicParsing
    Start-Process -FilePath $inst -Wait
    Remove-Item $inst -ErrorAction SilentlyContinue
  }
  if (-not (Test-Path $WgExe)) {
    throw 'WireGuard could not be installed. Install it from https://www.wireguard.com/install/ and run this again.'
  }
  Ok 'WireGuard installed'
}

function Install-Wstunnel {
  $arch = switch ($env:PROCESSOR_ARCHITECTURE) { 'ARM64' { 'arm64' } 'x86' { '386' } default { 'amd64' } }
  Say "Downloading wstunnel $WstunnelMajor.x ($arch)"
  $releases = Invoke-RestMethod -Uri 'https://api.github.com/repos/erebe/wstunnel/releases?per_page=30' `
                                -Headers @{ 'User-Agent' = 'pilink-windows-installer' }
  $asset = $null; $tag = $null
  foreach ($r in $releases) {           # newest first
    if ($r.draft -or $r.prerelease -or $r.tag_name -notmatch "^v$WstunnelMajor\.") { continue }
    foreach ($a in $r.assets) {
      if ($a.name -like "*_windows_$arch.tar.gz") { $asset = $a; $tag = $r.tag_name; break }
    }
    if ($asset) { break }
  }
  if (-not $asset) { throw "No wstunnel $WstunnelMajor.x release for windows_$arch found on GitHub." }

  $tmp = Join-Path $env:TEMP ('pilink-' + [guid]::NewGuid())
  New-Item -ItemType Directory -Path $tmp | Out-Null
  try {
    $tgz = Join-Path $tmp 'wstunnel.tar.gz'
    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $tgz -UseBasicParsing
    & "$env:SystemRoot\System32\tar.exe" -xzf $tgz -C $tmp
    if ($LASTEXITCODE -ne 0) { throw 'Could not unpack wstunnel (tar.exe failed).' }
    $exe = Get-ChildItem -Path $tmp -Recurse -Filter 'wstunnel.exe' | Select-Object -First 1
    if (-not $exe) { throw 'wstunnel.exe not found in the download.' }
    Copy-Item $exe.FullName (Join-Path $InstallDir 'wstunnel.exe') -Force
  } finally {
    Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
  }
  Ok "wstunnel $tag installed"
}

function Invoke-Install {
  # 1. Config file
  if (-not $Config) { $Config = Select-ConfigFile }
  if (-not $Config -or -not (Test-Path -LiteralPath $Config)) { throw "Config file not found: $Config" }
  if ($Name -notmatch '^[A-Za-z0-9_=+.-]{1,32}$') { throw "Invalid tunnel name '$Name' (letters, digits, _ = + . - ; max 32)." }
  $text = (Get-Content -LiteralPath $Config -Raw) -replace "`r", ''
  if ($text -notmatch '(?m)^\s*PrivateKey\s*=') { throw "$Config does not look like a WireGuard config." }

  # 2. Server and secret path: read from the "wstunnel client" comment line, otherwise ask
  $server = $null; $port = '443'; $spath = $null
  if ($text -match 'wss://([A-Za-z0-9.-]+)(?::(\d+))?') { $server = $Matches[1]; if ($Matches[2]) { $port = $Matches[2] } }
  if ($text -match '--http-upgrade-path-prefix\s+([^\s''"]+)') { $spath = $Matches[1] }
  if (-not $server) { $server = (Read-Host 'Server domain (e.g. vpn.example.org)').Trim() }
  if (-not $spath)  { $spath  = (Read-Host 'Secret path (ask whoever runs the server)').Trim() }
  if ($server -notmatch '^[A-Za-z0-9.-]+$') { throw "Invalid server name '$server'." }
  if ($spath -notmatch '^[A-Za-z0-9_-]+$')  { throw 'The secret path may only contain letters, digits, - and _.' }
  Ok "Server: $server (port $port)"

  # 3. Resolve the server: these addresses must bypass the tunnel
  Say "Looking up $server"
  $serverIps = @(Resolve-DnsName -Name $server -Type A -ErrorAction Stop |
                 Where-Object { $_.Type -eq 'A' } | ForEach-Object { $_.IPAddress } | Sort-Object -Unique)
  if ($serverIps.Count -eq 0) { throw "Cannot resolve $server." }
  foreach ($ip in $serverIps) {
    if ($ip -match '^100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.') {
      throw "$server resolves to a Tailscale address ($ip). Quit Tailscale on this PC and try again."
    }
  }
  Ok ('Server address: ' + ($serverIps -join ', '))

  # DNS servers used inside the tunnel must not be the DoH server that bypasses it
  $tunnelDns = @()
  if ($text -match '(?m)^\s*DNS\s*=\s*(.+)$') { $tunnelDns = @($Matches[1] -split '\s*,\s*') }
  $doh = $DohServers | Where-Object { $tunnelDns -notcontains $_.Ip } | Select-Object -First 1

  # 4. Build the Windows tunnel config
  $allowed = (Get-AllExcept (@($serverIps) + $doh.Ip)) + @('::/1', '8000::/1')
  $lines = @()
  $section = ''
  $hasMtu = $false
  foreach ($line in ($text -split "`n")) {
    $t = $line.Trim()
    if ($t -eq '' -or $t.StartsWith('#')) { continue }
    if ($t -match '^\[(.+)\]$') {
      if ($section -eq 'Interface' -and -not $hasMtu) { $lines += 'MTU = 1280' }
      $section = $Matches[1]; $lines += ''; $lines += $t; continue
    }
    if ($section -eq 'Interface' -and $t -match '^Address\s*=\s*(.+)$') {
      $addr = $Matches[1]
      # An IPv6 address in the tunnel, so IPv6 traffic goes into the tunnel (and is dropped there) instead of leaking
      if ($addr -notmatch ':' -and $addr -match '\d+\.\d+\.\d+\.(\d+)') { $addr += ", fd77::$($Matches[1])/128" }
      $lines += "Address = $addr"; continue
    }
    if ($section -eq 'Interface' -and $t -match '^MTU\s*=') { $hasMtu = $true; $lines += 'MTU = 1280'; continue }
    if ($section -eq 'Peer' -and $t -match '^Endpoint\s*=')   { $lines += "Endpoint = 127.0.0.1:$LocalPort"; continue }
    if ($section -eq 'Peer' -and $t -match '^AllowedIPs\s*=') { $lines += 'AllowedIPs = ' + ($allowed -join ', '); continue }
    $lines += $t
  }
  if ($section -eq 'Interface' -and -not $hasMtu) { $lines += 'MTU = 1280' }
  $wgConf = (($lines | Select-Object -Skip 1) -join "`r`n") + "`r`n"

  $serverTunnelIp = $null
  if ($text -match '(?m)^\s*Address\s*=\s*(\d+\.\d+\.\d+)\.\d+') { $serverTunnelIp = "$($Matches[1]).1" }

  # 5. Software
  Install-WireGuardApp
  Stop-Wstunnel
  Protect-Folder $InstallDir
  Protect-Folder $LogDir
  Install-Wstunnel

  # 6. Background task that keeps wstunnel running. It only opens a connection while the
  #    WireGuard tunnel is switched on (no traffic = no connection to the server).
  Say 'Setting up the wstunnel background task'
  $exe  = Join-Path $InstallDir 'wstunnel.exe'
  $log  = Join-Path $LogDir 'wstunnel.log'
  $run  = Join-Path $InstallDir 'run-wstunnel.cmd'
  $wstArgs = @(
    'client', '--tls-verify-certificate', '--dns-resolver-prefer-ipv4',
    "--dns-resolver `"dns+https://$($doh.Ip)?sni=$($doh.Sni)`"",
    "--http-upgrade-path-prefix $spath",
    "-L `"udp://127.0.0.1:$($LocalPort):127.0.0.1:51820?timeout_sec=120`"",
    "`"wss://$($server):$port`""
  ) -join ' '
  $cmd = @(
    '@echo off',
    'rem PiLink: keeps the local wstunnel client running. Started by the scheduled task "PiLink wstunnel".',
    ':loop',
    "`"$exe`" $wstArgs > `"$log`" 2>&1",
    'ping -n 6 127.0.0.1 >nul',
    'goto loop'
  ) -join "`r`n"
  Set-Content -Path $run -Value $cmd -Encoding ASCII
  Set-Content -Path (Join-Path $InstallDir 'tunnel-name.txt') -Value $Name -Encoding ASCII

  $action    = New-ScheduledTaskAction -Execute 'cmd.exe' -Argument "/c `"$run`""
  $trigger   = New-ScheduledTaskTrigger -AtStartup
  $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
  $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
                 -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) `
                 -StartWhenAvailable -MultipleInstances IgnoreNew
  Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal `
                         -Settings $settings -Force | Out-Null
  Start-ScheduledTask -TaskName $TaskName
  $listening = $false
  for ($i = 0; $i -lt 20 -and -not $listening; $i++) {
    Start-Sleep -Milliseconds 500
    $listening = [bool](Get-NetUDPEndpoint -LocalAddress 127.0.0.1 -LocalPort $LocalPort -ErrorAction SilentlyContinue)
  }
  if (-not $listening) {
    Warn "wstunnel is not listening on 127.0.0.1:$LocalPort. Log: $log"
    if (Test-Path $log) { Get-Content $log -Tail 15 | ForEach-Object { Write-Host "    $_" } }
    throw 'wstunnel did not start.'
  }
  Ok "wstunnel is running (log: $log)"

  # 7. Import the tunnel into the WireGuard app
  Say "Importing tunnel '$Name' into WireGuard"
  $plainConf = Join-Path $InstallDir "$Name.conf"
  Set-Content -Path $plainConf -Value $wgConf -Encoding ASCII -NoNewline
  Disconnect-Tunnel $Name
  $imported = $null
  if (-not (Get-Service -Name 'WireGuardManager' -ErrorAction SilentlyContinue)) {
    & $WgExe /installmanagerservice | Out-Null
    Start-Sleep -Seconds 3
  }
  if (Test-Path $WgConfDir) {
    $dpapi = Join-Path $WgConfDir "$Name.conf.dpapi"
    if (Test-Path $dpapi) { Remove-Item -Force $dpapi }
    Copy-Item $plainConf (Join-Path $WgConfDir "$Name.conf") -Force
    # The WireGuard manager encrypts .conf files in this folder by itself
    for ($i = 0; $i -lt 20 -and -not (Test-Path $dpapi); $i++) { Start-Sleep -Milliseconds 500 }
    if (Test-Path $dpapi) { $imported = $dpapi }
  }
  if ($imported) {
    Ok "Tunnel '$Name' is now in the WireGuard app"
  } else {
    Warn 'Automatic import did not work. Import it by hand in the WireGuard app:'
    Warn "  'Import tunnel(s) from file' > $plainConf"
  }

  # 8. Connection test (connects, checks, disconnects again)
  if (-not $NoTest -and (Ask-YesNo 'Test the connection now? It connects for a few seconds and disconnects again.')) {
    $confForTest = if ($imported) { $imported } else { $plainConf }
    Say 'Connecting'
    & $WgExe /installtunnelservice $confForTest | Out-Null
    $up = $false
    for ($i = 0; $i -lt 30 -and -not $up; $i++) {
      Start-Sleep -Milliseconds 500
      $svc = Get-TunnelService $Name
      $up = $svc -and $svc.Status -eq 'Running'
    }
    Start-Sleep -Seconds 3
    $pingOk = $false
    if ($up -and $serverTunnelIp) { $pingOk = Test-Connection -ComputerName $serverTunnelIp -Count 3 -Quiet }
    $publicIp = $null
    if ($pingOk) {
      try { $publicIp = (Invoke-RestMethod -Uri 'https://ifconfig.me/ip' -UseBasicParsing -TimeoutSec 10).ToString().Trim() } catch { }
    }
    Say 'Disconnecting'
    Disconnect-Tunnel $Name
    if ($pingOk) {
      Ok "Server answers through the tunnel ($serverTunnelIp)."
      if ($publicIp) { Ok "Your public IP while connected: $publicIp" }
    } else {
      Warn 'The server did not answer through the tunnel. Last lines of the wstunnel log:'
      if (Test-Path $log) { Get-Content $log -Tail 15 | ForEach-Object { Write-Host "    $_" } }
      Warn 'See docs/windows.md, section "Troubleshooting".'
    }
  }

  Write-Host ''
  Write-Host "Done. Connect and disconnect with the WireGuard app (tunnel '$Name')." -ForegroundColor Green
  Write-Host "You can delete $Config now; a copy is stored in $InstallDir (admins only)." -ForegroundColor Green
}

# --- Main -------------------------------------------------------------------
if (-not (Test-Admin)) {
  # Restart elevated; the UAC prompt appears
  $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Name', $Name)
  if ($Config)    { $argList += @('-Config', "`"$((Resolve-Path -LiteralPath $Config).Path)`"") }
  if ($Uninstall) { $argList += '-Uninstall' }
  if ($NoTest)    { $argList += '-NoTest' }
  Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList
  exit
}

try {
  Write-Host 'PiLink for Windows' -ForegroundColor White
  if ($Uninstall) { Invoke-Uninstall } else { Invoke-Install }
} catch {
  Write-Host ''
  Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
}
Write-Host ''
Read-Host 'Press Enter to close' | Out-Null
