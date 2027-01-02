# SPDX-FileCopyrightText: 2027 Nextcloud GmbH and Nextcloud contributors
# SPDX-License-Identifier: GPL-2.0-or-later

# Installs the MSI over the previous release, then lets the client fetch an update from a local copy of the update server.
# Changes the hosts file and the trusted root certificates, so run it on a disposable machine only.
param(
    [Parameter(Mandatory)] [string] $Msi,
    [Parameter(Mandatory)] [string] $OutputDir,
    [string] $PreviousMsi
)

$ErrorActionPreference = 'Stop'
$exe = Join-Path $env:ProgramFiles 'EgyHosting Drive\egyhostingdrive.exe'
$updateHost = 'drive.egyhosting.com'
$updateSeconds = 90
$dialogSeconds = 20
New-Item -ItemType Directory -Force $OutputDir | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

function Invoke-Msi([string] $action, [string] $file, [string] $log) {
    $process = Start-Process msiexec -ArgumentList "$action `"$file`" /qn /norestart LAUNCH=0 /l*v `"$OutputDir\$log`"" -Wait -PassThru
    # 3010: success, restart needed
    if ($process.ExitCode -notin 0, 3010) { throw "msiexec $action failed with exit code $($process.ExitCode)" }
}

function Get-InstalledVersion {
    $entries = @(Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*' |
        Where-Object DisplayName -eq 'EgyHosting Drive')
    if ($entries.Count -ne 1) { throw "Expected one installed client, found $($entries.Count)" }
    $entries[0].DisplayVersion
}

function Save-Screenshot([string] $name) {
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
    $bitmap.Save("$OutputDir\$name.png")
    $graphics.Dispose()
    $bitmap.Dispose()
}

function Start-Client([string] $log) {
    Start-Process $exe -ArgumentList "--logdebug --logflush --logfile `"$OutputDir\$log`"" -PassThru
}

function Stop-Client($client) {
    if (!$client.HasExited) {
        Stop-Process -Id $client.Id -Force
        $client.WaitForExit()
    }
}

function Get-DownloadedUpdate {
    Get-ChildItem $env:APPDATA, $env:LOCALAPPDATA -Recurse -File -Filter 'Update-Test.msi' -ErrorAction SilentlyContinue |
        Select-Object -First 1
}

if ($PreviousMsi) {
    Invoke-Msi '/i' $PreviousMsi 'previous-install.log'
    Write-Host "Previous version: $(Get-InstalledVersion)"
}
Invoke-Msi '/i' $Msi 'upgrade.log'
$installed = Get-InstalledVersion
Write-Host "Installed version: $installed"
$expected = [regex]::Match((Split-Path $Msi -Leaf), '\d+(\.\d+){3}').Value
if ($installed -ne $expected) { throw "Expected version $expected after the upgrade" }

$web = Join-Path $OutputDir 'web'
$feedDir = Join-Path $web 'themes\desktop-updates'
New-Item -ItemType Directory -Force $feedDir | Out-Null
Copy-Item $Msi (Join-Path $feedDir 'Update-Test.msi')
$feed = @{
    Version = '99.0.0.1'
    DownloadUrl = "https://$updateHost/themes/desktop-updates/Update-Test.msi"
    WebUrl = "https://$updateHost/"
    OutputFile = Join-Path $feedDir 'windows.xml'
}

$openssl = Join-Path $env:ProgramFiles 'Git\usr\bin\openssl.exe'
$certificate = Join-Path $OutputDir 'server.crt'
$key = Join-Path $env:TEMP 'update-test.key'
& $openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=$updateHost" -addext "subjectAltName=DNS:$updateHost" -keyout $key -out $certificate
if ($LASTEXITCODE -ne 0) { throw 'Could not create the test certificate' }
Import-Certificate $certificate -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
Add-Content "$env:SystemRoot\System32\drivers\etc\hosts" "`r`n127.0.0.1 $updateHost"

$serverScript = Join-Path $env:TEMP 'update-test-server.py'
@'
import functools, http.server, ssl, sys
directory, certificate, key = sys.argv[1:]
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=directory)
server = http.server.ThreadingHTTPServer(("127.0.0.1", 443), handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(certificate, key)
server.socket = context.wrap_socket(server.socket, server_side=True)
server.serve_forever()
'@ | Set-Content $serverScript
$server = Start-Process python -ArgumentList "`"$serverScript`" `"$web`" `"$certificate`" `"$key`"" -PassThru -RedirectStandardError "$OutputDir\server.log"

try {
    # An MSI that differs from the announced one must never be kept.
    & "$PSScriptRoot\make-update-feed.ps1" -Msi $certificate @feed
    $client = Start-Client 'update-tampered.log'
    Start-Sleep -Seconds $dialogSeconds
    Stop-Client $client
    if (Get-DownloadedUpdate) { throw 'The client kept an MSI that does not match the announced checksum' }
    if (!(Select-String 'does not match the announced checksum' "$OutputDir\update-tampered.log" -Quiet)) {
        throw 'The client did not check the tampered MSI'
    }

    & "$PSScriptRoot\make-update-feed.ps1" -Msi $Msi @feed
    $client = Start-Client 'update-download.log'
    $deadline = (Get-Date).AddSeconds($updateSeconds)
    $log = Join-Path $OutputDir 'update-download.log'
    while (!(Test-Path $log) -or !(Select-String 'nextcloud.gui.updater.*Downloaded' $log -Quiet)) {
        if ((Get-Date) -gt $deadline) { throw 'The client did not download the update' }
        Start-Sleep -Seconds 1
    }
    Save-Screenshot 'update-downloaded'
    Stop-Client $client
    $update = Get-DownloadedUpdate
    if ((Get-FileHash $update.FullName).Hash -ne (Get-FileHash $Msi).Hash) { throw 'The downloaded update is damaged' }

    $client = Start-Client 'update-offer.log'
    Start-Sleep -Seconds $dialogSeconds
    Save-Screenshot 'update-offer'
    Stop-Client $client
    if (!(Select-String 'Triggering an update' "$OutputDir\update-offer.log" -Quiet)) { throw 'The client did not offer the update' }
} finally {
    Stop-Process -Id $server.Id -Force
    Remove-Item $web -Recurse -Force
}

Invoke-Msi '/x' $Msi 'update-uninstall.log'
Write-Host 'Upgrade and update passed.'
