# ==========================================================================
#  Moho Power Launcher - Hide/Show
#  Lists every script in your library. Hide the ones you don't use: they stay
#  in the library but the launcher doesn't show them, so it doesn't install
#  them either. Show brings a script back (unticked). Delete... removes a
#  script from the library for good, after you type Yarp.
#
#  Copyright (C) 2026 Cheesoid: Doug Craven and Claude (an AI model by Anthropic)
#  PolyForm Noncommercial License 1.0.0 - see LICENSE
# ==========================================================================

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'MPL-Common.ps1')
$Icon = $null
try { $Icon = New-Object System.Drawing.Icon (Join-Path $PSScriptRoot 'MohoPowerLauncher.ico') } catch {}

$S = MPL-LoadSettings
$Library = @(MPL-ReadMaster $S | Sort-Object Name)
$WasHidden = @($S.Hidden)
$Ticked = @($S.Selected)

# key -> $true while this window is open; saved only by Save
$HideNow = @{}
foreach ($item in $Library) { if ($WasHidden -contains $item.Key) { $HideNow[$item.Key] = $true } }

$HiddenColour = [System.Drawing.Color]::FromArgb(250, 205, 205)
$ShownColour  = [System.Drawing.SystemColors]::Window


# ---------- the window ----------

$form = New-Object System.Windows.Forms.Form
$form.Text = "$($MPL.Name) - Hide, Show, Delete"
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.MinimizeBox = $false
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)
$form.ClientSize = New-Object System.Drawing.Size(620, 600)
if ($Icon) { $form.Icon = $Icon }

$info = New-Object System.Windows.Forms.Label
$info.Text = "Select scripts (Ctrl or Shift for several), then click Hide or Show. Hidden rows are red.`n" +
             "Hidden scripts stay in your library, but the launcher doesn't show or install them."
$info.Location = New-Object System.Drawing.Point(14, 10)
$info.Size = New-Object System.Drawing.Size(592, 40)

$list = New-Object System.Windows.Forms.ListView
$list.View = 'Details'
$list.FullRowSelect = $true
$list.MultiSelect = $true
$list.HideSelection = $false
$list.GridLines = $true
$list.Location = New-Object System.Drawing.Point(14, 54)
$list.Size = New-Object System.Drawing.Size(592, 470)
[void]$list.Columns.Add('Script', 300)
[void]$list.Columns.Add('Column', 140)
[void]$list.Columns.Add('Status', 128)

$hiddenOnly = New-Object System.Windows.Forms.CheckBox
$hiddenOnly.Text = 'Show hidden only'
$hiddenOnly.AutoSize = $true
$hiddenOnly.Location = New-Object System.Drawing.Point(16, 570)

function New-Button([string]$text, [int]$width, [int]$left, [int]$top) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text
    $b.Size = New-Object System.Drawing.Size($width, 32)
    $b.Location = New-Object System.Drawing.Point($left, $top)
    $form.Controls.Add($b)
    return $b
}
$hideButton = New-Button 'Hide' 90 14 530
$showButton = New-Button 'Show' 90 110 530
$deleteButton = New-Button 'Delete...' 100 230 530
$deleteButton.ForeColor = [System.Drawing.Color]::DarkRed
$save       = New-Button 'Save' 110 380 530
$cancel     = New-Button 'Cancel' 110 496 530
$save.Font = New-Object System.Drawing.Font('Segoe UI', 9.5, [System.Drawing.FontStyle]::Bold)
$cancel.DialogResult = 'Cancel'
$form.CancelButton = $cancel

$count = New-Object System.Windows.Forms.Label
$count.AutoSize = $true
$count.ForeColor = [System.Drawing.SystemColors]::GrayText
$count.Location = New-Object System.Drawing.Point(380, 572)

$form.Controls.AddRange(@($info, $list, $hiddenOnly, $count))

