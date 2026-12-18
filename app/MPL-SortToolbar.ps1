# ==========================================================================
#  Moho Power Launcher - Sort toolbar
#  Puts add-on tools (from your library and from Moho's scripts folder) into
#  Tools-panel groups: one of Moho's own (Draw, Fill, Bone, Layer, ...) or a
#  new group you name. "(Other)" leaves a tool where Moho puts it anyway.
#
#  Saved in toolbar.json; the launcher applies it every launch. Your own lines
#  in Moho's tool list are never changed - the launcher only adds marked blocks.
#
#  Copyright (C) 2026 Cheesoid: Doug Craven and Claude (an AI model by Anthropic)
#  PolyForm Noncommercial License 1.0.0 - see LICENSE
# ==========================================================================

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName Microsoft.VisualBasic          # for InputBox
[System.Windows.Forms.Application]::EnableVisualStyles()
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'MPL-Common.ps1')
$Icon = $null
try { $Icon = New-Object System.Drawing.Icon (Join-Path $PSScriptRoot 'MohoPowerLauncher.ico') } catch {}

$S = MPL-LoadSettings
$Scripts = MPL-ScriptsFolder $S
$OTHER = '(Other)'
$Title = "$($MPL.Name) - Sort toolbar"


# ---------- Moho's own groups and tools ----------
# from your tool list without the launcher's blocks, or Moho's built-in list

$listPath = Join-Path (Join-Path $Scripts 'tool') '_tool_list.txt'
$baseLines = @()
if (Test-Path -LiteralPath $listPath) {
    $baseLines = MPL-StripOurs (MPL-ReadLines $listPath).Lines (MPL-LoadRecord)
} else {
    $builtIn = MPL-BuiltInToolList $S
    if ($builtIn) { $baseLines = (MPL-ReadLines $builtIn).Lines }
}
$mohoTools = @{}
foreach ($line in $baseLines) {
    if ($line -match '^\s*(tool|button)\s+(\S+)') { $mohoTools[$Matches[2].ToLower()] = $true }
}


# ---------- the add-on tools ----------
# in the scripts folder now, and in every library package (ticked or not)

$tools = [ordered]@{}            # lower-case file name -> @{ File; Name; Package; Text }

# Installed = in Moho's scripts folder right now
$installed = @{}
$installedDir = Join-Path $Scripts 'tool'
if (Test-Path -LiteralPath $installedDir) {
    foreach ($file in (Get-ChildItem -LiteralPath $installedDir -Filter '*.lua' -File)) { $installed[$file.BaseName.ToLower()] = $file }
}

# A readable name: the package's launcher name when the package has just this one tool,
# otherwise the file name with _ as spaces
function Get-ShowName([string]$fileName, $label, [int]$toolsInPackage) {
    if ($label -and $label.Name -and $toolsInPackage -eq 1) { return $label.Name }
    return ($fileName -replace '_', ' ')
}

# Package = the library package's key (what the launcher ticks); '' for your own installed script.
# Text = what the search box looks in: names, file and folder names, launcher column, Moho's description.
function Add-Tool([string]$fileName, [string]$showName, [string]$package, [string]$luaPath, [string]$extra = '') {
    $key = $fileName.ToLower()
    if ($mohoTools.ContainsKey($key) -or $tools.Contains($key)) { return }
    $text = "$showName $fileName.lua $extra " + (MPL-ScriptDescription $luaPath)
    $tools[$key] = @{ File = $fileName; Name = $showName; Package = $package; Text = $text.ToLower() }
}

