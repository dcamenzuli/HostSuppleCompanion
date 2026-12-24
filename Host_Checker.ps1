[CmdletBinding()]
param(
    [string]$HostUrl = "",
    [string]$Token = "",
    [int]$Port = 0,
    [string]$HostDataDir = ""
)

$ErrorActionPreference = "Stop"

$script:Failures = New-Object System.Collections.ArrayList
$script:Warnings = New-Object System.Collections.ArrayList
$script:Fixes = New-Object System.Collections.ArrayList

function Write-Section {
    param([string]$Title)
    Write-Host ""
    Write-Host "== $Title ==" -ForegroundColor Cyan
}

function Write-Ok {
    param([string]$Message)
    Write-Host "[OK]   $Message" -ForegroundColor Green
}

function Add-Fix {
    param([string]$Fix)
    if ($Fix -and -not $script:Fixes.Contains($Fix)) {
        [void]$script:Fixes.Add($Fix)
    }
}

function Write-Warn {
    param([string]$Message, [string]$Fix = "")
    Write-Host "[WARN] $Message" -ForegroundColor Yellow
    [void]$script:Warnings.Add($Message)
    Add-Fix $Fix
}

function Write-Fail {
    param([string]$Message, [string]$Fix = "")
    Write-Host "[FAIL] $Message" -ForegroundColor Red
    [void]$script:Failures.Add($Message)
    Add-Fix $Fix
}

function Write-Info {
    param([string]$Message)
    Write-Host "       $Message" -ForegroundColor DarkGray
}

function Invoke-HttpJson {
    param(
        [string]$Url,
        [hashtable]$Headers = @{}
    )
    $params = @{
        Uri        = $Url
        TimeoutSec = 5
        ErrorAction = "Stop"
    }
    if ($PSVersionTable.PSVersion.Major -lt 6) {
        $params["UseBasicParsing"] = $true
    }
    if ($Headers.Count -gt 0) {
        $params["Headers"] = $Headers
    }
    try {
        $data = Invoke-RestMethod @params
        return @{ Ok = $true; Data = $data; Status = 200; Error = ""; Body = "" }
    }
    catch {
        $status = 0
        $body = ""
        $response = $_.Exception.Response
        if ($response) {
            try {
                $status = [int]$response.StatusCode
            }
            catch {
                try { $status = [int]$response.StatusCode.value__ } catch { $status = 0 }
            }
            try {
                if ($response.Content -and $response.Content.ReadAsStringAsync) {
                    $body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
                }
                elseif ($response.GetResponseStream) {
                    $reader = New-Object System.IO.StreamReader($response.GetResponseStream())
                    $body = $reader.ReadToEnd()
                    $reader.Close()
                }
            }
            catch {}
        }
        return @{ Ok = $false; Data = $null; Status = $status; Error = $_.Exception.Message; Body = $body }
    }
}

function Get-LanAddresses {
    try {
        $addresses = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop |
            Where-Object {
                $_.IPAddress -notlike "127.*" -and
                $_.IPAddress -notlike "169.254.*"
            } |
            Select-Object -ExpandProperty IPAddress -Unique
        return @($addresses)
    }
    catch {
        try {
            $addresses = [System.Net.Dns]::GetHostAddresses([System.Net.Dns]::GetHostName()) |
                Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork } |
                ForEach-Object { $_.IPAddressToString }
            return @($addresses | Where-Object { $_ -notlike "127.*" -and $_ -notlike "169.254.*" })
        }
        catch {
            return @()
        }
    }
}

$isAdmin = $false
try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    $isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
catch {}

if (-not $HostDataDir) {
    $programData = $env:ProgramData
    if (-not $programData) { $programData = "C:\ProgramData" }
    $HostDataDir = Join-Path $programData "SuppleCompanionHost"
}

$configPath = Join-Path $HostDataDir "config.json"
$connectionPath = Join-Path $HostDataDir "connection.txt"
$logPath = Join-Path $HostDataDir "host.log"
$hostPresent = Test-Path $HostDataDir
$config = $null
$connectionUrls = @()
$connectionToken = ""
$localUrls = @()

Write-Section "Host Checker"
Write-Host "Machine: $env:COMPUTERNAME"
Write-Host "Admin PowerShell: $isAdmin"
Write-Host "Host data folder: $HostDataDir"
if ($hostPresent) {
    Write-Info "Host files were found on this machine. Service and endpoint checks will run."
}
else {
    Write-Info "Host files were not found on this machine. Running client connection checks only."
}