$tips = New-Object System.Windows.Forms.ToolTip
$tips.SetToolTip($hideButton, "Hide the selected scripts`n•  They stay in your library`n•  A ticked one is taken out of Moho at the next Launch Moho")
$tips.SetToolTip($showButton, "Show the selected scripts in the launcher again (unticked)")
$tips.SetToolTip($hiddenOnly, 'List only the hidden scripts')
$tips.SetToolTip($deleteButton, "Delete the selected script from your library for good`n•  Asks first: you type Yarp`n•  Its files come out of Moho at the next Launch Moho")
$tips.Active = ($S.ShowTooltips -ne $false)


# ---------- filling the list ----------

$Sort = @{ Column = 0 }

function Fill-List([bool]$keepSelection = $true) {
    $keep = @{}
    if ($keepSelection) { foreach ($row in $list.SelectedItems) { $keep[$row.Tag.Key] = $true } }
    $rows = $Library
    if ($Sort.Column -eq 1) { $rows = @($Library | Sort-Object Group, Name) }
    if ($Sort.Column -eq 2) { $rows = @($Library | Sort-Object { -not $HideNow[$_.Key] }, Name) }
    $list.BeginUpdate()
    $list.Items.Clear()
    foreach ($item in $rows) {
        $hidden = [bool]$HideNow[$item.Key]
        if ($hiddenOnly.Checked -and -not $hidden) { continue }
        $row = New-Object System.Windows.Forms.ListViewItem ([string]$item.Name)
        [void]$row.SubItems.Add([string]$item.Group)
        $state = ''
        if ($hidden) { $state = 'Hidden' }
        elseif ($Ticked -contains $item.Key) { $state = 'ticked' }
        [void]$row.SubItems.Add($state)
        $row.Tag = $item
        $row.ToolTipText = Split-Path $item.Path -Leaf
        if ($hidden) { $row.BackColor = $HiddenColour } else { $row.BackColor = $ShownColour }
        [void]$list.Items.Add($row)
        if ($keep[$item.Key]) { $row.Selected = $true }
    }
    $list.EndUpdate()
    $list.ShowItemToolTips = $true
    $hiddenCount = @($Library | Where-Object { $HideNow[$_.Key] }).Count
    $count.Text = "$($Library.Count) scripts  ·  $hiddenCount hidden"
}

function Set-Selected([bool]$hide) {
    if ($list.SelectedItems.Count -eq 0) {
        [void](MPL-Box 'Click a script in the list first (Ctrl or Shift for several).' 'Information')
        return
    }
    foreach ($row in $list.SelectedItems) {
        if ($hide) { $HideNow[$row.Tag.Key] = $true } else { $HideNow.Remove($row.Tag.Key) }
    }
    Fill-List $false                                 # unselected, so the red shows
}

# ---------- Delete...: gone from the library for good ----------

function Confirm-Delete($item) {
    $ask = New-Object System.Windows.Forms.Form
    $ask.Text = 'Permanent delete'
    $ask.StartPosition = 'CenterParent'
    $ask.FormBorderStyle = 'FixedDialog'
    $ask.MaximizeBox = $false
    $ask.MinimizeBox = $false
    $ask.TopMost = $true
    $ask.Font = $form.Font
    $ask.ClientSize = New-Object System.Drawing.Size(500, 250)
    if ($Icon) { $ask.Icon = $Icon }

    $what = 'folder'
    if ($item.Loose) { $what = 'file' }
    $text = New-Object System.Windows.Forms.Label
    $text.Text = "Permanently delete '$($item.Name)'?`n`n" +
                 "This deletes the $what`n   $(Split-Path $item.Path -Leaf)`n" +
                 "from your library:`n   $(Split-Path $item.Path -Parent)`n`n" +
                 "It can't be undone. Its files come out of Moho at the next Launch Moho.`n`n" +
                 "Are you sure? Type  Yarp  to delete."
    $text.Location = New-Object System.Drawing.Point(16, 12)
    $text.Size = New-Object System.Drawing.Size(468, 172)
    $text.AutoEllipsis = $true
    $typed = New-Object System.Windows.Forms.TextBox
    $typed.Location = New-Object System.Drawing.Point(16, 200)
    $typed.Size = New-Object System.Drawing.Size(140, 28)
    $yes = New-Object System.Windows.Forms.Button
    $yes.Text = 'Delete'
    $yes.Size = New-Object System.Drawing.Size(110, 32)
    $yes.Location = New-Object System.Drawing.Point(258, 198)
    $yes.ForeColor = [System.Drawing.Color]::DarkRed
    $yes.Enabled = $false
    $yes.DialogResult = 'OK'
    $no = New-Object System.Windows.Forms.Button
    $no.Text = 'Cancel'
    $no.Size = New-Object System.Drawing.Size(110, 32)
    $no.Location = New-Object System.Drawing.Point(374, 198)
    $no.DialogResult = 'Cancel'
    $typed.Add_TextChanged({ $yes.Enabled = ($typed.Text.Trim() -ieq 'Yarp') })
    $ask.Controls.AddRange(@($text, $typed, $yes, $no))
    $ask.CancelButton = $no                           # no AcceptButton: Enter alone never deletes
    $answer = $ask.ShowDialog($form)
    $ok = ($answer -eq 'OK' -and $typed.Text.Trim() -ieq 'Yarp')
    $ask.Dispose()
    return $ok
}