# every package in the library (ticked or not), then anything installed that isn't in the library
if (MPL-Exists $S.MasterFolder) {
    foreach ($package in (Get-ChildItem -LiteralPath $S.MasterFolder -Directory | Where-Object { -not $_.Name.StartsWith('_') })) {
        $label = MPL-ReadLabel $package.FullName
        $packageKey = MPL-Key $package.Name
        foreach ($toolDir in (Get-ChildItem -LiteralPath $package.FullName -Recurse -Directory -Filter 'tool')) {
            $luaFiles = @(Get-ChildItem -LiteralPath $toolDir.FullName -Filter '*.lua' -File)
            $extra = "$($package.Name)"
            if ($label) { $extra += " $($label.Name) $($label.Group)" }
            foreach ($lua in $luaFiles) { Add-Tool $lua.BaseName (Get-ShowName $lua.BaseName $label $luaFiles.Count) $packageKey $lua.FullName $extra }
        }
    }
}
# installed but not in your library: your own script
foreach ($file in $installed.Values) { Add-Tool $file.BaseName ($file.BaseName -replace '_', ' ') '' $file.FullName }
$ticked = @{}
foreach ($k in $S.Selected) { $ticked[$k] = $true }
if ($tools.Count -eq 0) {
    [void][System.Windows.Forms.MessageBox]::Show("No add-on tools found yet.`n`nInstall a Tools-panel script with Install script..., then sort it here.", $Title)
    return
}


# ---------- groups, and where each tool sits now ----------

$map = MPL-LoadToolbarMap
$script:Groups = @(MPL-ListGroups $baseLines)
foreach ($group in $map.Keys)             { if ($script:Groups -notcontains $group) { $script:Groups += $group } }
foreach ($group in $S.AutoGroups.Values)  { if ($script:Groups -notcontains [string]$group) { $script:Groups += [string]$group } }
$script:Groups += $OTHER

$groupOf = @{}                   # tool -> group in toolbar.json
$placeInGroup = @{}              # tool -> its position there
foreach ($group in $map.Keys) {
    $position = 0
    foreach ($tool in $map[$group]) {
        $groupOf[$tool.ToLower()] = $group
        $placeInGroup[$tool.ToLower()] = $position
        $position++
    }
}


# ---------- the window ----------

$form = New-Object System.Windows.Forms.Form
$form.Text = $Title
$form.StartPosition = 'CenterScreen'
$form.ClientSize = New-Object System.Drawing.Size(660, 560)
$form.KeyPreview = $true                      # Ctrl+F goes to the search box
if ($Icon) { $form.Icon = $Icon }

$purpose = New-Object System.Windows.Forms.Label            # what the window is for; the buttons' tooltips say the rest
$purpose.Text = "Choose where your add-on tools appear on Moho's Tools panel."
$purpose.Font = New-Object System.Drawing.Font($form.Font, [System.Drawing.FontStyle]::Bold)
$purpose.Location = New-Object System.Drawing.Point(12, 9)
$purpose.Size = New-Object System.Drawing.Size(636, 18)
$form.Controls.Add($purpose)

$grid = New-Object System.Windows.Forms.DataGridView
$grid.Location = New-Object System.Drawing.Point(12, 66)
$grid.Size = New-Object System.Drawing.Size(530, 442)
$grid.Anchor = 'Top,Bottom,Left,Right'
$grid.AllowUserToAddRows = $false
$grid.AllowUserToDeleteRows = $false
$grid.RowHeadersVisible = $false
$grid.SelectionMode = 'FullRowSelect'
$grid.MultiSelect = $false
$grid.AutoSizeColumnsMode = 'Fill'

# Columns: 0 on/off tick, 1 name, 2 group; hidden: 3 file name (what gets saved), 4 package key, 5 search text
$tickColumn = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
$tickColumn.HeaderText = 'On'
$tickColumn.AutoSizeMode = 'None'
$tickColumn.Width = 40
$tickColumn.ToolTipText = 'Ticked = switched on for the next launch (same as the launcher)'
$toolColumn = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$toolColumn.HeaderText = 'Tool'
$toolColumn.ReadOnly = $true
$toolColumn.FillWeight = 62
$groupColumn = New-Object System.Windows.Forms.DataGridViewComboBoxColumn
$groupColumn.HeaderText = 'Group'
$groupColumn.FillWeight = 38
$groupColumn.FlatStyle = 'Flat'
foreach ($group in $script:Groups) { [void]$groupColumn.Items.Add($group) }
$fileColumn = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$fileColumn.Visible = $false
$packageColumn = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$packageColumn.Visible = $false
$textColumn = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$textColumn.Visible = $false
[void]$grid.Columns.Add($tickColumn)
[void]$grid.Columns.Add($toolColumn)
[void]$grid.Columns.Add($groupColumn)
[void]$grid.Columns.Add($fileColumn)
[void]$grid.Columns.Add($packageColumn)
[void]$grid.Columns.Add($textColumn)
$form.Controls.Add($grid)

