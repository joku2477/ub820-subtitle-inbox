# UB820 Subtitle Inbox - file browser for the folder ub820/ on the stick in the player.
# Start it with open-browser.bat. Needs setup-stick.bat to have run once, and LOADER.MKV started.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'ub820-common.ps1')
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, Microsoft.VisualBasic
[Windows.Forms.Application]::EnableVisualStyles()

$script:cwd = ''

# ---------- window ----------
$form = New-Object Windows.Forms.Form
$form.Text = 'UB820 Subtitle Inbox'
$form.Size = New-Object Drawing.Size(760, 540)
$form.MinimumSize = New-Object Drawing.Size(560, 360)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object Drawing.Font('Segoe UI', 9.5)

$bar = New-Object Windows.Forms.FlowLayoutPanel
$bar.Dock = 'Top'; $bar.AutoSize = $true; $bar.Padding = New-Object Windows.Forms.Padding(6)
function New-Btn([string]$text, [scriptblock]$onClick) {
  $b = New-Object Windows.Forms.Button
  $b.Text = $text; $b.AutoSize = $true; $b.Add_Click($onClick); $bar.Controls.Add($b); return $b
}

$path = New-Object Windows.Forms.Label
$path.Dock = 'Top'; $path.Height = 26; $path.Padding = New-Object Windows.Forms.Padding(8, 5, 0, 0)
$path.Font = New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold)

$list = New-Object Windows.Forms.ListView
$list.Dock = 'Fill'; $list.View = 'Details'; $list.FullRowSelect = $true; $list.MultiSelect = $true
$list.HideSelection = $false; $list.AllowDrop = $true
[void]$list.Columns.Add('Name', 520); [void]$list.Columns.Add('Size', 120)

$status = New-Object Windows.Forms.StatusStrip
$statusText = New-Object Windows.Forms.ToolStripStatusLabel
$statusText.Spring = $true; $statusText.TextAlign = 'MiddleLeft'
[void]$status.Items.Add($statusText)

$form.Controls.Add($list); $form.Controls.Add($path); $form.Controls.Add($bar); $form.Controls.Add($status)

function Set-Status([string]$t) { $statusText.Text = $t; $form.Refresh() }
function Show-Error([string]$t) { Set-Status 'Error'; [void][Windows.Forms.MessageBox]::Show($form, $t, 'UB820 Subtitle Inbox', 'OK', 'Warning') }

# Run a stick action with a wait cursor; errors become a message box. Returns $true on success.
function Invoke-Action([scriptblock]$work, [string]$busy) {
  $form.Cursor = 'WaitCursor'; Set-Status $busy
  try { & $work; return $true }
  catch { Show-Error $_.Exception.Message; return $false }
  finally { $form.Cursor = 'Default' }
}

function Format-Size([long]$n) { if ($n -lt 1024) { return "$n B" } return ('{0:N0} KB' -f [math]::Ceiling($n / 1024)) }

function Show-Folder([string]$dir) {
  $items = $null
  $ok = Invoke-Action { $script:items = Get-UbList $dir } 'Loading...'
  if (-not $ok) { return }
  $script:cwd = $dir
  $path.Text = 'ub820/' + $dir
  $list.BeginUpdate(); $list.Items.Clear()
  if ($dir) { $up = New-Object Windows.Forms.ListViewItem('..'); $up.Tag = 'up'; [void]$list.Items.Add($up) }
  foreach ($i in $script:items) {
    $row = New-Object Windows.Forms.ListViewItem($(if ($i.Type -eq 'dir') { '[' + $i.Name + ']' } else { $i.Name }))
    [void]$row.SubItems.Add($(if ($i.Type -eq 'dir') { 'folder' } else { Format-Size $i.Size }))
    $row.Tag = $i
    if ($i.Type -eq 'dir') { $row.Font = New-Object Drawing.Font($list.Font, [Drawing.FontStyle]::Bold) }
    [void]$list.Items.Add($row)
  }
  $list.EndUpdate()
  $n = @($script:items).Count
  Set-Status ("{0} item(s). Drag .srt files from Explorer into this window to upload them here." -f $n)
}

function Get-Selected { return @($list.SelectedItems | Where-Object { $_.Tag -ne 'up' } | ForEach-Object { $_.Tag }) }
function Go-Up { if ($script:cwd) { $p = $script:cwd; $i = $p.LastIndexOf('/'); Show-Folder $(if ($i -ge 0) { $p.Substring(0, $i) } else { '' }) } }

