# SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
# SPDX-License-Identifier: GPL-2.0-or-later

# Copies the client installed by KDE Craft out of its build folders, so that it can be packaged later.
param(
    [Parameter(Mandatory)] [string] $CraftRoot,
    [Parameter(Mandatory)] [string] $StageDir,
    [string] $AppIconName = 'EgyHostingDrive'
)

$ErrorActionPreference = 'Stop'
$packageBuild = Join-Path $CraftRoot 'build\nextcloud-client'

$makeMsi = @(Get-Item "$packageBuild\image*\msi\make-msi.bat")
if ($makeMsi.Count -ne 1) { throw "Expected one install image under $packageBuild, found $($makeMsi.Count)" }

New-Item -ItemType Directory -Force $StageDir | Out-Null
Copy-Item (Split-Path (Split-Path $makeMsi[0].FullName)) (Join-Path $StageDir 'image') -Recurse
Copy-Item "$packageBuild\work\build\src\gui\$AppIconName.ico" $StageDir