# A pick in the Group drop-down counts straight away (not only when you leave the cell)
$grid.Add_CurrentCellDirtyStateChanged({
    if ($grid.IsCurrentCellDirty) { [void]$grid.CommitEdit([System.Windows.Forms.DataGridViewDataErrorContexts]::Commit) }
})

# One row per tool, sorted by group then by its place in the group
$rows = @()
foreach ($key in $tools.Keys) {
    $group = $groupOf[$key]
    if (-not $group) {
        $group = $OTHER
        foreach ($prefix in $S.AutoGroups.Keys) {
            if ($key.StartsWith($prefix.ToLower())) { $group = [string]$S.AutoGroups[$prefix] }
        }
    }
    if ($script:Groups -notcontains $group) { $group = $OTHER }
    $position = 999
    if ($placeInGroup.ContainsKey($key)) { $position = $placeInGroup[$key] }
    $rows += [pscustomobject]@{
        On       = ((-not $tools[$key].Package) -or $ticked.ContainsKey($tools[$key].Package))
        Name     = $tools[$key].Name
        File     = $tools[$key].File
        Package  = $tools[$key].Package
        Text     = $tools[$key].Text
        Group    = $group
        GroupNo  = [array]::IndexOf($script:Groups, $group)
        Position = $position
    }
}
# Switched-on rows are tinted green, so you can see at a glance what's on
$OnColour  = [System.Drawing.Color]::FromArgb(214, 240, 214)
$OffColour = [System.Drawing.SystemColors]::Window
function Paint-Row($row) {
    if ([bool]$row.Cells[0].Value) { $row.DefaultCellStyle.BackColor = $OnColour }
    else { $row.DefaultCellStyle.BackColor = $OffColour }
}

# One grid row. Hovering a name shows the script's file name. Your own scripts get a grey, fixed tick.
function Add-GridRow([int]$at, [bool]$on, [string]$name, [string]$group, [string]$file, [string]$package, [string]$text) {
    if ($at -lt 0) { $at = $grid.Rows.Add($on, $name, $group, $file, $package, $text) }
    else { $grid.Rows.Insert($at, $on, $name, $group, $file, $package, $text) }
    $row = $grid.Rows[$at]
    $row.Cells[1].ToolTipText = "$file.lua"
    if (-not $package) {
        $row.Cells[0].ReadOnly = $true
        $row.Cells[0].Style.ForeColor = [System.Drawing.SystemColors]::GrayText
        $row.Cells[0].ToolTipText = "Your own script (not in your library): always on. The launcher never removes it."
        $row.Cells[1].Style.ForeColor = [System.Drawing.SystemColors]::GrayText
    }
    Paint-Row $row
    return $at
}
foreach ($row in ($rows | Sort-Object GroupNo, Position, Name)) {
    [void](Add-GridRow -1 $row.On $row.Name $row.Group $row.File $row.Package $row.Text)
}

# Clicking the Group header puts the list back in toolbar-group order (a drop-down column can't
# sort itself). Tools in the same group keep the order they're in now.
$groupColumn.ToolTipText = 'Sort by toolbar group'
function Sort-ByGroup {
    $now = @()
    $i = 0
    foreach ($r in $grid.Rows) {
        $g = [string]$r.Cells[2].Value
        $no = [array]::IndexOf($script:Groups, $g); if ($no -lt 0) { $no = $script:Groups.Count }
        $now += [pscustomobject]@{ GroupNo = $no; At = $i; On = [bool]$r.Cells[0].Value; Name = [string]$r.Cells[1].Value
                                   Group = $g; File = [string]$r.Cells[3].Value; Package = [string]$r.Cells[4].Value
                                   Text = [string]$r.Cells[5].Value; Visible = $r.Visible }
        $i++
    }
    $script:Syncing = $true
    $grid.Rows.Clear()
    $sorted = @($now | Sort-Object GroupNo, At)
    foreach ($r in $sorted) { [void](Add-GridRow -1 $r.On $r.Name $r.Group $r.File $r.Package $r.Text) }
    # hidden rows ("Show ticked only" or a search) stay hidden; a row can't be hidden while it's the current one
    $grid.ClearSelection()
    $grid.CurrentCell = $null
    for ($k = 0; $k -lt $sorted.Count; $k++) { if (-not $sorted[$k].Visible) { $grid.Rows[$k].Visible = $false } }
    $script:Syncing = $false
    foreach ($c in $grid.Columns) { $c.HeaderCell.SortGlyphDirection = 'None' }
    $grid.ClearSelection()
}
$grid.Add_ColumnHeaderMouseClick({
    param($sender, $e)
    if ($e.ColumnIndex -eq 2) { Sort-ByGroup }
})

