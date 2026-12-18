# #14 tests: scripts that aren't ticked but are in Moho, put there by something else.
$ErrorActionPreference = 'Stop'
$Root = Join-Path ([IO.Path]::GetTempPath()) ('mpl14_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $Root | Out-Null
$env:LOCALAPPDATA = Join-Path $Root 'lad'; $env:APPDATA = Join-Path $Root 'ad'
. (Join-Path $PSScriptRoot '../app/MPL-Common.ps1')
$script:fails = 0
function Check([string]$what, [bool]$ok) { if ($ok) { Write-Host "  PASS  $what" } else { Write-Host "  FAIL  $what"; $script:fails++ } }
function Put([string]$p, [string]$t) { New-Item -ItemType Directory (Split-Path -Parent $p) -Force | Out-Null; [IO.File]::WriteAllText($p, $t) }
function Has($rel) { Test-Path -LiteralPath (Join-Path $Scripts $rel) }
function Load { $x = MPL-LoadSettings; $x.MohoPath = $Moho; $x.ContentFolder = $Content; $x.MasterFolder = $Lib; return $x }
function Keys($list) { (@($list | ForEach-Object { $_.Key }) | Sort-Object) -join ',' }
$Moho = Join-Path $Root 'Moho/Moho.exe'; Put $Moho ''
Put (Join-Path $Root 'Moho/Resources/Support/Scripts/Tool/_tool_list.txt') "group MOHO.Localize(`"/Tools/Group/Draw=Draw`")`r`ntool`tlm_x`t...`r`n"
$Content = Join-Path $Root 'content'; $Scripts = Join-Path $Content 'scripts'; $Lib = Join-Path $Content 'scripts master folder'
$sfx = '_for-moho-install-script-command'
foreach ($n in 'aa_on', 'bb_same', 'cc_diff', 'dd_keep', 'ee_moved', 'ff_out') {
    Put (Join-Path $Lib "$n$sfx/tool/$n.lua") "-- $n"
    Put (Join-Path $Lib "$n$sfx/tool/$n.png") 'png'
}
Put (Join-Path $Lib "bb_same$sfx/utility/bb_help.lua") '-- helper'
Put (Join-Path $Lib "gg_trio$sfx/tool/gg_one.lua") '-- 1'
Put (Join-Path $Lib "gg_trio$sfx/tool/gg_two.lua") '-- 2'
Put (Join-Path $Lib 'hh_broken/readme.txt') 'no script folders'
# strays, written straight into Moho's scripts folder
Put (Join-Path $Scripts 'tool/aa_on.lua') '-- aa_on'
Put (Join-Path $Scripts 'tool/bb_same.lua') '-- bb_same'; Put (Join-Path $Scripts 'tool/bb_same.png') 'png'
Put (Join-Path $Scripts 'utility/bb_help.lua') '-- helper'
Put (Join-Path $Scripts 'tool/cc_diff.lua') '-- edited by hand'
Put (Join-Path $Scripts 'tool/dd_keep.lua') '-- dd_keep'
Put (Join-Path $Scripts 'menu/Old/ee_moved.lua') '-- old menu version'
Put (Join-Path $Scripts 'tool/ff_out.lua') '-- my only copy'; Put (Join-Path $Scripts 'tool/ff_out.png') 'mine'
Put (Join-Path $Scripts 'ScriptResources/ff_out/pic.png') 'pic'
Put (Join-Path $Scripts 'tool/gg_one.lua') '-- 1'; Put (Join-Path $Scripts 'tool/gg_two.lua') '-- 2'
Put (Join-Path $Scripts 'tool/zz_unknown.lua') '-- not in the library'

$S = Load
$all = @(MPL-ReadMaster $S)
$on = @($all | Where-Object { $_.Key -eq 'aa_on' })
$script:MPLWarnings.Clear()
$found = @(MPL-FindUnticked $S $all $on)
Check 'finds every unticked stray' ((Keys $found) -eq 'bb_same,cc_diff,dd_keep,ee_moved,ff_out,gg_trio')
Check 'one row for a package with two scripts' (@(($found | Where-Object { $_.Key -eq 'gg_trio' }).Scripts).Count -eq 2)
Check 'a package with no script folders gives no new warning' ($script:MPLWarnings.Count -eq 0)
Check 'finding changes nothing' ((Has 'tool/ff_out.lua') -and (Has 'tool/bb_same.lua'))

Write-Host '== Keep'
MPL-KeepUnticked $S @($found | Where-Object { $_.Key -eq 'dd_keep' })
$S = Load
Check 'not asked about again' ((Keys (MPL-FindUnticked $S $all $on)) -notlike '*dd_keep*')
Check 'still in Moho' (Has 'tool/dd_keep.lua')

Write-Host '== Move out'
$n = MPL-MoveOut $S @($found | Where-Object { $_.Key -eq 'ff_out' -or $_.Key -eq 'gg_trio' } | ForEach-Object { $_.Scripts })
$bin = @(Get-ChildItem (Join-Path $Content 'Scripts To Delete') -Directory)
Check 'three scripts moved, into one folder' ($n -eq 3 -and $bin.Count -eq 1)
Check 'gone from Moho, icon and resources too' (-not (Has 'tool/ff_out.lua') -and -not (Has 'tool/ff_out.png') -and -not (Has 'ScriptResources/ff_out/pic.png'))
Check 'contents intact in Scripts To Delete' ((Get-Content -Raw (Join-Path $bin[0].FullName 'tool/ff_out.lua')) -eq '-- my only copy')
Check 'icon and resources went with it' ((Test-Path (Join-Path $bin[0].FullName 'tool/ff_out.png')) -and (Test-Path (Join-Path $bin[0].FullName 'ScriptResources/ff_out/pic.png')))
Check 'library untouched' (Test-Path (Join-Path $Lib "ff_out$sfx/tool/ff_out.lua"))

Write-Host '== Adopt'
$pick = @($found | Where-Object { 'bb_same', 'cc_diff', 'ee_moved' -contains $_.Key })
MPL-AdoptUnticked $S $pick
$rec = MPL-LoadRecord
Check 'matching copy taken over, with its icon' ($rec.Files.ContainsKey((Join-Path 'tool' 'bb_same.lua')) -and $rec.Files.ContainsKey((Join-Path 'tool' 'bb_same.png')))
Check 'shared helper in utility NOT taken over' (-not $rec.Files.ContainsKey((Join-Path 'utility' 'bb_help.lua')))
Check 'different copy not taken over silently' (-not $rec.Files.ContainsKey((Join-Path 'tool' 'cc_diff.lua')))
Check 'copy in another place moved out' (-not (Has 'menu/Old/ee_moved.lua'))
$chosen = $on + @($pick | ForEach-Object { $_.Item })
$script:MPLConflicts.Clear()
[void](MPL-Apply $S $chosen)
Check 'different copy: asks which version (#10)' ($script:MPLConflicts.Count -eq 1 -and $script:MPLConflicts[0].PackageKey -eq 'cc_diff')
Check 'library version of the moved one installed' (Has 'tool/ee_moved.lua')
[void](MPL-Replace $S $script:MPLConflicts.ToArray()); $script:MPLConflicts.Clear()
[void](MPL-ToolbarApply $S)
[void](MPL-Apply $S $on)
Check 'now unticking takes them all out' (-not (Has 'tool/bb_same.lua') -and -not (Has 'tool/cc_diff.lua') -and -not (Has 'tool/ee_moved.lua'))
Check 'shared helper still there' (Has 'utility/bb_help.lua')
Check 'nothing left to ask about' (@(MPL-FindUnticked $S $all $on).Count -eq 0)
Check 'script the library never saw is left to the adopt step' ((Has 'tool/zz_unknown.lua') -and @(MPL-FindMohoInstalled $S).Count -eq 1)

Write-Host '== hand-written tool-list line'
Put (Join-Path $Scripts 'tool/ff_out.lua') '-- again'
Put (Join-Path $Scripts 'tool/_tool_list.txt') "tool`tff_out`t...`r`n"
$script:MPLNotes.Clear()
[void](MPL-MoveOut $S @(@(MPL-FindUnticked $S $all $on) | ForEach-Object { $_.Scripts }))
Check 'the note says the line is left' (@($script:MPLNotes | Where-Object { $_ -like "*ff_out*_tool_list*" }).Count -eq 1)
Check 'the line is untouched' ((Get-Content -Raw (Join-Path $Scripts 'tool/_tool_list.txt')) -like '*ff_out*')

Write-Host '== moving the same script out several times in a row'
$script:MPLWarnings.Clear()
foreach ($n in 1..3) {
    Put (Join-Path $Scripts 'tool/ff_out.lua') "-- copy $n"
    [void](MPL-MoveOut $S @([pscustomobject]@{ Rel = 'tool/ff_out.lua'; Files = @('tool/ff_out.lua') }))
}
$kept = @(Get-ChildItem (Join-Path $Content 'Scripts To Delete') -Recurse -File -Filter 'ff_out.lua' | ForEach-Object { Get-Content -Raw $_.FullName })
Check 'every copy moved and kept' (-not (Has 'tool/ff_out.lua') -and @($kept | Where-Object { $_ -like '-- copy*' }).Count -eq 3 -and $script:MPLWarnings.Count -eq 0)
Remove-Item -Recurse -Force $Root
if ($script:fails) { Write-Host "$($script:fails) FAILED"; exit 1 } else { Write-Host 'ALL PASS' }
