# ==========================================================================
#  Moho Power Launcher
#  Pick the scripts you want for this session - by column, one by one, or a
#  saved configuration - and start Moho with exactly those.
#
#  Scripts live in your script library (the "scripts master folder", one
#  package per script). The launcher copies the ticked ones into Moho's
#  scripts folder and takes them out again when they're unticked.
#  It never removes or changes anything it didn't put there itself.
#
#  Copyright (C) 2026 Cheesoid: Doug Craven and Claude (an AI model by Anthropic)
#  PolyForm Noncommercial License 1.0.0 - see LICENSE
# ==========================================================================

$ScriptClock = [Diagnostics.Stopwatch]::StartNew()    # for the timings in the log
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName Microsoft.VisualBasic          # for InputBox and AppActivate
[System.Windows.Forms.Application]::EnableVisualStyles()

# Tick lists that shade ticked rows green, like Sort toolbar. If this can't be built on a
# computer, the columns use Windows' plain tick list instead (same behaviour, no shading).
$script:TickListType = $null
try {
    if (-not ('CheesoidMPL.TickList' -as [type])) {
        $source = @'
using System.Drawing;
using System.Windows.Forms;
namespace CheesoidMPL {
    public class TickList : CheckedListBox {
        public static Color OnColour = Color.FromArgb(214, 240, 214);
        protected override void OnDrawItem(DrawItemEventArgs e) {
            if (e.Index >= 0 && e.Index < Items.Count && GetItemChecked(e.Index)) {
                e = new DrawItemEventArgs(e.Graphics, e.Font, e.Bounds, e.Index,
                        e.State & ~DrawItemState.Selected, SystemColors.WindowText, OnColour);
            }
            base.OnDrawItem(e);
        }
    }
}
'@
        # building it takes a moment, so the built copy is kept and used again (safe to delete)
        $mark = [BitConverter]::ToString([System.Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($source))).Replace('-', '').Substring(0, 12)
        $keepIn = Join-Path $env:LOCALAPPDATA 'Moho Power Launcher'
        $built = Join-Path $keepIn "ticklist-$mark.dll"
        $need = @('System.Windows.Forms', 'System.Drawing')
        try {
            if (-not (Test-Path -LiteralPath $built)) {
                if (-not (Test-Path -LiteralPath $keepIn)) { New-Item -ItemType Directory -Path $keepIn -Force | Out-Null }
                $new = Join-Path $keepIn "ticklist-$PID.dll"
                Add-Type -ReferencedAssemblies $need -Language CSharp -TypeDefinition $source -OutputAssembly $new -ErrorAction Stop
                Move-Item -LiteralPath $new -Destination $built -ErrorAction Stop
            }
            Add-Type -Path $built -ErrorAction Stop
        } catch {}
        if (-not ('CheesoidMPL.TickList' -as [type])) { Add-Type -ReferencedAssemblies $need -Language CSharp -TypeDefinition $source }
    }
    $script:TickListType = 'CheesoidMPL.TickList'
} catch { $script:TickListType = $null }
$ErrorActionPreference = 'Stop'

$Self = $MyInvocation.MyCommand.Path
$beforeCode = $ScriptClock.Elapsed.TotalSeconds
. (Join-Path $PSScriptRoot 'MPL-Common.ps1')
$script:MPLLaps.Add(("Windows parts {0:0.0}" -f $beforeCode))
$script:MPLLaps.Add(("code {0:0.0}" -f ($ScriptClock.Elapsed.TotalSeconds - $beforeCode)))
$script:MPLClock.Restart()
$Icon = $null
try { $Icon = New-Object System.Drawing.Icon (Join-Path $PSScriptRoot 'MohoPowerLauncher.ico') } catch {}


# ==========================================================================
#  Only one launcher at a time
# ==========================================================================
#  The launcher reopens itself in this same process after Install script...,
#  Sort toolbar..., Settings... or moving a script; it already holds the lock then.

if (-not $global:MPLMutex) {
    $mutex = New-Object System.Threading.Mutex($false, $MPL.MutexName)
    $gotIt = $false
    try {
        $gotIt = $mutex.WaitOne(0)
    } catch [System.Threading.AbandonedMutexException] {
        $gotIt = $true                       # the last launcher crashed without letting go
    }
    if (-not $gotIt) {
        [void](MPL-Box "$($MPL.Name) is already running.`n`nUse the window that's open (it may be behind another one)." 'Information')
        try { [Microsoft.VisualBasic.Interaction]::AppActivate($MPL.Name) } catch {}   # bring it to the front
        exit 0
    }
    $global:MPLMutex = $mutex                # held until this launcher closes
}

# Close this window's leftovers and open the launcher again (same process)
function Reopen-Launcher {
    & $Self
    exit 0
}

$S = MPL-LoadSettings
MPL-Lap 'settings'


# ==========================================================================
#  Settings window (first run, or the Settings... button)
# ==========================================================================

function Show-SettingsDialog {
    $dialog = New-Object System.Windows.Forms.Form
    $dialog.Text = "$($MPL.Name) - Settings"
    $dialog.StartPosition = 'CenterScreen'
    $dialog.FormBorderStyle = 'FixedDialog'
    $dialog.MaximizeBox = $false
    $dialog.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)
    $dialog.ClientSize = New-Object System.Drawing.Size(620, 300)
    if ($Icon) { $dialog.Icon = $Icon }

    $rows = @(
        @{ Key = 'MohoPath';      Label = 'Moho program (Moho.exe):';                                    IsFile = $true  },
        @{ Key = 'ContentFolder'; Label = "Moho's Custom Content Folder (holds the 'scripts' folder):"; IsFile = $false },
        @{ Key = 'MasterFolder';  Label = 'Your script library (one folder per script):';               IsFile = $false }
    )
    $boxes = @{}
    $y = 14
    foreach ($row in $rows) {
        $label = New-Object System.Windows.Forms.Label
        $label.Text = $row.Label
        $label.AutoSize = $true
        $label.Location = New-Object System.Drawing.Point(14, $y)

        $box = New-Object System.Windows.Forms.TextBox
        $box.Text = [string]$S[$row.Key]
        $box.Location = New-Object System.Drawing.Point(14, ($y + 24))
        $box.Size = New-Object System.Drawing.Size(490, 26)

        $browse = New-Object System.Windows.Forms.Button
        $browse.Text = 'Browse...'
        $browse.Location = New-Object System.Drawing.Point(512, ($y + 22))
        $browse.Size = New-Object System.Drawing.Size(94, 30)
        $isFile = $row.IsFile
        $browse.Add_Click({
            if ($isFile) {
                $picker = New-Object System.Windows.Forms.OpenFileDialog
                $picker.Filter = 'Moho (Moho.exe)|Moho.exe|Programs (*.exe)|*.exe'
                if ($picker.ShowDialog() -eq 'OK') { $box.Text = $picker.FileName }
            } else {
                $picker = New-Object System.Windows.Forms.FolderBrowserDialog
                if (MPL-Exists $box.Text) { $picker.SelectedPath = $box.Text }
                if ($picker.ShowDialog() -eq 'OK') { $box.Text = $picker.SelectedPath }
            }
        }.GetNewClosure())

        $dialog.Controls.AddRange(@($label, $box, $browse))
        $boxes[$row.Key] = $box
        $y += 76
    }

    $save = New-Object System.Windows.Forms.Button
    $save.Text = 'Save'
    $save.Size = New-Object System.Drawing.Size(110, 32)
    $save.Location = New-Object System.Drawing.Point(380, 252)
    $save.DialogResult = 'OK'
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = 'Cancel'
    $cancel.Size = New-Object System.Drawing.Size(110, 32)
    $cancel.Location = New-Object System.Drawing.Point(496, 252)
    $cancel.DialogResult = 'Cancel'
    $showTips = New-Object System.Windows.Forms.CheckBox
    $showTips.Text = 'Show tooltips'
    $showTips.AutoSize = $true
    $showTips.Location = New-Object System.Drawing.Point(14, 258)
    $showTips.Checked = ($S.ShowTooltips -ne $false)
    $dialog.Controls.AddRange(@($showTips, $save, $cancel))
    $dialog.AcceptButton = $save
    $dialog.CancelButton = $cancel

    if ($dialog.ShowDialog() -ne 'OK') { return $false }

    foreach ($key in $boxes.Keys) { $S[$key] = $boxes[$key].Text.Trim() }
    $S.ShowTooltips = $showTips.Checked
    if (-not (MPL-Exists $S.MohoPath)) {
        [void](MPL-Box "Moho.exe was not found at:`n$($S.MohoPath)" 'Warning')
    }
    if (-not (MPL-Exists $S.ContentFolder)) {
        [void](MPL-Box "That Custom Content Folder doesn't exist:`n$($S.ContentFolder)`n`nIn Moho: File > Open Custom Content Folder shows where yours is." 'Warning')
    }
    if ($S.MasterFolder -and -not (MPL-Exists $S.MasterFolder)) {
        try { New-Item -ItemType Directory -Path $S.MasterFolder -Force | Out-Null }
        catch { [void](MPL-Box "Couldn't make the script library folder:`n$($S.MasterFolder)" 'Warning') }
    }
    MPL-SaveSettings $S
    return $true
}