# Ticking one tool of a package ticks its other tools too: the launcher switches whole packages
$script:Syncing = $false
$grid.Add_CellValueChanged({
    param($sender, $e)
    if ($script:Syncing -or $e.RowIndex -lt 0 -or $e.ColumnIndex -ne 0) { return }
    $package = [string]$grid.Rows[$e.RowIndex].Cells[4].Value
    if (-not $package) { return }
    $value = [bool]$grid.Rows[$e.RowIndex].Cells[0].Value
    $script:Syncing = $true
    foreach ($row in $grid.Rows) {
        if ([string]$row.Cells[4].Value -eq $package) { $row.Cells[0].Value = $value; Paint-Row $row }
    }
    $script:Syncing = $false
})


# ---------- search: show only the tools that match (hiding never unticks or moves anything) ----------
# Same rules as the launcher's search box. The Group it looks in is the one picked now.

$searchLabel = New-Object System.Windows.Forms.Label
$searchLabel.Text = 'Search:'
$searchLabel.AutoSize = $true
$searchLabel.Location = New-Object System.Drawing.Point(12, 39)
$searchBox = New-Object System.Windows.Forms.TextBox
$searchBox.Location = New-Object System.Drawing.Point(66, 35)
$searchBox.Size = New-Object System.Drawing.Size(200, 28)
$clearSearch = New-Object System.Windows.Forms.Button
$clearSearch.Text = [string][char]0x00D7
$clearSearch.Location = New-Object System.Drawing.Point(268, 34)
$clearSearch.Size = New-Object System.Drawing.Size(26, 25)
$clearSearch.Enabled = $false
$searchCount = New-Object System.Windows.Forms.Label
$searchCount.AutoSize = $true
$searchCount.Location = New-Object System.Drawing.Point(302, 39)
$searchCount.ForeColor = [System.Drawing.SystemColors]::GrayText
$form.Controls.AddRange(@($searchLabel, $searchBox, $clearSearch, $searchCount))
$tips = New-Object System.Windows.Forms.ToolTip
$tips.SetToolTip($searchBox, "Show only the tools that match`n•  Looks in names, file names, groups, launcher columns and Moho's descriptions`n•  Hidden tools keep their ticks and groups")
$tips.SetToolTip($clearSearch, 'Clear the search')

# Show the rows that match the search and the "Show ticked only" box
function Show-Filtered {
    $grid.EndEdit()
    $search = MPL-ParseSearch $searchBox.Text
    $searching = ($search.Want.Count + $search.Not.Count) -gt 0
    $grid.ClearSelection()
    $grid.CurrentCell = $null                     # a row can't be hidden while it's the current one
    $shown = 0
    foreach ($row in $grid.Rows) {
        $text = ([string]$row.Cells[5].Value) + ' ' + ([string]$row.Cells[2].Value).ToLower()
        $visible = ((-not $installedOnly.Checked) -or [bool]$row.Cells[0].Value) -and
                   ((-not $searching) -or (MPL-SearchMatch $text $search))
        $row.Visible = $visible
        if ($visible) { $shown++ }
    }
    if ($searching) {
        $searchCount.Text = "$shown of $($grid.Rows.Count) shown"
        if ($shown -eq 0) { $searchCount.Text = 'No tools match' }
    } else { $searchCount.Text = '' }
    $clearSearch.Enabled = ($searchBox.Text -ne '')
}

