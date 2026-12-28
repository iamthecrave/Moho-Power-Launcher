# ==========================================================================
#  Moho Power Launcher - shared code
#  Paths, settings, the script library, the install record, and the
#  Tools-panel list. Every other file loads this one.
#
#  Copyright (C) 2026 Cheesoid: Doug Craven and Claude (an AI model by Anthropic)
#  PolyForm Noncommercial License 1.0.0 - see LICENSE
#
#  THE ONE RULE
#  The launcher only ever removes files it put in your scripts folder itself.
#  Each file it copies is recorded (path + fingerprint) in installed.json.
#  Anything else in your scripts folder - scripts you installed with Moho,
#  your own scripts - is never touched. If you edit a file the launcher
#  installed, it becomes yours and the launcher stops managing it.
# ==========================================================================

# ---------- names and places ----------
$MPL = @{}
$MPL.Name      = 'Moho Power Launcher'
$MPL.Version   = '1.3.1d'
$MPL.MutexName = 'Local\MohoPowerLauncher.Running'   # held while a launcher window is open

$MPL.AppDir   = $PSScriptRoot

# On this computer only: where Moho and the folders are, and the log
$MPL.DataDir  = Join-Path $env:LOCALAPPDATA 'Moho Power Launcher'
$MPL.Settings = Join-Path $MPL.DataDir 'settings.json'
$MPL.Log      = Join-Path $MPL.DataDir 'log.txt'
$MPL.HashCache = Join-Path $MPL.DataDir 'hash-cache.txt'      # see MPL-Hash
$MPL.Journal   = Join-Path $MPL.DataDir 'installing.txt'      # see MPL-JournalAdd

# Shared by every computer that uses the same Custom Content Folder (Dropbox, OneDrive...):
# the install record, what's ticked, saved sets and toolbar groups. They live in a
# "Moho Power Launcher" folder inside the Custom Content Folder - see MPL-UseShared.
$MPL.SharedName = 'Moho Power Launcher'
$MPL.Shared  = ''
$MPL.Choices = ''
$MPL.Record  = Join-Path $MPL.DataDir 'installed.json'     # until the content folder is known
$MPL.Toolbar = Join-Path $MPL.DataDir 'toolbar.json'

# Settings that belong to one computer; everything else is shared
$MPL.LocalKeys = @('MohoPath', 'ContentFolder', 'MasterFolder', 'LastContentFolder')

$MPL.Suffix = '_for-moho-install-script-command'   # Moho's own name ending for script packages
$MPL.Label  = 'launcher.txt'                        # one line in a package folder: "Column | Name"

# Folder names that mark the top of a Moho scripts layout inside a package
$MPL.ScriptDirs = @('tool', 'menu', 'utility', 'ScriptResources', 'layer', 'button', 'modules')

# Marker lines around everything the launcher adds to _tool_list.txt
$MPL.TBBegin = '/* Moho Power Launcher: begin */'
$MPL.TBEnd   = '/* Moho Power Launcher: end */'

$MPL.IconSuffixes = @('.png', '@2x.png', '_large.png', '_cursor.png')   # a script's icon files

# The launcher's columns: five that are always there, plus up to five of your own (MyColumns)
$MPL.FixedColumns = @('Draw', 'Rig', 'Animate', 'All Purpose', 'Unsorted')
$MPL.MaxMyColumns = 5


# ==========================================================================
#  Small helpers
# ==========================================================================

$script:MPLLog      = New-Object System.Collections.Generic.List[string]
$script:MPLWarnings = New-Object System.Collections.Generic.List[string]
$script:MPLNotes    = New-Object System.Collections.Generic.List[string]   # good news to show once, e.g. an edit saved

function MPL-Log([string]$message) {
    $script:MPLLog.Add(("{0:yyyy-MM-dd HH:mm:ss}  {1}" -f (Get-Date), $message))
}

# How long each step took, for the log:  MPL-Lap 'library'  after each step, then MPL-Laps at the end
$script:MPLLaps  = New-Object System.Collections.Generic.List[string]
$script:MPLClock = [Diagnostics.Stopwatch]::StartNew()
function MPL-Lap([string]$name) {
    $script:MPLLaps.Add(("{0} {1:0.0}" -f $name, $script:MPLClock.Elapsed.TotalSeconds))
    $script:MPLClock.Restart()
}
function MPL-Laps {
    $text = $script:MPLLaps -join ', '
    $script:MPLLaps.Clear(); $script:MPLClock.Restart()
    return $text
}

# A note is logged and shown once before Moho starts (nothing to decide)
function MPL-Note([string]$message) {
    $script:MPLNotes.Add($message)
    MPL-Log $message
}

# A warning is logged and also shown to the user before Moho starts
function MPL-Warn([string]$message) {
    $script:MPLWarnings.Add($message)
    MPL-Log ("WARNING: " + $message)
}

# The data folder is made only when something is first saved,
# so cancelling the installer leaves nothing behind.
function MPL-EnsureDataDir {
    if (-not (Test-Path -LiteralPath $MPL.DataDir)) {
        New-Item -ItemType Directory -Path $MPL.DataDir -Force | Out-Null
    }
}

# Adds this session's log lines to log.txt, keeping only the last 400 old lines
function MPL-SaveLog {
    try {
        MPL-EnsureDataDir
        $old = @()
        if (Test-Path -LiteralPath $MPL.Log) {
            $old = @(Get-Content -LiteralPath $MPL.Log -Tail 400 -Encoding UTF8)
        }
        MPL-WriteLines $MPL.Log ($old + $script:MPLLog) $null
        $script:MPLLog.Clear()
    } catch {
        # a log that can't be written must never stop the launcher
    }
}

function MPL-Box([string]$message, [string]$icon = 'Information', [string]$buttons = 'OK') {
    # Owned by a hidden always-on-top window, so the box can't open behind Moho or other windows
    $owner = New-Object System.Windows.Forms.Form
    $owner.TopMost = $true; $owner.ShowInTaskbar = $false
    $owner.StartPosition = 'CenterScreen'; $owner.Size = New-Object System.Drawing.Size(1, 1); $owner.Opacity = 0
    try {
        $owner.Show()
        return [System.Windows.Forms.MessageBox]::Show($owner, $message, $MPL.Name, $buttons, $icon)
    } finally { $owner.Close(); $owner.Dispose() }
}

# True only for a path that is filled in and exists.
# (Test-Path throws on an empty string, so every check goes through here.)
function MPL-Exists([string]$path) {
    if ([string]::IsNullOrWhiteSpace($path)) { return $false }
    try { return (Test-Path -LiteralPath $path) } catch { return $false }
}

# True when two paths are the same folder. If either is unknown, there is nothing to compare,
# so that also counts as the same.
function MPL-SameFolder([string]$a, [string]$b) {
    if ([string]::IsNullOrWhiteSpace($a) -or [string]::IsNullOrWhiteSpace($b)) { return $true }
    try {
        $fullA = [IO.Path]::GetFullPath($a).TrimEnd('\', '/')
        $fullB = [IO.Path]::GetFullPath($b).TrimEnd('\', '/')
        return ($fullA -ieq $fullB)
    } catch {
        return ($a -ieq $b)
    }
}

# Text files the launcher writes are UTF-8 without a BOM
function MPL-WriteText([string]$path, [string]$text) {
    # already says exactly that: leave it, so Dropbox has nothing to sync
    try { if ([IO.File]::Exists($path) -and [IO.File]::ReadAllText($path) -ceq $text) { return } } catch {}
    # a few tries: Dropbox can hold a file for a moment while it syncs
    for ($attempt = 1; ; $attempt++) {
        try {
            [System.IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))
            return
        } catch [System.IO.IOException] {
            if ($attempt -ge 50) { throw }
            Start-Sleep -Milliseconds 100
        }
    }
}

# Read a JSON file the launcher wrote. Read as UTF-8 so names with accents survive.
function MPL-ReadJson([string]$path) {
    return (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json)
}

# Read a text file as lines, remembering its line endings, BOM and final newline,
# so MPL-WriteLines can write it back byte for byte (that's what makes undo exact).
function MPL-ReadLines([string]$path) {
    $bytes = [System.IO.File]::ReadAllBytes($path)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $skip = 0
    if ($hasBom) { $skip = 3 }
    $text = [System.Text.Encoding]::UTF8.GetString($bytes, $skip, $bytes.Length - $skip)

    $newline = "`r`n"
    if (-not $text.Contains("`r`n") -and $text.Contains("`n")) { $newline = "`n" }

    # Lines split on either ending, so a file with mixed endings still reads correctly
    $endsWithNewline = $text.EndsWith("`n")
    $body = $text -replace '\r?\n$', ''

    $lines = @()
    if ($text.Length -gt 0) { $lines = $body -split '\r?\n' }

    return @{ Lines = [string[]]$lines; NL = $newline; Bom = $hasBom; Final = $endsWithNewline }
}

# Write lines in the format MPL-ReadLines found (or Windows style, UTF-8, final newline)
function MPL-WriteLines([string]$path, $lines, $format) {
    if (-not $format) { $format = @{ NL = "`r`n"; Bom = $false; Final = $true } }
    $text = @($lines) -join $format.NL
    if ($format.Final) { $text += $format.NL }
    [System.IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($format.Bom)))
}

# ---------- fingerprints ----------
#  Reading a file in full is slow, so each fingerprint is kept with the file's size and modified
#  time, and the file is read again only when one of those changes. Kept per computer, in
#  hash-cache.txt (path, size, time, fingerprint). Deleting it is safe: files are just read again.

$script:MPLHashes = $null
$script:MPLHashesChanged = $false

function MPL-LoadHashes {
    $script:MPLHashes = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
    $script:MPLHashesChanged = $false
    try {
        if (-not [IO.File]::Exists($MPL.HashCache)) { return }
        foreach ($line in [IO.File]::ReadAllLines($MPL.HashCache)) {
            $cut = $line.IndexOf("`t")
            if ($cut -gt 0 -and $line -match '\t\d+\t\d+\t[0-9A-F]{64}$') { $script:MPLHashes[$line.Substring(0, $cut)] = $line.Substring($cut + 1) }
        }
    } catch { $script:MPLHashes.Clear() }
}

function MPL-SaveHashes {
    if (-not $script:MPLHashesChanged) { return }
    try {
        MPL-EnsureDataDir
        $lines = New-Object System.Collections.Generic.List[string]
        foreach ($k in $script:MPLHashes.Keys) {
            if ([IO.File]::Exists($k)) { $lines.Add($k + "`t" + $script:MPLHashes[$k]) }
        }
        [IO.File]::WriteAllLines($MPL.HashCache, $lines)
        $script:MPLHashesChanged = $false
    } catch {
        # only a shortcut: without it, files are read again next time
    }
}

# Remember a fingerprint that's already known (a file just copied from the library)
function MPL-RememberHash([string]$path, [string]$hash) {
    if ($null -eq $script:MPLHashes) { MPL-LoadHashes }
    $file = New-Object System.IO.FileInfo $path
    # a file changed in the last 2 seconds could change again without its time moving, so it isn't kept
    if (([DateTime]::UtcNow - $file.LastWriteTimeUtc).TotalSeconds -lt 2) { return }
    $script:MPLHashes[$path] = "$($file.Length)`t$($file.LastWriteTimeUtc.Ticks)`t$hash"
    $script:MPLHashesChanged = $true
}

# A file's fingerprint (SHA256). $file: its FileInfo if a folder list just gave one, which saves
# asking Windows about the file again
function MPL-Hash([string]$path, $file = $null) {
    if ($null -eq $script:MPLHashes) { MPL-LoadHashes }
    if ($null -eq $file) { $file = New-Object System.IO.FileInfo $path }
    $kept = MPL-KnownHash $path $file
    if ($kept) { return $kept }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $stream = New-Object System.IO.FileStream($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]'ReadWrite, Delete'))
        try { $hash = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '') } finally { $stream.Dispose() }
    } finally { $sha.Dispose() }
    MPL-RememberHash $path $hash
    return $hash
}

# The fingerprint if it's known without reading the file, or ''
function MPL-KnownHash([string]$path, $file) {
    if ($null -eq $script:MPLHashes) { MPL-LoadHashes }
    $known = ''
    if ($file.Exists -and $script:MPLHashes.TryGetValue($path, [ref]$known)) {
        $parts = $known.Split("`t")
        if ($parts[0] -eq [string]$file.Length -and $parts[1] -eq [string]$file.LastWriteTimeUtc.Ticks -and
            ([DateTime]::UtcNow - $file.LastWriteTimeUtc).TotalSeconds -ge 2) { return $parts[2] }
    }
    return ''
}

# ---------- many files at once ----------
#  Windows, antivirus and Dropbox each take a moment over every file. Several files at a time share
#  that wait, so copying, removing and fingerprinting a big script is much quicker. This small piece
#  of C# does it. It's built once, kept in this computer's data folder (safe to delete) and used
#  again. If it can't be built, the launcher does the same things one file at a time.

