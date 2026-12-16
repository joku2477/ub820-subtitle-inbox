# UB820 Subtitle Inbox - send one or more subtitle files to the stick in the player.
# Usage: drag files onto send-to-player.bat, or right-click > Send to > UB820 player.
param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Files)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$key = Join-Path (Join-Path $HOME '.ssh') 'ub820_ed25519'
$tool = Join-Path $here 'ufsput'
$ini = Join-Path $here 'player-ip.txt'
$port = 2222

if (-not $Files -or $Files.Count -eq 0) { Write-Host "Drag a subtitle file onto send-to-player.bat."; exit 2 }
if (-not (Test-Path $key)) { throw "No SSH key found. Run setup-stick.bat first." }
if (-not (Test-Path $tool)) { throw "ufsput not found next to this script. Download it from the Releases page." }

# Player IP address (asked once, then remembered)
$ip = if (Test-Path $ini) { (Get-Content $ini -Raw).Trim() } else { '' }
if (-not $ip) {
  $ip = (Read-Host "IP address of the player (UB820 Helper menu, SSH row)").Trim()
  Set-Content -Path $ini -Value $ip -Encoding ASCII
}
$dest = "root@$ip"
$opts = @('-i', $key, '-o', 'StrictHostKeyChecking=accept-new', '-o', 'ConnectTimeout=5', '-o', 'BatchMode=yes')

function Send-One([string]$file) {
  $item = Get-Item -LiteralPath $file
  if ($item.Length -gt 1MB) { Write-Host "Too large (max 1 MB): $($item.Name)" -ForegroundColor Red; return $false }
  if ($item.Extension -notmatch '^\.(srt|sup|txt)$') { Write-Host "Not .srt/.sup/.txt: $($item.Name)" -ForegroundColor Red; return $false }
  # Safe name for the stick
  $base = [IO.Path]::GetFileNameWithoutExtension($item.Name).Normalize([Text.NormalizationForm]::FormD)
  $base = ($base -replace '\p{Mn}', '') -replace '[^A-Za-z0-9._ -]', '_'
  $base = $base.Trim(' ', '.')
  if ($base.Length -gt 120) { $base = $base.Substring(0, 120) }
  if (-not $base) { $base = 'subtitle' }
  $name = $base + $item.Extension.ToLower()

  & scp -q -P $port @opts $item.FullName "${dest}:/tmp/ub_in.srt"
  if ($LASTEXITCODE -ne 0) { Write-Host "Connection failed. Is the player on, LOADER.MKV started and the IP ($ip) right?" -ForegroundColor Red; return $false }
  $cmd = "chmod 755 /tmp/ufsput && LD_LIBRARY_PATH=/usr2/dtvrec/lib:/lib:/usr/lib /tmp/ufsput /tmp/ub_in.srt '$name'; rc=`$?; rm -f /tmp/ub_in.srt; exit `$rc"
  & ssh -p $port @opts $dest $cmd
  if ($LASTEXITCODE -eq 0) { Write-Host "On the stick: ub820\$name" -ForegroundColor Green; return $true }
  Write-Host "Writing to the stick failed (code $LASTEXITCODE)." -ForegroundColor Red
  return $false
}

# Upload ufsput to the player's RAM once per run
& scp -q -P $port @opts $tool "${dest}:/tmp/ufsput"
if ($LASTEXITCODE -ne 0) {
  Write-Host "Cannot reach the player at $ip." -ForegroundColor Red
  Write-Host "Different IP? Delete player-ip.txt next to this script and try again."
  exit 1
}
$ok = 0
foreach ($f in $Files) { if (Send-One $f) { $ok++ } }
Write-Host ""
Write-Host "$ok of $($Files.Count) sent. On the player: OPTIONS > External Subtitles > ub820."
