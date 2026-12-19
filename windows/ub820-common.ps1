# UB820 Subtitle Inbox - shared helpers for the Windows scripts (dot-source this file).
# Commands go to the player as a shell script on SSH's standard input, never on the command
# line: Windows PowerShell 5.1 mangles double quotes in native arguments, and file names may
# contain spaces or quotes.

$script:UbHere = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:UbKey = Join-Path (Join-Path $HOME '.ssh') 'ub820_ed25519'
$script:UbTool = Join-Path $script:UbHere 'ufsput'
$script:UbIpFile = Join-Path $script:UbHere 'player-ip.txt'
$script:UbPort = 2222
$script:UbNeedTool = 120
$script:UbLib = 'LD_LIBRARY_PATH=/usr2/dtvrec/lib:/lib:/usr/lib'

function Get-UbIp([switch]$Ask) {
  $ip = ''
  if (Test-Path $script:UbIpFile) { $ip = (Get-Content $script:UbIpFile -Raw).Trim() }
  if (-not $ip -and $Ask) {
    $ip = (Read-Host "IP address of the player (UB820 Helper menu, SSH row)").Trim()
    if ($ip) { Set-Content -Path $script:UbIpFile -Value $ip -Encoding ASCII }
  }
  return $ip
}

function Test-UbSetup {
  if (-not (Test-Path $script:UbKey)) { throw "No SSH key found ($($script:UbKey)). Run setup-stick.bat first." }
  if (-not (Test-Path $script:UbTool)) { throw "ufsput not found next to the scripts. Download it from the Releases page." }
}

# Quote a string for the remote shell: 'abc' with every ' written as '\''
function ConvertTo-ShQuote([string]$s) { return "'" + $s.Replace("'", "'\''") + "'" }

# Same rules as ufsput: relative to ub820/, '/'-separated, no '.'/'..', FAT-safe characters.
function Test-UbPath([string]$rel, [switch]$AllowRoot) {
  $rel = $rel.Trim('/')
  if (-not $rel) { if ($AllowRoot) { return '' } throw 'A name is needed.' }
  $parts = $rel.Split('/')
  if ($rel.Length -gt 200 -or $parts.Count -gt 6) { throw 'Path too long.' }
  foreach ($p in $parts) {
    if ($p -eq '' -or $p -eq '.' -or $p -eq '..' -or $p -match '[\x00-\x1f\x7f\\:*?"<>|]' -or
        $p.StartsWith(' ') -or $p.EndsWith(' ') -or $p.EndsWith('.')) {
      throw "Not allowed as a name: '$p'"
    }
  }
  return $rel
}

function Join-UbPath([string]$dir, [string]$name) { if ($dir) { return "$dir/$name" } return $name }