# First run without the installer, or folders gone: fill in what can be found, then ask
if (-not (MPL-Exists $S.MohoPath))      { $S.MohoPath = MPL-FindMoho }
if (-not (MPL-Exists $S.ContentFolder)) { $S.ContentFolder = MPL-FindContentFolder }
if (-not $S.MasterFolder -and $S.ContentFolder) {
    $S.MasterFolder = Join-Path $S.ContentFolder 'scripts master folder'
}
if (-not $S.MohoPath -or -not (MPL-Exists $S.ContentFolder) -or -not $S.MasterFolder) {
    if (-not (Show-SettingsDialog)) { exit 0 }
    if (-not (MPL-Exists $S.ContentFolder) -or -not $S.MasterFolder) { exit 0 }
}
if (-not (MPL-Exists $S.MasterFolder)) { New-Item -ItemType Directory -Path $S.MasterFolder -Force | Out-Null }


# ==========================================================================
#  Scripts you installed through Moho join the launcher by themselves
# ==========================================================================
#  They're added ticked, in Unsorted, so nothing changes in Moho. One note says so;
#  "Not these..." lets you leave any of them out for good.

function Show-AddedNotice($added) {
    $note = New-Object System.Windows.Forms.Form
    $note.Text = $MPL.Name
    $note.StartPosition = 'CenterScreen'
    $note.FormBorderStyle = 'FixedDialog'
    $note.MaximizeBox = $false
    $note.MinimizeBox = $false
    $note.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)
    $note.ClientSize = New-Object System.Drawing.Size(460, 330)
    if ($Icon) { $note.Icon = $Icon }

    $count = @($added).Count
    $word = 'scripts'
    if ($count -eq 1) { $word = 'script' }
    $text = New-Object System.Windows.Forms.Label
    $text.Text = "Added $count $word you installed through Moho.`nThey're ticked, in the Unsorted column. Drag them to any column."
    $text.Location = New-Object System.Drawing.Point(16, 14)
    $text.Size = New-Object System.Drawing.Size(428, 44)

    $list = New-Object System.Windows.Forms.ListBox
    $list.Location = New-Object System.Drawing.Point(16, 62)
    $list.Size = New-Object System.Drawing.Size(428, 200)
    $list.SelectionMode = 'None'
    foreach ($a in $added) { [void]$list.Items.Add($a.Name) }

    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = 'OK'
    $ok.Size = New-Object System.Drawing.Size(120, 32)
    $ok.Location = New-Object System.Drawing.Point(324, 280)
    $ok.DialogResult = 'OK'
    $notThese = New-Object System.Windows.Forms.Button
    $notThese.Text = 'Not these...'
    $notThese.Size = New-Object System.Drawing.Size(120, 32)
    $notThese.Location = New-Object System.Drawing.Point(196, 280)
    $notThese.DialogResult = 'No'
    $note.Controls.AddRange(@($text, $list, $notThese, $ok))
    $note.AcceptButton = $ok
    $note.CancelButton = $ok
    $answer = $note.ShowDialog()
    $note.Dispose()
    if ($answer -ne 'No') { return }

    # Not these: tick the ones to leave alone
    $pick = New-Object System.Windows.Forms.Form
    $pick.Text = "$($MPL.Name) - Not these"
    $pick.StartPosition = 'CenterScreen'
    $pick.FormBorderStyle = 'FixedDialog'
    $pick.MaximizeBox = $false
    $pick.MinimizeBox = $false
    $pick.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)
    $pick.ClientSize = New-Object System.Drawing.Size(460, 330)
    if ($Icon) { $pick.Icon = $Icon }

    $pickText = New-Object System.Windows.Forms.Label
    $pickText.Text = "Tick the scripts the launcher should leave alone.`nThey stay in Moho exactly as they are, and it won't ask about them again."
    $pickText.Location = New-Object System.Drawing.Point(16, 14)
    $pickText.Size = New-Object System.Drawing.Size(428, 44)
    $boxes = New-Object System.Windows.Forms.CheckedListBox
    $boxes.CheckOnClick = $true
    $boxes.Location = New-Object System.Drawing.Point(16, 62)
    $boxes.Size = New-Object System.Drawing.Size(428, 200)
    foreach ($a in $added) { [void]$boxes.Items.Add($a.Name, $false) }

    $leave = New-Object System.Windows.Forms.Button
    $leave.Text = 'Leave these alone'
    $leave.Size = New-Object System.Drawing.Size(150, 32)
    $leave.Location = New-Object System.Drawing.Point(166, 280)
    $leave.DialogResult = 'OK'
    $keepAll = New-Object System.Windows.Forms.Button
    $keepAll.Text = 'Cancel'
    $keepAll.Size = New-Object System.Drawing.Size(120, 32)
    $keepAll.Location = New-Object System.Drawing.Point(324, 280)
    $keepAll.DialogResult = 'Cancel'
    $pick.Controls.AddRange(@($pickText, $boxes, $leave, $keepAll))
    $pick.AcceptButton = $leave
    $pick.CancelButton = $keepAll
    if ($pick.ShowDialog() -eq 'OK' -and $boxes.CheckedIndices.Count -gt 0) {
        $chosen = @()
        foreach ($i in $boxes.CheckedIndices) { $chosen += @($added)[$i] }
        MPL-LeaveAlone $S $chosen
        MPL-SaveLog
    }
    $pick.Dispose()
}

