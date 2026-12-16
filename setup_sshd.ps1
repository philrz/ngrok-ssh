# Get sshd ready on a Windows runner and authorize our public key.
# (setup_sshd.sh does the same on Linux and macOS.)
$ErrorActionPreference = 'Stop'

if (-not $env:SSH_PUBLIC_KEY) {
    throw 'Set the NGROK_SSH_PUBLIC_KEY repository secret'
}

# Windows Server 2025 includes OpenSSH Server. Older images need it installed.
if (-not (Get-Service sshd -ErrorAction SilentlyContinue)) {
    Write-Host 'Installing OpenSSH Server from Chocolatey'
    choco install -y --no-progress openssh --params '"/SSHServerFeature /KeyBasedAuthenticationFeature"'
    if ($LASTEXITCODE -ne 0) { throw "choco install failed with exit code $LASTEXITCODE" }
}

# Log in to PowerShell 7 instead of cmd.exe.
$regKey = 'HKLM:\SOFTWARE\OpenSSH'
if (-not (Test-Path $regKey)) { New-Item -Path $regKey | Out-Null }
$pwsh = (Get-Command pwsh).Source
New-ItemProperty -Path $regKey -Name DefaultShell -Value $pwsh -PropertyType String -Force | Out-Null

# Starting sshd the first time creates C:\ProgramData\ssh and its host keys.
Set-Service sshd -StartupType Automatic
Start-Service sshd

# The runner's user is an administrator, and for administrators sshd reads
# keys from this file, not from ~\.ssh\authorized_keys. sshd also ignores the
# file unless only Administrators and SYSTEM can access it.
$keys = Join-Path $env:ProgramData 'ssh\administrators_authorized_keys'
Set-Content -Path $keys -Value $env:SSH_PUBLIC_KEY -Encoding ascii
icacls.exe $keys /inheritance:r /grant '*S-1-5-32-544:F' /grant '*S-1-5-18:F' | Out-Null
if ($LASTEXITCODE -ne 0) { throw "icacls failed with exit code $LASTEXITCODE" }

if (-not (Test-NetConnection 127.0.0.1 -Port 22 -InformationLevel Quiet -WarningAction SilentlyContinue)) {
    Write-Host '::error::Nothing is listening on port 22'
    exit 1
}
Write-Host "sshd is listening on port 22, login shell $pwsh"
