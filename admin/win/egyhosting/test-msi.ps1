# SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
# SPDX-License-Identifier: GPL-2.0-or-later

# Installs the MSI, starts the client in English and Arabic, takes screenshots and uninstalls it again.
param(
    [Parameter(Mandatory)] [string] $Msi,
    [Parameter(Mandatory)] [string] $OutputDir
)

$ErrorActionPreference = 'Stop'
$installDir = Join-Path $env:ProgramFiles 'EgyHosting Drive'
$exe = Join-Path $installDir 'egyhostingdrive.exe'
$startupSeconds = 40
New-Item -ItemType Directory -Force $OutputDir | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

function Invoke-Msi([string] $action, [string] $log) {
    $process = Start-Process msiexec -ArgumentList "$action `"$Msi`" /qn /norestart LAUNCH=0 /l*v `"$OutputDir\$log`"" -Wait -PassThru
    # 3010: success, restart needed
    if ($process.ExitCode -notin 0, 3010) { throw "msiexec $action failed with exit code $($process.ExitCode)" }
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

Invoke-Msi '/i' 'install.log'
if (!(Test-Path $exe)) { throw "$exe is missing after the installation" }
Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*' |
    Where-Object DisplayName -eq 'EgyHosting Drive' | Format-List DisplayName, DisplayVersion, Publisher

foreach ($language in 'en', 'ar') {
    Start-Process $exe -ArgumentList "--set-language $language" -Wait
    $client = Start-Process $exe -ArgumentList "--logdebug --logflush --logfile `"$OutputDir\client-$language.log`"" -PassThru
    Start-Sleep -Seconds $startupSeconds
    Save-Screenshot "client-$language"
    if ($client.HasExited) { throw "The client stopped with exit code $($client.ExitCode) ($language)" }
    Stop-Process -Id $client.Id -Force
    $client.WaitForExit()
}

Invoke-Msi '/x' 'uninstall.log'
if (Test-Path $exe) { throw "$exe is still there after the removal" }
Write-Host 'Install, start and removal passed.'