$script:MPLManyReady = $null
function MPL-ManyReady {
    if ($null -ne $script:MPLManyReady) { return $script:MPLManyReady }
    $script:MPLManyReady = $false
    $source = @'
using System;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
namespace CheesoidMPL {
    public static class ManyFiles {
        static void Each(int count, Action<int> work) {
            ParallelOptions options = new ParallelOptions();
            options.MaxDegreeOfParallelism = 8;
            Parallel.For(0, count, options, work);
        }
        // fingerprints, "" where a file couldn't be read
        public static string[] Hash(string[] paths) {
            string[] result = new string[paths.Length];
            Each(paths.Length, delegate(int i) {
                try {
                    using (SHA256 sha = SHA256.Create())
                    using (FileStream file = new FileStream(paths[i], FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                        result[i] = BitConverter.ToString(sha.ComputeHash(file)).Replace("-", "");
                } catch (Exception) { result[i] = ""; }
            });
            return result;
        }
        // Copies each file (never over one that's there) and notes it in the journal straight after.
        // Returns "" or what went wrong, for each.
        public static string[] Copy(string[] from, string[] to, string[] notes, string journal) {
            string[] result = new string[from.Length];
            object door = new object();
            using (FileStream file = new FileStream(journal, FileMode.Append, FileAccess.Write, FileShare.Read)) {
                Each(from.Length, delegate(int i) {
                    for (int attempt = 1; ; attempt++) {
                        try {
                            File.Copy(from[i], to[i], false);
                            byte[] note = new UTF8Encoding(false).GetBytes(notes[i] + "\r\n");
                            lock (door) { file.Write(note, 0, note.Length); file.Flush(); }
                            result[i] = "";
                            return;
                        } catch (Exception problem) {
                            result[i] = problem.Message;
                            if (attempt >= 3 || File.Exists(to[i])) return;
                        }
                        Thread.Sleep(150);
                    }
                });
            }
            return result;
        }
        // true for each file that's gone; tries for up to 3 seconds in case something has it open
        public static bool[] Remove(string[] paths) {
            bool[] result = new bool[paths.Length];
            Each(paths.Length, delegate(int i) {
                for (int attempt = 1; attempt <= 6; attempt++) {
                    try {
                        if (File.Exists(paths[i])) {
                            if ((File.GetAttributes(paths[i]) & FileAttributes.ReadOnly) != 0) File.SetAttributes(paths[i], FileAttributes.Normal);
                            File.Delete(paths[i]);
                        }
                        result[i] = true;
                        return;
                    } catch (Exception) { Thread.Sleep(500); }
                }
            });
            return result;
        }
    }
}
'@
    try {
        if (-not ('CheesoidMPL.ManyFiles' -as [type])) {
            $mark = [BitConverter]::ToString([System.Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($source))).Replace('-', '').Substring(0, 12)
            $built = Join-Path $MPL.DataDir "manyfiles-$mark.dll"
            try {
                if (-not [IO.File]::Exists($built)) {
                    MPL-EnsureDataDir
                    $new = Join-Path $MPL.DataDir "manyfiles-$PID.dll"
                    Add-Type -Language CSharp -TypeDefinition $source -OutputAssembly $new -ErrorAction Stop
                    Move-Item -LiteralPath $new -Destination $built -ErrorAction Stop
                }
                Add-Type -Path $built -ErrorAction Stop
            } catch {}
            if (-not ('CheesoidMPL.ManyFiles' -as [type])) { Add-Type -Language CSharp -TypeDefinition $source -ErrorAction Stop }
        }
        $script:MPLManyReady = $true
    } catch { MPL-Log "Working one file at a time: $($_.Exception.Message)" }
    return $script:MPLManyReady
}

# Below this many files it isn't worth it
$MPL.ManyFrom = 6

# Remove files. Returns, for each, whether it's gone.
function MPL-RemoveMany([string[]]$paths) {
    if ($paths.Count -ge $MPL.ManyFrom -and (MPL-ManyReady)) { return [CheesoidMPL.ManyFiles]::Remove($paths) }
    return [bool[]]@($paths | ForEach-Object { MPL-RemoveWithRetry $_ })
}

# Copy files that aren't there yet, noting each one in the journal at once, so a crash can't orphan
# it. Returns '' or the problem, for each.
function MPL-CopyMany([string[]]$from, [string[]]$to, $entries) {
    if ($from.Count -ge $MPL.ManyFrom -and (MPL-ManyReady)) {
        MPL-JournalStart
        $notes = [string[]]@($entries | ForEach-Object { MPL-JournalLine $_ })
        return [CheesoidMPL.ManyFiles]::Copy($from, $to, $notes, $MPL.Journal)
    }
    $out = @()
    for ($i = 0; $i -lt $from.Count; $i++) {
        try {
            [IO.File]::Copy($from[$i], $to[$i], $false)
            MPL-JournalAdd $entries[$i]
            $out += ''
        } catch {
            $problem = $_.Exception
            if ($problem.InnerException) { $problem = $problem.InnerException }
            $out += $problem.Message
        }
    }
    return [string[]]$out
}

# ---------- fast folder lists ----------
#  Windows' own listing is many times quicker than Get-ChildItem on a big library.

function MPL-FilesIn([string]$dir, [string]$filter = '*') {
    try { return (New-Object System.IO.DirectoryInfo $dir).GetFiles($filter, [IO.SearchOption]::AllDirectories) }
    catch { return @(Get-ChildItem -LiteralPath $dir -Recurse -File -Force -Filter $filter -ErrorAction SilentlyContinue) }
}

function MPL-FoldersIn([string]$dir) {
    try { return (New-Object System.IO.DirectoryInfo $dir).GetDirectories('*', [IO.SearchOption]::AllDirectories) }
    catch { return @(Get-ChildItem -LiteralPath $dir -Recurse -Directory -Force -ErrorAction SilentlyContinue) }
}

# Delete a file, retrying for up to 3 seconds in case Dropbox, antivirus or an editor has it open
function MPL-RemoveWithRetry([string]$path) {
    for ($attempt = 1; $attempt -le 6; $attempt++) {
        try {
            Remove-Item -LiteralPath $path -Force -Confirm:$false -ErrorAction Stop
            return $true
        } catch {
            Start-Sleep -Milliseconds 500
        }
    }
    return $false
}

# Delete a folder only if it is empty
function MPL-RemoveIfEmpty([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return $true }
    if (Get-ChildItem -LiteralPath $path -Force | Select-Object -First 1) { return $false }
    try {
        Remove-Item -LiteralPath $path -Force -ErrorAction Stop
        return $true
    } catch {
        return $false
    }
}

# A package's key: its folder or file name without "moho-script_", Moho's
# install-command suffix or ".lua", in lower case. Ticks and configurations use it.
function MPL-Key([string]$name) {
    $key = $name -replace '^moho-script_', ''
    $key = $key -replace "$([regex]::Escape($MPL.Suffix))$", ''
    $key = $key -replace '\.lua$', ''
    return $key.ToLower()
}

# A saved list can come back from JSON as an array inside an array: flatten it to plain strings
function MPL-Flatten($value) {
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($x in @($value)) {
        if ($null -eq $x) { continue }
        if ($x -is [string]) {
            $out.Add($x)
        } elseif ($x -is [System.Collections.IEnumerable]) {
            foreach ($y in (MPL-Flatten $x)) { $out.Add([string]$y) }
        } else {
            $out.Add([string]$x)
        }
    }
    return ,([string[]]$out.ToArray())
}


# ==========================================================================
#  Settings
# ==========================================================================
#  On this computer (settings.json in %LOCALAPPDATA%\Moho Power Launcher):
#  MohoPath           Moho.exe
#  ContentFolder      Moho's Custom Content Folder (it holds the 'scripts' folder)
#  MasterFolder       your script library: one folder per script
#  LastContentFolder  the content folder the last launch filled (to tidy it if you switch)
#
#  Shared (choices.json in <ContentFolder>\Moho Power Launcher):
#  MyColumns        your own launcher columns (up to 5), shown in a second row
#  Columns, SplitTag  from 1.0/1.1 (extra Columns become MyColumns; SplitTag is no longer used)
#  AutoGroups       e.g. {"ai_": "AI"}: unsorted tools whose name starts ai_ go in Tools-panel group AI
#  LooseMenuFolder  Scripts-menu folder for single .lua files
#  Selected, LastConfiguration, Configurations: what is ticked, and saved sets
#  LeaveAlone       scripts installed through Moho that you chose not to add ("Not these")
#  Hidden           scripts kept in the library but not shown in the launcher (Hide/Show...)

function MPL-SharedDir([string]$contentFolder) {
    return (Join-Path $contentFolder $MPL.SharedName)
}

# Point the record, toolbar groups and choices at this content folder's shared folder
function MPL-UseShared([string]$contentFolder) {
    if (MPL-Exists $contentFolder) {
        $dir = MPL-SharedDir $contentFolder
        $MPL.Shared  = $dir
        $MPL.Choices = Join-Path $dir 'choices.json'
        $MPL.Record  = Join-Path $dir 'installed.json'
        $MPL.Toolbar = Join-Path $dir 'toolbar.json'
    } else {
        $MPL.Shared  = ''
        $MPL.Choices = ''
        $MPL.Record  = Join-Path $MPL.DataDir 'installed.json'
        $MPL.Toolbar = Join-Path $MPL.DataDir 'toolbar.json'
    }
}

function MPL-EnsureFolderOf([string]$file) {
    $dir = Split-Path -Parent $file
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    if ($MPL.Shared -and $dir -eq $MPL.Shared) {
        $about = Join-Path $dir '_About this folder.txt'
        if (-not (Test-Path -LiteralPath $about)) {
            MPL-WriteText $about ("Moho Power Launcher keeps its shared data here, so every computer that uses this folder`r`n" +
                                  "(through Dropbox, OneDrive...) sees the same ticks, saved sets, toolbar groups and install record.`r`n`r`n" +
                                  "installed.json  the files the launcher put in the scripts folder (it only ever removes those)`r`n" +
                                  "choices.json    what's ticked, saved sets, columns`r`n" +
                                  "toolbar.json    Tools-panel groups (Sort toolbar...)`r`n`r`n" +
                                  "Please don't edit these by hand.`r`n")
        }
    }
}

# Copy a JSON object's properties onto the settings, turning nested objects into dictionaries
function MPL-MergeSettings($s, $json) {
    foreach ($p in $json.PSObject.Properties) {
        if ($p.Name -eq 'Note') { continue }
        if ($p.Name -eq 'Configurations' -or $p.Name -eq 'AutoGroups') {
            $dict = [ordered]@{}
            if ($p.Value) {
                foreach ($q in $p.Value.PSObject.Properties) { $dict[$q.Name] = $q.Value }
            }
            $s[$p.Name] = $dict
        } else {
            $s[$p.Name] = $p.Value
        }
    }
}

function MPL-LoadSettings {
    $s = [ordered]@{
        MohoPath          = ''
        ContentFolder     = ''
        MasterFolder      = ''
        LastContentFolder = ''
        MyColumns         = @()
        Columns           = @()
        SplitTag          = ''
        AutoGroups        = [ordered]@{}
        LooseMenuFolder   = 'Downloaded'
        Selected          = @()
        LastConfiguration = ''
        Configurations    = [ordered]@{}
        LeaveAlone        = @()
        KeepMine          = @()     # "rel|hash": keep your own copy instead of this library version (#10)
        Hidden            = @()     # Hide/Show...: library scripts the launcher doesn't show (or install)
        ShowTooltips      = $true   # Settings > Show tooltips
    }

    # 1. this computer's settings (1.0.0 kept everything here)
    $hadSharedKeysLocally = $false
    if (Test-Path -LiteralPath $MPL.Settings) {
        try {
            $json = MPL-ReadJson $MPL.Settings
            MPL-MergeSettings $s $json
            $hadSharedKeysLocally = [bool]($json.PSObject.Properties.Name -contains 'Selected')
        } catch {
            MPL-Warn "settings.json could not be read; using defaults. ($($_.Exception.Message))"
        }
    }

    # 2. the shared choices, which win over anything kept on this computer
    MPL-UseShared $s.ContentFolder
    if ($MPL.Shared) {
        MPL-MoveToShared
        if (Test-Path -LiteralPath $MPL.Choices) {
            try {
                MPL-MergeSettings $s (MPL-ReadJson $MPL.Choices)
            } catch {
                MPL-Warn "choices.json could not be read; using this computer's choices. ($($_.Exception.Message))"
            }
        } elseif ($hadSharedKeysLocally) {
            $script:MPLSaveChoicesNow = $true          # first run after updating from 1.0.0
        }
    }

    $s.Selected = MPL-Flatten $s.Selected
    $s.Columns  = MPL-Flatten $s.Columns
    $s.MyColumns = MPL-Flatten $s.MyColumns
    $s.KeepMine = MPL-Flatten $s.KeepMine
    $s.Hidden   = MPL-Flatten $s.Hidden
    # 1.0/1.1 kept every column in Columns: anything beyond the fixed ones becomes one of yours
    foreach ($c in $s.Columns) {
        if ($MPL.FixedColumns -notcontains $c -and $s.MyColumns -notcontains $c -and $s.MyColumns.Count -lt $MPL.MaxMyColumns) {
            $s.MyColumns = [string[]](@($s.MyColumns) + $c)
        }
    }
    $s.Columns = @()
    foreach ($name in @($s.Configurations.Keys)) {
        $s.Configurations[$name] = MPL-Flatten $s.Configurations[$name]
    }
    # Which shared folder these choices came from. Saving never overwrites another folder's
    # choices with these (e.g. a fresh install on a second computer, or switching folders).
    $s['__ChoicesFrom'] = $MPL.Shared
    if ($script:MPLSaveChoicesNow) {
        $script:MPLSaveChoicesNow = $false
        try { MPL-SaveSettings $s; MPL-Log 'Moved ticks and saved sets to the shared folder.' } catch {}
    }
    return $s
}

function MPL-SaveSettings($s) {
    MPL-UseShared $s.ContentFolder
    $local = [ordered]@{}
    $shared = [ordered]@{ Note = 'Shared by every computer that uses this content folder. Edit in the launcher, not here.' }
    foreach ($key in @($s.Keys)) {
        if ($key.StartsWith('__')) { continue }
        if ($MPL.LocalKeys -contains $key -or -not $MPL.Shared) { $local[$key] = $s[$key] }
        else { $shared[$key] = $s[$key] }
    }
    MPL-EnsureDataDir
    MPL-WriteText $MPL.Settings ($local | ConvertTo-Json -Depth 8)

    if ($MPL.Shared) {
        # Only write the shared choices if they're ours to write: none there yet, or these were read from there
        $from = [string]$s['__ChoicesFrom']
        $mine = (-not (Test-Path -LiteralPath $MPL.Choices)) -or ($from -and (MPL-SameFolder $from $MPL.Shared))
        if ($mine) {
            MPL-EnsureFolderOf $MPL.Choices
            MPL-WriteText $MPL.Choices ($shared | ConvertTo-Json -Depth 8)
            $s['__ChoicesFrom'] = $MPL.Shared
        } else {
            MPL-Log "This content folder already has shared choices (from another computer); kept them."
        }
    }
}

# Updating from 1.0.0: its install record and toolbar groups were kept on this computer only.
# Move them into the shared folder. If the shared folder already has a record (another computer
# got there first), add this computer's entries to it. The old files are kept, renamed *.moved.json.
function MPL-MoveToShared {
    $oldRecord  = Join-Path $MPL.DataDir 'installed.json'
    $oldToolbar = Join-Path $MPL.DataDir 'toolbar.json'

    if (Test-Path -LiteralPath $oldRecord) {
        try {
            $old = MPL-ReadJson $oldRecord
            $scriptsHere = Join-Path (Split-Path -Parent $MPL.Shared) 'scripts'
            if ($old.ScriptsFolder -and -not (MPL-SameFolder ([string]$old.ScriptsFolder) $scriptsHere)) {
                MPL-Log "This computer's old install record is for another folder ($($old.ScriptsFolder)); left where it is."
                return
            }
            $rec = MPL-LoadRecord
            if (-not $rec.Broken) {
                if ($old.Files) {
                    foreach ($p in $old.Files.PSObject.Properties) {
                        if (-not $rec.Files.ContainsKey($p.Name)) {
                            $rec.Files[$p.Name] = @{ Rel = $p.Value.Rel; Hash = $p.Value.Hash; Package = $p.Value.Package }
                        }
                    }
                }
                foreach ($d in (MPL-Flatten $old.Dirs)) { if (-not $rec.Dirs.Contains($d)) { $rec.Dirs.Add($d) } }
                if ($old.ToolListCreated -and -not $rec.ToolListCreated) {
                    $rec.ToolListCreated = $true
                    if ($old.ToolListHash) { $rec.ToolListHash = [string]$old.ToolListHash }
                }
                MPL-SaveRecord $rec
                Move-Item -LiteralPath $oldRecord -Destination (Join-Path $MPL.DataDir 'installed.moved.json') -Force
                MPL-Log "Moved this computer's install record to the shared folder ($($MPL.Shared))."
            }
        } catch {
            MPL-Warn "Couldn't move this computer's install record to the shared folder: $($_.Exception.Message)"
        }
    }

    if (Test-Path -LiteralPath $oldToolbar) {
        try {
            if (-not (Test-Path -LiteralPath $MPL.Toolbar)) {
                MPL-EnsureFolderOf $MPL.Toolbar
                Copy-Item -LiteralPath $oldToolbar -Destination $MPL.Toolbar
            }
            Move-Item -LiteralPath $oldToolbar -Destination (Join-Path $MPL.DataDir 'toolbar.moved.json') -Force
        } catch {
            MPL-Warn "Couldn't move this computer's toolbar groups to the shared folder: $($_.Exception.Message)"
        }
    }
}

function MPL-ScriptsFolder($s) {
    return (Join-Path $s.ContentFolder 'scripts')
}


# ==========================================================================
#  Finding Moho and its Custom Content Folder
# ==========================================================================

function MPL-FindMoho {
    $found = @()

    # 1. Windows' list of installed programs
    $uninstallKeys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
    )
    foreach ($root in $uninstallKeys) {
        foreach ($key in @(Get-ChildItem -Path $root -ErrorAction SilentlyContinue)) {
            $p = Get-ItemProperty -Path $key.PSPath -ErrorAction SilentlyContinue
            if ($p.DisplayName -like 'Moho*' -and $p.InstallLocation) {
                $exe = Join-Path $p.InstallLocation 'Moho.exe'
                if (Test-Path -LiteralPath $exe) { $found += Get-Item -LiteralPath $exe }
            }
        }
    }

    # 2. The usual program folders
    $patterns = @(
        "$env:ProgramFiles\*\Moho.exe",
        "$env:ProgramFiles\*\*\Moho.exe",
        "${env:ProgramFiles(x86)}\*\Moho.exe",
        "${env:ProgramFiles(x86)}\*\*\Moho.exe"
    )
    foreach ($pattern in $patterns) {
        $found += @(Get-ChildItem -Path $pattern -ErrorAction SilentlyContinue)
    }

    # the newest Moho wins
    $best = $found | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($best) { return $best.FullName }
    return ''
}

# The folder Moho itself is set to read, or '' if unknown.
# Moho keeps it as "EditableFilesDir" in
#   %APPDATA%\Lost Marble\Moho Pro\<version>\Moho Pro<version>.user.settings
# with lines like:  "EditableFilesDir"<tab>"C:\\Users\\me\\Documents\\Moho Pro"
function MPL-MohoContentFolder {
    $files = @()
    foreach ($edition in @('Moho Pro', 'Moho Debut', 'Moho')) {
        $pattern = Join-Path $env:APPDATA "Lost Marble\$edition\*\*.user.settings"
        $files += @(Get-ChildItem -Path $pattern -ErrorAction SilentlyContinue)
    }
    foreach ($file in ($files | Sort-Object LastWriteTime -Descending)) {
        $match = Select-String -LiteralPath $file.FullName -Encoding UTF8 -Pattern '^"EditableFilesDir"\s+"(.*)"\s*$' |
                 Select-Object -First 1
        if ($match) {
            $dir = $match.Matches[0].Groups[1].Value -replace '\\\\', '\'
            if (MPL-Exists $dir) { return $dir }
        }
    }
    return ''
}

# Moho's own setting, or the default Documents\Moho Pro
function MPL-FindContentFolder {
    $dir = MPL-MohoContentFolder
    if ($dir) { return $dir }
    $default = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Moho Pro'
    if (Test-Path -LiteralPath $default) { return $default }
    return ''
}

# Moho's built-in Tools-panel list (used when your scripts folder has none of its own)
function MPL-BuiltInToolList($s) {
    if (-not $s.MohoPath) { return '' }
    $path = Join-Path (Split-Path -Parent $s.MohoPath) 'Resources\Support\Scripts\Tool\_tool_list.txt'
    if (Test-Path -LiteralPath $path) { return $path }
    return ''
}


# ==========================================================================
#  The install record  (installed.json)
# ==========================================================================
#  Files             rel path (lower case) -> { Rel; Hash; Package }
#  Dirs              folders (rel) the launcher created
#  ToolListCreated   the launcher created scripts\tool\_tool_list.txt ...
#  ToolListHash      ... and this is how it looked when the launcher last wrote it
#  ToolListAdded     the exact lines the launcher added to the tool list (so it can take them out again)

function MPL-NewRecord {
    return @{
        Files           = @{}
        Dirs            = New-Object System.Collections.Generic.List[string]
        ToolListCreated = $false
        ToolListHash    = ''
        ToolListAdded   = New-Object System.Collections.Generic.List[string]
    }
}

# Reading it is slow when many files are installed, so it's kept in memory until the file changes.
$script:MPLRecordKept = $null
$script:MPLRecordStamp = ''
function MPL-RecordStamp {
    $file = New-Object System.IO.FileInfo $MPL.Record
    if (-not $file.Exists -or (MPL-JournalIsOurs)) { return '' }
    return "$($file.FullName)|$($file.Length)|$($file.LastWriteTimeUtc.Ticks)"
}

function MPL-LoadRecord {
    $stamp = MPL-RecordStamp
    if ($stamp -and $stamp -eq $script:MPLRecordStamp) { return $script:MPLRecordKept }
    $script:MPLRecordStamp = ''
    $r = MPL-ReadRecord
    if (-not $r.Broken) { $script:MPLRecordKept = $r; $script:MPLRecordStamp = $stamp }
    return $r
}

function MPL-ReadRecord {
    $r = MPL-NewRecord
    if (-not (Test-Path -LiteralPath $MPL.Record)) { MPL-JournalMerge $r; return $r }
    try {
        $json = MPL-ReadJson $MPL.Record
        if ($json.Files) {
            foreach ($p in $json.Files.PSObject.Properties) {
                $r.Files[$p.Name] = @{ Rel = $p.Value.Rel; Hash = $p.Value.Hash; Package = $p.Value.Package; Key = [string]$p.Value.Key }
            }
        }
        foreach ($d in (MPL-Flatten $json.Dirs)) {
            if (-not $r.Dirs.Contains($d)) { $r.Dirs.Add($d) }
        }
        $r.ToolListCreated = [bool]$json.ToolListCreated
        if ($json.ToolListHash) { $r.ToolListHash = [string]$json.ToolListHash }
        foreach ($line in (MPL-Flatten $json.ToolListAdded)) { $r.ToolListAdded.Add($line) }
        MPL-JournalMerge $r
    } catch {
        # Keep the broken file for inspection, and remove nothing this time:
        # without the record, the launcher can't tell its files from yours.
        $keep = Join-Path (Split-Path -Parent $MPL.Record) ("installed.broken-{0:yyyyMMdd-HHmmss}.json" -f (Get-Date))
        try { Copy-Item -LiteralPath $MPL.Record -Destination $keep -Force } catch {}
        MPL-Warn ("installed.json could not be read (kept as $(Split-Path -Leaf $keep)), so nothing was removed this time. " +
                  "($($_.Exception.Message))")
        $r.Broken = $true
    }
    return $r
}

function MPL-SaveRecord($r) {
    MPL-EnsureFolderOf $MPL.Record
    $out = [ordered]@{
        Note            = 'Files Moho Power Launcher put in your scripts folder. Do not edit.'
        Files           = $r.Files
        Dirs            = @($r.Dirs)
        ToolListCreated = $r.ToolListCreated
        ToolListHash    = $r.ToolListHash
        ToolListAdded   = @($r.ToolListAdded)
    }
    MPL-WriteText $MPL.Record ($out | ConvertTo-Json -Depth 6)
    if (MPL-JournalIsOurs) { Remove-Item -LiteralPath $MPL.Journal -Force -ErrorAction SilentlyContinue }   # it's all in the record now
    $script:MPLRecordKept = $r
    $script:MPLRecordStamp = MPL-RecordStamp
}

# Writing the whole record after every file is slow, so while files are being copied each one is
# noted in a small file on this computer instead, and the record is saved at the end. If the launcher stops half way, the next one reads the notes, so no file is orphaned.
# First line: which record the notes belong to. Then: rel path, fingerprint, package, key.
# (Removed files need no note: the launcher drops a recorded file that's gone.)
function MPL-JournalIsOurs {
    try {
        if (-not [IO.File]::Exists($MPL.Journal)) { return $false }
        return ([string]([IO.File]::ReadAllLines($MPL.Journal) | Select-Object -First 1) -ieq [string]$MPL.Record)
    } catch { return $false }
}

function MPL-JournalStart {
    MPL-EnsureDataDir
    if (-not (MPL-JournalIsOurs)) { [IO.File]::WriteAllText($MPL.Journal, $MPL.Record + "`r`n") }
}

function MPL-JournalLine($entry) { return (@($entry.Rel, $entry.Hash, $entry.Package, $entry.Key) -join "`t") }

function MPL-JournalAdd($entry) {
    MPL-JournalStart
    [IO.File]::AppendAllText($MPL.Journal, (MPL-JournalLine $entry) + "`r`n")
}

function MPL-JournalMerge($r) {
    if (-not (MPL-JournalIsOurs)) { return }
    foreach ($line in @([IO.File]::ReadAllLines($MPL.Journal) | Select-Object -Skip 1)) {
        $p = $line.Split("`t")
        if ($p.Count -ne 4 -or $p[1].Length -ne 64) { continue }              # cut off by a crash
        $r.Files[$p[0].ToLower()] = @{ Rel = $p[0]; Hash = $p[1]; Package = $p[2]; Key = $p[3] }
    }
}


# ==========================================================================
#  The script library  (the "scripts master folder")
# ==========================================================================

# The column and name in a package's launcher.txt, or $null if it has none
function MPL-ReadLabel([string]$packageFolder) {
    $file = Join-Path $packageFolder $MPL.Label
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    $line = $null
    try {
        foreach ($l in [IO.File]::ReadAllLines($file)) {
            if ($l.Trim() -ne '' -and -not $l.Trim().StartsWith('#')) { $line = $l; break }
        }
    } catch {}
    if (-not $line -or -not $line.Contains('|')) { return @{ Column = ''; Name = ''; Bad = $true } }
    $parts = $line.Split('|', 2)
    return @{ Column = $parts[0].Trim(); Name = $parts[1].Trim(); Bad = $false }
}

function MPL-WriteLabel([string]$packageFolder, [string]$column, [string]$name) {
    MPL-WriteText (Join-Path $packageFolder $MPL.Label) ("$column | $name`r`n")
}

# Leftovers a Mac or Windows adds to folders and zips (__MACOSX, .DS_Store, ._name, Thumbs.db):
# never part of a script, so they're never copied
function MPL-IsJunk([string]$path) {
    if ($path -notmatch '__MACOSX|\.DS_Store|\._|Thumbs\.db|desktop\.ini') { return $false }     # nearly every file: quick answer
    $parts = @($path -split '[\\/]' | Where-Object { $_ })
    if ($parts.Count -eq 0) { return $false }
    if ($parts -contains '__MACOSX') { return $true }
    $leaf = $parts[-1]
    return ($leaf -eq '.DS_Store' -or $leaf.StartsWith('._') -or $leaf -eq 'Thumbs.db' -or $leaf -eq 'desktop.ini')
}

# Every folder inside $dir that holds tool\, menu\, utility\ ... (a package may wrap it in extra
# folders). Shallowest first; a folder inside one already found isn't counted again. A download can
# hold more than one: e.g. a menu version and a Tools-panel version of the same script.
function MPL-PackageRoots([string]$dir) {
    $roots = New-Object System.Collections.Generic.List[string]
    $holdsScripts = @{}                    # folders with a tool, menu, utility ... folder in them
    foreach ($folder in (MPL-FoldersIn $dir)) {
        if ($MPL.ScriptDirs -contains $folder.Name) { $holdsScripts[$folder.Parent.FullName] = $true }
    }
    foreach ($candidate in @($holdsScripts.Keys | Sort-Object Length)) {         # shallowest first
        if (MPL-IsJunk $candidate) { continue }
        $inside = $false
        foreach ($root in $roots) {
            if ($candidate.StartsWith($root.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar)) { $inside = $true; break }
        }
        if (-not $inside) { $roots.Add($candidate) }
    }
    return $roots.ToArray()            # callers wrap it in @()
}

# The (first) package folder inside $dir, or $null
function MPL-PackageRoot([string]$dir) {
    # nearly always the package folder itself: then there's no need to look any deeper
    try {
        foreach ($folder in [IO.Directory]::GetDirectories($dir)) {
            if ($MPL.ScriptDirs -contains [IO.Path]::GetFileName($folder)) { return $dir }
        }
    } catch {}
    $roots = @(MPL-PackageRoots $dir)
    if ($roots.Count -gt 0) { return $roots[0] }
    return $null
}

# Every package in the library: Key, Name, Group (column), Path, Loose (a single .lua file)
function MPL-ReadMaster($s) {
    $items = @()
    $seen = @{}
    if (-not (MPL-Exists $s.MasterFolder)) { return $items }

    $entries = @(Get-ChildItem -LiteralPath $s.MasterFolder -Directory) +
               @(Get-ChildItem -LiteralPath $s.MasterFolder -File -Filter '*.lua')

    foreach ($entry in ($entries | Sort-Object LastWriteTime -Descending)) {     # newest first
        if ($entry.Name.StartsWith('_')) { continue }                          # _archive and the like

        $key = MPL-Key $entry.Name
        if ($seen.ContainsKey($key)) {
            MPL-Warn "Two copies of '$key' in your script library. Using the newer: $($seen[$key])"
            continue
        }
        $seen[$key] = $entry.Name

        $column = 'Unsorted'
        $name = $entry.Name -replace "$([regex]::Escape($MPL.Suffix))$", '' -replace '^moho-script_', '' -replace '\.lua$', ''
        if ($entry.PSIsContainer) {
            $label = MPL-ReadLabel $entry.FullName
            if ($label -and $label.Bad) {
                MPL-Warn "$($entry.Name)\$($MPL.Label) should read: Column | Name   (e.g. Animate | Key Tools (AE))"
            } elseif ($label) {
                if ($label.Column) { $column = $label.Column }
                if ($label.Name)   { $name = $label.Name }
            }
        }
        $items += [pscustomobject]@{
            Key   = $key
            Name  = $name
            Group = $column
            Path  = $entry.FullName
            Loose = -not $entry.PSIsContainer
        }
    }
    return $items
}

# The files one package puts in the scripts folder: a list of @{ Src; Rel }. $filter: e.g. '*.lua'
# During one Launch Moho the same packages are needed twice, so their lists are kept until it's done.
$script:MPLPackageLists = $null            # $null: always look again
function MPL-PackageFiles($s, $item, [string]$filter = '*') {
    $key = "$($item.Path)|$filter"
    if ($null -ne $script:MPLPackageLists -and $script:MPLPackageLists.ContainsKey($key)) { return $script:MPLPackageLists[$key] }
    $list = @(MPL-ListPackage $s $item $filter)
    if ($null -ne $script:MPLPackageLists) { $script:MPLPackageLists[$key] = $list }
    return $list
}

function MPL-ListPackage($s, $item, [string]$filter) {
    $out = New-Object System.Collections.Generic.List[object]
    if ($item.Loose) {
        $file = Get-Item -LiteralPath $item.Path
        $out.Add(@{ Src = $file.FullName; Rel = (Join-Path (Join-Path 'menu' $s.LooseMenuFolder) $file.Name); File = $file })
        return $out.ToArray()
    }

    $root = MPL-PackageRoot $item.Path
    if (-not $root) {
        MPL-Warn "$($item.Name): no tool, menu or utility folder inside its package. Skipped."
        return $out.ToArray()
    }
    $base = $root.TrimEnd('\', '/')
    foreach ($file in (MPL-FilesIn $base $filter)) {
        if ($file.Name -eq $MPL.Label) { continue }
        $rel = $file.FullName.Substring($base.Length).TrimStart('\', '/')
        if (MPL-IsJunk $rel) { continue }
        # files loose at the top of a package (readme, licence, backups) don't belong in scripts
        if (-not $rel.Contains('\') -and -not $rel.Contains('/')) { continue }
        $out.Add(@{ Src = $file.FullName; Rel = $rel; File = $file })
    }
    return $out.ToArray()
}


# ==========================================================================
#  Putting the chosen scripts in place
# ==========================================================================
#  Removes what the launcher installed last time and is no longer wanted,
#  then copies in the chosen packages. Never removes or overwrites a file
#  it did not install. Returns a one-line summary.

function MPL-Apply($s, $chosenItems) {
    $scripts = MPL-ScriptsFolder $s
    if (-not (Test-Path -LiteralPath $scripts)) { New-Item -ItemType Directory -Path $scripts -Force | Out-Null }
    # --- 0. This computer filled a different content folder last time: take the launcher's
    #        files out of that one first (using that folder's own record)
    $last = [string]$s.LastContentFolder
    if ($last -and -not (MPL-SameFolder $last $s.ContentFolder) -and (MPL-Exists $last)) {
        $oldSettings = @{}
        foreach ($k in $s.Keys) { $oldSettings[$k] = $s[$k] }
        $oldSettings.ContentFolder = $last
        MPL-UseShared $last
        try { MPL-Log ("Content folder changed. Old folder: " + (MPL-RemoveAll $oldSettings)) }
        finally { MPL-UseShared $s.ContentFolder }
    }
    MPL-UseShared $s.ContentFolder
    $rec = MPL-LoadRecord
    $changed = MPL-JournalIsOurs                     # is there anything to save at the end?
    $script:MPLLibraryItems = $null                  # read the library afresh for this launch

    # --- 1. What the chosen packages want in scripts (rel path -> source).
    #        If two packages carry the same file with different contents, the newer copy wins.
    $want = @{}
    foreach ($item in $chosenItems) {
        foreach ($f in (MPL-PackageFiles $s $item)) {
            $k = $f.Rel.ToLower()
            $candidate = @{ Src = $f.Src; Rel = $f.Rel; Package = $item.Name; Key = $item.Key; File = $f.File }
            if (-not $want.ContainsKey($k)) { $want[$k] = $candidate; continue }

            $first = $want[$k]
            if ((MPL-Hash $first.Src) -eq (MPL-Hash $f.Src)) { continue }     # same file: nothing to decide
            $firstTime = (Get-Item -LiteralPath $first.Src).LastWriteTime
            $thisTime  = (Get-Item -LiteralPath $f.Src).LastWriteTime
            if ($thisTime -gt $firstTime) {
                MPL-Warn "'$($f.Rel)' is in both $($first.Package) and $($item.Name). Used the newer copy from $($item.Name)."
                $want[$k] = $candidate
            } else {
                MPL-Warn "'$($f.Rel)' is in both $($first.Package) and $($item.Name). Used the newer copy from $($first.Package)."
            }
        }
    }

    # their fingerprints: most are known already; the rest are read together
    $unread = New-Object System.Collections.Generic.List[object]
    foreach ($w in $want.Values) {
        $w.Hash = MPL-KnownHash $w.Src $w.File
        if (-not $w.Hash) { $unread.Add($w) }
    }
    if ($unread.Count -ge $MPL.ManyFrom -and (MPL-ManyReady)) {
        $hashes = [CheesoidMPL.ManyFiles]::Hash([string[]]@($unread | ForEach-Object { $_.Src }))
        for ($i = 0; $i -lt $hashes.Count; $i++) {
            if (-not $hashes[$i]) { continue }
            $unread[$i].Hash = $hashes[$i]
            MPL-RememberHash $unread[$i].Src $hashes[$i]
        }
    }
    foreach ($w in $unread) { if (-not $w.Hash) { $w.Hash = MPL-Hash $w.Src } }      # few, or one that failed

    MPL-Lap 'listing the ticked scripts'

    # --- 2. Take out what the launcher installed before, unless it's wanted again unchanged
    $removed = 0
    $kept = 0
    # everything in Moho's scripts folder, listed once: rel path -> file
    $inMoho = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    $scriptsBase = $scripts.TrimEnd('\', '/')
    foreach ($file in (MPL-FilesIn $scriptsBase)) { $inMoho[$file.FullName.Substring($scriptsBase.Length + 1)] = $file }
    MPL-Lap "listing Moho's scripts"
    if (-not $rec.Broken) {
        $outKeys = New-Object System.Collections.Generic.List[string]
        $outPaths = New-Object System.Collections.Generic.List[string]
        foreach ($k in @($rec.Files.Keys)) {
            $entry = $rec.Files[$k]
            $dest = [IO.Path]::Combine($scripts, $entry.Rel)

            $file = $null
            if (-not $inMoho.TryGetValue($entry.Rel, [ref]$file) -and -not [IO.File]::Exists($dest)) {   # already gone
                $rec.Files.Remove($k)
                $changed = $true
                continue
            }
            $hashNow = MPL-Hash $dest $file
            if ($hashNow -ne $entry.Hash) {
                # You edited it in Moho's scripts folder. Save the edit into your library, so the
                # launcher keeps your version from now on. Never overwrite anything without a backup.
                $libraryCopy = MPL-FindLibrarySource $s $entry
                if (-not $libraryCopy) {
                    MPL-Warn "You changed '$($entry.Rel)', and its package is no longer in your library, so it's yours now: the launcher won't remove or replace it."
                    $rec.Files.Remove($k)
                    MPL-SaveRecord $rec
                    continue
                }
                if ((MPL-Hash $libraryCopy) -eq $entry.Hash) {
                    try {
                        [void](MPL-BackupLibraryFile $s $libraryCopy 'before-your-edit')
                        Copy-Item -LiteralPath $dest -Destination $libraryCopy -Force -ErrorAction Stop
                        $entry.Hash = $hashNow
                        if ($want.ContainsKey($k)) { $want[$k].Hash = $hashNow }    # the library has your edit now
                        MPL-SaveRecord $rec
                        MPL-Note "Saved your changes to $(Split-Path -Leaf $entry.Rel) ($($entry.Package)) in your library."
                    } catch {
                        MPL-Warn "You changed '$($entry.Rel)' but it couldn't be saved to your library ($($_.Exception.Message)). It's yours now: the launcher won't remove or replace it."
                        $rec.Files.Remove($k)
                        MPL-SaveRecord $rec
                        continue
                    }
                } else {
                    # Both changed: your edit here, and the library copy (a newer download?). Keep both.
                    $saved = MPL-BackupLibraryFile $s $dest 'your-edit' $libraryCopy
                    MPL-Warn ("You changed '$($entry.Rel)', and the library copy changed too. Both are kept: your edit stays in Moho " +
                              "(and a copy is in $saved); the library has the other version. The launcher won't remove or replace your edit.")
                    $rec.Files.Remove($k)
                    MPL-SaveRecord $rec
                    continue
                }
            }
            if ($want.ContainsKey($k) -and $want[$k].Hash -eq $hashNow) {
                $kept++                                          # wanted again, same version: leave it
                continue
            }
            $outKeys.Add($k)
            $outPaths.Add($dest)
        }
        if ($outKeys.Count -gt 0) {
            MPL-Lap 'comparing'
            $gone = @(MPL-RemoveMany $outPaths.ToArray())
            for ($i = 0; $i -lt $outKeys.Count; $i++) {
                if ($gone[$i]) {
                    $rec.Files.Remove($outKeys[$i])
                    $removed++
                    $changed = $true
                } else {
                    MPL-Warn "Couldn't remove '$($rec.Files[$outKeys[$i]].Rel)': it's open in another program. It stays until next launch."
                }
            }
        }

        # folders the launcher made that are now empty, deepest first
        foreach ($d in @($rec.Dirs | Sort-Object { $_.Length } -Descending)) {
            if (MPL-RemoveIfEmpty (Join-Path $scripts $d)) { [void]$rec.Dirs.Remove($d); $changed = $true }
        }
    }

    MPL-Lap $(if ($removed) { 'removing' } else { 'comparing' })

    # --- 3. Copy in the chosen packages
    $added = 0
    $alreadyYours = 0
    $skipped = 0
    $foldersThere = @{}
    $inKeys = New-Object System.Collections.Generic.List[string]
    $inFrom = New-Object System.Collections.Generic.List[string]
    $inTo = New-Object System.Collections.Generic.List[string]
    $inEntries = New-Object System.Collections.Generic.List[object]
    foreach ($k in $want.Keys) {
        if ($rec.Files.ContainsKey($k)) { continue }             # kept in step 2
        $w = $want[$k]
        $dest = [IO.Path]::Combine($scripts, $w.Rel)
        $sourceHash = $w.Hash

        if ([IO.File]::Exists($dest)) {                          # asked afresh: a file may have been removed above
            # A file the launcher didn't put there. It's yours, so it's left exactly as it is
            # (and not recorded, so unticking never removes it).
            if ((MPL-Hash $dest) -eq $sourceHash) {
                $alreadyYours++
            } elseif (@($s.KeepMine) -contains ($k + '|' + $sourceHash)) {
                MPL-Log "Kept your own '$($w.Rel)' (you chose to keep it over this version in $($w.Package))."
                $skipped++
            } else {
                # #10: the library has a different version. Not replaced here: the launcher asks
                # first (MPL-Replace backs your copy up, MPL-KeepMine remembers a "keep mine").
                $script:MPLConflicts.Add([pscustomobject]@{ Key = $k; Rel = $w.Rel; Src = $w.Src; Hash = $sourceHash; Package = $w.Package; PackageKey = $w.Key })
                $skipped++
            }
            continue
        }

        # make the folders, remembering the ones the launcher creates
        $folder = [IO.Path]::GetDirectoryName($w.Rel)
        if (-not $foldersThere.ContainsKey($folder)) {
            $relDir = ''
            foreach ($part in $folder.Split([char[]]@('\', '/'), [StringSplitOptions]::RemoveEmptyEntries)) {
                if ($relDir) { $relDir = Join-Path $relDir $part } else { $relDir = $part }
                $full = Join-Path $scripts $relDir
                if (-not [IO.Directory]::Exists($full)) {
                    New-Item -ItemType Directory -Path $full -Force | Out-Null
                    if (-not $rec.Dirs.Contains($relDir)) { $rec.Dirs.Add($relDir) }
                }
            }
            $foldersThere[$folder] = $true
        }
        $inKeys.Add($k)
        $inFrom.Add($w.Src)
        $inTo.Add($dest)
        $inEntries.Add(@{ Rel = $w.Rel; Hash = $sourceHash; Package = $w.Package; Key = $w.Key })
    }
    if ($inKeys.Count -gt 0) {
        $problems = @(MPL-CopyMany $inFrom.ToArray() $inTo.ToArray() $inEntries.ToArray())
        for ($i = 0; $i -lt $inKeys.Count; $i++) {
            if ($problems[$i]) {
                MPL-Warn "Couldn't copy '$($inEntries[$i].Rel)' from $($inEntries[$i].Package): $($problems[$i])"
                $skipped++
                continue
            }
            $rec.Files[$inKeys[$i]] = $inEntries[$i]
            MPL-RememberHash $inTo[$i] $inEntries[$i].Hash
            $added++
            $changed = $true
        }
    }
    MPL-Lap 'copying'
    if ($changed) { MPL-SaveRecord $rec }
    MPL-SaveHashes

    # remember which content folder this computer filled, to tidy it if the folder changes
    if (-not (MPL-SameFolder ([string]$s.LastContentFolder) $s.ContentFolder) -or -not $s.LastContentFolder) {
        $s.LastContentFolder = $s.ContentFolder
        MPL-SaveSettings $s
    }

    $summary = "Scripts: $added added, $kept already in place, $removed removed"
    if ($alreadyYours) { $summary += ", $alreadyYours already there as your own" }
    if ($skipped)      { $summary += ", $skipped skipped (yours kept)" }
    $summary += '.'
    MPL-Log $summary
    return $summary
}

# A ticked script can have a small program that should start with Moho: a file called
# start_with_moho.vbs in its package (Jog Shuttle's helper, for one). Returns the copies in Moho's
# scripts folder. Starting it here, in the background, spares Moho a freeze later on.
$MPL.StartName = 'start_with_moho.vbs'
function MPL-StartersFor($s, $chosenItems) {
    $scripts = MPL-ScriptsFolder $s
    $out = @()
    foreach ($item in $chosenItems) {
        foreach ($f in (MPL-PackageFiles $s $item)) {
            if ((Split-Path -Leaf $f.Rel) -ne $MPL.StartName) { continue }
            $path = Join-Path $scripts $f.Rel
            if ([IO.File]::Exists($path)) { $out += [pscustomobject]@{ Name = $item.Name; Path = $path } }
        }
    }
    return $out
}

# #10: files in Moho's scripts folder the launcher didn't install (or stopped looking after)
# whose library version is different. Filled by MPL-Apply; the launcher asks what to do.
$script:MPLConflicts = New-Object System.Collections.Generic.List[object]

# Use the library's version: back up the copy in Moho's scripts folder first, then install
# and record the library's copy, so the launcher looks after it from now on.
function MPL-Replace($s, $conflicts) {
    $scripts = MPL-ScriptsFolder $s
    $rec = MPL-LoadRecord
    $done = 0
    foreach ($c in $conflicts) {
        $dest = Join-Path $scripts $c.Rel
        try {
            $saved = MPL-BackupLibraryFile $s $dest 'replaced' $c.Src
            Copy-Item -LiteralPath $c.Src -Destination $dest -Force -ErrorAction Stop
            $rec.Files[$c.Key] = @{ Rel = $c.Rel; Hash = $c.Hash; Package = $c.Package; Key = $c.PackageKey }
            MPL-SaveRecord $rec
            MPL-Log "Replaced '$($c.Rel)' with the version in $($c.Package). The old copy is in $saved"
            $done++
        } catch {
            MPL-Warn "Couldn't replace '$($c.Rel)': $($_.Exception.Message). Your copy is unchanged."
        }
    }
    return $done
}

# Keep your own copies: don't ask again about these library versions (a newer one asks again).
function MPL-KeepMine($s, $conflicts) {
    $settings = MPL-LoadSettings
    $keep = New-Object System.Collections.Generic.List[string]
    foreach ($x in @($settings.KeepMine)) { $keep.Add($x) }
    foreach ($c in $conflicts) {
        foreach ($old in @($keep | Where-Object { $_ -like ($c.Key + '|*') })) { [void]$keep.Remove($old) }
        $keep.Add($c.Key + '|' + $c.Hash)
        MPL-Log "Kept your own '$($c.Rel)' over the version in $($c.Package)."
    }
    $settings.KeepMine = $keep.ToArray()
    MPL-SaveSettings $settings
    $s.KeepMine = $settings.KeepMine
}

# The library file a launcher-installed file came from, or '' if its package is gone
function MPL-FindLibrarySource($s, $entry) {
    if (-not $script:MPLLibraryItems) { $script:MPLLibraryItems = @(MPL-ReadMaster $s) }
    foreach ($item in $script:MPLLibraryItems) {
        $same = ($entry.Key -and $item.Key -eq $entry.Key) -or (-not $entry.Key -and $item.Name -eq $entry.Package)
        if (-not $same) { continue }
        foreach ($f in (MPL-PackageFiles $s $item)) {
            if ($f.Rel -ieq $entry.Rel) { return $f.Src }
        }
    }
    return ''
}

# Copy a file into <library>\_backups\<package folder>\..., named with the date and a reason.
# $libraryFile says which package it belongs to (defaults to $file itself). Returns the backup's path.
function MPL-BackupLibraryFile($s, [string]$file, [string]$reason, [string]$libraryFile = '') {
    if (-not $libraryFile) { $libraryFile = $file }
    $library = $s.MasterFolder.TrimEnd('\', '/')
    $inside = $libraryFile.Substring($library.Length).TrimStart('\', '/')
    $folder = Join-Path (Join-Path $library '_backups') (Split-Path -Parent $inside)
    if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
    $name = [IO.Path]::GetFileNameWithoutExtension($libraryFile) + ("_{0}_{1:yyyy-MM-dd_HHmmss}" -f $reason, (Get-Date)) + [IO.Path]::GetExtension($libraryFile)
    $backup = Join-Path $folder $name
    Copy-Item -LiteralPath $file -Destination $backup -Force
    return $backup
}

# Take every launcher-installed file out of the scripts folder (Uninstall, or a changed content folder).
# Your own files stay.
function MPL-RemoveAll($s) {
    $scripts = MPL-ScriptsFolder $s
    $rec = MPL-LoadRecord
    if ($rec.Broken) { return 'The install record could not be read, so nothing was removed.' }

    $count = 0
    foreach ($k in @($rec.Files.Keys)) {
        $entry = $rec.Files[$k]
        $dest = Join-Path $scripts $entry.Rel
        $unchanged = (Test-Path -LiteralPath $dest) -and ((MPL-Hash $dest) -eq $entry.Hash)
        if ($unchanged -and (MPL-RemoveWithRetry $dest)) { $count++ }
        $rec.Files.Remove($k)
    }
    MPL-ToolbarRestore $s $rec                                   # before the folders: it may empty tool\
    foreach ($d in @($rec.Dirs | Sort-Object { $_.Length } -Descending)) {
        [void](MPL-RemoveIfEmpty (Join-Path $scripts $d))
        [void]$rec.Dirs.Remove($d)
    }
    MPL-SaveRecord $rec
    return "Removed $count launcher-installed files. Your own scripts were not touched."
}

# Hand files you installed yourself (with Moho's Scripts > Install Script) over to the launcher,
# after Install script... has copied them into your library. Only identical files are taken over.
function MPL-Adopt($s, [string]$package, $files, [string]$key = '') {
    $scripts = MPL-ScriptsFolder $s
    $rec = MPL-LoadRecord
    if ($rec.Broken) { return }
    foreach ($f in $files) {
        $dest = Join-Path $scripts $f.Rel
        if (-not (Test-Path -LiteralPath $dest)) { continue }
        $hash = MPL-Hash $dest
        if ($hash -eq (MPL-Hash $f.Src)) {
            $rec.Files[$f.Rel.ToLower()] = @{ Rel = $f.Rel; Hash = $hash; Package = $package; Key = $key }
        }
    }
    MPL-SaveRecord $rec
}


# ==========================================================================
#  Packages, and scripts installed through Moho
# ==========================================================================

# Suggested display name: words capitalised, the maker's initials as a tag
#   mr_key_motion  ->  Key Motion (MR)
function MPL-SuggestName([string]$fileName) {
    $tag = ''
    if ($fileName -match '^([A-Za-z]{2})_(.+)$') {
        $tag = ' (' + $Matches[1].ToUpper() + ')'
        $fileName = $Matches[2]
    }
    $words = ($fileName -replace '_', ' ').Split(' ') |
             Where-Object { $_ } |
             ForEach-Object { $_.Substring(0, 1).ToUpper() + $_.Substring(1) }
    return (($words -join ' ') + $tag)
}

# A script's icons sit next to it: name.png, name@2x.png, name_large.png, name_cursor.png
function MPL-IconFiles([string]$folder, [string]$scriptName) {
    $icons = @()
    foreach ($suffix in $MPL.IconSuffixes) {
        $path = Join-Path $folder ($scriptName + $suffix)
        if (Test-Path -LiteralPath $path) { $icons += Get-Item -LiteralPath $path }
    }
    return $icons
}

# Try something a few times: Dropbox, OneDrive or antivirus often hold a new file or folder
# for a moment while they look at it ("being used by another process").
function MPL-Retry([scriptblock]$action, [string]$what, [int]$tries = 10) {
    for ($attempt = 1; ; $attempt++) {
        try {
            & $action
            return
        } catch {
            if ($attempt -ge $tries) { throw "$what failed: $($_.Exception.Message)" }
            Start-Sleep -Milliseconds 500
        }
    }
}

# Build a package in the library safely. It's put together in Windows' temp folder first
# (outside Dropbox, so nothing grabs it half-made), then copied into the library. An old
# package of the same name is moved aside first and only deleted once the new one is in.
# $files: @{ Src; Rel } list. Returns the package folder.
function MPL-WritePackage($s, [string]$packagePath, $files, [string]$column, [string]$name) {
    $library = $s.MasterFolder
    $staging = Join-Path ([IO.Path]::GetTempPath()) ('MPL_package_' + [guid]::NewGuid().ToString('N'))
    try {
        foreach ($f in $files) {
            $dest = Join-Path $staging $f.Rel
            $parent = Split-Path -Parent $dest
            if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
            Copy-Item -LiteralPath $f.Src -Destination $dest -Force
        }
        if (-not (Test-Path -LiteralPath $staging)) { New-Item -ItemType Directory -Path $staging -Force | Out-Null }
        MPL-WriteLabel $staging $column $name

        # move any old package aside
        $oldAside = $null
        if (Test-Path -LiteralPath $packagePath) {
            $oldAside = Join-Path $library ('_replaced_' + [guid]::NewGuid().ToString('N'))
            MPL-Retry { Rename-Item -LiteralPath $packagePath -NewName (Split-Path -Leaf $oldAside) -ErrorAction Stop } 'Moving the old package aside'
        }

        # copy the new one in (copying, not renaming: a fresh folder in Dropbox can be held while it syncs)
        try {
            MPL-Retry {
                if (-not (Test-Path -LiteralPath $packagePath)) { New-Item -ItemType Directory -Path $packagePath -Force | Out-Null }
                Get-ChildItem -LiteralPath $staging -Force | Copy-Item -Destination $packagePath -Recurse -Force -ErrorAction Stop
            } 'Copying the package into your library'
        } catch {
            # put things back as they were
            Remove-Item -LiteralPath $packagePath -Recurse -Force -ErrorAction SilentlyContinue
            if ($oldAside) {
                try { MPL-Retry { Rename-Item -LiteralPath $oldAside -NewName (Split-Path -Leaf $packagePath) -ErrorAction Stop } 'Putting the old package back' }
                catch { MPL-Warn "The old package is kept as $oldAside" }
            }
            throw
        }
        if ($oldAside) {
            try { MPL-Retry { Remove-Item -LiteralPath $oldAside -Recurse -Force -ErrorAction Stop } 'Removing the old package' }
            catch { MPL-Log "Couldn't remove $oldAside yet (it's ignored by the launcher; delete it any time)." }
        }
    } finally {
        Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
    }
    return $packagePath
}

# Scripts in Moho's scripts folder (put there by Moho's own Scripts > Install Script, or by hand)
# that the launcher doesn't know yet: not installed by the launcher, not in the library,
# and not on the "leave these alone" list.
# The .lua names in one package. The window's own look at the library is used again at Launch Moho.
$script:MPLLuaNames = @{}
function MPL-LuaNames([string]$folder) {
    if ($null -ne $script:MPLPackageLists -and $script:MPLLuaNames.ContainsKey($folder)) { return $script:MPLLuaNames[$folder] }
    $names = [string[]]@(foreach ($lua in (MPL-FilesIn $folder '*.lua')) { $lua.BaseName.ToLower() })
    $script:MPLLuaNames[$folder] = $names
    return $names
}

function MPL-FindMohoInstalled($s) {
    $scripts = MPL-ScriptsFolder $s
    $rec = MPL-LoadRecord
    if ($rec.Broken -or -not (MPL-Exists $s.MasterFolder)) { return @() }

    $leaveAlone = @{}
    foreach ($r in (MPL-Flatten $s.LeaveAlone)) { $leaveAlone[$r.ToLower()] = $true }

    $found = @()
    foreach ($kind in @('tool', 'button', 'menu', 'layer')) {
        $dir = Join-Path $scripts $kind
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($file in (Get-ChildItem -LiteralPath $dir -Recurse -File -Filter '*.lua')) {
            $rel = $file.FullName.Substring($scripts.Length).TrimStart('\', '/')
            if ($file.Name.StartsWith('_')) { continue }
            if ($rec.Files.ContainsKey($rel.ToLower())) { continue }
            if ($leaveAlone.ContainsKey($rel.ToLower())) { continue }
            $found += [pscustomobject]@{ Name = $file.BaseName; File = $file; Rel = $rel }
        }
    }
    if ($found.Count -eq 0) { return @() }                       # nothing to look up

    # Is it in the library? The scripts first; the _ folders (backups) only if something's still unknown.
    $entries = @(Get-ChildItem -LiteralPath $s.MasterFolder -Directory) + @(Get-ChildItem -LiteralPath $s.MasterFolder -File -Filter '*.lua')
    foreach ($backups in @($false, $true)) {
        $inLibrary = @{}                   # package keys and every .lua name
        foreach ($entry in $entries) {
            if ($entry.Name.StartsWith('_') -ne $backups) { continue }
            $inLibrary[(MPL-Key $entry.Name)] = $true
            if ($entry.PSIsContainer) {
                foreach ($name in (MPL-LuaNames $entry.FullName)) { $inLibrary[$name] = $true }
            }
        }
        $found = @($found | Where-Object { -not $inLibrary.ContainsKey($_.Name.ToLower()) })
        if ($found.Count -eq 0) { return @() }
    }
    return @($found | Sort-Object Name)
}

# Add those scripts to the library, ticked, in the Unsorted column. Nothing changes in Moho:
# they're already there and stay there; the launcher just knows about them now.
# Returns what was added: @{ Key; Name; Rel; Package }.
function MPL-AddMohoInstalled($s, $found) {
    $scripts = MPL-ScriptsFolder $s
    $added = @()
    foreach ($script in $found) {
        $files = @(@{ Src = $script.File.FullName; Rel = $script.Rel })
        $relDir = Split-Path -Parent $script.Rel
        foreach ($icon in (MPL-IconFiles $script.File.DirectoryName $script.Name)) {
            $files += @{ Src = $icon.FullName; Rel = (Join-Path $relDir $icon.Name) }
        }
        foreach ($resourceName in @($script.Name, $script.Name.ToLower())) {
            $resources = Join-Path (Join-Path $scripts 'ScriptResources') $resourceName
            if (-not (Test-Path -LiteralPath $resources)) { continue }
            foreach ($r in (Get-ChildItem -LiteralPath $resources -Recurse -File)) {
                $files += @{ Src = $r.FullName; Rel = $r.FullName.Substring($scripts.Length).TrimStart('\', '/') }
            }
            break
        }
        $name = MPL-SuggestName $script.Name
        $key = $script.Name.ToLower()
        $package = Join-Path $s.MasterFolder ($script.Name + $MPL.Suffix)
        try {
            [void](MPL-WritePackage $s $package $files 'Unsorted' $name)
            $inPackage = @($files | ForEach-Object { @{ Src = (Join-Path $package $_.Rel); Rel = $_.Rel } })
            MPL-Adopt $s $name $inPackage $key
            $added += [pscustomobject]@{ Key = $key; Name = $name; Rel = $script.Rel; Package = $package }
            MPL-Log "Added '$name' (installed through Moho) to the library."
        } catch {
            MPL-Warn "Couldn't add '$($script.Name)' to your library: $($_.Exception.Message)"
        }
    }
    # ticked, so nothing leaves Moho at the next launch
    if ($added.Count -gt 0) {
        $settings = MPL-LoadSettings
        $ticked = New-Object System.Collections.Generic.List[string]
        foreach ($k in $settings.Selected) { $ticked.Add($k) }
        foreach ($a in $added) { if (-not $ticked.Contains($a.Key)) { $ticked.Add($a.Key) } }
        $settings.Selected = $ticked.ToArray()
        MPL-SaveSettings $settings
    }
    return $added
}

# "Not these": undo adding them. The launcher lets go of the files (they stay in Moho, untouched),
# removes the library copies it just made, and never asks about them again.
function MPL-LeaveAlone($s, $added) {
    $rec = MPL-LoadRecord
    $settings = MPL-LoadSettings
    $leaveAlone = New-Object System.Collections.Generic.List[string]
    foreach ($r in (MPL-Flatten $settings.LeaveAlone)) { $leaveAlone.Add($r) }
    $ticked = New-Object System.Collections.Generic.List[string]
    foreach ($k in $settings.Selected) { $ticked.Add($k) }

    foreach ($a in $added) {
        foreach ($k in @($rec.Files.Keys)) {
            if ($rec.Files[$k].Key -eq $a.Key) { $rec.Files.Remove($k) }
        }
        if (Test-Path -LiteralPath $a.Package) { Remove-Item -LiteralPath $a.Package -Recurse -Force -ErrorAction SilentlyContinue }
        if (-not $leaveAlone.Contains($a.Rel.ToLower())) { $leaveAlone.Add($a.Rel.ToLower()) }
        [void]$ticked.Remove($a.Key)
        MPL-Log "Left alone: '$($a.Name)' stays in Moho; the launcher won't manage it."
    }
    MPL-SaveRecord $rec
    $settings.LeaveAlone = $leaveAlone.ToArray()
    $settings.Selected = $ticked.ToArray()
    MPL-SaveSettings $settings
}


# ==========================================================================
#  Unticked scripts that would still load  (#14)
# ==========================================================================
#  A script the launcher didn't install stays in Moho when it's unticked. Scripts the library
#  has never seen are added when the launcher opens (MPL-FindMohoInstalled). These are the rest:
#  your library has the script, it isn't ticked, and a copy the launcher didn't put there is in
#  Moho's scripts folder. At Launch Moho the launcher asks: take it out of Moho,
#  tick it, or never warn again (MPL-MoveOut, MPL-AdoptUnticked, MPL-KeepUnticked).

# One entry per library script: @{ Key; Name; Item; Scripts }. Scripts holds @{ Rel; Files }:
# the .lua, and everything that goes with it (its icons, its ScriptResources folder).
# $allItems: the whole library, hidden scripts included. $chosen: the ticked ones.
function MPL-FindUnticked($s, $allItems, $chosen) {
    $scripts = MPL-ScriptsFolder $s
    $rec = MPL-LoadRecord
    if ($rec.Broken) { return @() }
    $leaveAlone = @{}
    foreach ($r in (MPL-Flatten $s.LeaveAlone)) { $leaveAlone[$r.ToLower()] = $true }

    # --- scripts in Moho the launcher didn't install
    $loose = @()
    foreach ($kind in @('tool', 'button', 'menu', 'layer')) {
        $dir = Join-Path $scripts $kind
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($file in (Get-ChildItem -LiteralPath $dir -Recurse -File -Filter '*.lua')) {
            $rel = $file.FullName.Substring($scripts.Length).TrimStart('\', '/')
            if ($file.Name.StartsWith('_')) { continue }
            if ($rec.Files.ContainsKey($rel.ToLower()) -or $leaveAlone.ContainsKey($rel.ToLower())) { continue }
            $loose += [pscustomobject]@{ File = $file; Rel = $rel }
        }
    }
    if ($loose.Count -eq 0) { return @() }

    # --- leave out the ones a ticked script puts there: MPL-Apply deals with those
    $tickedKeys = @{}
    foreach ($item in $chosen) { $tickedKeys[$item.Key] = $true }
    $wanted = @{}                          # every file the ticked scripts put in Moho
    $tickedNames = @{}                     # the .lua names among them
    foreach ($item in $allItems) {
        if (-not $tickedKeys.ContainsKey($item.Key)) { continue }
        if (-not $item.Loose -and -not (MPL-PackageRoot $item.Path)) { continue }
        foreach ($f in (MPL-PackageFiles $s $item)) {
            $rel = $f.Rel.ToLower()
            $wanted[$rel] = $true
            if ($rel.EndsWith('.lua') -and $rel -notmatch '^utility[\\/]') { $tickedNames[[IO.Path]::GetFileNameWithoutExtension($rel)] = $true }
        }
    }
    $loose = @($loose | Where-Object { -not $wanted.ContainsKey($_.Rel.ToLower()) -and -not $tickedNames.ContainsKey($_.File.BaseName.ToLower()) })
    if ($loose.Count -eq 0) { return @() }

    # --- which library script each of the rest belongs to
    $byRel = @{}
    $byName = @{}
    $looseNames = @{}
    foreach ($x in $loose) { $looseNames[$x.File.BaseName.ToLower()] = $true }
    foreach ($item in $allItems) {
        if ($tickedKeys.ContainsKey($item.Key)) { continue }
        # only a script with one of those names can be the one, so the others needn't be looked into
        $maybe = $looseNames.ContainsKey($item.Key.ToLower())
        if (-not $maybe) {
            $names = if ($item.Loose) { @([IO.Path]::GetFileNameWithoutExtension($item.Path).ToLower()) } else { @(MPL-LuaNames $item.Path) }
            foreach ($name in $names) { if ($looseNames.ContainsKey($name)) { $maybe = $true; break } }
        }
        if (-not $maybe) { continue }
        if (-not $item.Loose -and -not (MPL-PackageRoot $item.Path)) { continue }
        foreach ($f in (MPL-PackageFiles $s $item '*.lua')) {
            $rel = $f.Rel.ToLower()
            if (-not $rel.EndsWith('.lua') -or $rel -match '^utility[\\/]') { continue }
            $name = [IO.Path]::GetFileNameWithoutExtension($rel)
            if (-not $byRel.ContainsKey($rel))   { $byRel[$rel] = $item }
            if (-not $byName.ContainsKey($name)) { $byName[$name] = $item }
        }
        if (-not $byName.ContainsKey($item.Key)) { $byName[$item.Key] = $item }
    }

    $found = [ordered]@{}
    foreach ($x in $loose) {
        $rel = $x.Rel.ToLower()
        $name = $x.File.BaseName.ToLower()
        $item = $byRel[$rel]
        if (-not $item) { $item = $byName[$name] }
        if (-not $item) { continue }

        $files = @($x.Rel)
        $relDir = Split-Path -Parent $x.Rel
        $with = @(MPL-IconFiles $x.File.DirectoryName $x.File.BaseName | ForEach-Object { Join-Path $relDir $_.Name })
        $resources = Join-Path (Join-Path $scripts 'ScriptResources') $x.File.BaseName
        if (Test-Path -LiteralPath $resources) {
            $with += @(Get-ChildItem -LiteralPath $resources -Recurse -File |
                       ForEach-Object { $_.FullName.Substring($scripts.Length).TrimStart('\', '/') })
        }
        foreach ($w in $with) {
            if (-not $rec.Files.ContainsKey($w.ToLower()) -and -not $wanted.ContainsKey($w.ToLower())) { $files += $w }
        }
        if (-not $found.Contains($item.Key)) {
            $found[$item.Key] = [pscustomobject]@{ Key = $item.Key; Name = $item.Name; Item = $item; Scripts = @() }
        }
        $found[$item.Key].Scripts += [pscustomobject]@{ Rel = $x.Rel; Files = $files }
    }
    return @($found.Values | Sort-Object Name)
}

# Move out: into <Custom Content Folder>\Scripts To Delete\unticked <date>\, laid out as they were
# in Moho's scripts folder, so they can be put back. Nothing is deleted. Returns how many scripts moved.
function MPL-MoveOut($s, $scriptList) {
    $scripts = MPL-ScriptsFolder $s
    $folderName = 'unticked {0:yyyy-MM-dd HHmmss}' -f (Get-Date)
    $target = Join-Path (Join-Path $s.ContentFolder 'Scripts To Delete') $folderName
    $base = $target                        # never on top of a file moved there a moment ago
    $number = 2
    while (@($scriptList | ForEach-Object { $_.Files } | Where-Object { Test-Path -LiteralPath (Join-Path $target $_) }).Count -gt 0) {
        $target = "$base ($number)"
        $number++
    }
    $moved = @()
    foreach ($one in $scriptList) {
        try {
            foreach ($rel in $one.Files) {                      # the .lua first: if it's held, its icons stay with it
                $from = Join-Path $scripts $rel
                if (-not (Test-Path -LiteralPath $from)) { continue }
                $to = Join-Path $target $rel
                $parent = Split-Path -Parent $to
                if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
                MPL-Retry { Move-Item -LiteralPath $from -Destination $to -ErrorAction Stop } "Moving $(Split-Path -Leaf $rel)" 4
                MPL-Log "Moved out of Moho: $rel  ->  $to"
            }
            $moved += $one
        } catch {
            MPL-Warn "Couldn't move '$($one.Rel)' out of Moho, so it may still load: $($_.Exception.Message)"
        }
    }
    if ($moved.Count -eq 0) { return 0 }
    $word = 'scripts'
    if ($moved.Count -eq 1) { $word = 'script' }
    MPL-Note "Moved $($moved.Count) $word out of Moho. To get them back, look in:`n$target"

    # A line someone typed into Moho's tool list by hand isn't the launcher's to change, so say so
    $listPath = Join-Path (Join-Path $scripts 'tool') '_tool_list.txt'
    if (Test-Path -LiteralPath $listPath) {
        $format = MPL-ReadLines $listPath
        $theirs = MPL-StripOurs $format.Lines (MPL-LoadRecord)
        foreach ($one in $moved) {
            if ($one.Rel -notmatch '^tool[\\/]') { continue }
            $name = [IO.Path]::GetFileNameWithoutExtension($one.Rel)
            if (@($theirs | Where-Object { $_ -match ('^\s*(tool|button)\s+' + [regex]::Escape($name) + '(\s|$)') }).Count -gt 0) {
                MPL-Note "'$name' still has a line in Moho's _tool_list.txt that the launcher didn't write, so it's left there."
            }
        }
    }
    return $moved.Count
}

# Adopt: the launcher looks after these from now on, so unticking them works. A copy that matches the
# library is simply taken over. One that differs is left for MPL-Apply, which asks which version to
# use (#10). One in a different place from the library's version is moved out, or Moho would load both.
# The caller ticks them.
function MPL-AdoptUnticked($s, $strays) {
    $elsewhere = @()
    foreach ($stray in $strays) {
        $package = @(MPL-PackageFiles $s $stray.Item)
        $inPackage = @{}
        foreach ($f in $package) { $inPackage[$f.Rel.ToLower()] = $f }
        $same = @()
        foreach ($one in $stray.Scripts) {
            if (-not $inPackage.ContainsKey($one.Rel.ToLower())) { $elsewhere += $one; continue }
            foreach ($rel in $one.Files) { if ($inPackage.ContainsKey($rel.ToLower())) { $same += $inPackage[$rel.ToLower()] } }
        }
        if ($same.Count -gt 0) { MPL-Adopt $s $stray.Name $same $stray.Key }
        MPL-Log "Adopted: '$($stray.Name)' is ticked, and the launcher looks after it now."
    }
    if ($elsewhere.Count -gt 0) { [void](MPL-MoveOut $s $elsewhere) }
}

# Keep: they stay in Moho as they are, and the launcher doesn't ask about these files again.
function MPL-KeepUnticked($s, $strays) {
    $leaveAlone = New-Object System.Collections.Generic.List[string]
    foreach ($r in (MPL-Flatten $s.LeaveAlone)) { $leaveAlone.Add($r) }
    foreach ($stray in $strays) {
        foreach ($one in $stray.Scripts) {
            if (-not $leaveAlone.Contains($one.Rel.ToLower())) { $leaveAlone.Add($one.Rel.ToLower()) }
        }
        MPL-Log "Kept: '$($stray.Name)' stays in Moho though it isn't ticked."
    }
    $s.LeaveAlone = $leaveAlone.ToArray()
    MPL-SaveSettings $s
}


# ==========================================================================
#  Tools-panel groups  (scripts\tool\_tool_list.txt)
# ==========================================================================
#  toolbar.json lists which group each add-on tool sits in, in order
#  (edited with Sort toolbar...). The launcher writes those tools into
#  Moho's tool list inside marked blocks, so they can be taken out exactly.

function MPL-LoadToolbarMap {
    $map = [ordered]@{}
    if (-not (Test-Path -LiteralPath $MPL.Toolbar)) { return $map }
    try {
        $json = MPL-ReadJson $MPL.Toolbar
        # MPL-Flatten already returns a plain list of names. (Wrapping it in @() nested the list,
        # so a group with two or more tools matched none of them: issue #3.)
        foreach ($g in $json.Groups) { $map[[string]$g.Name] = MPL-Flatten $g.Tools }

        # A tool can sit in one group only. If an older save put it in several, the last one wins
        # (that's the one Sort toolbar shows).
        $finalGroup = @{}
        foreach ($group in $map.Keys) { foreach ($tool in $map[$group]) { $finalGroup[$tool.ToLower()] = $group } }
        foreach ($group in @($map.Keys)) {
            $map[$group] = [string[]]@($map[$group] | Where-Object { $finalGroup[$_.ToLower()] -eq $group } | Select-Object -Unique)
        }
    } catch {
        MPL-Warn "toolbar.json could not be read: tools stay in Moho's Other group."
    }
    return $map
}

function MPL-SaveToolbarMap($map) {
    MPL-EnsureFolderOf $MPL.Toolbar
    $groups = @()
    foreach ($name in $map.Keys) { $groups += [pscustomobject]@{ Name = $name; Tools = @($map[$name]) } }
    $out = [pscustomobject]@{ Note = 'Tools-panel groups for add-on tools. Edit with Sort toolbar.'; Groups = $groups }
    MPL-WriteText $MPL.Toolbar ($out | ConvertTo-Json -Depth 5)
}

# A group name Moho's list can hold: letters, digits, - and _ only.
# (A quote, = or bracket would break the line Moho reads.)
function MPL-GroupName([string]$name) {
    $clean = ($name.Trim() -replace '[^A-Za-z0-9_-]+', '-').Trim('-')
    return $clean
}

# The group names in a tool list
function MPL-ListGroups([string[]]$lines) {
    $out = @()
    foreach ($line in $lines) {
        if ($line -match '^\s*group\s+MOHO\.Localize\("/Tools/Group/[^=]*=([^"]*)"\)') { $out += $Matches[1] }
    }
    return $out
}

# 'tool' if the script works on the canvas (it handles mouse clicks), otherwise 'button'
function MPL-ToolKind([string]$path) {
    if ([IO.File]::ReadAllText($path).IndexOf('OnMouseDown', [StringComparison]::OrdinalIgnoreCase) -ge 0) { return 'tool' }
    return 'button'
}

# A tool list without the lines the launcher added:
#  - the lines listed in the record (ToolListAdded), and the blank line before a group it added
#  - blocks between the 1.0.0 markers  /* Moho Power Launcher: begin */ ... end */
function MPL-StripOurs([string[]]$lines, $rec) {
    $added = New-Object 'System.Collections.Generic.HashSet[string]'
    if ($rec) { foreach ($line in $rec.ToolListAdded) { [void]$added.Add($line) } }

    $out = New-Object System.Collections.Generic.List[string]
    $insideMarkers = $false
    foreach ($line in $lines) {
        if ($line.Trim() -eq $MPL.TBBegin) { $insideMarkers = $true;  continue }
        if ($line.Trim() -eq $MPL.TBEnd)   { $insideMarkers = $false; continue }
        if ($insideMarkers) { continue }
        if ($added.Contains($line)) {
            $isGroup = $line -match '^\s*group\s'
            if ($isGroup -and $out.Count -gt 0 -and $out[$out.Count - 1] -eq '') { $out.RemoveAt($out.Count - 1) }
            continue
        }
        $out.Add($line)
    }
    return ,($out.ToArray())
}

# Is the tool list the launcher's own copy, unchanged since it wrote it? Only then may it delete it.
function MPL-ToolListIsOurs($rec, [string]$listPath) {
    if (-not $rec.ToolListCreated) { return $false }
    if (-not (Test-Path -LiteralPath $listPath)) { return $true }
    if (-not $rec.ToolListHash) { return $true }                # record from before the hash was kept
    return ((MPL-Hash $listPath) -eq $rec.ToolListHash)
}

# Rebuild scripts\tool\_tool_list.txt: your own list (or Moho's built-in one) plus the
# add-on tools in their groups. Lines are written exactly the way Moho's own list writes them
# (no comment markers): into the end of a group Moho already has, or as a new group at the end
# of the list after a blank line. Every added line is kept in the record so it can be taken out
# exactly. Your own lines are never changed.
function MPL-ToolbarApply($s) {
    MPL-UseShared $s.ContentFolder
    $toolDir = Join-Path (MPL-ScriptsFolder $s) 'tool'
    $listPath = Join-Path $toolDir '_tool_list.txt'
    $rec = MPL-LoadRecord

    # --- the starting list
    if (Test-Path -LiteralPath $listPath) {
        $ours = MPL-ToolListIsOurs $rec $listPath
        if ($rec.ToolListCreated -and -not $ours) {
            MPL-Log "You edited the tool list the launcher made, so it's yours now: it won't be deleted."
        }
        $created = $ours
        $format = MPL-ReadLines $listPath
        $baseLines = MPL-StripOurs $format.Lines $rec
    } else {
        $builtIn = MPL-BuiltInToolList $s
        if (-not $builtIn) { return "Toolbar: Moho's tool list not found - add-on tools stay in Other." }
        $created = $true
        $format = MPL-ReadLines $builtIn
        $baseLines = $format.Lines
    }

    # --- add-on tools: .lua files in scripts\tool that the list doesn't already name
    $listed = @{}
    foreach ($line in $baseLines) {
        if ($line -match '^\s*(tool|button)\s+(\S+)') { $listed[$Matches[2].ToLower()] = $true }
    }
    $addOns = @{}
    if (Test-Path -LiteralPath $toolDir) {
        foreach ($f in (Get-ChildItem -LiteralPath $toolDir -Filter '*.lua' -File)) {
            $k = $f.BaseName.ToLower()
            if (-not $listed.ContainsKey($k)) { $addOns[$k] = $f }
        }
    }

    # --- which group each one goes in: toolbar.json first, then AutoGroups by name prefix
    $map = MPL-LoadToolbarMap
    $placed = @{}
    $groups = [ordered]@{}
    function Add-ToGroup([string]$group, $file) {
        $name = MPL-GroupName $group                 # a name Moho's list can hold
        if (-not $name) { $name = 'AddOns' }
        if (-not $groups.Contains($name)) { $groups[$name] = New-Object System.Collections.Generic.List[object] }
        $groups[$name].Add($file)
        $placed[$file.BaseName.ToLower()] = $true
    }
    foreach ($group in $map.Keys) {
        foreach ($tool in $map[$group]) {
            $k = $tool.ToLower()
            if ($addOns.ContainsKey($k) -and -not $placed.ContainsKey($k)) { Add-ToGroup $group $addOns[$k] }
        }
    }
    foreach ($prefix in $s.AutoGroups.Keys) {
        foreach ($k in ($addOns.Keys | Sort-Object)) {
            if (-not $placed.ContainsKey($k) -and $k.StartsWith($prefix.ToLower())) {
                Add-ToGroup ([string]$s.AutoGroups[$prefix]) $addOns[$k]
            }
        }
    }

    # --- add the lines
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($line in $baseLines) { $lines.Add($line) }
    $existingGroups = MPL-ListGroups $baseLines
    $added = New-Object System.Collections.Generic.List[string]
    $count = 0
    $newGroups = @()
    foreach ($group in $groups.Keys) {
        $entries = @($groups[$group] | ForEach-Object { "$(MPL-ToolKind $_.FullName)`t$($_.BaseName)`t..." })
        $count += $entries.Count
        foreach ($e in $entries) { $added.Add($e) }

        if ($existingGroups -contains $group) {
            # at the end of that group's tools: before the next group, and before any blank lines
            $start = -1
            $groupPattern = '^\s*group\s+MOHO\.Localize\("/Tools/Group/[^=]*=' + [regex]::Escape($group) + '"\)'
            for ($i = 0; $i -lt $lines.Count; $i++) {
                if ($lines[$i] -match $groupPattern) { $start = $i; break }
            }
            $end = $lines.Count
            for ($i = $start + 1; $i -lt $lines.Count; $i++) {
                if ($lines[$i] -match '^\s*group\s') { $end = $i; break }
            }
            while ($end - 1 -gt $start -and $lines[$end - 1].Trim() -eq '') { $end-- }
            foreach ($e in $entries) { $lines.Insert($end, $e); $end++ }
        } else {
            # a new group at the end, after a blank line - the same way Moho's list does it
            $header = 'group MOHO.Localize("/Tools/Group/' + $group + '=' + $group + '")'
            $added.Add($header)
            $lines.Add('')
            $lines.Add($header)
            foreach ($e in $entries) { $lines.Add($e) }
            $newGroups += $group
        }
    }

    # --- nothing to add, and the list is only the launcher's copy: delete it, so Moho uses its own again
    if ($count -eq 0 -and $created) {
        if (Test-Path -LiteralPath $listPath) { [void](MPL-RemoveWithRetry $listPath) }
        if ($rec.Dirs.Contains('tool') -and (MPL-RemoveIfEmpty $toolDir)) { [void]$rec.Dirs.Remove('tool') }
        $rec.ToolListCreated = $false
        $rec.ToolListHash = ''
        $rec.ToolListAdded.Clear()
        MPL-SaveRecord $rec
        return 'Toolbar: no add-on tools to sort.'
    }

    if (-not (Test-Path -LiteralPath $toolDir)) { New-Item -ItemType Directory -Path $toolDir -Force | Out-Null }
    # the same as last time: nothing to write
    $before = $null
    if (Test-Path -LiteralPath $listPath) { $before = MPL-ReadLines $listPath }
    $same = $before -and (($before.Lines -join "`n") -ceq ($lines -join "`n")) -and ($rec.ToolListCreated -eq $created) -and
            ((@($rec.ToolListAdded) -join "`n") -ceq (@($added) -join "`n"))
    if (-not $same) {
        MPL-WriteLines $listPath $lines $format
        $rec.ToolListCreated = $created
        $rec.ToolListHash = ''
        if ($created) { $rec.ToolListHash = MPL-Hash $listPath }
        $rec.ToolListAdded.Clear()
        foreach ($a in $added) { $rec.ToolListAdded.Add($a) }
        MPL-SaveRecord $rec
    }

    if ($newGroups.Count -gt 0) { MPL-Log ("Toolbar: new groups written: " + ($newGroups -join ', ')) }
    $leftInOther = @($addOns.Keys | Where-Object { -not $placed.ContainsKey($_) }).Count
    return "Toolbar: $count add-on tools in $($groups.Count) groups; $leftInOther left in Other."
}

# Undo the toolbar changes: delete the list if it's the launcher's own unchanged copy,
# otherwise take out just the lines the launcher added.
function MPL-ToolbarRestore($s, $rec) {
    $listPath = Join-Path (Join-Path (MPL-ScriptsFolder $s) 'tool') '_tool_list.txt'
    if (Test-Path -LiteralPath $listPath) {
        if (MPL-ToolListIsOurs $rec $listPath) {
            [void](MPL-RemoveWithRetry $listPath)
        } else {
            $format = MPL-ReadLines $listPath
            MPL-WriteLines $listPath (MPL-StripOurs $format.Lines $rec) $format
        }
    }
    $rec.ToolListCreated = $false
    $rec.ToolListHash = ''
    $rec.ToolListAdded.Clear()
}


# ==========================================================================
#  Only one launcher at a time
# ==========================================================================

# True while a launcher window is open (used by Setup)
function MPL-LauncherRunning {
    $mutex = $null
    if ([System.Threading.Mutex]::TryOpenExisting($MPL.MutexName, [ref]$mutex)) {
        $mutex.Dispose()
        return $true
    }
    return $false
}


# ==========================================================================
#  Search  (issue #9: the launcher and Sort toolbar)
# ==========================================================================
#  Each script gets one line of lower-case text to search: its launcher name, column, folder
#  name, file names, toolbar group, and the name and description Moho shows for it (read from
#  the script's UILabel and Description). Reading every .lua file is the slow part, so what
#  each file gave is kept in search-cache.json and read again only when the file changes.

# The name and description a Moho script gives itself
function MPL-ScriptDescription([string]$path) {
    $out = @()
    try { $text = [System.IO.File]::ReadAllText($path) } catch { return '' }
    $found = [regex]::Matches($text, ':(?:Description|UILabel)\s*\(\s*\)\s*return\s+([^\r\n]+)')
    foreach ($m in $found) {
        foreach ($q in [regex]::Matches($m.Groups[1].Value, '"((?:[^"\\]|\\.)*)"')) {
            $v = $q.Groups[1].Value
            if ($v -match '^/[^=]*=(.*)$') { $v = $Matches[1] }      # MOHO.Localize("/Scripts/.../Description=Text")
            if ($v.Trim()) { $out += $v.Trim() }
        }
    }
    return (($out | Select-Object -Unique) -join ' ')
}

# Key -> searchable text, for every item in the library
function MPL-SearchIndex($s, $items) {
    $cacheFile = Join-Path $MPL.DataDir 'search-cache.json'
    $old = @{}
    if (Test-Path -LiteralPath $cacheFile) {
        try { foreach ($p in (MPL-ReadJson $cacheFile).PSObject.Properties) { $old[$p.Name] = $p.Value } } catch {}
    }
    $toolGroup = @{}
    try {
        $map = MPL-LoadToolbarMap
        foreach ($g in $map.Keys) { foreach ($t in $map[$g]) { $toolGroup[$t.ToLower()] = $g } }
    } catch {}

    $new = @{}
    $changed = $false
    $index = @{}
    foreach ($item in $items) {
        $words = New-Object System.Collections.Generic.List[string]
        $words.Add([string]$item.Name); $words.Add([string]$item.Group); $words.Add((Split-Path $item.Path -Leaf))
        $files = @()
        try {
            if ($item.Loose) { $files = @(Get-Item -LiteralPath $item.Path) }
            else { $files = @(MPL-FilesIn $item.Path) }
        } catch {}
        foreach ($file in $files) {
            if ($file.Name -eq $MPL.Label) { continue }
            $words.Add($file.Name)
            if ($file.Extension -ne '.lua') { continue }
            $stem = $file.BaseName.ToLower()
            if ($toolGroup.ContainsKey($stem)) { $words.Add($toolGroup[$stem]) }
            $stamp = "$($file.Length)|$($file.LastWriteTimeUtc.Ticks)"
            $cached = $old[$file.FullName]
            if ($cached -and $cached.Stamp -eq $stamp) {
                $text = [string]$cached.Text
            } else {
                $text = MPL-ScriptDescription $file.FullName
                $changed = $true
            }
            $new[$file.FullName] = [pscustomobject]@{ Stamp = $stamp; Text = $text }
            if ($text) { $words.Add($text) }
        }
        $index[$item.Key] = ($words -join ' ').ToLower()
    }
    if ($changed -or $old.Count -ne $new.Count) {
        try { MPL-EnsureDataDir; MPL-WriteText $cacheFile ($new | ConvertTo-Json -Depth 3 -Compress) } catch {}
    }
    return $index
}

# What was typed, as @{ Want; Not }: words must all appear (any order, part words count);
# -word hides matches; "two words" matches the phrase. Capital letters don't matter.
function MPL-ParseSearch([string]$typed) {
    $want = @(); $not = @()
    foreach ($m in [regex]::Matches(([string]$typed).ToLower(), '(-?)"([^"]*)"?|(\S+)')) {
        if ($m.Groups[3].Success) {
            $t = $m.Groups[3].Value
            if ($t.Length -gt 1 -and $t.StartsWith('-')) { $not += $t.Substring(1) } elseif ($t -ne '-') { $want += $t }
        } else {
            $t = $m.Groups[2].Value.Trim()
            if (-not $t) { continue }
            if ($m.Groups[1].Value -eq '-') { $not += $t } else { $want += $t }
        }
    }
    return @{ Want = $want; Not = $not }
}

function MPL-SearchMatch([string]$text, $search) {
    foreach ($w in $search.Want) { if (-not $text.Contains($w)) { return $false } }
    foreach ($w in $search.Not)  { if ($text.Contains($w)) { return $false } }
    return $true
}


# ==========================================================================
#  Hide/Show...
# ==========================================================================
#  A hidden script stays in the library but isn't shown in the launcher, so it isn't installed
#  either: if it was ticked, the next Launch Moho takes its files out of Moho (only the files
#  the launcher put there). Showing it again brings it back, unticked.

# Save which scripts are hidden. Returns the keys that were ticked and are now hidden.
function MPL-SaveHidden($s, $hiddenKeys) {
    $flat = MPL-Flatten $hiddenKeys                       # (a plain list: don't pipe it whole)
    $hidden = [string[]]@($flat | Where-Object { $_ } | Sort-Object -Unique)
    $selected = MPL-Flatten $s.Selected
    $wasTicked = [string[]]@($selected | Where-Object { $hidden -contains $_ })
    $s.Hidden = $hidden
    $s.Selected = [string[]]@($selected | Where-Object { $hidden -notcontains $_ })
    MPL-SaveSettings $s
    return $wasTicked                                     # callers wrap it in @()
}

# The warning before a script is deleted for good (launcher trash can, Hide window): Burn It! / Cancel.
function MPL-ConfirmDelete($item, $owner) {
    $ask = New-Object System.Windows.Forms.Form
    $ask.Text = 'Delete script'
    $ask.StartPosition = 'CenterParent'
    $ask.FormBorderStyle = 'FixedDialog'
    $ask.MaximizeBox = $false
    $ask.MinimizeBox = $false
    $ask.TopMost = $true
    $ask.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)
    $ask.ClientSize = New-Object System.Drawing.Size(500, 220)
    if ($owner -and $owner.Icon) { $ask.Icon = $owner.Icon }

    $what = 'folder'
    if ($item.Loose) { $what = 'file' }
    $text = New-Object System.Windows.Forms.Label
    $text.Text = "Delete '$($item.Name)' for good?`n`n" +
                 "This deletes the $what`n   $(Split-Path $item.Path -Leaf)`n" +
                 "from your library:`n   $(Split-Path $item.Path -Parent)`n`n" +
                 "It can't be undone. Its files come out of Moho at the next Launch Moho."
    $text.Location = New-Object System.Drawing.Point(16, 12)
    $text.Size = New-Object System.Drawing.Size(468, 150)
    $text.AutoEllipsis = $true
    $yes = New-Object System.Windows.Forms.Button
    $yes.Text = 'Burn It!'
    $yes.Size = New-Object System.Drawing.Size(110, 32)
    $yes.Location = New-Object System.Drawing.Point(258, 172)
    $yes.Font = New-Object System.Drawing.Font('Segoe UI', 9.5, [System.Drawing.FontStyle]::Bold)
    $yes.ForeColor = [System.Drawing.Color]::DarkRed
    $yes.DialogResult = 'OK'
    $no = New-Object System.Windows.Forms.Button
    $no.Text = 'Cancel'
    $no.Size = New-Object System.Drawing.Size(110, 32)
    $no.Location = New-Object System.Drawing.Point(374, 172)
    $no.DialogResult = 'Cancel'
    $ask.Controls.AddRange(@($text, $yes, $no))
    $ask.CancelButton = $no                           # Esc cancels; no AcceptButton, so Enter alone never deletes
    $ask.Add_Shown({ [void]$no.Focus() })             # Cancel has the focus
    if ($owner) { $answer = $ask.ShowDialog($owner) } else { $answer = $ask.ShowDialog() }
    $ask.Dispose()
    return ($answer -eq 'OK')
}

# Delete one script from the library for good (trash can, right-click Delete, or Hide > Delete...; after Burn It!).
# It's unticked and unhidden; the next Launch Moho takes the files the launcher put in Moho out
# (as for any unticked script). A file you edited in Moho stays there, yours.
function MPL-DeleteFromLibrary($s, $item) {
    if (-not $item.Path -or -not (MPL-SameFolder (Split-Path $item.Path -Parent) $s.MasterFolder)) {
        throw "'$($item.Path)' isn't in your script library."
    }
    $path = $item.Path
    if (Test-Path -LiteralPath $path) {
        MPL-Retry { Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction Stop } "Deleting $(Split-Path $path -Leaf)"
    }
    $s.Selected = [string[]]@((MPL-Flatten $s.Selected) | Where-Object { $_ -ne $item.Key })
    $s.Hidden   = [string[]]@((MPL-Flatten $s.Hidden) | Where-Object { $_ -ne $item.Key })
    MPL-SaveSettings $s
    MPL-Log "Deleted from the library (for good): $($item.Name)  $path"
    MPL-SaveLog
}
