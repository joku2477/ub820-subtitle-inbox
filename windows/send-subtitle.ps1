# UB820 Subtitle Inbox - send one or more subtitle files to the stick in the player.
# Usage: drag files onto send-to-player.bat (or a "send-to <folder>.bat" made from folders.txt),
# or right-click > Send to > UB820 player.
# -Folder: subfolder inside ub820/ to put the files in (created when missing). Only by name:
# every argument without a name is a file.
[CmdletBinding(PositionalBinding = $false)]
param(
  [string]$Folder = '',
  [Parameter(ValueFromRemainingArguments = $true)][string[]]$Files
)
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'ub820-common.ps1')

if (-not $Files -or $Files.Count -eq 0) { Write-Host "Drag a subtitle file onto send-to-player.bat."; exit 2 }
Test-UbSetup
$Folder = Test-UbPath $Folder -AllowRoot
$ip = Get-UbIp -Ask
if (-not $ip) { exit 2 }

$ok = 0
foreach ($f in $Files) {
  try {
    $item = Get-Item -LiteralPath $f
    if ($item.Length -gt 1MB) { throw "Too large (max 1 MB)" }
    if ($item.Extension -notmatch '^\.(srt|sup|txt)$') { throw "Not .srt/.sup/.txt" }
    $target = Join-UbPath $Folder (Get-UbSafeName $item.Name)
    Invoke-Ufs @(,@('put', '@IN', $target)) -Upload $item.FullName | Out-Null
    Write-Host "On the stick: ub820/$target" -ForegroundColor Green
    $ok++
  } catch {
    Write-Host "$([IO.Path]::GetFileName($f)): $($_.Exception.Message)" -ForegroundColor Red
    if ($_.Exception.Message -match 'not reachable') {
      Write-Host "Different IP? Delete player-ip.txt next to this script and try again."
      break
    }
  }
}
Write-Host ""
$where = if ($Folder) { "ub820 > " + $Folder.Replace('/', ' > ') } else { 'ub820' }
Write-Host "$ok of $($Files.Count) sent. On the player: OPTIONS > External Subtitles > $where."
