# UB820 Subtitle Inbox - one-time setup of the USB stick.
# Finds the stick (with sub\engage), creates an SSH key, puts it on the stick,
# enables SSH in sub\modules.cfg and creates the folder ub820\.
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path

Write-Host "== UB820 Subtitle Inbox: setup ==" -ForegroundColor Cyan

# 1. Find the stick
$sticks = @(Get-PSDrive -PSProvider FileSystem | Where-Object { Test-Path (Join-Path $_.Root 'sub\engage') })
if ($sticks.Count -eq 0) { throw "No stick with sub\engage found. Insert the UB820 Helper stick and try again." }
if ($sticks.Count -gt 1) { Write-Host "Several sticks found, using $($sticks[0].Root)" -ForegroundColor Yellow }
$root = $sticks[0].Root
$sub = Join-Path $root 'sub'
Write-Host "Stick found: $root"

# 2. SSH key (only for the player)
if (-not (Get-Command ssh-keygen -ErrorAction SilentlyContinue)) {
  throw "OpenSSH client missing. Install it via Settings > System > Optional features > OpenSSH Client."
}
$sshDir = Join-Path $HOME '.ssh'
$key = Join-Path $sshDir 'ub820_ed25519'
if (-not (Test-Path "$key.pub")) {
  New-Item -ItemType Directory -Force -Path $sshDir | Out-Null
  cmd /c "ssh-keygen -q -t ed25519 -f `"$key`" -N `"`" -C ub820-subtitles"
  if (-not (Test-Path "$key.pub")) { throw "Creating the key failed." }
  Write-Host "New SSH key created: $key"
} else { Write-Host "Using existing SSH key: $key" }
$pub = (Get-Content "$key.pub" -Raw).Trim()

# 3. Key on the stick (sub\authorized_keys), Unix line endings
$ak = Join-Path $sub 'authorized_keys'
$lines = @()
if (Test-Path $ak) { $lines = @((Get-Content $ak) | Where-Object { $_.Trim() -ne '' }) }
if ($lines -notcontains $pub) { $lines += $pub }
# Key of the Home Assistant add-on (optional): paste it into addon-key.txt next to this script
$extra = Join-Path $here 'addon-key.txt'
if (Test-Path $extra) {
  foreach ($k in (Get-Content $extra)) {
    $k = $k.Trim()
    if ($k -match '^ssh-(ed25519|rsa) ' -and $lines -notcontains $k) { $lines += $k; Write-Host "Add-on key added" }
  }
}
[IO.File]::WriteAllText($ak, (($lines -join "`n") + "`n"), (New-Object Text.ASCIIEncoding))
Write-Host "Key written to sub\authorized_keys"

# 4. Enable SSH in modules.cfg: [ssh] enabled=1, autostart=1, auth=key
$cfg = Join-Path $sub 'modules.cfg'
if (-not (Test-Path $cfg)) { throw "sub\modules.cfg not found." }
$bak = "$cfg.bak"
if (-not (Test-Path $bak)) { Copy-Item $cfg $bak }
$text = [IO.File]::ReadAllText($cfg)
$nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
$section = ''
$out = foreach ($l in ($text -split "`r?`n")) {
  if ($l -match '^\s*\[(.+)\]\s*$') { $section = $Matches[1] }
  if ($section -eq 'ssh') {
    if ($l -match '^enabled=') { $l = 'enabled=1' }
    elseif ($l -match '^autostart=') { $l = 'autostart=1' }
    elseif ($l -match '^auth=') { $l = 'auth=key' }
  }
  $l
}
[IO.File]::WriteAllText($cfg, ($out -join $nl), (New-Object Text.ASCIIEncoding))
Write-Host "SSH enabled in sub\modules.cfg (backup: modules.cfg.bak)"

# 5. Inbox folder on the stick
New-Item -ItemType Directory -Force -Path (Join-Path $root 'ub820') | Out-Null
Write-Host "Folder ub820\ ready"

# 6. 'Send to' shortcut (right-click an .srt > Send to > UB820 player)
try {
  $sendTo = [Environment]::GetFolderPath('SendTo')
  $ws = New-Object -ComObject WScript.Shell
  $lnk = $ws.CreateShortcut((Join-Path $sendTo 'UB820 player.lnk'))
  $lnk.TargetPath = Join-Path $here 'send-to-player.bat'
  $lnk.WorkingDirectory = $here
  $lnk.Save()
  Write-Host "Right-click menu: Send to > UB820 player"
} catch { Write-Host "Could not create the 'Send to' shortcut (not a problem)." -ForegroundColor Yellow }

# 7. Shortcuts for the folders in folders.txt (if any)
if (Test-Path (Join-Path $here 'folders.txt')) { & (Join-Path $here 'make-folder-shortcuts.ps1') }

Write-Host ""
Write-Host "Done. Eject the stick safely, put it in the player," -ForegroundColor Green
Write-Host "power-cycle the player FULLY and start LOADER.MKV." -ForegroundColor Green
Write-Host "The player's IP address is shown in the UB820 Helper menu (SSH row)." -ForegroundColor Green
