# UB820 Subtitle Inbox - make a drag-and-drop .bat and a right-click "Send to" entry for every
# folder listed in folders.txt (one per line, inside ub820/, e.g. "Movies" or "Series/The Office").
# Run make-folder-shortcuts.bat again after editing folders.txt. The stick is not needed for this.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'ub820-common.ps1')
$here = $script:UbHere
$listFile = Join-Path $here 'folders.txt'
if (-not (Test-Path $listFile)) {
  # First run: fill folders.txt with the folders already on the stick (two levels deep), if the
  # player can be reached; otherwise with examples.
  $found = @()
  try {
    Test-UbSetup
    if (Get-UbIp) {
      Write-Host "Reading the folders on the stick..."
      foreach ($d in @(Get-UbList '' | Where-Object { $_.Type -eq 'dir' })) {
        $found += $d.Name
        foreach ($s in @(Get-UbList $d.Name | Where-Object { $_.Type -eq 'dir' })) { $found += "$($d.Name)/$($s.Name)" }
      }
    }
  } catch { Write-Host "Could not read the folders from the player ($($_.Exception.Message))." -ForegroundColor Yellow }
  $head = @('# One folder per line, inside ub820/ on the stick, e.g. Movies or Series/The Office.',
            '# Lines starting with # are ignored. Run make-folder-shortcuts.bat again after editing.')
  if ($found.Count) {
    Set-Content -Path $listFile -Encoding UTF8 -Value ($head + $found)
    Write-Host "Created folders.txt with the $($found.Count) folder(s) found on the stick." -ForegroundColor Green
  } else {
    Set-Content -Path $listFile -Encoding UTF8 -Value ($head + @('# Movies', '# Series/The Office'))
    Write-Host "Created folders.txt: add your folders to it and run this again."
    return
  }
}

$sendTo = [Environment]::GetFolderPath('SendTo')
$ws = New-Object -ComObject WScript.Shell
# Remove the shortcuts this script made before, so deleted folders disappear too.
Get-ChildItem -Path $here -Filter 'send-to *.bat' | Remove-Item -Force
Get-ChildItem -Path $sendTo -Filter 'UB820 - *.lnk' | Remove-Item -Force

$made = 0
foreach ($line in Get-Content $listFile) {
  $f = $line.Trim()
  if (-not $f -or $f.StartsWith('#')) { continue }
  try { $f = Test-UbPath $f } catch { Write-Host "Skipped '$f': $($_.Exception.Message)" -ForegroundColor Yellow; continue }
  if ($f -notmatch "^[A-Za-z0-9 ._()'/-]+$") { Write-Host "Skipped '$f': use only letters, digits, spaces and . _ ( ) ' - here" -ForegroundColor Yellow; continue }
  $label = $f.Replace('/', ' - ')
  $bat = Join-Path $here "send-to $label.bat"
  Set-Content -Path $bat -Encoding ASCII -Value @(
    "@powershell -NoProfile -ExecutionPolicy Bypass -File `"%~dp0send-subtitle.ps1`" -Folder `"$f`" %*",
    '@pause')
  $lnk = $ws.CreateShortcut((Join-Path $sendTo "UB820 - $label.lnk"))
  $lnk.TargetPath = $bat; $lnk.WorkingDirectory = $here; $lnk.Save()
  Write-Host "ub820/$f : drag onto 'send-to $label.bat' or right-click > Send to > UB820 - $label" -ForegroundColor Green
  $made++
}
Write-Host ""
Write-Host "$made folder shortcut(s) made. send-to-player.bat still sends to ub820/ itself."