# Run ssh with a remote command and optional bytes on standard input. Returns @{ Code; Out; Err }.
function Invoke-UbSsh([string]$remoteCommand, [byte[]]$stdin) {
  $ip = Get-UbIp
  if (-not $ip) { throw 'No player IP set (player-ip.txt).' }
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = 'ssh'
  $psi.Arguments = "-p $($script:UbPort) -i `"$($script:UbKey)`" -o BatchMode=yes -o ConnectTimeout=5 " +
                   "-o StrictHostKeyChecking=accept-new root@$ip $remoteCommand"
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
  $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
  $p = [Diagnostics.Process]::Start($psi)
  $outTask = $p.StandardOutput.ReadToEndAsync()
  $errTask = $p.StandardError.ReadToEndAsync()
  if ($stdin) { $p.StandardInput.BaseStream.Write($stdin, 0, $stdin.Length) }
  $p.StandardInput.Close()
  if (-not $p.WaitForExit(90000)) { try { $p.Kill() } catch {} ; throw 'The player did not answer in time.' }
  $p.WaitForExit()
  return @{ Code = $p.ExitCode; Out = $outTask.Result; Err = $errTask.Result }
}

function Get-UbSshError($r) {
  $all = "$($r.Err)$($r.Out)"
  if ($all -match 'Connection refused|timed out|No route|Could not resolve') { return "The player is not reachable. Is it on and was LOADER.MKV started?" }
  if ($all -match 'Permission denied') { return "The player refuses the key. Run setup-stick.bat with the stick in your PC." }
  return "SSH error (code $($r.Code)): $($all.Trim())"
}

function Send-UbTool {
  $bytes = [IO.File]::ReadAllBytes($script:UbTool)
  $r = Invoke-UbSsh 'cat > /tmp/ufsput.tmp && chmod 755 /tmp/ufsput.tmp && mv /tmp/ufsput.tmp /tmp/ufsput' $bytes
  if ($r.Code -ne 0) { throw (Get-UbSshError $r) }
}

# Run ufsput commands on the player. $commands: array of argument arrays, e.g. @(,@('ls','Movies')).
# With -Upload <file>, that file is first copied to /tmp/ub_in.srt; use '@IN' as the argument for it.
# Returns stdout. Throws with ufsput's own message when a command fails.
function Invoke-Ufs([object[]]$commands, [string]$Upload) {
  $size = (Get-Item $script:UbTool).Length
  $lines = @("U=/tmp/ufsput", "test `"`$(wc -c < `$U 2>/dev/null)`" = `"$size`" || exit $($script:UbNeedTool)",
             "export $($script:UbLib)", "rc=0")
  foreach ($c in $commands) {
    $argStr = ($c | ForEach-Object { if ($_ -eq '@IN') { '/tmp/ub_in.srt' } else { ConvertTo-ShQuote $_ } }) -join ' '
    $lines += "`$U $argStr || rc=`$?"
  }
  if ($Upload) { $lines += 'rm -f /tmp/ub_in.srt' }
  $lines += 'exit $rc'
  $script = [Text.Encoding]::UTF8.GetBytes(($lines -join "`n") + "`n")
  for ($try = 0; $try -lt 2; $try++) {
    if ($Upload) {
      $u = Invoke-UbSsh 'cat > /tmp/ub_in.srt' ([IO.File]::ReadAllBytes($Upload))
      if ($u.Code -ne 0) { throw (Get-UbSshError $u) }
    }
    $r = Invoke-UbSsh 'sh -s' $script
    if ($r.Code -eq $script:UbNeedTool -and $try -eq 0) { Send-UbTool; continue }
    break
  }
  if ($r.Code -eq 0) { return $r.Out }
  if ($r.Code -eq 255) { throw (Get-UbSshError $r) }
  $msgs = @(($r.Err -split "`n") | Where-Object { $_ -match 'ufsput:' } | ForEach-Object { ($_ -split 'ufsput:', 2)[1].Trim() })
  if ($msgs.Count) { throw ($msgs -join "`n") }
  throw "Stick operation failed (code $($r.Code)): $($r.Err)$($r.Out)"
}

# List a folder: objects with Type ('dir'/'file'), Name, Size; folders first.
function Get-UbList([string]$dir) {
  $cmds = @(,@('ls'))
  if ($dir) { $cmds = @(,@('ls', $dir)) }
  $out = Invoke-Ufs $cmds
  $items = foreach ($line in ($out -split "`n")) {
    $f = $line.TrimEnd("`r").Split("`t")
    if ($f[0] -eq 'd' -and $f.Count -ge 2) { [pscustomobject]@{ Type = 'dir'; Name = $f[1]; Size = 0 } }
    elseif ($f[0] -eq 'f' -and $f.Count -ge 3) { [pscustomobject]@{ Type = 'file'; Name = $f[2]; Size = [long]$f[1] } }
  }
  return @($items | Sort-Object @{ e = { $_.Type -ne 'dir' } }, @{ e = { $_.Name.ToLower() } })
}

# A name that ufsput accepts for a subtitle file from a Windows file name.
function Get-UbSafeName([string]$fileName) {
  $ext = [IO.Path]::GetExtension($fileName).ToLower()
  $base = [IO.Path]::GetFileNameWithoutExtension($fileName).Normalize([Text.NormalizationForm]::FormD)
  $base = ($base -replace '\p{Mn}', '') -replace '[\x00-\x1f\x7f\\/:*?"<>|]', '_'
  $base = $base.Trim(' ', '.')
  if ($base.Length -gt 120) { $base = $base.Substring(0, 120).Trim(' ', '.') }
  if (-not $base) { $base = 'subtitle' }
  return $base + $ext
}