# #14: at Launch Moho, scripts that aren't ticked but would load anyway, because the launcher didn't
# put them in Moho. Each button acts on the ticked rows, which then leave the list; the window closes
# when it's empty. Closing it early leaves the rest as they are, to be asked about next time.
# Returns @{ Move; Adopt; Keep }: lists of what MPL-FindUnticked found. (The buttons say Take out of
# Moho, Tick it, and Never warn again about this file.)
function Show-UntickedDialog($strays) {
    $picked = @{
        Move  = New-Object System.Collections.Generic.List[object]
        Adopt = New-Object System.Collections.Generic.List[object]
        Keep  = New-Object System.Collections.Generic.List[object]
    }
    $rows = New-Object System.Collections.Generic.List[object]

    $ask = New-Object System.Windows.Forms.Form
    $ask.Text = "$($MPL.Name) - Not ticked, but still in Moho"
    $ask.StartPosition = 'CenterScreen'
    $ask.FormBorderStyle = 'FixedDialog'
    $ask.MaximizeBox = $false
    $ask.MinimizeBox = $false
    $ask.TopMost = $true
    $ask.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)
    $ask.ClientSize = New-Object System.Drawing.Size(680, 460)
    if ($Icon) { $ask.Icon = $Icon }

    # The wording for one script, or for several
    if (@($strays).Count -eq 1) {
        $say = @{
            Head   = "Moho will load this script, even though you didn't tick it."
            Why    = "It got into Moho's scripts folder some other way"
            Hint   = 'Choose what to do with this script:'
            Tick   = 'Tick it (load in Moho)'
            Never  = 'Never warn again about this file'
            OutDoes   = 'Moves it to the Scripts To Delete folder. Nothing is deleted.'
            TickDoes  = 'It loads now. From then on, you turn it on and off in the launcher.'
            NeverDoes = "It keeps loading, even when it isn't ticked."
            LaterDoes = "Changes nothing. It loads this time, and you'll be asked again next launch."
        }
    } else {
        $say = @{
            Head   = "Moho will load these scripts, even though you didn't tick them."
            Why    = "They got into Moho's scripts folder some other way"
            Hint   = 'Choose what to do with the selected scripts:'
            Tick   = 'Tick them (load in Moho)'
            Never  = 'Never warn again about these files'
            OutDoes   = 'Moves them to the Scripts To Delete folder. Nothing is deleted.'
            TickDoes  = 'They load now. From then on, you turn them on and off in the launcher.'
            NeverDoes = "They keep loading, even when they aren't ticked."
            LaterDoes = "Changes nothing. They load this time, and you'll be asked again next launch."
        }
    }

    $head = New-Object System.Windows.Forms.Label
    $head.Text = $say.Head
    $head.Font = New-Object System.Drawing.Font('Segoe UI', 10.5, [System.Drawing.FontStyle]::Bold)
    $head.Location = New-Object System.Drawing.Point(16, 12)
    $head.Size = New-Object System.Drawing.Size(628, 24)
    $text = New-Object System.Windows.Forms.Label
    $text.Text = $say.Why + ": copied in by hand, for example, or added with Moho's own Install Script. " +
                 "The launcher only removes scripts it installed itself, so it needs you to decide."
    $text.Location = New-Object System.Drawing.Point(16, 40)
    $text.Size = New-Object System.Drawing.Size(628, 58)

    $list = New-Object System.Windows.Forms.CheckedListBox
    $list.CheckOnClick = $true
    $list.HorizontalScrollbar = $true
    $list.Location = New-Object System.Drawing.Point(16, 102)
    $list.Size = New-Object System.Drawing.Size(628, 150)
    foreach ($stray in $strays) {
        $where = @($stray.Scripts)[0].Rel
        if (@($stray.Scripts).Count -gt 1) { $where += " and $(@($stray.Scripts).Count - 1) more" }
        $rows.Add($stray)
        [void]$list.Items.Add("$($stray.Name)   ($where)", $true)
    }

    $hint = New-Object System.Windows.Forms.Label
    $hint.Text = $say.Hint
    $hint.AutoSize = $true
    $hint.Location = New-Object System.Drawing.Point(16, 262)

    # one row per choice: the button, and beside it what it does
    $top = 290
    foreach ($choice in @(
        @{ Text = 'Take out of Moho'; What = 'Move';  Does = $say.OutDoes },
        @{ Text = $say.Tick;          What = 'Adopt'; Does = $say.TickDoes },
        @{ Text = $say.Never;         What = 'Keep';  Does = $say.NeverDoes },
        @{ Text = 'Ask me later';     What = '';      Does = $say.LaterDoes }
    )) {
        $button = New-Object System.Windows.Forms.Button
        $button.Text = $choice.Text
        $button.Size = New-Object System.Drawing.Size(230, 32)
        $button.Location = New-Object System.Drawing.Point(16, $top)
        $does = New-Object System.Windows.Forms.Label
        $does.Text = $choice.Does
        $does.TextAlign = 'MiddleLeft'
        $does.Location = New-Object System.Drawing.Point(256, ($top - 2))
        $does.Size = New-Object System.Drawing.Size(412, 36)
        if ($choice.What) {
            $button.Tag = $choice.What
            $button.Add_Click({
                param($sender, $e)
                for ($i = $list.Items.Count - 1; $i -ge 0; $i--) {
                    if (-not $list.GetItemChecked($i)) { continue }
                    $picked[[string]$sender.Tag].Add($rows[$i])
                    $rows.RemoveAt($i)
                    $list.Items.RemoveAt($i)
                }
                if ($list.Items.Count -eq 0) { $ask.Close() }
            })
        } else {
            $button.DialogResult = 'Cancel'
            $later = $button
        }
        $ask.Controls.AddRange(@($button, $does))
        $top += 40
    }
    $ask.Controls.AddRange(@($head, $text, $list, $hint))
    $ask.CancelButton = $later                        # Esc changes nothing; no AcceptButton
    $ask.Add_Shown({ [void]$later.Focus() })
    [void]$ask.ShowDialog()
    $ask.Dispose()
    return $picked
}

# Add what MPL-FindMohoInstalled found. It looks just after the window appears, so the window
# doesn't wait for it; if there's something to add, the window closes, this runs, and it reopens.
$script:FoundInMoho = @()
function Add-FromMoho($found) {
    $added = @(MPL-AddMohoInstalled $S $found)
    MPL-SaveLog
    if ($added.Count -gt 0) { Show-AddedNotice $added }
    $now = MPL-LoadSettings                       # the ticks changed
    # Installed again through Moho: you want it, so a hidden script shows again
    $back = @($added | ForEach-Object { $_.Key } | Where-Object { @($now.Hidden) -contains $_ })
    if ($back.Count -gt 0) {
        $now.Hidden = [string[]]@($now.Hidden | Where-Object { $back -notcontains $_ })
        MPL-SaveSettings $now
        MPL-Log "Shown again (installed through Moho): $($back -join ', ')"
    }
}


# ==========================================================================
#  The library and what's ticked
# ==========================================================================

MPL-Lap 'other'
$AllItems = @(MPL-ReadMaster $S)
MPL-Lap 'library'
# Hide/Show...: hidden scripts stay in the library but aren't shown here, so they aren't installed
$Hidden = @($S.Hidden)
$Items = @($AllItems | Where-Object { $Hidden -notcontains $_.Key })
$PreviouslyTicked = @($S.Selected)

# What's ticked, for every script, shown or hidden by a search: key -> $true
$TickState = @{}
foreach ($item in $Items) { if ($PreviouslyTicked -contains $item.Key) { $TickState[$item.Key] = $true } }

# Text to search for each script (see MPL-SearchIndex). Built the first time you search, so the
# window doesn't wait for it.
$script:SearchIndex = $null
function Build-SearchIndex {
    if ($null -ne $script:SearchIndex) { return }
    $script:SearchIndex = @{}
    try { $script:SearchIndex = MPL-SearchIndex $S $Items } catch { MPL-Log ("Search index: " + $_.Exception.Message) }
}
$script:Configs = $S.Configurations
$script:LastConfig = [string]$S.LastConfiguration

function Save-Choices([string[]]$tickedKeys) {
    $S.Selected = MPL-Flatten $tickedKeys
    $S.Configurations = $script:Configs
    $S.LastConfiguration = $script:LastConfig
    MPL-SaveSettings $S
}

# Columns: five fixed ones in the top row (Draw, Rig, Animate, All Purpose, Unsorted), and up to
# five of your own in a second row, one under each. A column named in a script's label that isn't
# one of these is added to yours if there's room; otherwise that script shows in Unsorted.
$FixedColumns = $MPL.FixedColumns
$MyColumns = @($S.MyColumns)
$columnsChanged = $false
foreach ($column in ($AllItems | ForEach-Object { $_.Group } | Sort-Object -Unique)) {
    if ($FixedColumns -contains $column -or $MyColumns -contains $column) { continue }
    if ($MyColumns.Count -lt $MPL.MaxMyColumns) { $MyColumns += $column; $columnsChanged = $true }
}
if ($columnsChanged) { $S.MyColumns = [string[]]$MyColumns; MPL-SaveSettings $S }
$AllColumns = @($FixedColumns) + @($MyColumns)
function Get-ShownColumn($item) {
    if ($AllColumns -contains $item.Group) { return $item.Group }
    return 'Unsorted'
}

# A column name: trimmed, no '|' (the label's separator); '' if empty
function Clean-ColumnName([string]$typed) {
    if (-not $typed) { return '' }
    return ($typed.Trim() -replace '\|', '-')
}

