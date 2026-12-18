# LivePoll scaling and monitoring

Owner: Matej Bazerkovski. Autoscaling for `vote`, tested with load, plus Prometheus and Grafana
(section 6). Run everything from the repo root, in PowerShell.

| File | What it does |
| --- | --- |
| `hpa.yaml` | HorizontalPodAutoscaler for vote: 2 to 10 pods at 50% CPU |
| `load-test.ps1` | Runs `hey`, records how the HPA reacts, saves the numbers in `results/` |
| `hey/Dockerfile` | Builds the `hey` load generator, so nothing has to be installed on Windows |

## 1. Start the cluster and check metrics

Create the cluster and deploy the app with steps 1 to 3 of [`k8s/README.md`](../k8s/README.md).
If the cluster already exists but is stopped: `k3d cluster start livepoll`. Then:

```powershell
kubectl top nodes
kubectl top pods -n livepoll
```

`kubectl top` gets its numbers from **metrics-server**, which is built into k3s. The HPA uses
the same numbers, so if `kubectl top` fails, the HPA shows `<unknown>` and does not scale.

## 2. Turn on autoscaling

```powershell
kubectl apply -f monitoring/hpa.yaml
kubectl get hpa -n livepoll        # cpu: 1%/50%, 2 replicas
```

About every 15 seconds the HPA calculates:

    wanted pods = current pods x (current CPU % / target CPU %), rounded up

- The percentage is of the CPU **request** (100m), not the limit (500m). 50% means 50m per
  pod, and a pod at its limit shows 500%.
- Scale-up is limited to 4 extra pods or double the pods per 15 seconds, whichever is more.
  That is why vote grows in steps: 2, 6, 10.
- Scale-down waits 60 seconds (the default is 300), so a short pause does not remove pods.

With Helm, do not apply `hpa.yaml`: the chart creates the HPA itself
(`vote.autoscaling` in `helm/livepoll/values.yaml`).

## 3. Load test

```powershell
powershell -ExecutionPolicy Bypass -File monitoring\load-test.ps1
```

In a second window:

```powershell
docker exec k3d-livepoll-server-0 kubectl get hpa -n livepoll -w
```

The script runs `hey -z 2m -c 50` (50 users at once for 2 minutes) in a container on the
cluster's network. Requests go through the k3d load balancer and Traefik to vote.

## 4. Results (10 December 2026)

k3d, 3 nodes on one laptop, 16 CPUs and 15.5 GiB RAM available to Docker. One run, sampled
about every 2 seconds. Full output: `results/hpa-20261210-1048.txt` and `.csv`.

| Measurement | Result |
| --- | --- |
| HPA asks for more pods | 39 s after the load starts |
| First new pods Ready | 42 s |
| Highest replica count | 10, all Ready after 56 s |
| Highest CPU per pod | 499% of the request (target 50%) |
| Highest CPU, all vote pods | 4994m (about 5 cores) |
| Back to 2 pods | 218 s, which is 97 s after the load stopped |
| Requests | 241,840, all HTTP 200, 2,015 per second |
| Response time | 11 ms median, 211 ms for the slowest 1% |

- **Most of the wait is measuring, not starting pods.** CPU figures are collected
  periodically, so the HPA noticed the load only after 39 s. New pods were then Ready in
  about 3 s, because the image is already on every node.
- **10 pods were not enough to reach the 50% target.** Each pod was at its 500m limit, so the
  HPA stopped at its maximum. `hey` sends the next request as soon as it gets an answer, so
  it uses whatever capacity there is.
- All nodes share one laptop with `hey`, so this shows how scaling behaves, not how much
  traffic a real 3-server cluster could take.

## 5. HPA and Helm upgrades

A chart that sets `replicas: 2` and an HPA both try to control the pod count. Tested with
Helm 4 while vote was scaled up:

| Chart | `helm upgrade` while scaled up |
| --- | --- |
| Old (always `replicas: 2`) | Fails with a conflict on `.spec.replicas` |
| New (`vote.autoscaling.enabled: true`) | Works, and the pod count stays the same |

So the chart leaves out `replicas:` when autoscaling is on. To go back to a fixed number:
`--set vote.autoscaling.enabled=false`.

**Switching an existing release to the new chart** drops vote to 1 pod for about 12 seconds,
once, because Kubernetes falls back to its default of 1 until the HPA corrects it. Do that
first upgrade before the demo, not during it.

With plain manifests, `kubectl apply -f k8s/` can still set vote back to 2, because
`20-vote.yaml` contains `replicas: 2`. The HPA scales it up again if there is load.

## 6. Prometheus and Grafana

| File | What it does |
| --- | --- |
| `prometheus-values.yaml` | Settings for the `kube-prometheus-stack` chart |
| `livepoll-monitoring.yaml` | Reads Traefik's request counters; alert `VoteTooFewPods` (fewer than 2 vote pods for 30 s) |
| `dashboard.json` | The LivePoll dashboard: replicas, requests per second, CPU and memory per pod, restarts, alerts |

```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm upgrade --install monitoring prometheus-community/kube-prometheus-stack --version 96.7.0 -n monitoring --create-namespace -f monitoring/prometheus-values.yaml
kubectl apply -f monitoring/livepoll-monitoring.yaml
kubectl create configmap livepoll-dashboard -n monitoring --from-file=livepoll.json=monitoring/dashboard.json
kubectl label configmap livepoll-dashboard -n monitoring grafana_dashboard=1
kubectl port-forward -n monitoring svc/monitoring-grafana 3000:80
```

Open http://localhost:3000/d/livepoll (view only, no login). Requests are counted by Traefik, the
ingress, so the app itself needed no changes.

Tested on 18 December 2026 (MacBook, Apple M5): `hey -z 100s -c 50` sent 501,368 requests, all HTTP
200, about 5,013 per second. vote grew from 2 to 10 ready pods within 60 s.

**Alert demo:** let vote drop to 1 pod, wait until "Alerts firing" shows 1 (up to 2 minutes), then undo it.

```bash
kubectl patch hpa vote -n livepoll -p '{"spec":{"minReplicas":1}}'
kubectl scale deploy vote -n livepoll --replicas=1
kubectl patch hpa vote -n livepoll -p '{"spec":{"minReplicas":2}}'   # undo
```

## Troubleshooting

| Problem | Cause and fix |
| --- | --- |
| `kubectl`: `x509: certificate signed by unknown authority`, sometimes | Norton's HTTPS scanning replaces the cluster's certificate on some connections. Run the command again, or use the kubectl inside the cluster: `docker exec k3d-livepoll-server-0 kubectl get pods -n livepoll`. For files: `Get-Content monitoring/hpa.yaml \| docker exec -i k3d-livepoll-server-0 kubectl apply -f -` |
| `git`: `SSL certificate problem: unable to get local issuer certificate` | Probably the same cause. Let Git use the Windows certificates: `git -c http.sslBackend=schannel pull` |
| HPA shows `<unknown>/50%` | metrics-server has no numbers yet. Wait a minute and check `kubectl top pods -n livepoll` |
| `load-test.ps1` says vote does not have 2 ready pods | It is still scaling down from the last test. Wait 1 to 2 minutes |