function Ask([string]$prompt, [string]$value) {
  return [Microsoft.VisualBasic.Interaction]::InputBox($prompt, 'UB820 Subtitle Inbox', $value).Trim()
}

# ---------- folder picker for Move ----------
function Select-Folder([string]$start, [string[]]$exclude) {
  $dlg = New-Object Windows.Forms.Form
  $dlg.Text = 'Move to...'; $dlg.Size = New-Object Drawing.Size(420, 420); $dlg.StartPosition = 'CenterParent'
  $dlg.Font = $form.Font; $dlg.MinimizeBox = $false; $dlg.MaximizeBox = $false
  $lbl = New-Object Windows.Forms.Label; $lbl.Dock = 'Top'; $lbl.Height = 26; $lbl.Padding = New-Object Windows.Forms.Padding(6, 5, 0, 0)
  $box = New-Object Windows.Forms.ListBox; $box.Dock = 'Fill'; $box.IntegralHeight = $false
  $pnl = New-Object Windows.Forms.FlowLayoutPanel; $pnl.Dock = 'Bottom'; $pnl.AutoSize = $true; $pnl.FlowDirection = 'RightToLeft'
  $okB = New-Object Windows.Forms.Button; $okB.Text = 'Move here'; $okB.AutoSize = $true; $okB.DialogResult = 'OK'
  $noB = New-Object Windows.Forms.Button; $noB.Text = 'Cancel'; $noB.AutoSize = $true; $noB.DialogResult = 'Cancel'
  $pnl.Controls.AddRange(@($okB, $noB)); $dlg.AcceptButton = $okB; $dlg.CancelButton = $noB
  $dlg.Controls.Add($box); $dlg.Controls.Add($lbl); $dlg.Controls.Add($pnl)
  $state = @{ dir = $start }
  $fill = {
    param($d)
    $dirs = @()
    $ok = Invoke-Action { $script:pick = @(Get-UbList $d | Where-Object { $_.Type -eq 'dir' -and $exclude -notcontains (Join-UbPath $d $_.Name) }) } 'Loading folders...'
    if (-not $ok) { return }
    $state.dir = $d; $lbl.Text = 'ub820/' + $d
    $box.Items.Clear()
    if ($d) { [void]$box.Items.Add('..') }
    foreach ($x in $script:pick) { [void]$box.Items.Add('[' + $x.Name + ']') }
  }
  $box.Add_DoubleClick({
    $s = [string]$box.SelectedItem; if (-not $s) { return }
    if ($s -eq '..') { $i = $state.dir.LastIndexOf('/'); & $fill $(if ($i -ge 0) { $state.dir.Substring(0, $i) } else { '' }) }
    else { & $fill (Join-UbPath $state.dir $s.Substring(1, $s.Length - 2)) }
  })
  & $fill $start
  $lbl.Text = 'ub820/' + $state.dir + '   (double-click a folder to open it)'
  if ($dlg.ShowDialog($form) -eq 'OK') { return $state.dir }
  return $null
}

# ---------- actions ----------
function Do-Upload([string[]]$files) {
  $files = @($files | Where-Object { $_ -match '\.(srt|sup|txt)$' -and (Test-Path -LiteralPath $_ -PathType Leaf) })
  if (-not $files.Count) { Show-Error 'Only .srt, .sup or .txt files can be uploaded.'; return }
  $done = 0
  foreach ($f in $files) {
    $item = Get-Item -LiteralPath $f
    if ($item.Length -gt 1MB) { Show-Error "Too large (max 1 MB): $($item.Name)"; continue }
    $target = Join-UbPath $script:cwd (Get-UbSafeName $item.Name)
    if (Invoke-Action { Invoke-Ufs @(,@('put', '@IN', $target)) -Upload $item.FullName | Out-Null } "Uploading $($item.Name)...") { $done++ }
  }
  Show-Folder $script:cwd
  if ($done) { Set-Status "$done file(s) uploaded to ub820/$($script:cwd)" }
}