# Columns...: add, rename or remove your own columns. The five fixed ones stay.
# Renaming or removing rewrites the labels of the scripts in that column (removed -> Unsorted).
function Show-ColumnsDialog {
    $mine = New-Object System.Collections.Generic.List[string]
    foreach ($c in $S.MyColumns) { $mine.Add($c) }

    $dialog = New-Object System.Windows.Forms.Form
    $dialog.Text = "$($MPL.Name) - Columns"
    $dialog.StartPosition = 'CenterScreen'
    $dialog.FormBorderStyle = 'FixedDialog'
    $dialog.MaximizeBox = $false
    $dialog.MinimizeBox = $false
    $dialog.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)
    $dialog.ClientSize = New-Object System.Drawing.Size(420, 300)
    if ($Icon) { $dialog.Icon = $Icon }

    $info = New-Object System.Windows.Forms.Label
    $info.Text = "Your own columns (up to $($MPL.MaxMyColumns)). They show in a second row.`n" +
                 "Draw, Rig, Animate, All Purpose and Unsorted are always there."
    $info.Location = New-Object System.Drawing.Point(16, 12)
    $info.Size = New-Object System.Drawing.Size(390, 44)
    $list = New-Object System.Windows.Forms.ListBox
    $list.Location = New-Object System.Drawing.Point(16, 60)
    $list.Size = New-Object System.Drawing.Size(250, 170)

    function Side-Button([string]$text, [int]$top) {
        $b = New-Object System.Windows.Forms.Button
        $b.Text = $text
        $b.Size = New-Object System.Drawing.Size(128, 30)
        $b.Location = New-Object System.Drawing.Point(276, $top)
        $dialog.Controls.Add($b)
        return $b
    }
    $addButton    = Side-Button 'Add...' 60
    $renameButton = Side-Button 'Rename...' 96
    $removeButton = Side-Button 'Remove' 132
    $close = New-Object System.Windows.Forms.Button
    $close.Text = 'Close'
    $close.Size = New-Object System.Drawing.Size(128, 32)
    $close.Location = New-Object System.Drawing.Point(276, 252)
    $close.DialogResult = 'OK'
    $dialog.Controls.AddRange(@($info, $list, $close))
    $dialog.AcceptButton = $close
    $dialog.CancelButton = $close

    function Fill-List {
        $list.Items.Clear()
        foreach ($c in $mine) { [void]$list.Items.Add($c) }
        $addButton.Enabled = ($mine.Count -lt $MPL.MaxMyColumns)
    }
    function Test-NewName([string]$name, [string]$except) {
        if (-not $name) { return $false }
        foreach ($c in (@($MPL.FixedColumns) + @($mine))) {
            if ($c -ieq $name -and $c -ne $except) {
                [void](MPL-Box "There's already a column called '$c'." 'Information')
                return $false
            }
        }
        return $true
    }
    function Relabel([string]$from, [string]$to) {
        foreach ($item in $AllItems) {                      # hidden scripts too
            if ($item.Group -eq $from -and -not $item.Loose) { MPL-WriteLabel $item.Path $to $item.Name }
        }
    }
    function Save-Mine {
        $S.MyColumns = [string[]]$mine.ToArray()
        MPL-SaveSettings $S
    }
    Fill-List

    $addButton.Add_Click({
        $name = Clean-ColumnName ([Microsoft.VisualBasic.Interaction]::InputBox('Name for the new column:', 'Add column', ''))
        if (-not (Test-NewName $name '')) { return }
        $mine.Add($name)
        Save-Mine
        Fill-List
        MPL-Log "Column added: $name"
    })
    $renameButton.Add_Click({
        if ($list.SelectedIndex -lt 0) { [void](MPL-Box 'Click a column in the list first.' 'Information'); return }
        $old = [string]$list.SelectedItem
        $name = Clean-ColumnName ([Microsoft.VisualBasic.Interaction]::InputBox("New name for the column '$old':", 'Rename column', $old))
        if (-not $name -or $name -eq $old -or -not (Test-NewName $name $old)) { return }
        Relabel $old $name
        $mine[$mine.IndexOf($old)] = $name
        Save-Mine
        Fill-List
        MPL-Log "Column renamed: $old -> $name"
    })
    $removeButton.Add_Click({
        if ($list.SelectedIndex -lt 0) { [void](MPL-Box 'Click a column in the list first.' 'Information'); return }
        $old = [string]$list.SelectedItem
        $answer = MPL-Box "Remove the column '$old'? Its scripts go to Unsorted (nothing is uninstalled)." 'Question' 'YesNo'
        if ($answer -ne 'Yes') { return }
        Relabel $old 'Unsorted'
        [void]$mine.Remove($old)
        Save-Mine
        Fill-List
        MPL-Log "Column removed: $old (its scripts are in Unsorted)"
    })
    [void]$dialog.ShowDialog()
    $dialog.Dispose()
    MPL-SaveLog
}


# ==========================================================================
#  The window
# ==========================================================================

$ColumnWidth = 230
$BoxHeight   = 560
$TopBarHeight = 60   # room for the three framed groups in the top bar

$form = [System.Windows.Forms.Form]::new()
$form.Text = "$($MPL.Name)  $($MPL.Version)"
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$formWidth = 12 + $FixedColumns.Count * ($ColumnWidth + 8)
$form.ClientSize = [System.Drawing.Size]::new($formWidth, ($BoxHeight + 70 + $TopBarHeight))
$form.Font = [System.Drawing.Font]::new('Segoe UI', 9.5)
if ($Icon) { $form.Icon = $Icon }

$State = @{ Busy = $false; Filling = $false; TickedOnly = $false }   # Busy: a whole column is being ticked at once; Filling: a search is refilling the lists; TickedOnly: the "Show ticked only" box
$Panels = @{}                     # panel title -> @{ List; Items }
$PanelOrder = @()


# ---------- moving a script to another column (drag it, or right-click > Move to) ----------
# The column lives in the script's launcher.txt ("Column | Name"); the launcher reopens to show the change.

$Drag = @{ From = $null; Index = -1; Start = $null; WasTicked = $null; Item = $null; LastCheck = $null }

function Move-ToColumn($item, [string]$column) {
    if (-not $item -or -not $column -or $item.Group -eq $column) { return }
    if ($AllColumns -notcontains $column) {
        if ($MyColumns.Count -ge $MPL.MaxMyColumns) {
            [void](MPL-Box "You already have $($MPL.MaxMyColumns) columns of your own. Remove one with Columns... first." 'Information')
            return
        }
        $S.MyColumns = [string[]](@($MyColumns) + $column)
    }
    if ($item.Loose) {
        [void](MPL-Box "'$($item.Name)' is a single .lua file, so it has no label to change.`n`nUse Install script... on it to make it a full package, then it can be moved." 'Information')
        return
    }
    try {
        MPL-WriteLabel $item.Path $column $item.Name
    } catch {
        [void](MPL-Box ("Couldn't move it: " + $_.Exception.Message) 'Error')
        return
    }
    MPL-Log "Moved '$($item.Name)' from $($item.Group) to $column."
    MPL-SaveLog
    Save-Choices (Get-TickedKeys)
    $form.Tag = 'refresh'
    $form.DialogResult = 'Retry'
    $form.Close()
}

function Enable-Moving($list) {
    $list.AllowDrop = $true

    # A click can flip a tick before MouseDown arrives; remember each flip so a drag can undo it
    $list.Add_ItemCheck({
        param($sender, $e)
        $Drag.LastCheck = @{ List = $sender; Index = $e.Index; Old = $e.CurrentValue; Time = [Environment]::TickCount }
    })

    $list.Add_MouseDown({
        param($sender, $e)
        $Drag.Index = -1
        if ($e.Button -ne 'Left') { return }
        $index = $sender.IndexFromPoint($e.Location)
        if ($index -lt 0) { return }
        $Drag.From = $sender
        $Drag.Index = $index
        $Drag.Start = $e.Location
        $last = $Drag.LastCheck
        $justFlipped = $last -and $last.List -eq $sender -and $last.Index -eq $index -and
                       ([Environment]::TickCount - $last.Time) -lt 500
        if ($justFlipped) { $Drag.WasTicked = ($last.Old -eq 'Checked') }
        else              { $Drag.WasTicked = $sender.GetItemChecked($index) }
    })

    $list.Add_MouseMove({
        param($sender, $e)
        if ($e.Button -ne 'Left' -or $Drag.From -ne $sender -or $Drag.Index -lt 0) { return }
        $distance = [Math]::Abs($e.X - $Drag.Start.X) + [Math]::Abs($e.Y - $Drag.Start.Y)
        if ($distance -lt 10) { return }                   # a click, not a drag yet
        $index = $Drag.Index
        $Drag.Index = -1
        $sender.SetItemChecked($index, [bool]$Drag.WasTicked)  # dragging must not change the tick
        $Drag.Item = $Panels[$sender.Tag.Title].Items[$index]
        [void]$sender.DoDragDrop('mpl-move', [System.Windows.Forms.DragDropEffects]::Move)
        $Drag.Item = $null
    })

    $list.Add_DragOver({
        param($sender, $e)
        if ($Drag.Item -and $Drag.Item.Group -ne $sender.Tag.Column) { $e.Effect = 'Move' }
        else { $e.Effect = 'None' }
    })

    $list.Add_DragDrop({
        param($sender, $e)
        $item = $Drag.Item
        $Drag.Item = $null
        Move-ToColumn $item $sender.Tag.Column
    })

    # Right-click > Move to
    $menu = [System.Windows.Forms.ContextMenuStrip]::new()
    $menu.Tag = $list
    $list.ContextMenuStrip = $menu
    $menu.Add_Opening({
        param($sender, $e)
        $theList = $sender.Tag
        $index = $theList.IndexFromPoint($theList.PointToClient([System.Windows.Forms.Cursor]::Position))
        $sender.Items.Clear()
        if ($index -lt 0) { $e.Cancel = $true; return }
        $item = $Panels[$theList.Tag.Title].Items[$index]

        $moveTo = New-Object System.Windows.Forms.ToolStripMenuItem ("Move '" + $item.Name + "' to")
        foreach ($column in ($AllColumns | Where-Object { $_ -ne $item.Group })) {
            $choice = New-Object System.Windows.Forms.ToolStripMenuItem $column
            $choice.Tag = @{ Item = $item; Column = $column }
            $choice.Add_Click({ param($clicked, $ev) Move-ToColumn $clicked.Tag.Item $clicked.Tag.Column })
            [void]$moveTo.DropDownItems.Add($choice)
        }
        $newColumn = New-Object System.Windows.Forms.ToolStripMenuItem 'New column...'
        $newColumn.Tag = $item
        $newColumn.Add_Click({
            param($clicked, $ev)
            $name = Clean-ColumnName ([Microsoft.VisualBasic.Interaction]::InputBox('Name for the new column:', 'New column', ''))
            if ($name) { Move-ToColumn $clicked.Tag $name }
        })
        [void]$moveTo.DropDownItems.Add($newColumn)
        [void]$sender.Items.Add($moveTo)

        [void]$sender.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
        $delete = New-Object System.Windows.Forms.ToolStripMenuItem ("Delete '" + $item.Name + "'...")
        $delete.ForeColor = [System.Drawing.Color]::DarkRed
        $delete.Tag = $item
        $delete.Add_Click({ param($clicked, $ev) Request-Delete $clicked.Tag })
        [void]$sender.Items.Add($delete)
    })
}


