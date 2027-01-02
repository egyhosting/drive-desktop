# SPDX-FileCopyrightText: 2027 Nextcloud GmbH and Nextcloud contributors
# SPDX-License-Identifier: GPL-2.0-or-later

# Writes the update feed (windows.xml) that announces an MSI to installed clients.
param(
    [Parameter(Mandatory)] [string] $Msi,
    [Parameter(Mandatory)] [string] $Version,
    [Parameter(Mandatory)] [string] $DownloadUrl,
    [Parameter(Mandatory)] [string] $WebUrl,
    [Parameter(Mandatory)] [string] $OutputFile
)

$ErrorActionPreference = 'Stop'
$sha256 = (Get-FileHash $Msi -Algorithm SHA256).Hash.ToLower()

@"
<?xml version="1.0" encoding="UTF-8"?>
<owncloudclient>
    <version>$Version</version>
    <versionstring>EgyHosting Drive $Version</versionstring>
    <web>$WebUrl</web>
    <downloadurl>$DownloadUrl</downloadurl>
    <sha256>$sha256</sha256>
</owncloudclient>
"@ | Set-Content $OutputFile -Encoding utf8NoBOM