if (-not $hostPresent -and -not $HostUrl) {
    Write-Section "Usage"
    Write-Fail "No host files were found and no -HostUrl was supplied." "Run this script on the host PC, or run it from a client with: .\Host_Checker.ps1 -HostUrl http://HOST-IP:47832 -Token YOUR_TOKEN"
}

if ($hostPresent) {
    Write-Section "Host files and config"

    foreach ($name in @("config.json", "connection.txt", "companion-data.json")) {
        $path = Join-Path $HostDataDir $name
        if (Test-Path $path) {
            Write-Ok "Found $name"
        }
        elseif ($name -eq "companion-data.json") {
            Write-Info "companion-data.json does not exist yet. The host creates it after the first sync or upload."
        }
        else {
            Write-Fail "$name is missing from $HostDataDir." "Run the host installer again as administrator, or run: `"C:\Program Files\Supple Companion Host\supple-companion-host.exe`" init"
        }
    }

    if (Test-Path $configPath) {
        try {
            $config = Get-Content $configPath -Raw | ConvertFrom-Json
            Write-Ok "config.json parsed."
            Write-Info "bind=$($config.bind) port=$($config.port)"
            Write-Info "dataFile=$($config.dataFile)"
            if (-not $config.token -or $config.token.Trim().Length -lt 20) {
                Write-Fail "config.json has no usable token." "Run the host installer again or run init to generate a token."
            }
            else {
                Write-Ok "Token is present in config.json."
            }
            if (-not $config.bind) {
                Write-Fail "config.json has no bind address." "Set bind to 0.0.0.0 in config.json and restart the service."
            }
            elseif ($config.bind -ne "0.0.0.0") {
                if ($config.bind -eq "127.0.0.1" -or $config.bind -eq "localhost") {
                    Write-Fail "Host is bound to $($config.bind), so other devices cannot reach it." "Set bind to 0.0.0.0 in config.json and restart the service."
                }
                else {
                    Write-Warn "Host is bound only to $($config.bind)." "Use bind 0.0.0.0 if other devices need to connect."
                }
            }
            else {
                Write-Ok "Host binds to all network interfaces."
            }
        }
        catch {
            Write-Fail "config.json could not be read: $($_.Exception.Message)" "Fix or replace config.json by running init."
        }
    }

    if (Test-Path $connectionPath) {
        foreach ($line in Get-Content $connectionPath) {
            if ($line -match "^URL:\s*(.+)$") {
                $connectionUrls += $Matches[1].Trim()
            }
            elseif ($line -match "^Local URL:\s*(.+)$") {
                $localUrls += $Matches[1].Trim()
            }
            elseif ($line -match "^Token:\s*(.+)$") {
                $connectionToken = $Matches[1].Trim()
            }
        }
        if ($connectionUrls.Count -gt 0) {
            Write-Ok "connection.txt lists URL: $($connectionUrls[0])"
        }
        else {
            Write-Fail "connection.txt has no URL line." "Run the host installer again as administrator or run init to regenerate connection.txt."
        }
        if ($connectionUrls.Count -gt 1) {
            Write-Info "Extra URLs in connection.txt: $($connectionUrls[1..($connectionUrls.Count - 1)] -join ', ')"
        }
        if ($connectionToken) {
            if ($config -and $config.token -and $connectionToken -ne $config.token) {
                Write-Fail "Token in connection.txt does not match config.json." "Run init or reinstall to rewrite connection.txt with the current token."
            }
            else {
                Write-Ok "connection.txt token matches."
            }
        }
        else {
            Write-Fail "connection.txt has no Token line." "Run init or reinstall to rewrite connection.txt."
        }
    }
}

if (-not $Token) {
    if ($connectionToken) { $Token = $connectionToken }
    elseif ($config -and $config.token) { $Token = $config.token }
}

$effectivePort = 47832
if ($Port -gt 0) { $effectivePort = $Port }
elseif ($config -and $config.port) { $effectivePort = [int]$config.port }

if (-not $HostUrl) {
    $lanUrl = $connectionUrls | Where-Object { $_ -notmatch "://(127\.0\.0\.1|localhost)(:|\/|$)" } | Select-Object -First 1
    if ($lanUrl) { $HostUrl = $lanUrl }
    elseif ($connectionUrls.Count -gt 0) { $HostUrl = $connectionUrls[0] }
    else { $HostUrl = "http://127.0.0.1:$effectivePort" }
}
$HostUrl = $HostUrl.TrimEnd("/")

if ($HostUrl -match "://(127\.0\.0\.1|localhost)(:(\d+))?") {
    if ($hostPresent -and $connectionUrls.Count -gt 0) {
        Write-Fail "connection.txt only gives a loopback URL ($HostUrl)." "Run init or reinstall HostSuppleCompanion 0.2.1 or newer so connection.txt lists the LAN address."
    }
    else {
        Write-Warn "The URL uses loopback ($HostUrl). Other devices cannot use it." "Use the host's LAN address, for example http://192.168.50.50:$effectivePort"
    }
}

if ($hostPresent) {
    Write-Section "Network addresses"
    $localIps = Get-LanAddresses
    if ($localIps.Count -gt 0) {
        Write-Info "Local IPv4 addresses: $($localIps -join ', ')"
        $lanUrls = $connectionUrls | Where-Object { $_ -notmatch "://(127\.0\.0\.1|localhost)(:|\/|$)" }
        if ($lanUrls.Count -eq 0) {
            if ($connectionUrls.Count -gt 0) {
                Write-Fail "No LAN URL was found in connection.txt." "Run init or reinstall HostSuppleCompanion 0.2.1 or newer."
            }
        }
        else {
            $matched = $false
            foreach ($url in $lanUrls) {
                try {
                    $uri = [Uri]$url
                    if ($localIps -contains $uri.Host) {
                        Write-Ok "LAN URL matches a local address: $url"
                        $matched = $true
                    }
                    elseif ($uri.Host -match "^\d+\.\d+\.\d+\.\d+$") {
                        Write-Warn "LAN URL $url does not match this PC's IPv4 addresses." "Run init to refresh connection.txt, or pick the URL that matches your active network adapter."
                    }
                    else {
                        Write-Info "LAN URL uses host name $($uri.Host). Could not verify it against adapter addresses."
                    }
                }
                catch {
                    Write-Warn "Could not parse URL in connection.txt: $url" "Run init to rewrite connection.txt."
                }
            }
            if (-not $matched -and $lanUrls.Count -gt 0) {
                Write-Info "Use the URL that matches the address of your active Ethernet or Wi-Fi adapter."
            }
        }
    }
    else {
        Write-Warn "Could not list local IPv4 addresses." "Check network adapters with ipconfig."
    }
}

$service = $null
$serviceCim = $null
$exePath = "C:\Program Files\Supple Companion Host\supple-companion-host.exe"

if ($hostPresent) {
    Write-Section "Windows service"

    try {
        $service = Get-Service -Name "SuppleCompanionHost" -ErrorAction SilentlyContinue
    }
    catch {}
    if (-not $service) {
        Write-Fail "Windows service SuppleCompanionHost is not installed." "Run HostSuppleCompanion-Setup-0.2.1.exe or newer as administrator, then run this checker again."
    }
    else {
        try {
            $serviceCim = Get-CimInstance Win32_Service -Filter "Name='SuppleCompanionHost'" -ErrorAction Stop
        }
        catch {}
        if ($serviceCim) {
            if ($serviceCim.PathName) {
                if ($serviceCim.PathName -match '^"([^"]+)"') {
                    $exePath = $Matches[1]
                }
                else {
                    $exePath = ($serviceCim.PathName -split "\s+")[0]
                }
                Write-Info "Service command: $($serviceCim.PathName)"
                if (Test-Path $exePath) {
                    Write-Ok "Service executable exists: $exePath"
                }
                else {
                    Write-Fail "Service executable was not found: $exePath" "Reinstall HostSuppleCompanion with the latest installer."
                }
                if ($serviceCim.PathName -notmatch "\sservice(`"|\s|$)") {
                    Write-Warn "Service command line does not include the service argument." "Reinstall HostSuppleCompanion with the latest installer to fix the service registration."
                }
            }
        }
        if ($service.Status -eq "Running") {
            Write-Ok "Service state is Running."
        }
        else {
            Write-Fail "Service state is $($service.Status)." "Start the service from an administrator PowerShell with: sc.exe start SuppleCompanionHost"
        }
        if ($serviceCim -and $serviceCim.StartMode) {
            Write-Info "Start mode: $($serviceCim.StartMode)"
        }
    }

    Write-Section "Port and listener"
    $listeners = @()
    try {
        $listeners = @(Get-NetTCPConnection -LocalPort $effectivePort -State Listen -ErrorAction SilentlyContinue)
    }
    catch {}
    if ($listeners.Count -gt 0) {
        $addresses = @($listeners | Select-Object -ExpandProperty LocalAddress -Unique)
        Write-Ok "TCP port $effectivePort is listening on $($addresses -join ', ')."
        if ($addresses -contains "0.0.0.0" -or $addresses -contains "::") {
            Write-Ok "Listener accepts connections from the local network."
        }
        elseif ($addresses -contains "127.0.0.1") {
            Write-Fail "Port $effectivePort is listening only on loopback." "Set bind to 0.0.0.0 in config.json and restart the service."
        }
        else {
            Write-Info "Listener is bound to a specific address. Other devices can connect only through that address."
        }
        if ($serviceCim -and $serviceCim.ProcessId -gt 0) {
            $owners = @($listeners | Select-Object -ExpandProperty OwningProcess -Unique)
            if ($owners -notcontains [int]$serviceCim.ProcessId) {
                Write-Warn "Port $effectivePort is owned by PID $($owners -join ', ') instead of the service PID $($serviceCim.ProcessId)." "Stop the other program using port $effectivePort or change the port in config.json and the firewall rule."
            }
        }
    }
    else {
        Write-Fail "Nothing is listening on TCP port $effectivePort." "Start the service with: sc.exe start SuppleCompanionHost. If it will not start, run the host exe with the console argument as administrator to see the error."
    }

    Write-Section "Firewall"
    try {
        $rules = @(Get-NetFirewallRule -DisplayName "Supple Companion Host" -ErrorAction SilentlyContinue)
        $rule = $rules | Select-Object -First 1
        if (-not $rule) {
            if ($isAdmin) {
                Write-Fail "No firewall rule named Supple Companion Host was found." ("Run as administrator: netsh advfirewall firewall add rule name=`"Supple Companion Host`" dir=in action=allow protocol=TCP localport={0} profile=private,domain program=`"{1}`"" -f $effectivePort, $exePath)
            }
            else {
                Write-Warn "No firewall rule was visible without administrator rights." "Run this checker from an administrator PowerShell to verify or add the firewall rule."
            }
        }
        else {
            if ($rule.Enabled -eq "True" -and $rule.Direction -eq "Inbound" -and $rule.Action -eq "Allow") {
                Write-Ok "Firewall rule is enabled for inbound allow."
            }
            else {
                Write-Fail "Firewall rule is not enabled for inbound allow." ("Run as administrator: netsh advfirewall firewall delete rule name=`"Supple Companion Host`" then add it again for TCP {0}." -f $effectivePort)
            }
            $portFilter = $rule | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue
            if ($portFilter -and ($portFilter.LocalPort -contains "$effectivePort")) {
                Write-Ok "Firewall rule covers TCP port $effectivePort."
            }
            else {
                Write-Fail "Firewall rule does not cover TCP port $effectivePort." ("Run as administrator: netsh advfirewall firewall delete rule name=`"Supple Companion Host`" and add it again with localport={0}." -f $effectivePort)
            }
            Write-Info "Firewall rule profile: $($rule.Profile)"
            try {
                $profiles = @(Get-NetConnectionProfile -ErrorAction SilentlyContinue)
                foreach ($profile in $profiles) {
                    if ($profile.NetworkCategory -eq "Public") {
                        Write-Warn "Network $($profile.Name) is set to Public." "Set the network profile to Private, or add the Public profile to the firewall rule if this network is trusted."
                    }
                }
            }
            catch {}
        }
    }
    catch {
        if ($isAdmin) {
            Write-Fail "Firewall rule could not be read: $($_.Exception.Message)" ("Run as administrator: netsh advfirewall firewall add rule name=`"Supple Companion Host`" dir=in action=allow protocol=TCP localport={0} profile=private,domain program=`"{1}`"" -f $effectivePort, $exePath)
        }
        else {
            Write-Warn "Firewall rule could not be checked without administrator rights." "Run this checker from an administrator PowerShell to verify the firewall rule."
        }
    }
}

Write-Section "HTTP checks"
$targetBase = $HostUrl.TrimEnd("/")
$localBase = "http://127.0.0.1:$effectivePort"

if ($hostPresent) {
    $localHealth = Invoke-HttpJson "$localBase/health"
    if ($localHealth.Ok) {
        Write-Ok "Local health endpoint answered: $($localHealth.Data.service) $($localHealth.Data.version)"
        if ($localHealth.Data.version -and ([version]$localHealth.Data.version -lt [version]"0.2.1")) {
            Write-Warn "Host version is $($localHealth.Data.version). Version 0.2.1 or newer shows the real LAN address." "Install the latest HostSuppleCompanion release."
        }
    }
    else {
        Write-Fail "Local health check failed at $localBase/health: $($localHealth.Error)" "Make sure the service is running and listening on port $effectivePort, then check host.log."
    }
}

if ($targetBase -ne $localBase) {
    $targetHealth = Invoke-HttpJson "$targetBase/health"
    if ($targetHealth.Ok) {
        Write-Ok "Health endpoint answered: $targetBase/health"
    }
    else {
        Write-Fail "Health check failed at $targetBase/health: $($targetHealth.Error)" "From another device, this usually means the firewall or network profile blocks TCP $effectivePort. On the host, check the bind address and firewall rule."
    }
}

if (-not $Token) {
    Write-Fail "No token is available for the API check." "Pass -Token, or run this on the host where connection.txt is available."
}
else {
    $headers = @{ Authorization = "Bearer $Token" }
    $ping = Invoke-HttpJson "$targetBase/api/v1/ping" $headers
    if ($ping.Ok) {
        Write-Ok "Token accepted by $targetBase."
    }
    elseif ($ping.Status -eq 401) {
        Write-Fail "The host rejected the token (HTTP 401)." "Copy the Token line from C:\ProgramData\SuppleCompanionHost\connection.txt into the app and run this checker again."
    }
    else {
        Write-Fail "Ping request failed at $targetBase/api/v1/ping: $($ping.Error)" "Check the URL, service state and firewall."
    }

    $store = Invoke-HttpJson "$targetBase/api/v1/store" $headers
    if ($store.Ok) {
        $count = 0
        $doc = $store.Data.document
        if ($doc -and $doc.characters) {
            $count = @($doc.characters).Count
        }
        if ($store.Data.revision -gt 0 -and $count -gt 0) {
            Write-Ok "Store is reachable. Revision $($store.Data.revision) holds $count character(s)."
        }
        elseif ($store.Data.revision -gt 0) {
            Write-Ok "Store is reachable at revision $($store.Data.revision) with no characters yet."
        }
        else {
            Write-Warn "Host is reachable but has no saved app data yet." "In Remote Supple Companion, use Upload App-Data with companion-data.json, or Save and Sync."
        }
    }
    elseif ($store.Status -eq 401) {
        Write-Fail "Store request was rejected with HTTP 401." "Use the current token from connection.txt."
    }
    else {
        Write-Fail "Store request failed at $targetBase/api/v1/store: $($store.Error)" "Check host.log and the service state."
    }
}

if ($script:Failures.Count -gt 0 -or $script:Warnings.Count -gt 0) {
    if (Test-Path $logPath) {
        Write-Section "Recent host log"
        try {
            Get-Content $logPath -Tail 15 | ForEach-Object { Write-Info $_ }
        }
        catch {}
    }
    if ($hostPresent) {
        Write-Section "Recent service events"
        try {
            $events = Get-WinEvent -FilterHashtable @{ LogName = "System"; ProviderName = "Service Control Manager" } -MaxEvents 80 -ErrorAction Stop |
                Where-Object { $_.Message -match "SuppleCompanionHost" } |
                Select-Object -First 5
            if ($events) {
                foreach ($event in $events) {
                    Write-Info "$($event.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss')) $($event.Message -replace '\s+', ' ')"
                }
            }
            else {
                Write-Info "No recent Service Control Manager events mention SuppleCompanionHost."
            }
        }
        catch {
            Write-Info "Could not read Service Control Manager events. Run as administrator for event details."
        }
    }
}

Write-Section "Summary"
if ($script:Failures.Count -eq 0 -and $script:Warnings.Count -eq 0) {
    Write-Host "No problems found. The host is running and reachable." -ForegroundColor Green
    exit 0
}

if ($script:Warnings.Count -gt 0) {
    Write-Host "Warnings: $($script:Warnings.Count)" -ForegroundColor Yellow
    foreach ($warning in $script:Warnings) {
        Write-Host "  - $warning" -ForegroundColor Yellow
    }
}
if ($script:Failures.Count -gt 0) {
    Write-Host "Failures: $($script:Failures.Count)" -ForegroundColor Red
    foreach ($failure in $script:Failures) {
        Write-Host "  - $failure" -ForegroundColor Red
    }
}
if ($script:Fixes.Count -gt 0) {
    Write-Host ""
    Write-Host "Recommended fixes:" -ForegroundColor Cyan
    $index = 1
    foreach ($fix in $script:Fixes) {
        Write-Host "  $index. $fix"
        $index++
    }
}

if ($script:Failures.Count -gt 0) {
    exit 1
}
exit 0