# ---------- one framed box: the column's tick box as its title, a list of scripts, All / None ----------

# What a box does when clicked. The same few pieces serve every box: each control's Tag says which.
$TickAll   = { param($sender, $e) $l = $Panels[$sender.Tag].List; for ($i = 0; $i -lt $l.Items.Count; $i++) { $l.SetItemChecked($i, $true) } }
$UntickAll = { param($sender, $e) $l = $Panels[$sender.Tag].List; for ($i = 0; $i -lt $l.Items.Count; $i++) { $l.SetItemChecked($i, $false) } }
$TickByTitle = {
    param($sender, $e)
    $l = $Panels[$sender.Tag].List
    $State.Busy = $true
    for ($i = 0; $i -lt $l.Items.Count; $i++) { $l.SetItemChecked($i, $sender.Checked) }
    $State.Busy = $false
}
# Keep the tick of every script, so a search can hide it without losing it
$KeepTick = {
    param($sender, $e)
    if ($State.Filling) { return }
    $item = $Panels[$sender.Tag.Title].Items[$e.Index]
    if ($e.NewValue -eq 'Checked') { $TickState[$item.Key] = $true } else { $TickState.Remove($item.Key) }
}
$UpdateTitle = {
    param($sender, $e)
    if ($State.Busy -or $State.Filling) { return }          # Show-Search sets the title itself
    $tickedAfter = $sender.CheckedItems.Count
    if ($e.NewValue -eq 'Checked') { $tickedAfter++ } else { $tickedAfter-- }
    $Panels[$sender.Tag.Title].Header.Checked = ($tickedAfter -eq $sender.Items.Count)
}

function Add-Panel([string]$title, $items, [int]$left, [int]$top, [int]$height, [string]$column) {
    $frame = [System.Windows.Forms.GroupBox]::new()
    $frame.Text = ''
    $frame.Location = [System.Drawing.Point]::new($left, $top)
    $frame.Size = [System.Drawing.Size]::new($ColumnWidth, $height)

    $header = [System.Windows.Forms.CheckBox]::new()
    $header.Text = $title
    $header.AutoSize = $true
    $header.Font = [System.Drawing.Font]::new('Segoe UI', 9.5, [System.Drawing.FontStyle]::Bold)
    $header.BackColor = [System.Drawing.SystemColors]::Control
    $header.Location = [System.Drawing.Point]::new(8, 0)

    $list = $null
    if ($script:TickListType) { try { $list = New-Object $script:TickListType } catch { $list = $null } }
    if (-not $list) { $list = New-Object System.Windows.Forms.CheckedListBox }
    $list.CheckOnClick = $true
    $list.IntegralHeight = $false
    $list.Location = [System.Drawing.Point]::new(8, 28)
    $list.Size = [System.Drawing.Size]::new(($ColumnWidth - 16), ($height - 74))
    foreach ($item in $items) { [void]$list.Items.Add($item.Name, [bool]$TickState[$item.Key]) }
    $list.Tag = @{ Title = $title; Column = $column }

    $all = [System.Windows.Forms.Button]::new()
    $all.Text = 'All'
    $all.Location = [System.Drawing.Point]::new(8, ($height - 40))
    $all.Size = [System.Drawing.Size]::new(70, 28)
    $all.Tag = $title
    $all.Add_Click($TickAll)

    $none = [System.Windows.Forms.Button]::new()
    $none.Text = 'None'
    $none.Location = [System.Drawing.Point]::new(84, ($height - 40))
    $none.Size = [System.Drawing.Size]::new(70, 28)
    $none.Tag = $title
    $none.Add_Click($UntickAll)

    $frame.Controls.AddRange(@($header, $list, $all, $none))
    $header.BringToFront()
    $form.Controls.Add($frame)
    $script:Panels[$title] = @{ List = $list; Items = $items; All = $items; Header = $header }
    $script:PanelOrder += $title
    Enable-Moving $list

    $list.Add_ItemCheck($KeepTick)
    # the title box is ticked when every script in the box is
    $header.Checked = ($list.Items.Count -gt 0 -and $list.CheckedItems.Count -eq $list.Items.Count)
    $header.Tag = $title
    $header.Add_Click($TickByTitle)
    $list.Add_ItemCheck($UpdateTitle)
}

# Lay out the columns: the five fixed ones across the top; each of yours under one of them
$x = 12
$top = 10 + $TopBarHeight
$gap = 8
$byColumn = @{}                                    # each script goes in the one column it shows in
foreach ($item in ($Items | Sort-Object Name)) {
    $shownIn = Get-ShownColumn $item
    if (-not $byColumn.ContainsKey($shownIn)) { $byColumn[$shownIn] = New-Object System.Collections.Generic.List[object] }
    $byColumn[$shownIn].Add($item)
}
for ($i = 0; $i -lt $FixedColumns.Count; $i++) {
    $column = $FixedColumns[$i]
    $inColumn = @($byColumn[$column] | Where-Object { $_ })
    if ($i -lt $MyColumns.Count) {
        $mine = $MyColumns[$i]
        $inMine = @($byColumn[$mine] | Where-Object { $_ })
        $upper = [int](($BoxHeight - $gap) * 0.55)
        Add-Panel $column $inColumn $x $top $upper $column
        Add-Panel $mine $inMine $x ($top + $upper + $gap) ($BoxHeight - $upper - $gap) $mine
    } else {
        Add-Panel $column $inColumn $x $top $BoxHeight $column
    }
    $x += $ColumnWidth + 8
}

MPL-Lap 'columns'

if ($Items.Count -eq 0) {
    $empty = [System.Windows.Forms.Label]::new()
    $empty.Text = "Your script library is empty.`n`nClick  Install script...  (top right) to add a script you downloaded, or one you already installed with Moho's own Scripts > Install Script."
    if ($AllItems.Count -gt 0) { $empty.Text = "All your scripts are hidden.`n`nClick  Hide  (top right) to show them again." }
    $empty.Font = [System.Drawing.Font]::new('Segoe UI', 11)
    $empty.TextAlign = 'MiddleCenter'
    $empty.BackColor = [System.Drawing.SystemColors]::Control
    $empty.Location = [System.Drawing.Point]::new(40, ($top + 180))
    $empty.Size = [System.Drawing.Size]::new(($form.ClientSize.Width - 80), 120)
    $form.Controls.Add($empty)
    $empty.BringToFront()
}


# ---------- ticks ----------

# Every ticked script, including any a search is hiding
function Get-TickedItems {
    return @($Items | Where-Object { $TickState[$_.Key] })
}

function Get-TickedKeys {
    $keys = @(Get-TickedItems | ForEach-Object { $_.Key })
    return ,$keys
}

# A saved configuration sets every script's tick, shown or hidden
function Set-TickedKeys($keys) {
    $wanted = MPL-Flatten $keys
    $TickState.Clear()
    foreach ($item in $Items) { if ($wanted -contains $item.Key) { $TickState[$item.Key] = $true } }
    Show-Search
}


# ---------- search: show only the scripts that match (hiding never unticks) ----------

function Show-Search {
    $search = MPL-ParseSearch $searchBox.Text
    $searching = ($search.Want.Count + $search.Not.Count) -gt 0
    if ($searching) { Build-SearchIndex }
    $State.Filling = $true
    $shown = 0; $hiddenTicked = 0
    foreach ($title in $PanelOrder) {
        $panel = $Panels[$title]
        $list = $panel.List
        $visible = @()
        foreach ($item in $panel.All) {
            $text = ''
            if ($searching) { $text = $script:SearchIndex[$item.Key] }
            if (-not $text) { $text = ([string]$item.Name).ToLower() }
            if (-not $searching -or (MPL-SearchMatch $text $search)) {
                # "Show ticked only" filters when it's switched on (or the lists refill), as in Sort toolbar:
                # unticking a script afterwards leaves it on screen, so nothing jumps away mid-click
                if (-not $State.TickedOnly -or $TickState[$item.Key]) { $visible += $item }
            }
            elseif ($TickState[$item.Key]) { $hiddenTicked++ }
        }
        $list.BeginUpdate()
        $list.Items.Clear()
        foreach ($item in $visible) { [void]$list.Items.Add($item.Name, [bool]$TickState[$item.Key]) }
        $list.EndUpdate()
        $panel.Items = $visible
        $panel.Header.Checked = ($list.Items.Count -gt 0 -and $list.CheckedItems.Count -eq $list.Items.Count)
        $shown += $visible.Count
    }
    $State.Filling = $false

    if ($searching) {
        $line = "Search: $shown of $($Items.Count) shown"
        if ($shown -eq 0) { $line = "Search: no scripts match" }
        if ($hiddenTicked -gt 0) {
            $line += "  ·  $hiddenTicked ticked script" + $(if ($hiddenTicked -gt 1) { 's' } else { '' }) + " hidden (still installed at launch)"
            $libraryLabel.ForeColor = [System.Drawing.Color]::DarkRed
        } else {
            $libraryLabel.ForeColor = [System.Drawing.SystemColors]::ControlText
        }
        $libraryLabel.Text = $line
    } else {
        $libraryLabel.Text = ''                       # no library path (Doug, 4 Dec): the line is only for search counts
        $libraryLabel.ForeColor = [System.Drawing.SystemColors]::GrayText
    }
    $clearSearch.Enabled = ($searchBox.Text -ne '')
    $global:MPLSearch = $searchBox.Text
}