$deleteButton.Add_Click({
    if ($list.SelectedItems.Count -ne 1) {
        [void](MPL-Box 'Click one script in the list first. Scripts are deleted one at a time.' 'Information')
        return
    }
    $item = $list.SelectedItems[0].Tag
    if (-not (Confirm-Delete $item)) { return }
    try {
        MPL-DeleteFromLibrary $S $item
    } catch {
        [void](MPL-Box ("Couldn't delete it: " + $_.Exception.Message + "`n`nIf Dropbox is syncing, wait a moment and try again.") 'Error')
        Fill-List
        return
    }
    $script:Library = @($Library | Where-Object { $_.Key -ne $item.Key })
    $HideNow.Remove($item.Key)
    $script:Ticked = @($S.Selected)
    $script:WasHidden = @($S.Hidden)
    Fill-List $false
    [void](MPL-Box "Deleted '$($item.Name)' from your library." 'Information')
})

$hideButton.Add_Click({ Set-Selected $true })
$showButton.Add_Click({ Set-Selected $false })
$hiddenOnly.Add_CheckedChanged({ Fill-List })
$list.Add_ColumnClick({ param($sender, $e) $Sort.Column = $e.Column; Fill-List })
$list.Add_DoubleClick({                              # double-click a row: hide it, or show it again
    if ($list.SelectedItems.Count -ne 1) { return }
    $key = $list.SelectedItems[0].Tag.Key
    Set-Selected (-not $HideNow[$key])
})
$list.Add_KeyDown({
    param($sender, $e)
    if ($e.Control -and $e.KeyCode -eq 'A') {
        foreach ($row in $list.Items) { $row.Selected = $true }
        $e.SuppressKeyPress = $true
    }
})

$save.Add_Click({
    $nowHidden = @($Library | Where-Object { $HideNow[$_.Key] } | ForEach-Object { $_.Key })
    $newlyHidden = @($nowHidden | Where-Object { $WasHidden -notcontains $_ })
    $shownAgain = @($Library | Where-Object { $WasHidden -contains $_.Key -and -not $HideNow[$_.Key] })
    # hidden keys for scripts no longer in the library are dropped
    $wasTicked = @(MPL-SaveHidden $S $nowHidden)
    MPL-Log "Hide/Show: $($nowHidden.Count) hidden ($($newlyHidden.Count) newly), $($shownAgain.Count) shown again."
    MPL-SaveLog
    $tickedNames = @($Library | Where-Object { $wasTicked -contains $_.Key } | ForEach-Object { $_.Name })
    if ($tickedNames.Count -gt 0) {
        $names = ($tickedNames | Select-Object -First 8) -join "`n   "
        if ($tickedNames.Count -gt 8) { $names += "`n   (and $($tickedNames.Count - 8) more)" }
        [void](MPL-Box ("These hidden scripts were ticked:`n   $names`n`n" +
                        "The next Launch Moho takes them out of Moho. They stay in your library: Show brings them back.") 'Information')
    }
    $form.DialogResult = 'OK'
    $form.Close()
})

Fill-List
[void]$form.ShowDialog()
$form.Dispose()
