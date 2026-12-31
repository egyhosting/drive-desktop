# SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
# SPDX-License-Identifier: GPL-2.0-or-later

# Collects the client built by KDE Craft with everything it needs at runtime and packs it into an MSI.
param(
    [Parameter(Mandatory)] [string] $CraftRoot,
    [Parameter(Mandatory)] [string] $OutputDir,
    [string] $AppExecutable = 'egyhostingdrive',
    [string] $AppIconName = 'EgyHostingDrive'
)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path "$PSScriptRoot\..\..\..").Path
$craftBin = Join-Path $CraftRoot 'bin'

function Assert-ExitCode([string] $what) {
    if ($LASTEXITCODE -ne 0) { throw "$what failed with exit code $LASTEXITCODE" }
}

function Find-One([string] $root, [string] $name, [string] $folder = '') {
    $found = Get-ChildItem -Path (Join-Path $root $folder) -Recurse -File -Filter $name | Select-Object -First 1
    if (!$found) { throw "$name not found under $root" }
    return $found.FullName
}

# Craft moves the build to a short path at the root of the drive, one folder per package
$packageBuild = @(Join-Path $CraftRoot 'build\nextcloud-client') + @(Get-ChildItem "$(Split-Path -Qualifier $CraftRoot)\_" -Directory -ErrorAction SilentlyContinue).FullName |
    Where-Object { $_ -and (Test-Path "$_\image*\msi\make-msi.bat") } | Select-Object -First 1
if (!$packageBuild) { throw 'No install image of the client found' }
Write-Host "Packaging from $packageBuild"
$image = Split-Path (Split-Path (Find-One $packageBuild 'make-msi.bat' 'image*'))
$msiDir = Split-Path (Find-One $image 'make-msi.bat')

$collect = Join-Path $OutputDir 'collect'
New-Item -ItemType Directory -Force $collect | Out-Null
Copy-Item (Join-Path $image 'bin\*') $collect -Recurse -Exclude '*.pdb'
Copy-Item (Join-Path $image 'i18n') $collect -Recurse
Copy-Item (Find-One $image 'sync-exclude.lst') $collect
Copy-Item (Find-One $packageBuild "$AppIconName.ico") $collect

$vs = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -property installationPath
Assert-ExitCode 'vswhere'
$vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
cmd /c "`"$vcvars`" >nul && set" | ForEach-Object {
    if ($_ -match '^([^=]+)=(.*)$') { Set-Item -Path "env:$($matches[1])" -Value $matches[2] }
}
$env:PATH = "$craftBin;$env:PATH"

$binaries = Get-ChildItem $collect -File | Where-Object { $_.Name -like "$AppExecutable*" -and $_.Extension -in '.exe', '.dll' }
& (Join-Path $craftBin 'windeployqt.exe') --release --force --no-compiler-runtime --qmldir (Join-Path $repo 'src') --dir $collect $binaries.FullName
Assert-ExitCode 'windeployqt'
Copy-Item (Join-Path $PSScriptRoot 'qt.conf') $collect

# Loaded at runtime by name, so they do not show up as link dependencies
Copy-Item (Join-Path $craftBin 'libp11.dll') $collect
New-Item -ItemType Directory -Force (Join-Path $collect 'tls') | Out-Null
Copy-Item (Join-Path $CraftRoot 'plugins\tls\qopensslbackend.dll') (Join-Path $collect 'tls')

foreach ($runtime in 'CRT', 'OpenMP') {
    Copy-Item (Join-Path $env:VCToolsRedistDir "x64\Microsoft.VC143.$runtime\*.dll") $collect
}

$checked = @{}
do {
    $copied = 0
    foreach ($binary in Get-ChildItem $collect -Recurse -File -Include '*.dll', '*.exe') {
        if ($checked[$binary.FullName]) { continue }
        $checked[$binary.FullName] = $true
        $dependencies = & dumpbin /nologo /dependents $binary.FullName |
            Where-Object { $_ -match '^\s+(\S+\.dll)\s*$' } | ForEach-Object { $_.Trim() }
        foreach ($dependency in $dependencies) {
            $source = Join-Path $craftBin $dependency
            if ((Test-Path $source) -and !(Test-Path (Join-Path $collect $dependency))) {
                Write-Host "Adding $dependency (needed by $($binary.Name))"
                Copy-Item $source $collect
                $copied++
            }
        }
    }
} while ($copied -gt 0)

Push-Location $msiDir
try {
    cmd /c "make-msi.bat `"$collect`""
    Assert-ExitCode 'make-msi.bat'
} finally {
    Pop-Location
}

$msi = Get-ChildItem $msiDir -Filter '*.msi'
if (@($msi).Count -ne 1) { throw "Expected one MSI in $msiDir, found $(@($msi).Count)" }
Move-Item $msi.FullName $OutputDir
Get-FileHash (Join-Path $OutputDir $msi.Name) | Format-List