# ---------- top bar: configurations, Settings..., Sort toolbar..., Install script... ----------

function New-Button([string]$text, [int]$width, [int]$left, [int]$top, [int]$height = 30) {
    $b = [System.Windows.Forms.Button]::new()
    $b.Text = $text
    $b.Size = [System.Drawing.Size]::new($width, $height)
    $b.Location = [System.Drawing.Point]::new($left, $top)
    return $b
}

# The top bar is three framed groups, drawn like the column boxes below:
# saved sets | finding and arranging | the two tools that open their own windows.
function New-TopGroup([int]$left, [int]$width) {
    $g = [System.Windows.Forms.GroupBox]::new()
    $g.Text = ''
    $g.Location = [System.Drawing.Point]::new($left, 2)
    $g.Size = [System.Drawing.Size]::new($width, 54)
    $form.Controls.Add($g)
    return $g
}
# A softly tinted button, so each of the two tool windows has its own colour
function Set-Tint($button, [int[]]$rgb) {
    $button.UseVisualStyleBackColor = $false
    $button.FlatStyle = 'Flat'
    $button.BackColor = [System.Drawing.Color]::FromArgb($rgb[0], $rgb[1], $rgb[2])
    $button.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb([int]($rgb[0] * 0.62), [int]($rgb[1] * 0.62), [int]($rgb[2] * 0.62))
    $button.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb([int]($rgb[0] * 0.93), [int]($rgb[1] * 0.93), [int]($rgb[2] * 0.93))
}
$W = $form.ClientSize.Width
$groupConfig = New-TopGroup 8 434
$groupFind   = New-TopGroup 448 422
$groupTools  = New-TopGroup 876 ($W - 884)

$configLabel = [System.Windows.Forms.Label]::new()
$configLabel.Text = 'Configuration:'
$configLabel.AutoSize = $true
$configLabel.Location = [System.Drawing.Point]::new(8, 22)

$configList = [System.Windows.Forms.ComboBox]::new()
$configList.DropDownStyle = 'DropDownList'
$configList.Location = [System.Drawing.Point]::new(101, 18)
$configList.Size = [System.Drawing.Size]::new(160, 28)

$saveConfig   = New-Button 'Save as...' 90 267 16
$deleteConfig = New-Button 'Delete'     64 362 16
$groupConfig.Controls.AddRange(@($configLabel, $configList, $saveConfig, $deleteConfig))

# Search box (Ctrl+F). Enter and Esc stay in the box: Enter must not launch Moho, Esc clears it.
$searchLabel = [System.Windows.Forms.Label]::new()
$searchLabel.Text = 'Search:'
$searchLabel.AutoSize = $true
$searchLabel.Location = [System.Drawing.Point]::new(8, 22)
$searchBox = [System.Windows.Forms.TextBox]::new()
$searchBox.Location = [System.Drawing.Point]::new(62, 18)
$searchBox.Size = [System.Drawing.Size]::new(130, 28)
$clearSearch = New-Button ([string][char]0x00D7) 26 194 17 26
$clearSearch.Enabled = $false
$groupFind.Controls.AddRange(@($searchLabel, $searchBox, $clearSearch))
$tips = [System.Windows.Forms.ToolTip]::new()
$tips.SetToolTip($searchBox, "Show only the scripts that match`n•  Looks in names, columns, file names, toolbar groups and Moho's descriptions`n•  Hidden scripts keep their ticks")

$searchTimer = [System.Windows.Forms.Timer]::new()
$searchTimer.Interval = 150                       # wait for a pause in typing
$searchTimer.Add_Tick({ $searchTimer.Stop(); Show-Search })
$searchBox.Add_TextChanged({ $searchTimer.Stop(); $searchTimer.Start() })
$searchBox.Add_PreviewKeyDown({
    param($sender, $e)
    if ($e.KeyCode -eq 'Return' -or ($e.KeyCode -eq 'Escape' -and $searchBox.Text -ne '')) { $e.IsInputKey = $true }
})
$searchBox.Add_KeyDown({
    param($sender, $e)
    if ($e.KeyCode -eq 'Escape' -and $searchBox.Text -ne '') {
        $searchBox.Text = ''; $searchTimer.Stop(); Show-Search; $e.SuppressKeyPress = $true
    } elseif ($e.KeyCode -eq 'Return') {
        $searchTimer.Stop(); Show-Search; $e.SuppressKeyPress = $true
    }
})
$clearSearch.Add_Click({ $searchBox.Text = ''; $searchTimer.Stop(); Show-Search; [void]$searchBox.Focus() })
$form.KeyPreview = $true
$form.Add_KeyDown({
    param($sender, $e)
    if ($e.Control -and $e.KeyCode -eq 'F') { [void]$searchBox.Focus(); $searchBox.SelectAll(); $e.SuppressKeyPress = $true }
})

$columnsButton  = New-Button 'Columns...'         92 226 16
$settingsButton = New-Button 'Settings...'        92 322 16
$groupFind.Controls.AddRange(@($columnsButton, $settingsButton))
$sortButton     = New-Button 'Sort toolbar...'    98 8 15 32
$hideButton     = New-Button 'Hide'               86 111 15 32
$installButton  = New-Button 'Install script...' 108 ($groupTools.Width - 116) 15 32
Set-Tint $sortButton    @(214, 240, 214)   # green, like the ticked rows in Sort toolbar
Set-Tint $hideButton    @(250, 214, 214)   # red, like the hidden rows in Hide/Show
Set-Tint $installButton @(212, 226, 250)   # blue
$groupTools.Controls.AddRange(@($sortButton, $hideButton, $installButton))

# Tooltips say what a control does (Doug, 28 Nov). Settings > Show tooltips switches them off.
$tips.SetToolTip($configLabel,    'Select a custom set of scripts')
$tips.SetToolTip($configList,     'Select a custom set of scripts')
$tips.SetToolTip($saveConfig,     'Save the currently ticked scripts as a set')
$tips.SetToolTip($deleteConfig,   'Delete the chosen set (your scripts stay)')
$tips.SetToolTip($columnsButton,  "Add, rename or remove your own columns`n•  Up to five, in a second row`n•  A removed column's scripts go to Unsorted")
$tips.SetToolTip($settingsButton, 'Set file locations')
$tips.SetToolTip($sortButton,     "Arrange scripts on Moho's toolbar`n•  Assign scripts to toolbar groups`n•  Create your own toolbar groups`n•  Reorder scripts")
$tips.SetToolTip($installButton,  'Install a downloaded script from a .zip file')
$hiddenNote = ''
if ($Hidden.Count -gt 0) { $hiddenNote = "`n•  Hidden now: $(@($AllItems | Where-Object { $Hidden -contains $_.Key }).Count)" }
$tips.SetToolTip($hideButton,     "Hide scripts you don't use from this window, or delete them`n•  Hidden scripts stay in your library`n•  Hidden scripts aren't installed in Moho$hiddenNote")
$tips.Active = ($S.ShowTooltips -ne $false)

$script:LoadingConfigs = $false
function Refresh-ConfigList([string]$select) {
    $script:LoadingConfigs = $true
    $configList.Items.Clear()
    foreach ($name in ($script:Configs.Keys | Sort-Object)) { [void]$configList.Items.Add($name) }
    $configList.SelectedIndex = $configList.Items.IndexOf($select)
    $deleteConfig.Enabled = ($configList.SelectedIndex -ge 0)
    $script:LoadingConfigs = $false
}

