# SPDX-License-Identifier: Apache-2.0
# install.ps1 -- agentBrain on Windows: make sure WSL2 and a Linux distro exist,
# then run the normal Linux installer inside it.
#
# agentBrain has no native Windows code. It runs inside WSL2 and reaches Windows
# through interop (winget.exe, explorer.exe, /mnt/c), so the only job here is to
# get the user into WSL. Written for Windows PowerShell 5.1, which every
# Windows 10/11 has; PowerShell 7 runs it too.
#
#   irm https://getagentbrain.com/install.ps1 | iex
#
# Installing WSL itself needs an elevated PowerShell ("Run as administrator")
# and a reboot; after the reboot the distro opens once to create a Linux user,
# and running this command again continues with agentBrain. A distro alone on a
# machine that already has WSL needs neither.
#
# Env overrides (irm | iex takes no parameters):
#   AB_DISTRO       distro to use or install (default: Ubuntu)
#   AB_INSTALL_URL  Linux installer to run inside WSL (default: the public one)

$ErrorActionPreference = 'Stop'
$Distro = if ($env:AB_DISTRO) { $env:AB_DISTRO } else { 'Ubuntu' }
$InstallUrl = if ($env:AB_INSTALL_URL) { $env:AB_INSTALL_URL } else { 'https://getagentbrain.com/install.sh' }

function Test-Admin {
	try {
		$id = [Security.Principal.WindowsIdentity]::GetCurrent()
		return ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
	} catch { return $false }
}

# wsl.exe writes UTF-16 by default, which arrives with NUL bytes between the
# letters; WSL_UTF8 asks newer builds for UTF-8, and stripping NULs covers older.
function Get-WslDistros {
	$env:WSL_UTF8 = '1'
	$out = & wsl.exe --list --quiet 2>$null
	if ($LASTEXITCODE -ne 0) { return @() }
	return @($out | ForEach-Object { ($_ -replace "`0", '').Trim() } | Where-Object { $_ })
}

if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
	Write-Host 'wsl.exe was not found. agentBrain needs WSL2: Windows 10 version 2004 or later, or Windows 11.'
	exit 1
}

# `wsl --status` fails while WSL itself is not installed (only the wsl.exe stub).
& wsl.exe --status *> $null
$wslReady = ($LASTEXITCODE -eq 0)

if (-not $wslReady -and -not (Test-Admin)) {
	Write-Host 'WSL2 is not installed yet. Installing it needs administrator rights and a reboot.'
	Write-Host 'Open PowerShell with "Run as administrator" and run this command again.'
	exit 1
}

if (-not $wslReady -or -not ((Get-WslDistros) -contains $Distro)) {
	Write-Host "Installing WSL2 with $Distro (wsl --install -d $Distro) ..."
	& wsl.exe --install -d $Distro
	if ($LASTEXITCODE -ne 0) {
		Write-Host "wsl --install failed (exit $LASTEXITCODE). See https://learn.microsoft.com/windows/wsl/install"
		exit $LASTEXITCODE
	}
	Write-Host ''
	Write-Host 'Next steps:'
	if (-not $wslReady) { Write-Host '  1. Reboot Windows (WSL2 needs it).' }
	Write-Host "  2. Open $Distro once from the Start menu and create your Linux user."
	Write-Host '  3. Run this command again: it continues with agentBrain inside WSL.'
	exit 0
}

# --exec hands bash its argv directly. Without it wsl.exe re-joins the arguments
# into one line for the default shell, and the quoting of the pipe would depend
# on how that join treats spaces.
Write-Host "Running the agentBrain installer inside WSL ($Distro) ..."
& wsl.exe -d $Distro --exec bash -lc "curl -fsSL '$InstallUrl' | bash"
exit $LASTEXITCODE