$searchTimer = New-Object System.Windows.Forms.Timer
$searchTimer.Interval = 150                       # wait for a pause in typing
$searchTimer.Add_Tick({ $searchTimer.Stop(); Show-Filtered })
$searchBox.Add_TextChanged({ $searchTimer.Stop(); $searchTimer.Start() })
# Enter and Esc stay in the box: Esc clears the search instead of closing the window
$searchBox.Add_PreviewKeyDown({
    param($sender, $e)
    if ($e.KeyCode -eq 'Return' -or ($e.KeyCode -eq 'Escape' -and $searchBox.Text -ne '')) { $e.IsInputKey = $true }
})
$searchBox.Add_KeyDown({
    param($sender, $e)
    if ($e.KeyCode -eq 'Escape' -and $searchBox.Text -ne '') {
        $searchBox.Text = ''; $searchTimer.Stop(); Show-Filtered; $e.SuppressKeyPress = $true
    } elseif ($e.KeyCode -eq 'Return') {
        $searchTimer.Stop(); Show-Filtered; $e.SuppressKeyPress = $true
    }
})
$clearSearch.Add_Click({ $searchBox.Text = ''; $searchTimer.Stop(); Show-Filtered; [void]$searchBox.Focus() })
$form.Add_KeyDown({
    param($sender, $e)
    if ($e.Control -and $e.KeyCode -eq 'F') { [void]$searchBox.Focus(); $searchBox.SelectAll(); $e.SuppressKeyPress = $true }
})


# ---------- buttons on the right ----------

function New-SideButton([string]$text, [int]$top) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text
    $b.Size = New-Object System.Drawing.Size(100, 30)
    $b.Location = New-Object System.Drawing.Point(550, $top)
    $b.Anchor = 'Top,Right'
    $form.Controls.Add($b)
    return $b
}

# Move the selected tool past the next visible one (hidden rows are skipped)
function Move-Row([int]$step) {
    if ($grid.SelectedRows.Count -eq 0) { return }
    $from = $grid.SelectedRows[0].Index
    $to = $from + $step
    while ($to -ge 0 -and $to -lt $grid.Rows.Count -and -not $grid.Rows[$to].Visible) { $to += $step }
    if ($to -lt 0 -or $to -ge $grid.Rows.Count) { return }
    $cells = $grid.Rows[$from].Cells
    $values = @([bool]$cells[0].Value, $cells[1].Value, $cells[2].Value, $cells[3].Value, $cells[4].Value, $cells[5].Value)
    $grid.Rows.RemoveAt($from)
    [void](Add-GridRow $to $values[0] $values[1] $values[2] $values[3] $values[4] $values[5])
    $grid.ClearSelection()
    $grid.Rows[$to].Selected = $true
    $grid.CurrentCell = $grid.Rows[$to].Cells[1]
}

$upButton = New-SideButton 'Up' 34
$upButton.Add_Click({ Move-Row -1 })
$downButton = New-SideButton 'Down' 70
$downButton.Add_Click({ Move-Row 1 })

$newGroupButton = New-SideButton 'New group...' 118
$newGroupButton.Add_Click({
    $typed = [Microsoft.VisualBasic.Interaction]::InputBox('Name for the new Tools-panel group:', 'New group', '')
    if (-not $typed) { return }
    $name = MPL-GroupName $typed                 # letters, digits, - and _ only
    if (-not $name -or $groupColumn.Items.Contains($name)) { return }
    $groupColumn.Items.Insert($groupColumn.Items.Count - 1, $name)       # before (Other)
    $script:Groups = @($script:Groups | Where-Object { $_ -ne $OTHER }) + @($name, $OTHER)
    if ($grid.SelectedRows.Count -gt 0) { $grid.SelectedRows[0].Cells[2].Value = $name }
})

# Rename or delete one of your own groups, in a small window with a drop-down of your groups.
# It starts on the group of the selected tool. Moho's own groups (Draw, Bone, Layer...) aren't listed.
$MohoGroups = @(MPL-ListGroups $baseLines)
function Get-OwnGroups { return @($script:Groups | Where-Object { $_ -ne $OTHER -and $MohoGroups -notcontains $_ }) }

