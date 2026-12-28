# 1.3.1 tests: the speed changes must not change what the launcher does.
$ErrorActionPreference = 'Stop'
$Root = Join-Path ([IO.Path]::GetTempPath()) ('mplspeed_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $Root | Out-Null
$env:LOCALAPPDATA = Join-Path $Root 'lad'; $env:APPDATA = Join-Path $Root 'ad'
. (Join-Path $PSScriptRoot '../app/MPL-Common.ps1')
$script:fails = 0
function Check([string]$what, [bool]$ok) { if ($ok) { Write-Host "  PASS  $what" } else { Write-Host "  FAIL  $what"; $script:fails++ } }
$Old = [DateTime]::UtcNow.AddDays(-3)
function Put([string]$p, [string]$t, $when = $Old) { New-Item -ItemType Directory (Split-Path -Parent $p) -Force | Out-Null; [IO.File]::WriteAllText($p, $t); [IO.File]::SetLastWriteTimeUtc($p, $when) }
function In-Moho($rel) { $p = Join-Path $Scripts $rel; if (Test-Path -LiteralPath $p) { [IO.File]::ReadAllText($p) } else { $null } }
function Load { $x = MPL-LoadSettings; $x.MohoPath = $Moho; $x.ContentFolder = $Content; $x.MasterFolder = $Lib; return $x }
function Launch([string[]]$keys) {                         # a new launcher: nothing remembered in memory
    $script:MPLHashes = $null
    $S = Load
    MPL-Apply $S @(MPL-ReadMaster $S | Where-Object { $keys -contains $_.Key })
}
$Moho = Join-Path $Root 'Moho/Moho.exe'; Put $Moho ''
Put (Join-Path $Root 'Moho/Resources/Support/Scripts/Tool/_tool_list.txt') "group MOHO.Localize(`"/Tools/Group/Draw=Draw`")`r`ntool`tlm_x`t...`r`n"
$Content = Join-Path $Root 'content'; $Scripts = Join-Path $Content 'scripts'; $Lib = Join-Path $Content 'scripts master folder'
$sfx = '_for-moho-install-script-command'
Put (Join-Path $Lib "one$sfx/tool/one.lua") '-- one v1'
Put (Join-Path $Lib "two$sfx/wrapper/tool/two.lua") '-- two v1'
for ($i = 1; $i -le 300; $i++) { Put (Join-Path $Lib "two$sfx/wrapper/ScriptResources/two/p$i.png") "picture $i" }

Write-Host '== fingerprints'
$a = Join-Path $Root 'a.txt'; Put $a 'hello'
Check 'same as Get-FileHash' ((MPL-Hash $a) -ceq (Get-FileHash $a -Algorithm SHA256).Hash)
Put $a 'jello'  $Old.AddSeconds(1)
Check 'same size, new time: read again' ((MPL-Hash $a) -ceq (Get-FileHash $a).Hash)
Put $a 'longer' $Old.AddSeconds(1)
Check 'same time, new size: read again' ((MPL-Hash $a) -ceq (Get-FileHash $a).Hash)
Put $a 'now 1' ([DateTime]::UtcNow); [void](MPL-Hash $a); Put $a 'now 2' ([IO.File]::GetLastWriteTimeUtc($a))
Check 'a file changed a moment ago is never trusted' ((MPL-Hash $a) -ceq (Get-FileHash $a).Hash)
$threw = $false; try { [void](MPL-Hash (Join-Path $Root 'none.txt')) } catch { $threw = $true }
Check 'a missing file is still an error' $threw

Write-Host '== installing'
$r = Launch @('one', 'two')
Check 'everything copied' ($r -like 'Scripts: 302 added, 0 already in place, 0 removed*')
Check 'no notes left behind' (-not (Test-Path -LiteralPath $MPL.Journal))
$stamp = [IO.File]::GetLastWriteTimeUtc($MPL.Record); Start-Sleep -Milliseconds 30
$r = Launch @('one', 'two')
Check 'nothing to do the second time' ($r -like 'Scripts: 0 added, 302 already in place, 0 removed*')
Check 'and the record is not written again' ([IO.File]::GetLastWriteTimeUtc($MPL.Record) -eq $stamp)

Write-Host '== updates and edits'
Put (Join-Path $Lib "one$sfx/tool/one.lua") '-- one v2' $Old.AddHours(1)
[void](Launch @('one', 'two'))
Check 'new library version installed (same size)' ((In-Moho 'tool/one.lua') -eq '-- one v2')
Put (Join-Path $Lib "one$sfx/tool/one.lua") '-- one v3, older date' $Old.AddDays(-30)
[void](Launch @('one', 'two'))
Check 'a library version with an older date too' ((In-Moho 'tool/one.lua') -eq '-- one v3, older date')
Put (Join-Path $Scripts 'tool/one.lua') '-- my edit in Moho' ([DateTime]::UtcNow)
[void](Launch @('one', 'two'))
Check 'an edit in Moho is saved to the library' ([IO.File]::ReadAllText((Join-Path $Lib "one$sfx/tool/one.lua")) -eq '-- my edit in Moho')
Check 'and stays in Moho' ((In-Moho 'tool/one.lua') -eq '-- my edit in Moho')
Check 'the old library copy is backed up' (@(Get-ChildItem (Join-Path $Lib '_backups') -Recurse -File | Where-Object { [IO.File]::ReadAllText($_.FullName) -eq '-- one v3, older date' }).Count -eq 1)
Remove-Item -LiteralPath (Join-Path $Scripts 'ScriptResources/two/p5.png')
[void](Launch @('one', 'two'))
Check 'a deleted file comes back' ((In-Moho 'ScriptResources/two/p5.png') -eq 'picture 5')

Write-Host '== stopping half way'
[void](Launch @('one'))
Check 'unticked: all of it is gone' ($null -eq (In-Moho 'tool/two.lua') -and -not (Test-Path (Join-Path $Scripts 'ScriptResources')))
$realCopy = ${function:MPL-CopyMany}
function MPL-CopyMany([string[]]$from, [string[]]$to, $entries) { [void](& $realCopy $from[0..49] $to[0..49] $entries[0..49]); throw 'crash' }
try { [void](Launch @('one', 'two')) } catch {}
Set-Item function:MPL-CopyMany $realCopy
$there = @(Get-ChildItem $Scripts -Recurse -File).Count
Check 'the crash left some files in Moho' ($there -eq 51)
Check 'and notes about them' (Test-Path -LiteralPath $MPL.Journal)
[IO.File]::AppendAllText($MPL.Journal, "tool\cut off")
$r = Launch @('one')
Check 'the next launch knows they are its own and takes them out' (@(Get-ChildItem $Scripts -Recurse -File).Count -eq 1 -and $r -like '*50 removed*')
Check 'notes cleared' (-not (Test-Path -LiteralPath $MPL.Journal))
[IO.File]::WriteAllText($MPL.Journal, "C:\another\installed.json`r`ntool\one.lua`t$('A' * 64)`tX`tx`r`n")
Check "another folder's notes are ignored" ((MPL-LoadRecord).Files.Count -eq 1)
Remove-Item -LiteralPath $MPL.Journal
[IO.File]::WriteAllText($MPL.HashCache, "rubbish`tx`r`n`0`0")
Check 'a damaged fingerprint file does no harm' ((Launch @('one')) -like '*1 already in place, 0 removed*')

Write-Host '== many at once, and one at a time'
Check 'the quick way is available here' (MPL-ManyReady)
$quick = Launch @('one', 'two'); $files = @(Get-ChildItem $Scripts -Recurse -File | ForEach-Object { $_.Name + [IO.File]::ReadAllText($_.FullName) } | Sort-Object) -join '|'
[void](Launch @('one')); $script:MPLManyReady = $false
$slow = Launch @('one', 'two'); $same = @(Get-ChildItem $Scripts -Recurse -File | ForEach-Object { $_.Name + [IO.File]::ReadAllText($_.FullName) } | Sort-Object) -join '|'
Check 'both ways give the same summary' ($quick -eq $slow)
Check 'and the same files' ($files -ceq $same)
Check 'and know them next time' ((Launch @('one', 'two')) -like 'Scripts: 0 added, 302 already in place, 0 removed*')
$script:MPLManyReady = $null
$t = Join-Path $Root 'there.txt'; Put $t 'keep me'; $script:MPLManyReady = $null; [void](MPL-ManyReady)
$r = MPL-CopyMany @(1..6 | ForEach-Object { $a }) @(@($t) + @(2..6 | ForEach-Object { Join-Path $Root "c$_.txt" })) @(1..6 | ForEach-Object { @{ Rel = "c$_"; Hash = 'x'; Package = 'p'; Key = 'k' } })
Check 'never copies over a file' ($r[0] -and [IO.File]::ReadAllText($t) -eq 'keep me' -and -not $r[1])
Remove-Item -LiteralPath $MPL.Journal -ErrorAction SilentlyContinue
[void](Launch @('one'))

Write-Host '== toolbar'
$S = Load; $S.AutoGroups = @{ 'one' = 'AI' }
$first = MPL-ToolbarApply $S; $list = Join-Path $Scripts 'tool/_tool_list.txt'
$text = [IO.File]::ReadAllText($list); $stamp = [IO.File]::GetLastWriteTimeUtc($list); Start-Sleep -Milliseconds 30
$second = MPL-ToolbarApply $S
Check 'same result twice' ($first -eq $second -and [IO.File]::ReadAllText($list) -ceq $text)
Check 'not written when nothing changed' ([IO.File]::GetLastWriteTimeUtc($list) -eq $stamp)

Write-Host '== programs that start with Moho'
Put (Join-Path $Lib "one$sfx/ScriptResources/one/start_with_moho.vbs") "' hello"
Check 'not before it is installed' (@(MPL-StartersFor $S @(MPL-ReadMaster $S)).Count -eq 0)
[void](Launch @('one', 'two'))
$all = @(MPL-ReadMaster $S)
$start = @(MPL-StartersFor $S $all)
Check 'found in Moho''s scripts folder' ($start.Count -eq 1 -and $start[0].Path -eq (Join-Path (Join-Path $Scripts 'ScriptResources') 'one/start_with_moho.vbs'))
Check 'not when its script is unticked' (@(MPL-StartersFor $S @($all | Where-Object { $_.Key -eq 'two' })).Count -eq 0)

Remove-Item -LiteralPath $Root -Recurse -Force -ErrorAction SilentlyContinue
if ($script:fails) { Write-Host "$script:fails FAILED"; exit 1 } else { Write-Host 'ALL PASS' }