# These three close the window, run their tool in this same PowerShell, then reopen the launcher
function Close-For([string]$what) {
    Save-Choices (Get-TickedKeys)
    $form.Tag = $what
    $form.DialogResult = 'Retry'
    $form.Close()
}
$installButton.Add_Click({  Close-For 'install' })
$sortButton.Add_Click({     Close-For 'sort' })
$settingsButton.Add_Click({ Close-For 'settings' })
$columnsButton.Add_Click({  Close-For 'columns' })
$hideButton.Add_Click({     Close-For 'hide' })

$configList.Add_SelectedIndexChanged({
    $deleteConfig.Enabled = ($configList.SelectedIndex -ge 0)
    if ($script:LoadingConfigs -or $configList.SelectedIndex -lt 0) { return }
    $name = [string]$configList.SelectedItem
    Set-TickedKeys $script:Configs[$name]
    $script:LastConfig = $name
})

$saveConfig.Add_Click({
    $suggested = ''
    if ($configList.SelectedIndex -ge 0) { $suggested = [string]$configList.SelectedItem }
    $name = [Microsoft.VisualBasic.Interaction]::InputBox('Name for this set of scripts:', 'Save configuration', $suggested)
    if ($null -eq $name) { return }
    $name = $name.Trim()
    if ($name -eq '') { return }
    if ($script:Configs.Contains($name)) {
        $answer = MPL-Box "Replace the saved configuration '$name' with the scripts ticked now?" 'Question' 'YesNo'
        if ($answer -ne 'Yes') { return }
    }
    $script:Configs[$name] = MPL-Flatten (Get-TickedKeys)
    $script:LastConfig = $name
    Refresh-ConfigList $name
    Save-Choices (Get-TickedKeys)
})

$deleteConfig.Add_Click({
    if ($configList.SelectedIndex -lt 0) { return }
    $name = [string]$configList.SelectedItem
    $answer = MPL-Box "Delete the configuration '$name'? (Your scripts are not touched.)" 'Question' 'YesNo'
    if ($answer -ne 'Yes') { return }
    $script:Configs.Remove($name)
    if ($script:LastConfig -eq $name) { $script:LastConfig = '' }
    Refresh-ConfigList ''
    Save-Choices (Get-TickedKeys)
})


# ---------- bottom row: library path, Everything, None, Launch Moho, Cancel ----------

$y = $BoxHeight + 25 + $TopBarHeight
$libraryLabel = [System.Windows.Forms.Label]::new()
$libraryLabel.Text = ''
$libraryLabel.AutoEllipsis = $true
$libraryLabel.ForeColor = [System.Drawing.SystemColors]::GrayText
$libraryLabel.Location = [System.Drawing.Point]::new(58, ($y + 8))
$libraryLabel.Size = [System.Drawing.Size]::new(($W - 738), 22)     # empty unless a search is on (then its count)

# Trash can: drag a script onto it to delete it from the library (asks first: Burn It! / Cancel)
$trash = [System.Windows.Forms.Label]::new()
$trash.Text = ''
$trash.BorderStyle = 'FixedSingle'
$trash.AllowDrop = $true
$trash.Location = New-Object System.Drawing.Point(14, $y)               # far left of the bottom row
$trash.Size = [System.Drawing.Size]::new(36, 32)
$trash.ForeColor = [System.Drawing.SystemColors]::GrayText
$TrashIdle = [System.Drawing.SystemColors]::Control
$TrashHot  = [System.Drawing.Color]::FromArgb(250, 190, 190)
$trash.BackColor = $TrashIdle
try {                                                     # a drawn bin, so no picture file is needed
    $bin = New-Object System.Drawing.Bitmap 20, 22
    $g = [System.Drawing.Graphics]::FromImage($bin)
    $g.SmoothingMode = 'AntiAlias'
    $pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(150, 30, 30)), 1.6
    $g.DrawRectangle($pen, 8, 1, 4, 3)                    # handle
    $g.DrawLine($pen, 2, 5, 18, 5)                        # lid
    $g.DrawPolygon($pen, [System.Drawing.Point[]]@((New-Object System.Drawing.Point 4, 7), (New-Object System.Drawing.Point 16, 7), (New-Object System.Drawing.Point 15, 20), (New-Object System.Drawing.Point 5, 20)))
    foreach ($rx in 8, 10, 12) { $g.DrawLine($pen, $rx, 10, $rx, 17) }
    $g.Dispose(); $pen.Dispose()
    $trash.Image = $bin
    $trash.ImageAlign = 'MiddleCenter'
} catch { $trash.Text = 'Bin' }

$tips.SetToolTip($trash, "Delete a script for good`n•  Drag it here from its column`n•  Asks first")

$PendingDelete = @{ Item = $null }
$deleteTimer = [System.Windows.Forms.Timer]::new()     # ask after the drag has finished, not during it
$deleteTimer.Interval = 60
$deleteTimer.Add_Tick({
    $deleteTimer.Stop()
    $item = $PendingDelete.Item
    $PendingDelete.Item = $null
    if ($item) { Request-Delete $item }
})
$trash.Add_DragOver({
    param($sender, $e)
    if ($Drag.Item) { $e.Effect = 'Move'; $trash.BackColor = $TrashHot } else { $e.Effect = 'None' }
})
$trash.Add_DragLeave({ $trash.BackColor = $TrashIdle })
$trash.Add_DragDrop({
    param($sender, $e)
    $trash.BackColor = $TrashIdle
    $PendingDelete.Item = $Drag.Item
    $Drag.Item = $null
    $deleteTimer.Start()
})
$trash.Add_Click({
    [void](MPL-Box "To delete a script, drag it from its column onto the trash can.`n`nOr right-click it and choose Delete." 'Information')
})

# Delete a script from the library for good, after Burn It!
function Request-Delete($item) {
    if (-not $item) { return }
    if (-not (MPL-ConfirmDelete $item $form)) { return }
    try {
        MPL-DeleteFromLibrary $S $item
    } catch {
        [void](MPL-Box ("Couldn't delete it: " + $_.Exception.Message + "`n`nIf Dropbox is syncing, wait a moment and try again.") 'Error')
        return
    }
    $TickState.Remove($item.Key)
    [void](MPL-Box "Deleted '$($item.Name)' from your library.`n`nIts files come out of Moho at the next Launch Moho." 'Information')
    Close-For 'refresh'                                   # redraw the columns without it
}

$tickedOnly = [System.Windows.Forms.CheckBox]::new()
$tickedOnly.Text = 'Show ticked only'
$tickedOnly.AutoSize = $true
$tickedOnly.Location = [System.Drawing.Point]::new(($W - 664), ($y + 7))
$tickedOnly.Add_CheckedChanged({ $State.TickedOnly = $tickedOnly.Checked; Show-Search })

$everything = New-Button 'Everything'  100 ($W - 530) $y 32
$nothing    = New-Button 'None'        100 ($W - 424) $y 32
$launch     = New-Button 'Launch Moho' 140 ($W - 296) $y 32
$cancel     = New-Button 'Cancel'      130 ($W - 146) $y 32
$launch.Font = [System.Drawing.Font]::new('Segoe UI', 9.5, [System.Drawing.FontStyle]::Bold)
$launch.DialogResult = 'OK'
Set-Tint $launch @(250, 204, 214)   # reddish pink: the one that starts Moho
$cancel.DialogResult = 'Cancel'

function Set-AllTicks([bool]$ticked) {
    foreach ($title in $Panels.Keys) {
        $list = $Panels[$title].List
        for ($i = 0; $i -lt $list.Items.Count; $i++) { $list.SetItemChecked($i, $ticked) }
    }
}
$everything.Add_Click({ Set-AllTicks $true })
$nothing.Add_Click({ Set-AllTicks $false })

$form.Controls.AddRange(@($libraryLabel, $trash, $tickedOnly, $everything, $nothing, $launch, $cancel))
$tips.SetToolTip($clearSearch, 'Clear the search')
$tips.SetToolTip($tickedOnly,  'Hide the unticked scripts')
$tips.SetToolTip($everything,  'Tick every script shown')
$tips.SetToolTip($nothing,     'Untick every script shown')
$tips.SetToolTip($launch,      'Start Moho with the ticked scripts')
$tips.SetToolTip($cancel,      "Close without starting Moho; changed ticks aren't saved")
$form.AcceptButton = $launch
$form.CancelButton = $cancel
Refresh-ConfigList $script:LastConfig
if ($global:MPLSearch) { $searchBox.Text = $global:MPLSearch; $searchTimer.Stop(); Show-Search }   # kept when the launcher reopens


# ==========================================================================
#  Show it, then do what was chosen
# ==========================================================================