# Returns @{ Group; NewName } or $null on Cancel
function Show-GroupDialog([string]$mode) {
    $own = Get-OwnGroups
    if ($own.Count -eq 0) {
        [void][System.Windows.Forms.MessageBox]::Show("You haven't made any groups of your own yet. Use New group... first.`n`nMoho's own groups (Draw, Bone, Layer...) can't be renamed or deleted.", $Title)
        return $null
    }
    $dialog = New-Object System.Windows.Forms.Form
    $dialog.Text = "$mode group"
    $dialog.StartPosition = 'CenterParent'
    $dialog.FormBorderStyle = 'FixedDialog'
    $dialog.MaximizeBox = $false
    $dialog.MinimizeBox = $false
    $dialog.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)
    if ($Icon) { $dialog.Icon = $Icon }

    $pickLabel = New-Object System.Windows.Forms.Label
    $pickLabel.Text = 'Group:'
    $pickLabel.AutoSize = $true
    $pickLabel.Location = New-Object System.Drawing.Point(16, 18)
    $pick = New-Object System.Windows.Forms.ComboBox
    $pick.DropDownStyle = 'DropDownList'
    $pick.Location = New-Object System.Drawing.Point(110, 14)
    $pick.Size = New-Object System.Drawing.Size(250, 28)
    foreach ($g in $own) { [void]$pick.Items.Add($g) }
    $selectedGroup = ''
    if ($grid.SelectedRows.Count -gt 0) { $selectedGroup = [string]$grid.SelectedRows[0].Cells[2].Value }
    $pick.SelectedIndex = [Math]::Max(0, $pick.Items.IndexOf($selectedGroup))
    $dialog.Controls.AddRange(@($pickLabel, $pick))

    $y = 60
    $nameBox = $null
    if ($mode -eq 'Rename') {
        $nameLabel = New-Object System.Windows.Forms.Label
        $nameLabel.Text = 'New name:'
        $nameLabel.AutoSize = $true
        $nameLabel.Location = New-Object System.Drawing.Point(16, ($y + 4))
        $nameBox = New-Object System.Windows.Forms.TextBox
        $nameBox.Location = New-Object System.Drawing.Point(110, $y)
        $nameBox.Size = New-Object System.Drawing.Size(250, 28)
        $nameBox.Text = [string]$pick.SelectedItem
        $pick.Add_SelectedIndexChanged({ $nameBox.Text = [string]$pick.SelectedItem })
        $dialog.Controls.AddRange(@($nameLabel, $nameBox))
        $y += 44
    } else {
        $note = New-Object System.Windows.Forms.Label
        $note.Text = 'Its tools go back to (Other).'
        $note.AutoSize = $true
        $note.Location = New-Object System.Drawing.Point(110, $y)
        $dialog.Controls.Add($note)
        $y += 34
    }
    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = $mode
    $ok.Size = New-Object System.Drawing.Size(110, 32)
    $ok.Location = New-Object System.Drawing.Point(134, $y)
    $ok.DialogResult = 'OK'
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = 'Cancel'
    $cancel.Size = New-Object System.Drawing.Size(110, 32)
    $cancel.Location = New-Object System.Drawing.Point(250, $y)
    $cancel.DialogResult = 'Cancel'
    $dialog.Controls.AddRange(@($ok, $cancel))
    $dialog.AcceptButton = $ok
    $dialog.CancelButton = $cancel
    $dialog.ClientSize = New-Object System.Drawing.Size(380, ($y + 48))

    $answer = $dialog.ShowDialog($form)
    $result = $null
    if ($answer -eq 'OK') {
        $result = @{ Group = [string]$pick.SelectedItem; NewName = '' }
        if ($nameBox) { $result.NewName = $nameBox.Text }
    }
    $dialog.Dispose()
    return $result
}

