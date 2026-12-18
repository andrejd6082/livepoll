# load-test.ps1 - puts load on vote with hey and measures how the HPA reacts.
#   powershell -ExecutionPolicy Bypass -File monitoring\load-test.ps1
# Prints one line about every 2 seconds and saves the numbers in monitoring\results\.
param(
    [string]$Duration = "2m",     # hey -z
    [int]$Concurrency = 50,       # hey -c
    [int]$CooldownSeconds = 240   # how long to watch the scale-down afterwards
)
$ErrorActionPreference = "Continue"
$Ns = "livepoll"
$Node = "k3d-livepoll-server-0"

# Always use the kubectl inside the k3d server node: Norton's HTTPS scanning breaks
# kubectl on Windows every now and then, which would leave gaps in the measurement.
$script:Missed = 0
function Invoke-Kube { docker exec $Node kubectl @args 2>$null }

function Get-Sample {
    $raw = Invoke-Kube get hpa/vote deploy/vote -n $Ns -o json | Out-String
    if (-not $raw.Trim()) { return $null }
    $items = ($raw | ConvertFrom-Json).items
    $hpa = $items | Where-Object { $_.kind -eq "HorizontalPodAutoscaler" }
    $dep = $items | Where-Object { $_.kind -eq "Deployment" }
    if (-not $hpa -or -not $dep) { return $null }
    $milli = 0
    foreach ($line in (Invoke-Kube top pods -n $Ns -l app=vote --no-headers)) {
        if ($line -match "\s(\d+)m\s") { $milli += [int]$Matches[1] }
    }
    [pscustomobject]@{
        Seconds     = [int]((Get-Date) - $script:Start).TotalSeconds
        CpuPercent  = $hpa.status.currentMetrics[0].resource.current.averageUtilization
        Desired     = [int]$hpa.status.desiredReplicas
        Ready       = [int]$dep.status.readyReplicas
        TotalCpuM   = $milli
    }
}

docker image inspect livepoll/hey:local *> $null
if ($LASTEXITCODE -ne 0) {
    docker build --provenance=false --sbom=false -t livepoll/hey:local "$PSScriptRoot\hey"
    if ($LASTEXITCODE -ne 0) { Write-Host "Could not build hey" -ForegroundColor Red; exit 1 }
}

$script:Start = Get-Date
$before = Get-Sample
if (-not $before) { Write-Host "No HPA found. Run: kubectl apply -f monitoring/hpa.yaml" -ForegroundColor Red; exit 1 }
if ($before.Ready -ne 2) { Write-Host "vote has $($before.Ready) ready pods, not 2. Wait for it to settle first." -ForegroundColor Red; exit 1 }

# hey runs in a container on the cluster's Docker network and goes through the same
# load balancer -> Traefik -> vote path as a browser.
$name = "livepoll-hey-" + (Get-Date -Format "HHmmss")
docker run -d --name $name --network k3d-livepoll livepoll/hey:local -z $Duration -c $Concurrency -host vote.localhost http://k3d-livepoll-serverlb/ | Out-Null
if ($LASTEXITCODE -ne 0) { Write-Host "Could not start hey" -ForegroundColor Red; exit 1 }
$script:Start = Get-Date
Write-Host "Load started: hey -z $Duration -c $Concurrency" -ForegroundColor Green

$samples = @(); $loadEnd = $null
while ($true) {
    $s = Get-Sample
    if ($s) {
        $samples += $s
        "{0,4}s  cpu {1,4}% / 50%   desired {2,2}   ready {3,2}   total cpu {4,5}m" -f $s.Seconds, $s.CpuPercent, $s.Desired, $s.Ready, $s.TotalCpuM | Write-Host
    } else {
        $script:Missed++
        Write-Host "  (sample missed: kubectl did not answer)" -ForegroundColor Yellow
    }
    if ($null -eq $loadEnd -and (docker inspect -f "{{.State.Running}}" $name) -ne "true") {
        $loadEnd = [int]((Get-Date) - $script:Start).TotalSeconds
        Write-Host "Load finished after $loadEnd s, watching the scale-down" -ForegroundColor Green
    }
    $now = ((Get-Date) - $script:Start).TotalSeconds
    if ($null -ne $loadEnd) {
        if ($s -and $s.Desired -eq 2 -and $s.Ready -eq 2 -and $now -gt $loadEnd + 15) { break }
        if ($now -gt $loadEnd + $CooldownSeconds) { break }
    }
    Start-Sleep -Seconds 1
}
$heyOut = docker logs $name | Out-String
docker rm $name | Out-Null

# Summary
function Get-FirstSecond($rows) { $r = $rows | Select-Object -First 1; if ($r) { "$($r.Seconds) s" } else { "not reached" } }
$maxReady = ($samples | Measure-Object Ready -Maximum).Maximum
$after = $samples | Where-Object { $_.Seconds -gt $loadEnd }
$summary = @(
    "Load: hey -z $Duration -c $Concurrency",
    "HPA asked for more pods after:   $(Get-FirstSecond ($samples | Where-Object { $_.Desired -gt 2 }))",
    "First new pod Ready after:       $(Get-FirstSecond ($samples | Where-Object { $_.Ready -gt 2 }))",
    "Highest replica count (Ready):   $maxReady, reached after $(Get-FirstSecond ($samples | Where-Object { $_.Ready -eq $maxReady }))",
    "Highest average CPU per pod:     $(($samples | Measure-Object CpuPercent -Maximum).Maximum)% of the request (target 50%)",
    "Highest total CPU, all vote pods: $(($samples | Measure-Object TotalCpuM -Maximum).Maximum)m",
    "Back to 2 pods at:               $(Get-FirstSecond ($after | Where-Object { $_.Ready -eq 2 })) (load ended at $loadEnd s)",
    "Samples: $($samples.Count) taken, $($script:Missed) missed"
)
$dir = Join-Path $PSScriptRoot "results"
New-Item -ItemType Directory -Force $dir | Out-Null
$base = Join-Path $dir ("hpa-" + (Get-Date -Format "yyyyMMdd-HHmm"))
$samples | Export-Csv "$base.csv" -NoTypeInformation -Encoding UTF8
($summary + "" + $heyOut) | Out-File "$base.txt" -Encoding utf8
Write-Host ""
$summary | Write-Host
Write-Host $heyOut
Write-Host "Saved: $base.txt and .csv" -ForegroundColor Green
