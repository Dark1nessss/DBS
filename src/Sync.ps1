# Three-way sync: repo copy vs machine copy vs the hash recorded at last sync.

function Get-DbsAction {
    param(
        [AllowNull()][string]$RepoHash,
        [AllowNull()][string]$MachineHash,
        [AllowNull()][string]$StateHash
    )
    if ($RepoHash -eq $MachineHash) { return 'None' }
    if (-not $StateHash) {
        if (-not $RepoHash) { return 'Capture' }
        if (-not $MachineHash) { return 'Apply' }
        return 'Conflict'
    }
    $repoChanged = ($RepoHash -ne $StateHash)
    $machineChanged = ($MachineHash -ne $StateHash)
    if ($repoChanged -and $machineChanged) { return 'Conflict' }
    if ($machineChanged) { if (-not $MachineHash) { return 'Deleted' } else { return 'Capture' } }
    if (-not $RepoHash) { return 'Deleted' }
    return 'Apply'
}

function Get-DbsRelativeFiles {
    param([Parameter(Mandatory)][string]$Root)
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) { return @() }
    $rootFull = (Resolve-Path -LiteralPath $Root).ProviderPath
    @(Get-ChildItem -LiteralPath $rootFull -Recurse -File -Force | ForEach-Object {
        ($_.FullName.Substring($rootFull.Length).TrimStart('\', '/')) -replace '\\', '/'
    })
}

function Test-DbsExcluded {
    param([string]$Relative, [string[]]$Exclude)
    $name = Split-Path -Leaf $Relative
    foreach ($pat in @($Exclude | Where-Object { $_ })) {
        if ($Relative -like $pat -or $name -like $pat) { return $true }
    }
    return $false
}

function Get-DbsUnits {
    param([Parameter(Mandatory)]$Item)
    if ($Item.Type -eq 'Folder') {
        $rels = @(Get-DbsRelativeFiles $Item.MachinePath) + @(Get-DbsRelativeFiles $Item.RepoPath) | Sort-Object -Unique
        return @($rels | Where-Object { -not (Test-DbsDenied $_) -and -not (Test-DbsExcluded $_ $Item.Exclude) })
    }
    $leaf = Split-Path -Leaf $Item.MachinePath
    if (Test-DbsDenied $leaf) { return @() }
    return @('')
}

function Get-DbsUnitState {
    # Hashes for one unit. For Json items the hash is of the canonical shared JSON text.
    param($Item, [string]$MachineFile, [string]$RepoFile)
    if ($Item.Type -eq 'Json') {
        $mt = Get-DbsSharedJson -Path $MachineFile -LocalKeys $Item.LocalKeys
        $rt = Get-DbsSharedJson -Path $RepoFile -LocalKeys $Item.LocalKeys
        $mh = $null; if ($null -ne $mt) { $mh = Get-DbsTextHash -Text $mt }
        $rh = $null; if ($null -ne $rt) { $rh = Get-DbsTextHash -Text $rt }
        return @{ Machine = $mh; Repo = $rh; MachineText = $mt; RepoText = $rt }
    }
    return @{ Machine = (Get-DbsFileHash $MachineFile); Repo = (Get-DbsFileHash $RepoFile) }
}

function Initialize-DbsParent {
    param([string]$Path)
    $d = Split-Path -Parent $Path
    if ($d -and -not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}

function Sync-DbsItem {
    param(
        [Parameter(Mandatory)]$Program,
        [Parameter(Mandatory)]$Item,
        [Parameter(Mandatory)][hashtable]$State,
        [switch]$DryRun,
        # Only used to resolve a Conflict: 'Apply' = repo wins, 'Capture' = machine wins.
        [ValidateSet('', 'Apply', 'Capture')][string]$Force = ''
    )
    $results = New-Object System.Collections.ArrayList
    foreach ($rel in (Get-DbsUnits -Item $Item)) {
        if ($rel) {
            $mFile = Join-Path $Item.MachinePath $rel
            $rFile = Join-Path $Item.RepoPath $rel
        } else {
            $mFile = $Item.MachinePath
            $rFile = $Item.RepoPath
        }
        $key = "$($Program.Name)/$($Item.Id)/$rel"
        $res = [pscustomobject]@{ Program = $Program.Name; Item = $Item.Id; RelativePath = $rel; Action = 'None'; Status = 'Done'; Message = '' }
        [void]$results.Add($res)
        try {
            $h = Get-DbsUnitState -Item $Item -MachineFile $mFile -RepoFile $rFile
        } catch {
            $res.Status = 'Error'; $res.Message = $_.Exception.Message
            continue
        }
        $stateHash = $null
        if ($State.ContainsKey($key)) { $stateHash = $State[$key] }
        $action = Get-DbsAction -RepoHash $h.Repo -MachineHash $h.Machine -StateHash $stateHash
        if ($action -eq 'Conflict' -and $Force) { $action = $Force }
        $res.Action = $action

        switch ($action) {
            'None' {
                if (-not $DryRun -and $h.Machine -and $State[$key] -ne $h.Machine) { $State[$key] = $h.Machine }
            }
            'Conflict' { $res.Status = 'Skipped'; $res.Message = 'conflict' }
            'Deleted' { $res.Status = 'Skipped'; $res.Message = 'deleted on one side, not propagated' }
            'Apply' {
                if ($DryRun) { $res.Status = 'DryRun'; continue }
                try {
                    if (Test-Path -LiteralPath $mFile) { [void](Backup-DbsFile -Path $mFile) }
                    if ($Item.Type -eq 'Json') {
                        Set-DbsSharedJson -Path $mFile -SharedJson $h.RepoText -LocalKeys $Item.LocalKeys
                    } else {
                        Initialize-DbsParent $mFile
                        Copy-Item -LiteralPath $rFile -Destination $mFile -Force
                    }
                    $State[$key] = $h.Repo
                } catch { $res.Status = 'Error'; $res.Message = $_.Exception.Message }
            }
            'Capture' {
                $scan = $mFile
                $tmp = $null
                if ($Item.Type -eq 'Json') { $tmp = [IO.Path]::GetTempFileName(); [IO.File]::WriteAllText($tmp, $h.MachineText); $scan = $tmp }
                try { $hits = @(Find-DbsSecret -Path $scan) } finally { if ($tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } }
                if ($hits.Count -gt 0) { $res.Status = 'Error'; $res.Message = 'secret detected'; continue }
                if ($DryRun) { $res.Status = 'DryRun'; continue }
                try {
                    if (Test-Path -LiteralPath $rFile) { [void](Backup-DbsFile -Path $rFile) }
                    Initialize-DbsParent $rFile
                    if ($Item.Type -eq 'Json') {
                        # Keep the repo's own values for keys that are local on THIS machine, so a per-machine
                        # override here never deletes the key from the other machines' shared copy.
                        Set-DbsSharedJson -Path $rFile -SharedJson $h.MachineText -LocalKeys $Item.LocalKeys
                    } else {
                        Copy-Item -LiteralPath $mFile -Destination $rFile -Force
                    }
                    $State[$key] = $h.Machine
                } catch { $res.Status = 'Error'; $res.Message = $_.Exception.Message }
            }
        }
    }
    return @($results)
}

function Write-DbsLastRun {
    param([bool]$Dry, $Results, $PostApply, [string]$ErrorMessage)
    $last = [ordered]@{ Time = (Get-Date).ToString('o'); DryRun = $Dry; Error = $ErrorMessage; Results = @($Results); PostApply = @($PostApply) }
    [IO.File]::WriteAllText((Join-Path (Get-DbsLocalDir) 'last-run.json'), (ConvertTo-Json -InputObject $last -Depth 4), (New-Object Text.UTF8Encoding $false))
}

function Invoke-DbsSync {
    param(
        [Alias('RepoRoot')][string]$DataRoot = (Get-DbsDataRoot),
        [switch]$DryRun,
        [switch]$Confirmed
    )
    $lock = Enter-DbsLock
    if (-not $lock) { Write-DbsLog -Message 'another sync is running; skipping' -Level WARN; return @() }
    $dry = [bool]$DryRun
    $all = New-Object System.Collections.ArrayList
    $post = New-Object System.Collections.ArrayList
    try {
        # First run on a machine is always a dry run until the owner confirms.
        if (-not (Test-DbsStateExists) -and -not $Confirmed) { $dry = $true }

        $state = Read-DbsState
        $applied = @{}
        $defErrors = New-Object System.Collections.ArrayList
        $programs = @(Get-DbsPrograms -DataRoot $DataRoot -Overrides (Get-DbsOverrides) -Errors $defErrors)
        foreach ($e in $defErrors) { [void]$all.Add($e) }
        foreach ($prog in $programs) {
            foreach ($item in $prog.Items) {
                foreach ($res in @(Sync-DbsItem -Program $prog -Item $item -State $state -DryRun:$dry)) {
                    [void]$all.Add($res)
                    if ($res.Action -eq 'Apply' -and $res.Status -eq 'Done') { $applied[$prog.Name] = $true }
                }
            }
        }
        if (-not $dry) { Write-DbsState -State $state }

        if (-not $dry) {
            foreach ($prog in $programs) {
                if (-not $applied.ContainsKey($prog.Name) -or -not $prog.PostApply) { continue }
                $json = $prog.Items | Where-Object Type -eq 'Json' | Select-Object -First 1
                if (-not $json) { continue }
                try {
                    foreach ($o in @(& $prog.PostApply -SettingsPath $json.MachinePath)) {
                        if ($o -and ($o.PSObject.Properties.Name -contains 'Status')) { [void]$post.Add($o) }
                    }
                } catch {
                    Write-DbsLog -Message "PostApply $($prog.PostApply) failed: $($_.Exception.Message)" -Level ERROR
                    [void]$post.Add([pscustomobject]@{ Plugin = $prog.PostApply; Status = 'Error'; Message = $_.Exception.Message })
                }
            }
        }

        foreach ($res in $all) {
            if ($res.Action -eq 'None' -and $res.Status -eq 'Done') { continue }
            $level = 'INFO'
            if ($res.Status -eq 'Error') { $level = 'ERROR' } elseif ($res.Status -eq 'Skipped') { $level = 'WARN' }
            Write-DbsLog -Message ("{0}/{1}/{2}: {3} {4} {5}" -f $res.Program, $res.Item, $res.RelativePath, $res.Action, $res.Status, $res.Message) -Level $level
        }
        foreach ($p in $post) {
            if ($p.Status -eq 'Installed') { continue }
            $level = 'WARN'; if ($p.Status -eq 'Error') { $level = 'ERROR' }
            Write-DbsLog -Message ("plugin {0}: {1} {2}" -f $p.Plugin, $p.Status, $p.Message) -Level $level
        }

        $conflicts = @($all | Where-Object { $_.Action -eq 'Conflict' }).Count
        $errors = @($all | Where-Object { $_.Status -eq 'Error' }).Count + @($post | Where-Object { $_.Status -eq 'Error' }).Count
        if (-not $dry -and ($conflicts -gt 0 -or $errors -gt 0) -and (Get-Command Send-DbsNotification -ErrorAction SilentlyContinue)) {
            Send-DbsNotification -Title 'DBS sync needs attention' -Message "$conflicts conflict(s), $errors error(s). Run: dbs.ps1 -Command status"
        }
        Write-DbsLastRun -Dry $dry -Results $all -PostApply $post -ErrorMessage $null
        return @($all)
    } catch {
        $msg = $_.Exception.Message
        Write-DbsLog -Message "sync failed: $msg" -Level ERROR
        try { Write-DbsLastRun -Dry $dry -Results $all -PostApply $post -ErrorMessage $msg } catch { }
        if (-not $dry -and (Get-Command Send-DbsNotification -ErrorAction SilentlyContinue)) {
            try { Send-DbsNotification -Title 'DBS sync failed' -Message $msg } catch { }
        }
        throw
    } finally {
        Exit-DbsLock -Lock $lock
    }
}

function Invoke-DbsResolve {
    # Resolve conflicts of one item by choosing a side. Goes through the normal apply/capture paths
    # (backup, local keys, secret scan) and records the new state.
    param(
        [Alias('RepoRoot')][string]$DataRoot = (Get-DbsDataRoot),
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][ValidateSet('repo', 'machine')][string]$Use
    )
    $lock = Enter-DbsLock
    if (-not $lock) { throw 'another sync is running; try again in a minute' }
    try {
        $progName, $itemId = $Name -split '/', 2
        $prog = @(Get-DbsPrograms -DataRoot $DataRoot -Overrides (Get-DbsOverrides)) | Where-Object Name -eq $progName | Select-Object -First 1
        $item = $null
        if ($prog) { $item = $prog.Items | Where-Object Id -eq $itemId }
        if (-not $item) { throw "no item '$Name' on this machine" }
        $force = 'Apply'; if ($Use -eq 'machine') { $force = 'Capture' }
        $state = Read-DbsState
        $results = @(Sync-DbsItem -Program $prog -Item $item -State $state -Force $force)
        Write-DbsState -State $state
        foreach ($r in $results) {
            if ($r.Action -eq 'None') { continue }
            $level = 'INFO'; if ($r.Status -eq 'Error') { $level = 'ERROR' }
            Write-DbsLog -Message ("resolve {0}: {1}/{2}/{3} {4} {5} {6}" -f $Use, $r.Program, $r.Item, $r.RelativePath, $r.Action, $r.Status, $r.Message) -Level $level
        }
        return $results
    } finally {
        Exit-DbsLock -Lock $lock
    }
}