$renameGroupButton = New-SideButton 'Rename group...' 166
$renameGroupButton.Add_Click({
    $grid.EndEdit()
    $choice = Show-GroupDialog 'Rename'
    if (-not $choice) { return }
    $old = $choice.Group
    $new = MPL-GroupName $choice.NewName
    if (-not $new -or $new -eq $old) { return }
    if ($groupColumn.Items.Contains($new)) {
        [void][System.Windows.Forms.MessageBox]::Show("There's already a group called '$new'.", $Title)
        return
    }
    # add the new name, move the tools to it, then drop the old name
    $groupColumn.Items.Insert($groupColumn.Items.IndexOf($old), $new)
    foreach ($row in $grid.Rows) { if ([string]$row.Cells[2].Value -eq $old) { $row.Cells[2].Value = $new } }
    $groupColumn.Items.Remove($old)
    $script:Groups = @($script:Groups | ForEach-Object { if ($_ -eq $old) { $new } else { $_ } })
    if ($map.Contains($old)) { $map[$new] = $map[$old]; $map.Remove($old) }
})

$deleteGroupButton = New-SideButton 'Delete group...' 202
$deleteGroupButton.Add_Click({
    $grid.EndEdit()
    $choice = Show-GroupDialog 'Delete'
    if (-not $choice) { return }
    $group = $choice.Group
    foreach ($row in $grid.Rows) { if ([string]$row.Cells[2].Value -eq $group) { $row.Cells[2].Value = $OTHER } }
    $groupColumn.Items.Remove($group)
    $script:Groups = @($script:Groups | Where-Object { $_ -ne $group })
    if ($map.Contains($group)) { $map.Remove($group) }
})


# ---------- saving ----------

# The grid as a map: group -> tools in order. Tools in toolbar.json that weren't found
# this time (in no package now) keep their place.
function Get-GridMap {
    $fromGrid = [ordered]@{}
    foreach ($row in $grid.Rows) {
        $group = [string]$row.Cells[2].Value
        if (-not $group -or $group -eq $OTHER) { continue }
        if (-not $fromGrid.Contains($group)) { $fromGrid[$group] = New-Object System.Collections.Generic.List[string] }
        $fromGrid[$group].Add([string]$row.Cells[3].Value)          # the file name
    }
    $result = [ordered]@{}
    foreach ($group in $script:Groups) {
        if ($group -eq $OTHER) { continue }
        $list = @()
        if ($fromGrid.Contains($group)) { $list = @($fromGrid[$group]) }
        if ($map.Contains($group)) {
            foreach ($tool in $map[$group]) {
                if (-not $tools.Contains($tool.ToLower()) -and $list -notcontains $tool) { $list += $tool }
            }
        }
        if ($list.Count -gt 0) { $result[$group] = $list }
    }
    return $result
}

$saveButton = New-Object System.Windows.Forms.Button
$saveButton.Text = 'Save'
$saveButton.Size = New-Object System.Drawing.Size(110, 32)
$saveButton.Location = New-Object System.Drawing.Point(12, 518)
$saveButton.Anchor = 'Bottom,Left'


$cancelButton = New-Object System.Windows.Forms.Button
$cancelButton.Text = 'Cancel'
$cancelButton.Size = New-Object System.Drawing.Size(110, 32)
$cancelButton.Location = New-Object System.Drawing.Point(538, 518)
$cancelButton.Anchor = 'Bottom,Right'
$cancelButton.DialogResult = 'Cancel'

$installedOnly = New-Object System.Windows.Forms.CheckBox
$installedOnly.Text = 'Show ticked only'
$installedOnly.AutoSize = $true
$installedOnly.Location = New-Object System.Drawing.Point(140, 524)
$installedOnly.Anchor = 'Bottom,Left'
$installedOnly.Add_CheckedChanged({ Show-Filtered })

$launchButton = New-Object System.Windows.Forms.Button
$launchButton.Text = 'Save and Launch Moho'
$launchButton.Size = New-Object System.Drawing.Size(180, 32)
$launchButton.Location = New-Object System.Drawing.Point(350, 518)
$launchButton.Anchor = 'Bottom,Right'
$launchButton.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)

$form.Controls.AddRange(@($saveButton, $installedOnly, $launchButton, $cancelButton))