New-Btn 'Up' { Go-Up } | Out-Null
New-Btn 'Refresh' { Show-Folder $script:cwd } | Out-Null
New-Btn 'New folder' {
  $n = Ask "New folder in ub820/$($script:cwd):" ''
  if (-not $n) { return }
  try { $t = Test-UbPath (Join-UbPath $script:cwd $n) } catch { Show-Error $_.Exception.Message; return }
  if (Invoke-Action { Invoke-Ufs @(,@('mkdir', $t)) | Out-Null } 'Creating folder...') { Show-Folder $script:cwd }
} | Out-Null
New-Btn 'Upload...' {
  $d = New-Object Windows.Forms.OpenFileDialog
  $d.Filter = 'Subtitles (*.srt;*.sup;*.txt)|*.srt;*.sup;*.txt'; $d.Multiselect = $true
  if ($d.ShowDialog($form) -eq 'OK') { Do-Upload $d.FileNames }
} | Out-Null
New-Btn 'Rename' {
  $sel = @(Get-Selected)
  if ($sel.Count -ne 1) { Show-Error 'Select one file or folder to rename.'; return }
  $n = Ask "New name for '$($sel[0].Name)':" $sel[0].Name
  if (-not $n -or $n -eq $sel[0].Name) { return }
  try { $to = Test-UbPath (Join-UbPath $script:cwd $n) } catch { Show-Error $_.Exception.Message; return }
  if (Invoke-Action { Invoke-Ufs @(,@('mv', (Join-UbPath $script:cwd $sel[0].Name), $to)) | Out-Null } 'Renaming...') { Show-Folder $script:cwd }
} | Out-Null
New-Btn 'Move...' {
  $sel = @(Get-Selected)
  if (-not $sel.Count) { Show-Error 'Select what to move.'; return }
  $exclude = @($sel | Where-Object { $_.Type -eq 'dir' } | ForEach-Object { Join-UbPath $script:cwd $_.Name })
  $dest = Select-Folder $script:cwd $exclude
  if ($null -eq $dest -or $dest -eq $script:cwd) { return }
  $cmds = @($sel | ForEach-Object { ,@('mv', (Join-UbPath $script:cwd $_.Name), (Join-UbPath $dest $_.Name)) })
  Invoke-Action { Invoke-Ufs $cmds | Out-Null } 'Moving...' | Out-Null
  Show-Folder $script:cwd
} | Out-Null
New-Btn 'Delete' {
  $sel = @(Get-Selected)
  if (-not $sel.Count) { Show-Error 'Select what to delete.'; return }
  $names = ($sel | ForEach-Object { $_.Name }) -join "`n"
  $q = "Delete from the stick?`n`n$names`n`n(Only empty folders can be deleted.)"
  if ([Windows.Forms.MessageBox]::Show($form, $q, 'UB820 Subtitle Inbox', 'YesNo', 'Question') -ne 'Yes') { return }
  $cmds = @($sel | ForEach-Object { ,@($(if ($_.Type -eq 'dir') { 'rmdir' } else { 'rm' }), (Join-UbPath $script:cwd $_.Name)) })
  Invoke-Action { Invoke-Ufs $cmds | Out-Null } 'Deleting...' | Out-Null
  Show-Folder $script:cwd
} | Out-Null

$list.Add_DoubleClick({
  $s = $list.SelectedItems
  if ($s.Count -ne 1) { return }
  if ($s[0].Tag -eq 'up') { Go-Up }
  elseif ($s[0].Tag.Type -eq 'dir') { Show-Folder (Join-UbPath $script:cwd $s[0].Tag.Name) }
})
$list.Add_KeyDown({
  if ($_.KeyCode -eq 'Back') { Go-Up }
  elseif ($_.KeyCode -eq 'F5') { Show-Folder $script:cwd }
})
$list.Add_DragEnter({ if ($_.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop)) { $_.Effect = 'Copy' } })
$list.Add_DragDrop({ Do-Upload ([string[]]$_.Data.GetData([Windows.Forms.DataFormats]::FileDrop)) })

# ---------- start ----------
try { Test-UbSetup } catch { [void][Windows.Forms.MessageBox]::Show($_.Exception.Message, 'UB820 Subtitle Inbox'); exit 1 }
if (-not (Get-UbIp)) {
  $ip = Ask 'IP address of the player (UB820 Helper menu, SSH row):' ''
  if (-not $ip) { exit 1 }
  Set-Content -Path $script:UbIpFile -Value $ip -Encoding ASCII
}
$form.Text = "UB820 Subtitle Inbox - player $(Get-UbIp)"
$form.Add_Shown({ Show-Folder '' })
[void]$form.ShowDialog()