# "Save and Launch Moho" in Sort toolbar: go straight to launching with the saved ticks
if ($global:MPLLaunchNow) {
    $global:MPLLaunchNow = $false
    $result = 'OK'
} else {
    MPL-Lap 'rest of the window'
    $afterTimer = [System.Windows.Forms.Timer]::new()
    $afterTimer.Interval = 200
    $afterTimer.Add_Tick({
        $afterTimer.Stop()
        try {
            $script:FoundInMoho = @(MPL-FindMohoInstalled $S)
            MPL-Log ("Timing: looking for scripts installed through Moho {0:0.0} s (after the window opened)" -f $script:MPLClock.Elapsed.TotalSeconds)
            if ($script:FoundInMoho.Count -gt 0) {
                Save-Choices (Get-TickedKeys)
                $form.Tag = 'found'
                $form.DialogResult = 'Retry'
                $form.Close()
            }
        } catch {
            [void](MPL-Box ("Couldn't check for scripts installed through Moho: " + $_.Exception.Message) 'Warning')
        }
    })
    $form.Add_Shown({
        MPL-Lap 'showing it'
        $steps = MPL-Laps
        $what = 'window reopened'
        if (-not $global:MPLOpenTimed) {
            $global:MPLOpenTimed = $true
            $what = 'window open'
            try {
                $total = ((Get-Date) - (Get-Process -Id $PID).StartTime).TotalSeconds
                $what = "window open after {0:0.0} s: PowerShell starting {1:0.0}" -f $total, ($total - $ScriptClock.Elapsed.TotalSeconds)
            } catch {}
        }
        MPL-Log "Timing: $what, $steps"
        MPL-SaveLog
        $script:MPLClock.Restart()
        $afterTimer.Start()
    })
    $result = $form.ShowDialog()
    $afterTimer.Dispose()
}

if ($result -eq 'Retry') {
    $what = [string]$form.Tag
    $form.Dispose()
    if ($what -ne 'refresh' -and $what -ne 'found') { $global:MPLSearch = '' }   # a moved script keeps the search; anything else starts clear
    try {
        switch ($what) {
            'install'  { & (Join-Path $PSScriptRoot 'MPL-InstallScript.ps1') }
            'sort'     { & (Join-Path $PSScriptRoot 'MPL-SortToolbar.ps1') }
            'hide'     { & (Join-Path $PSScriptRoot 'MPL-HideShow.ps1') }
            'settings' { [void](Show-SettingsDialog) }
            'columns'  { Show-ColumnsDialog }
            'found'    { Add-FromMoho $script:FoundInMoho }
            'refresh'  { }
        }
    } catch {
        [void](MPL-Box ("That didn't finish: " + $_.Exception.Message) 'Error')
    }
    Reopen-Launcher
}
if ($result -ne 'OK') { exit 0 }

# ---------- Launch Moho ----------

$LaunchClock = [Diagnostics.Stopwatch]::StartNew()
[void](MPL-Laps)                                  # start the steps afresh
$script:MPLPackageLists = @{}                     # see MPL-PackageFiles
$script:LastConfig = ''
if ($configList.SelectedIndex -ge 0) { $script:LastConfig = [string]$configList.SelectedItem }
$chosen = @(Get-TickedItems)                      # hidden by a search or not
Save-Choices @($chosen | ForEach-Object { $_.Key })
$form.Dispose()
MPL-Lap 'saving ticks'

# Moho must be closed while its scripts change. Back to the launcher if it isn't.
if (Get-Process -Name 'Moho' -ErrorAction SilentlyContinue) {
    [void](MPL-Box 'Moho is already running. Close it, then click Launch Moho again.' 'Warning')
    Reopen-Launcher
}

if (-not (MPL-Exists $S.MohoPath)) {
    $S.MohoPath = MPL-FindMoho
    if (-not $S.MohoPath) {
        [void](MPL-Box 'Moho.exe was not found. Set it in Settings... - nothing was changed.' 'Error')
        Reopen-Launcher
    }
    MPL-SaveSettings $S
}

# Before changing anything: is Moho reading the folder the launcher fills?
$mohoReads = MPL-MohoContentFolder
if (-not (MPL-SameFolder $mohoReads $S.ContentFolder)) {
    $answer = MPL-Box ("Moho is set to read scripts from:`n$mohoReads`n`nbut the launcher puts them in:`n$($S.ContentFolder)`n`n" +
                       "Moho won't see them. Launch anyway?`n`n(No goes back to the launcher: fix it with Settings..., or in Moho's Preferences.)") 'Warning' 'YesNo'
    if ($answer -ne 'Yes') { Reopen-Launcher }
}

MPL-Lap "checking Moho"
try {
    MPL-Log "Launch: $($chosen.Count) scripts ticked. Moho: $($S.MohoPath)"
    # #14: not ticked, but Moho would load them anyway. Ask before changing anything.
    $strays = @(MPL-FindUnticked $S $AllItems $chosen)
    MPL-Lap 'strays'
    if ($strays.Count -gt 0) {
        $LaunchClock.Stop()                       # not counting the time you take to answer
        $picked = Show-UntickedDialog $strays
        if ($picked.Keep.Count -gt 0) { MPL-KeepUnticked $S $picked.Keep }
        if ($picked.Move.Count -gt 0) { [void](MPL-MoveOut $S @($picked.Move | ForEach-Object { $_.Scripts })) }
        if ($picked.Adopt.Count -gt 0) {
            MPL-AdoptUnticked $S $picked.Adopt
            $adopted = @($picked.Adopt | ForEach-Object { $_.Key })
            $chosen += @($picked.Adopt | ForEach-Object { $_.Item })
            $S.Hidden = [string[]]@((MPL-Flatten $S.Hidden) | Where-Object { $adopted -notcontains $_ })   # ticked, so shown
            Save-Choices @($chosen | ForEach-Object { $_.Key })
        }
    }
    $LaunchClock.Start()
    $script:MPLClock.Restart()
    [void](MPL-Apply $S $chosen)
    MPL-Lap 'finishing'
    if ($script:MPLConflicts.Count -gt 0) {
        # #10: the library has different versions of scripts already in Moho. Ask once.
        $names = @($script:MPLConflicts | ForEach-Object { "  " + (Split-Path -Leaf $_.Rel) + "   (" + $_.Package + ")" } | Select-Object -First 12)
        if ($script:MPLConflicts.Count -gt 12) { $names += "  ...and $($script:MPLConflicts.Count - 12) more" }
        $answer = MPL-Box ("Your library has a different version of:`n`n" + ($names -join "`n") +
                           "`n`nThe copy in Moho's scripts folder wasn't installed by the launcher.`n`n" +
                           "Yes: use the library's version (the copy in Moho is backed up first).`n" +
                           "No: keep the copy in Moho (you won't be asked again about this version).") 'Question' 'YesNo'
        if ($answer -eq 'Yes') { [void](MPL-Replace $S $script:MPLConflicts.ToArray()) }
        else { MPL-KeepMine $S $script:MPLConflicts.ToArray() }
        $script:MPLConflicts.Clear()
    }
    $script:MPLClock.Restart()
    MPL-Log (MPL-ToolbarApply $S)
    MPL-Lap 'toolbar'
    $starters = @(MPL-StartersFor $S $chosen)
    MPL-Log ("Timing: launch {0:0.0} s: {1}" -f $LaunchClock.Elapsed.TotalSeconds, (MPL-Laps))
} catch {
    MPL-Log ("ERROR: " + $_.Exception.Message)
    MPL-SaveLog
    [void](MPL-Box ("Setting up the scripts failed: " + $_.Exception.Message + "`n`nNothing of yours was removed. Details: $($MPL.Log)") 'Error')
    exit 1
}
MPL-SaveLog

if ($script:MPLNotes.Count -gt 0 -and $script:MPLWarnings.Count -eq 0) {
    [void](MPL-Box (($script:MPLNotes | Select-Object -First 10) -join "`n") 'Information')
}
if ($script:MPLWarnings.Count -gt 0) {
    $message = (@($script:MPLNotes) + @($script:MPLWarnings) | Select-Object -First 10) -join "`n`n"
    if ($script:MPLWarnings.Count -gt 10) { $message += "`n`n(and $($script:MPLWarnings.Count - 10) more in the log)" }
    $answer = MPL-Box ($message + "`n`nStart Moho anyway?") 'Warning' 'YesNo'
    if ($answer -ne 'Yes') { exit 0 }
}
# Programs that ticked scripts want started with Moho. Nothing waits for them, and a problem with
# one must never stop Moho from starting.
foreach ($starter in $starters) {
    try {
        $run = New-Object System.Diagnostics.ProcessStartInfo (Join-Path $env:SystemRoot 'System32\wscript.exe'), ('//nologo //B "' + $starter.Path + '"')
        $run.UseShellExecute = $false
        [System.Diagnostics.Process]::Start($run).Dispose()
        MPL-Log "Started in the background: the helper for '$($starter.Name)'."
    } catch {
        MPL-Log "Couldn't start the helper for '$($starter.Name)': $($_.Exception.Message)"
    }
}
Start-Process -FilePath $S.MohoPath
MPL-SaveLog