$tips.SetToolTip($upButton,          'Move the tool up in its group')
$tips.SetToolTip($downButton,        'Move the tool down in its group')
$tips.SetToolTip($newGroupButton,    'Create a Tools-panel group')
$tips.SetToolTip($renameGroupButton, 'Rename a group')
$tips.SetToolTip($deleteGroupButton, 'Delete a group; its tools go back to (Other)')
$tips.SetToolTip($installedOnly,     'Hide the unticked tools in this list')
$tips.SetToolTip($saveButton,        'Save the changes and return to the launcher')
$tips.SetToolTip($launchButton,      'Save the changes and start Moho')
$tips.SetToolTip($cancelButton,      'Discard the changes')
$tips.Active = ($S.ShowTooltips -ne $false)              # Settings > Show tooltips
$form.CancelButton = $cancelButton

# What was saved, in words: for the message and the log
function Describe-Map($m) {
    if ($m.Count -eq 0) { return '(no tools in groups: all in Other)' }
    return (($m.Keys | ForEach-Object { "$_ : " + (@($m[$_]) -join ', ') }) -join "`n")
}

# Save the ticks the same way the launcher does (whole packages). Returns what changed, in words.
function Save-Ticks {
    $settings = MPL-LoadSettings
    $selected = New-Object System.Collections.Generic.List[string]
    foreach ($k in $settings.Selected) { $selected.Add($k) }

    $onNow = @{}
    $showName = @{}
    foreach ($row in $grid.Rows) {
        $package = [string]$row.Cells[4].Value
        if (-not $package) { continue }
        if (-not $showName.ContainsKey($package)) { $showName[$package] = [string]$row.Cells[1].Value }
        if (-not $onNow.ContainsKey($package)) { $onNow[$package] = $false }
        if ([bool]$row.Cells[0].Value) { $onNow[$package] = $true }
    }
    $switchedOn = @()
    $switchedOff = @()
    foreach ($package in $onNow.Keys) {
        if ($onNow[$package] -and -not $selected.Contains($package)) { $selected.Add($package); $switchedOn += $showName[$package] }
        if (-not $onNow[$package] -and $selected.Contains($package)) { [void]$selected.Remove($package); $switchedOff += $showName[$package] }
    }
    if ($switchedOn.Count -eq 0 -and $switchedOff.Count -eq 0) { return '' }
    $settings.Selected = $selected.ToArray()
    MPL-SaveSettings $settings
    $words = @()
    if ($switchedOn.Count)  { $words += "Switched on: "  + ($switchedOn  -join ', ') }
    if ($switchedOff.Count) { $words += "Switched off: " + ($switchedOff -join ', ') }
    return ($words -join "`n")
}

# What's switched on, group by group (by the names you see): for the message after saving
function Describe-Active {
    $byGroup = [ordered]@{}
    foreach ($row in $grid.Rows) {
        if (-not [bool]$row.Cells[0].Value) { continue }
        $group = [string]$row.Cells[2].Value
        if ($group -eq $OTHER) { $group = 'Other' }
        if (-not $byGroup.Contains($group)) { $byGroup[$group] = New-Object System.Collections.Generic.List[string] }
        $byGroup[$group].Add([string]$row.Cells[1].Value)
    }
    if ($byGroup.Count -eq 0) { return 'Nothing is switched on.' }
    return (($byGroup.Keys | ForEach-Object { "$_ : " + ($byGroup[$_] -join ', ') }) -join "`n")
}

# Save groups and ticks. Returns the message to show.
function Save-All {
    $grid.EndEdit()
    $saved = Get-GridMap
    MPL-SaveToolbarMap $saved
    $ticks = Save-Ticks
    MPL-Log ("Sort toolbar saved:`n" + (Describe-Map $saved))
    if ($ticks) { MPL-Log $ticks }
    MPL-SaveLog
    $message = "Saved. Switched on:`n`n$(Describe-Active)"
    if ($ticks) { $message += "`n`n$ticks" }
    return $message
}

$saveButton.Add_Click({
    $message = Save-All
    [void][System.Windows.Forms.MessageBox]::Show($message, $Title)
    $form.DialogResult = 'OK'
    $form.Close()
})

# Save, then the launcher launches Moho straight away (same as its Launch Moho button)
$launchButton.Add_Click({
    [void](Save-All)
    $global:MPLLaunchNow = $true
    $form.DialogResult = 'OK'
    $form.Close()
})

[void]$form.ShowDialog()
$form.Dispose()
