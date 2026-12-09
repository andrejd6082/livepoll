<#
  Collects the VM numbers for the VMs vs containers comparison table.
  Run from PowerShell in the vm folder. Results are saved to vm\results\measurements-<date>.md

    .\measure.ps1              # RAM, processes, disk size, host metrics (VBoxManage or vmware-vmx.exe; VMs must be running)
    .\measure.ps1 -FirstRun    # vagrant destroy -f, then time the first vagrant up (box already downloaded)
    .\measure.ps1 -Restart     # vagrant halt, then time vagrant up of the stopped VMs

  vagrant up only returns after web.sh's health check passes, so the time = "until the app works".
#>
param([switch]$FirstRun, [switch]$Restart)

Set-Location $PSScriptRoot
$vbox = (Get-Command VBoxManage -ErrorAction SilentlyContinue).Source
if (-not $vbox) { $vbox = 'C:\Program Files\Oracle\VirtualBox\VBoxManage.exe' }
$vms = 'web', 'app', 'db'

# Which provider created the VMs: .vagrant\machines\web\<provider>\id
function Get-Provider {
    $p = Get-ChildItem '.vagrant\machines\web' -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path (Join-Path $_.FullName 'id') } | Select-Object -First 1
    if ($p) { $p.Name } elseif (Test-Path $vbox) { 'virtualbox' } else { 'vmware_desktop' }
}
# For vmware_desktop the id file holds the full path of the VM's .vmx file
function Get-Vmx([string]$vm) { (Get-Content ".vagrant\machines\$vm\vmware_desktop\id" -Raw).Trim() }
$out = @("# VM measurements - $(Get-Date -Format 'yyyy-MM-dd HH:mm')", '')

function Measure-Up([string]$label) {
    $t = Measure-Command { vagrant up | Out-Host }
    if ($LASTEXITCODE -ne 0) { throw "vagrant up failed" }
    "- **$label**: $([math]::Round($t.TotalSeconds)) s ($([math]::Round($t.TotalMinutes, 1)) min)"
}

if ($FirstRun) {
    vagrant destroy -f | Out-Host
    $out += Measure-Up 'vagrant up, first run (create + provision 3 VMs)'
}
if ($Restart) {
    vagrant halt | Out-Host
    $out += Measure-Up 'vagrant up, restart (3 stopped VMs)'
}

$provider = Get-Provider
$out += "Provider: **$provider**", ''

# RAM inside each VM (free -m) and the biggest processes
$out += '', '## RAM per VM (free -m, MB)', '', '| VM | total | used | available |', '| --- | --- | --- | --- |'
$procs = @()
$totalUsed = 0
foreach ($vm in $vms) {
    $mem = $null
    foreach ($try in 1..3) {   # the first SSH right after vagrant up sometimes returns nothing
        $mem = (vagrant ssh $vm -c 'free -m' 2>$null) | Where-Object { $_ -match '^Mem:' }
        if ($mem) { break }
        Start-Sleep -Seconds 3
    }
    $f = ($mem -split '\s+')
    $out += "| $vm | $($f[1]) | $($f[2]) | $($f[6]) |"
    $totalUsed += [int]$f[2]
    $procs += '', "### $vm", '```', ((vagrant ssh $vm -c 'ps -eo rss,comm --sort=-rss | head -n 6' 2>$null) -join "`n"), '```'
}
$out += "| **all 3** | 3072 allocated | **$totalUsed** | |"
$out += '', '## Biggest processes per VM (RSS in KB)' + $procs

# Disk size of the VM files on the host
$out += '', '## Disk size on the host', '', '| VM | folder | size (GB) |', '| --- | --- | --- |'
$totalDisk = 0
foreach ($vm in $vms) {
    if ($provider -eq 'vmware_desktop') {
        $dir = Split-Path (Get-Vmx $vm)
    } else {
        $cfg = (& $vbox showvminfo "livepoll-$vm" --machinereadable) | Where-Object { $_ -like 'CfgFile=*' }
        $dir = Split-Path ($cfg -replace '^CfgFile="(.*)"$', '$1')
    }
    $bytes = (Get-ChildItem $dir -Recurse -File | Measure-Object Length -Sum).Sum
    $totalDisk += $bytes
    $out += "| $vm | $dir | $([math]::Round($bytes / 1GB, 2)) |"
}
$out += "| **all 3** | | **$([math]::Round($totalDisk / 1GB, 2))** |"
$vagrantHome = if ($env:VAGRANT_HOME) { $env:VAGRANT_HOME } else { Join-Path $env:USERPROFILE '.vagrant.d' }
$boxDir = Join-Path $vagrantHome 'boxes\bento-VAGRANTSLASH-ubuntu-24.04'
if (Test-Path $boxDir) {
    $boxBytes = (Get-ChildItem $boxDir -Recurse -File | Measure-Object Length -Sum).Sum
    $out += '', "Base box (downloaded once, shared): $([math]::Round($boxBytes / 1GB, 2)) GB"
}

if ($provider -eq 'vmware_desktop') {
    # Host-side view of VMware: one vmware-vmx.exe process per running VM
    $out += '', '## Host processes (vmware-vmx.exe, one per VM)', '', '| VM | PID | working set (MB) | CPU time (s) |', '| --- | --- | --- | --- |'
    # vmware-vmx.exe runs elevated (its command line is hidden), but vmware.log starts with "pid=<n>"
    $totalWs = 0
    foreach ($vm in $vms) {
        $log = Join-Path (Split-Path (Get-Vmx $vm)) 'vmware.log'
        $m = Get-Content $log -TotalCount 5 -ErrorAction SilentlyContinue | Select-String 'pid=(\d+)' | Select-Object -First 1
        $gp = if ($m) { Get-Process -Id $m.Matches[0].Groups[1].Value -ErrorAction SilentlyContinue }
        if ($gp -and $gp.Name -eq 'vmware-vmx') {
            $totalWs += $gp.WorkingSet64
            $out += "| $vm | $($gp.Id) | $([math]::Round($gp.WorkingSet64 / 1MB)) | $([math]::Round($gp.TotalProcessorTime.TotalSeconds)) |"
        } else { $out += "| $vm | not running | | |" }
    }
    $out += "| **all 3** | | **$([math]::Round($totalWs / 1MB))** | |"
} else {
    # Host-side metrics from VirtualBox
    foreach ($vm in $vms) { & $vbox metrics setup --period 1 --samples 5 "livepoll-$vm" | Out-Null }
    Start-Sleep -Seconds 6
    $out += '', '## VBoxManage metrics (last 5 s)', '', '```'
    foreach ($vm in $vms) {
        $out += (& $vbox metrics query "livepoll-$vm" 'CPU/Load/User,CPU/Load/Kernel,RAM/Usage/Used,Guest/RAM/Usage/Total,Guest/RAM/Usage/Free') 2>$null
    }
    $out += '```'
}

New-Item -ItemType Directory -Force results | Out-Null
$file = "results\measurements-$(Get-Date -Format 'yyyyMMdd-HHmm').md"
$out | Out-File -Encoding utf8 $file
$out | Out-Host
"`nSaved to vm\$file"
