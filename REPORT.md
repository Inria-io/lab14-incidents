# Lab Work 14 — Observability: Incidents, Alerts, SLOs and Logs

**Student:** Inria Altje Kalalo (President University, Information Technology)
**Variant:** A (Tasks 1–5) + Final Challenge
**Repository:** https://github.com/Inria-io/lab14-incidents
**Date:** <DD Month YYYY>

> How to read this report: every claim comes with the query or command that shows it. Replace each `📸 [SCREENSHOT …]` line with an image (`![caption](screenshots/name.png)`), and fill in every `<…>` value with what you observed. Timestamps are UTC (`date -u`).

---

## 0. Setup — the ShopLab stack

**Goal:** run two services (`shop`, `payments`), a traffic generator, Prometheus, Alertmanager, a webhook receiver, Loki, Alloy and Grafana with Docker Compose.

**Commands**
```bash
mkdir lab14-incidents && cd lab14-incidents
mkdir -p app monitoring/grafana/datasources monitoring/grafana/dashboards dashboards runbooks screenshots
# create app/*, compose.yaml and monitoring/* exactly as in the lab description
docker compose up -d --build
docker compose ps
docker compose logs -f webhook
```

**Expected:** `docker compose ps` lists **9 services, all Up** (shop, payments, traffic, prometheus, alertmanager, webhook, loki, alloy, grafana).

![Screenshot 0.1: docker compose ps shows all 9 services Up, followed by `date -u` (13:04:58 UTC)](screenshots/0.1-compose-ps.png)

*Figure 0.1 — all 9 services are `Up`; stack started at 2026-11-23 13:04:58 UTC.*

**Check that every component works**

| Component | URL | What to look at |
|---|---|---|
| Prometheus | http://localhost:9090/targets | `shop` and `payments` are UP |
| Alertmanager | http://localhost:9093 | UI opens |
| Grafana | http://localhost:3000 | Explore → both datasources (Prometheus, Loki) work |
| Loki | http://localhost:3100/ready | returns `ready` |

![Screenshot 0.2: Prometheus targets, shop and payments UP](screenshots/0.2-prometheus-targets.png)

*Figure 0.2 — Prometheus scrapes both `shop:8000` and `payments:8000`; both targets are UP.*
![Screenshot 0.3: Grafana Explore, Loki query {service="shop"} returns JSON log lines](screenshots/0.3-loki-explore.png)

*Figure 0.3 — Loki query `{service="shop"}` returns structured JSON logs (`level`, `version`, `request_id`, `path`, `status`, `duration_ms`), so Alloy → Loki works.*

**Deploy / rollback log (UTC)** — filled in as the lab progresses (`times.log`):

| Event | Time (UTC) |
|---|---|
| Stack started (payments 1.0.0, starter config) | 2026-11-23 13:04:58 UTC |
| Deploy payments 1.1.0 (#1) | 2026-11-27 06:34:23 UTC |
| Rollback to 1.0.0 (#1) | 2026-11-27 07:30:52 UTC |
| Deploy payments 1.1.0 (#2, test run) | 2026-11-27 11:26:13 UTC |
| Rollback to 1.0.0 (#2) | <…> |
| Deploy payments 1.1.0 (Final Challenge) | 2026-11-27 11:39:30 UTC |
| `docker compose stop payments` | 2026-11-27 11:54:34 UTC |
| `docker compose start payments` | 2026-11-27 11:56:36 UTC |
| Final rollback to 1.0.0 | <…> |

---

## Task 1 — "Search is slow"

**Goal:** find which route is slow, how slow, for what share of requests, and what the slow requests have in common — without reading `app.py` (black-box rule).

**Preconditions:** payments 1.0.0, stack running for at least 10 minutes so the graphs are filled.

### 1.1 Average vs p50 vs p95 per route

Prometheus (http://localhost:9090/graph) or Grafana Explore, **Graph** tab:

```promql
# average latency per route
sum by (route) (rate(http_request_duration_seconds_sum{job="shop"}[5m]))
/ sum by (route) (rate(http_request_duration_seconds_count{job="shop"}[5m]))

# p50 per route
histogram_quantile(0.50, sum by (route, le) (rate(http_request_duration_seconds_bucket{job="shop"}[5m])))

# p95 per route
histogram_quantile(0.95, sum by (route, le) (rate(http_request_duration_seconds_bucket{job="shop"}[5m])))
```

![Screenshot 1.1: average (A), p50 (B) and p95 (C) per route in Grafana Explore, last 30 minutes](screenshots/1.1-latency-avg-p50-p95.png)

*Figure 1.1 — queries A (average), B (p50) and C (p95) per route. All lines for `/api/checkout` and the average and p50 of `/api/search` stay near the bottom (well below 0.25 s), while the p95 of `/api/search` (purple) stays around 1–1.5 s.*

**Result**

| Route | average | p50 | p95 |
|---|---|---|---|
| /api/search | <≈0.1–0.2 s> | <≈0.04 s> | <≈1 s or more> |
| /api/checkout | <…> | <…> | <…> |

**Observation:** the average and the p50 of `/api/search` look healthy (tens to a couple of hundred milliseconds), but the p95 is above one second. So more than 5 % of searches are slow, and only the p95 shows it.

### 1.2 Share of `/api/search` requests slower than 0.5 s

```promql
1 - (
  sum(rate(http_request_duration_seconds_bucket{job="shop",route="/api/search",le="0.5"}[5m]))
  / sum(rate(http_request_duration_seconds_count{job="shop",route="/api/search"}[5m]))
)
```

![Screenshot 1.2: share of /api/search requests slower than 0.5 s, raw value 0.087](screenshots/1.2-slow-share.png)

*Figure 1.2 — the slow-share query over the last 30 minutes; the latest raw value is 0.0870 (about 8.7 %).*

**Result:** about **8.7 %** of `/api/search` requests are slower than 0.5 s (graph oscillates between roughly 6 % and 12 %; last raw value 0.0870).

### 1.3 Slow searches in the logs (LogQL, Grafana Explore → Loki)

```logql
{service="shop"} | json | path="/api/search" and duration_ms > 500
{service="shop"} | json | path="/api/search" | line_format "{{.duration_ms}}ms q={{.query}}"
```

![Screenshot 1.3a: slow searches with duration_ms above 500; the first log line has duration_ms 1216.5 and query "bag kazakh tea lamp phone chair"](screenshots/1.3a-slow-searches.png)

*Figure 1.3a — 361 slow searches in 30 minutes. The expanded line shows `duration_ms: 1216.5` for the query `bag kazakh tea lamp phone chair` (six words).*
![Screenshot 1.3b: slow searches in line_format view, each 925 to 1406 ms with a six-word query](screenshots/1.3b-line-format-slow.png)

*Figure 1.3b — `line_format` view of the slow searches (`duration_ms > 500`): every line is between about 0.9 s and 1.4 s and every `q=` has six words (for example `q=book laptop bag laptop pen lamp`). In the earlier unfiltered view, fast lines (20–55 ms) had only one or two words.*

**Pattern found:** every slow request (about 0.9–1.4 s) has a **long query text**: six words joined by `+`, more than about 20 characters; short queries (1–2 words) are fast (20–55 ms).

### 1.4 Bonus — prove the pattern with a LogQL metric query

```logql
# number of searches by "query longer than 20 characters?"
sum by (long) (
  count_over_time(
    {service="shop"} | json | path="/api/search"
    | label_format long=`{{ if gt (len .query) 20 }}yes{{ else }}no{{ end }}` [5m]
  )
)

# average duration_ms for each group
avg by (long) (
  avg_over_time(
    {service="shop"} | json | path="/api/search"
    | label_format long=`{{ if gt (len .query) 20 }}yes{{ else }}no{{ end }}`
    | unwrap duration_ms [5m]
  )
)
```

![Screenshot 1.4a: count of searches per group, long=no about 700 and long=yes about 75 per 5 minutes](screenshots/1.4a-count-by-long.png)

*Figure 1.4a — number of searches per 5-minute window: the short-query group (`long="no"`) is about 700, the long-query group (`long="yes"`) about 75.*

![Screenshot 1.4b: average duration_ms per group, long=yes about 1200 ms, long=no close to 0](screenshots/1.4b-avg-duration-by-long.png)

*Figure 1.4b — average `duration_ms`: `long="yes"` stays around 1.2 s while `long="no"` is close to zero on the same axis.*

| Group | count (5 min) | average duration_ms |
|---|---|---|
| long=no | ≈ 700 | tens of ms (≈ 20–55 ms in the log lines; the line sits near 0 on the axis) |
| long=yes | ≈ 70–80 | ≈ 1 200 ms (about 1.2 s) |

### Explain — Task 1

**Why does the average look fine while some users wait more than a second?**
The average mixes everything. About 92 % of searches take roughly 40–50 ms and about 8 % take 1 s or more, so the mean ends up at around 0.1–0.2 s, which looks acceptable. The p50 only describes the typical request, which is fast. The p95 looks at the slow tail and lands inside the slow group, so only percentiles (a histogram) expose a problem that affects a minority of users.

**Why do you need both metrics and logs to answer "why"?**
Metrics are cheap, aggregated and low-cardinality: they tell us *where* (route), *when* and *how bad* (p95, 8 %), but they cannot tell us what the slow requests had in common because the query text is not a label. Logs keep per-request detail (`query`, `duration_ms`, `request_id`) so they show *what* and *why* (long queries). Without the metric we would not know which logs to look at; without logs we could not explain the cause.

---

## Task 2 — An SLO for checkout and a burn-rate alert

**SLO:** 99.5 % of checkouts succeed over 30 days.

### 2.1 Error budget in minutes

```
30 days = 30 × 24 × 60 = 43 200 minutes
error budget = 0.5 % × 43 200 = 216 minutes of "fully down"
```

**Burn-rate thresholds in budget terms**

| Burn rate | Windows | Share of the 30-day budget consumed in the long window |
|---|---|---|
| 14.4× | 1h and 5m | 14.4 × 1 h / 720 h = **2 %** |
| 6× | 6h and 30m | 6 × 6 h / 720 h = **5 %** |

### 2.2 Recording rules and alerts

Files: `monitoring/rules.yml` and `runbooks/checkout-slo.md`.

Recording rules (same shape for 5m, 30m, 1h, 6h):
```yaml
- record: checkout:error_ratio:rate5m
  expr: |
    (sum(rate(http_requests_total{job="shop",route="/api/checkout",status=~"5.."}[5m])) or vector(0))
    / sum(rate(http_requests_total{job="shop",route="/api/checkout"}[5m]))
```

Alerts:
```yaml
- alert: CheckoutFastBurn      # severity: page
  expr: (checkout:error_ratio:rate1h / 0.005 > 14.4) and (checkout:error_ratio:rate5m / 0.005 > 14.4)
- alert: CheckoutSlowBurn      # severity: ticket
  expr: (checkout:error_ratio:rate6h / 0.005 > 6) and (checkout:error_ratio:rate30m / 0.005 > 6)
```
Both have a `summary` (with the burn rate) and a `runbook_url`.

**Validate and load**
```bash
docker run --rm -v "$PWD/monitoring:/m" --entrypoint promtool prom/prometheus:v3.16.0 check rules /m/rules.yml
curl -X POST localhost:9090/-/reload
```

![Screenshot 2.1: promtool check rules returns SUCCESS, 8 rules found](screenshots/2.1-promtool-check.png)

*Figure 2.1 — `promtool check rules` on `monitoring/rules.yml`: **SUCCESS: 8 rules found** (4 recording rules + `CheckoutFastBurn`, `CheckoutSlowBurn`, `TargetDown`, `ErrorsDetected`).*
![Screenshot 2.2: Prometheus rules page with the checkout-slo and starter groups, all rules OK](screenshots/2.2-prometheus-rules.png)

*Figure 2.2 — Prometheus loaded both rule groups: `checkout-slo` (four recording rules for 5m, 30m, 1h, 6h plus `CheckoutFastBurn` and `CheckoutSlowBurn`) and `starter` (`TargetDown`, `ErrorsDetected`). Health: OK for every rule.*

### 2.3 Deploy payments 1.1.0 and watch the alerts

```bash
echo "$(date -u +%FT%TZ) deploy 1.1.0" | tee -a times.log
PAYMENTS_VERSION=1.1.0 docker compose up -d payments
```
**Deploy time (UTC):** 2026-11-27 06:34:23 (D1)

![Screenshot 2.0: deploy of payments 1.1.0, container recreated, and the first payments logs showing version 1.1.0 with a unionpay 500 error](screenshots/2.0-deploy-1.1.0.png)

*Figure 2.0 — `PAYMENTS_VERSION=1.1.0 docker compose up -d payments` recreates the payments container. The first logs already show `"version": "1.1.0"`, a `unionpay` payment failing with status 500, and the full `card_number` written to the log.*

Queries to watch (leave it running 30–40 minutes, or longer if the page alert has not fired yet):
```promql
sum(rate(http_requests_total{job="shop",route="/api/checkout",status=~"5.."}[5m]))
/ sum(rate(http_requests_total{job="shop",route="/api/checkout"}[5m]))

checkout:error_ratio:rate5m / 0.005
checkout:error_ratio:rate1h / 0.005

ALERTS{alertname=~"Checkout.*"}
```

📸 **[SCREENSHOT 2.3: error ratio jumping right after the deploy (5m ratio)]**
![Screenshot 2.4: burn rate 5m (yellow) and 1h (green) over the last hour with threshold lines at 6 and 14.4](screenshots/2.4-burn-rate-5m-vs-1h.png)

*Figure 2.4 — checkout burn rate, 5-minute window (yellow) vs 1-hour window (green), with the thresholds 6× (orange) and 14.4× (red). Right after the deploy at 06:34 UTC the 5m burn rate jumps above 14.4× within about two to three minutes (peaks of 24–28×), whereas the 1h burn rate climbs slowly and only reaches 14.4× around 07:09–07:10 UTC. The flat piece between about 07:15 and 07:20 is a gap in the collected data.*
![Screenshot 2.5: Prometheus alerts page, CheckoutFastBurn FIRING with Active Since 2m38s and value 16.49](screenshots/2.5-fastburn-firing.png)

*Figure 2.5 — `CheckoutFastBurn` is **FIRING** (severity `page`, `for: 2m`, `runbook_url` set), current 1h burn rate 16.49. "Active Since 2 m 38 s" is shorter than the time since the first notification (07:11:40 UTC, Figure 2.6b) because the alert went through another pending → firing cycle after the gap in the data around 07:16–07:20 (see Figure 2.4).*

![Screenshot 2.6b: webhook log with timestamps, CheckoutFastBurn FIRING at 07:11:40, 07:12:50 and 07:14:00 UTC with burn rates 14.78x, 15.14x and 15.22x](screenshots/2.6b-webhook-fastburn.png)

*Figure 2.6b — `docker compose logs -t webhook | grep CheckoutFastBurn`: the page-level alert first fired at **07:11:40 UTC** with a burn rate of **14.78×** (1h window), 37 minutes after the deploy at 06:34:23; later notifications show 15.14× and 15.22×.*
![Screenshot 2.6: webhook log with timestamps; CheckoutSlowBurn FIRING at 06:44:31, 06:45:41 and 06:46:51 UTC with burn rates 8.359x, 9.187x and 10.17x](screenshots/2.6-webhook-slowburn-times.png)

*Figure 2.6 — `docker compose logs -t webhook | grep CheckoutSlowBurn`: the ticket-level alert first fired at **06:44:31 UTC** (burn rate 8.359×), about 10 minutes after the deploy at 06:34:23, and kept firing with a growing burn rate (9.187×, 10.17×, …).*

![Screenshot 2.5a: Prometheus alerts page, CheckoutSlowBurn FIRING, CheckoutFastBurn still inactive, ErrorsDetected FIRING (3)](screenshots/2.5a-alerts-slowburn-only.png)

*Figure 2.5a — Prometheus Alerts page some 30 minutes after the deploy: `CheckoutSlowBurn` is already FIRING, but `CheckoutFastBurn` is still inactive (the 1h window has not yet reached 14.4×), while the starter `ErrorsDetected` is FIRING (3).*

![Screenshot 2.5b: CheckoutFastBurn is PENDING, condition true for 1m14s, value 15.99, for 2m, severity page, runbook_url set](screenshots/2.5b-fastburn-pending.png)

*Figure 2.5b — `CheckoutFastBurn` expanded: the expression requires the 1h and the 5m burn rate to be above 14.4 at the same time; the alert is **PENDING** (condition true for 1 m 14 s, current 1h burn rate 15.99) and must stay true for `for: 2m` before it fires. It carries `severity="page"`, a `runbook_url` and a `summary` (the UI shows the template; the number is filled in when the notification is sent).*

**Result**

| Item | Value |
|---|---|
| Error ratio after deploy (5m) | ≈ 10 % (≈ 1 in 10 checkouts, the `unionpay` ones; 5m burn rate fluctuates around 17–27×) |
| Burn rate (5m) right after deploy | above 14.4× within about 2–3 minutes (from about 06:36–06:37 UTC), peaks of 24–28× |
| Alert that fired | `CheckoutFastBurn` (page) and, earlier, `CheckoutSlowBurn` (ticket) |
| Time it fired (UTC) | `CheckoutFastBurn`: 07:11:40 (37 min 17 s after the deploy at 06:34:23); `CheckoutSlowBurn`: 06:44:31 (10 min 8 s after) |
| Burn rate (1h) at that moment | 14.78× (first `CheckoutFastBurn` notification) |
| Slow burn (ticket) fired? | Yes, at 06:44:31 UTC (about 10 minutes after the deploy); burn rate 8.36× (6h window) at that moment, rising to 10.5× |

### Explain — Task 2

**Why alert on the burn rate instead of "error ratio > 0.5 %"?**
An error ratio above 0.5 % only compares against the SLO number, it says nothing about how fast the budget is disappearing. A short blip of 1 % for one minute would page someone even though it costs almost nothing, while a steady 0.6 % for weeks would also page although it is a slow problem. The burn rate (ratio / 0.005) expresses urgency: 14.4× means the whole 30-day budget would be gone in about 2 days and 2 % of it is burned every hour, so a human must act now; 6× is slower and can wait for a ticket. Thresholds are tied to the business objective, so the alert is both meaningful and actionable.

**Why two windows per alert?**
The long window (1h or 6h) proves the problem is significant and not a short spike, which avoids false pages. The short window (5m or 30m) proves the problem is still happening right now, so the alert stops soon after the fix instead of staying red for an hour because of old errors. Both must be true at the same time.

**Why did (or didn't) the fast-burn alert fire soon after the deploy, although the error ratio jumped at once?**
The 5m ratio jumps to about 10 % (burn rate about 20×) within minutes, so that half of the condition is true almost immediately. The 1h window, however, averages the bad minutes with the good minutes from before the deploy, so its ratio rises only gradually; it needs about 7.2 % (14.4 × 0.5 %) before it crosses the threshold. With roughly 10 % of checkouts failing, that takes a good part of an hour (and the `for: 2m` adds a little more). That delay is the price paid for not paging on short blips; the faster `HighErrorRatio` alert from Task 3 covers early detection. In my run the 5m burn rate crossed 14.4× about two to three minutes after the deploy (06:36–06:37 UTC), but the 1h burn rate only reached 14.4× around 07:09–07:10 UTC; after staying true for the 2 minutes of `for:` the alert fired at **07:11:40 UTC, 37 minutes after the deploy**, with a first burn rate of 14.78×. The ticket-level `CheckoutSlowBurn` (lower threshold of 6×) fired much earlier, at 06:44:31 UTC, 10 minutes after the deploy.

---

## Task 3 — The noisy alert

**Goal:** show how bad the starter alerting is, then fix it and compare.

### 3.1 BEFORE — starter config

Files in place: starter `ErrorsDetected` rule and the starter `alertmanager.yml` (`group_by: ["..."]`, `group_wait: 0s`, `repeat_interval: 1m`).

Run: payments 1.0.0 for 15 minutes, then 1.1.0 for 15 minutes.

| Event | Time (UTC) |
|---|---|
| Window start (15 min of 1.0.0) | 2026-11-27 06:19:23 UTC |
| Deploy 1.1.0 | 2026-11-27 06:34:23 UTC |
| Window end (15 min after deploy) | 2026-11-27 06:49:23 UTC |

```bash
docker compose logs --since "<window start>" --until "<window end>" webhook | grep -c FIRING
docker compose logs --since "<window start>" --until "<window end>" webhook | grep -c RESOLVED
docker compose logs --since "<window start>" --until "<window end>" webhook | grep FIRING | sort | uniq -c | sort -rn | head
```

![Screenshot 3.1: webhook log with the starter config, 51 FIRING and 14 RESOLVED notifications in 30 minutes, mostly ErrorsDetected on /api/search](screenshots/3.1-webhook-before-counts.png)

*Figure 3.1 — starter config, window 06:19:23–06:49:23 UTC: **51 FIRING** and **14 RESOLVED** notifications (65 in total) in 30 minutes. The first 20 `ErrorsDetected` lines are mostly `shop /api/search 500` firing and resolving again and again, with the real incident (`shop /api/checkout 502` and `payments /api/pay 500`, after the deploy at 06:34:23) buried among them. Every notification goes to `/everyone`.*
The counting commands and their output are shown in Figure 3.1: `grep -c FIRING` = **51**, `grep -c RESOLVED` = **14**.

![Screenshot 3.2a: grep -c ErrorsDetected returns 60 in the same window](screenshots/3.2a-count-errorsdetected.png)

![Screenshot 3.2b: the remaining 5 notifications are CheckoutSlowBurn, burn rate 8.359x rising to 10.52x](screenshots/3.2b-other-alerts.png)

*Figures 3.2a and 3.2b — of the 65 notifications, **60** are `ErrorsDetected`. The other **5** are `CheckoutSlowBurn` (severity `ticket`) firing for the checkout SLO, with a burn rate that rises from 8.36× to 10.52× (threshold 6×, 6h window). All of them went to the same `/everyone` channel.*

**Which notifications needed a human?** Only **one** real incident: the payments 1.1.0 failures (`/api/pay` 500 → `/api/checkout` 502). Everything caused by the occasional `/api/search` 500 on 1.0.0 (background noise) did not need a human, and the repeated copies of the same incident every minute did not either. The five `CheckoutSlowBurn` notifications belong to the same incident and are the only ones that carry a useful number (burn rate 8.4× rising to 10.5×), but they were mixed into the same channel as the noise and repeated every minute.

### 3.2 The fix

`monitoring/rules.yml` — `ErrorsDetected` replaced by:
```yaml
- alert: HighErrorRatio
  expr: |
    (sum by (job) (rate(http_requests_total{status=~"5.."}[5m]))
     / sum by (job) (rate(http_requests_total[5m])) > 0.05)
    and
    (sum by (job) (rate(http_requests_total[5m])) > 0.1)
  for: 2m
  labels: { severity: page }
  annotations:
    summary: "{{ $labels.job }}: {{ $value | humanizePercentage }} of requests fail with 5xx (threshold 5%, 5m window)"
    runbook_url: "https://github.com/Inria-io/lab14-incidents/blob/main/runbooks/high-error-ratio.md"
```
Why it is better: a **ratio** instead of "any error", a **minimum of traffic** (0.1 req/s) so quiet services do not alert on one failure, `for: 2m` so blips are ignored, evaluated **per service** (`by (job)`), a **summary with the number** and a **runbook_url**.

`monitoring/alertmanager.yml`:
```yaml
route:
  receiver: tickets
  group_by: [alertname, job]
  group_wait: 30s
  group_interval: 5m
  repeat_interval: 4h
  routes:
    - matchers: ['severity="page"']
      receiver: pager
```

```bash
docker run --rm -v "$PWD/monitoring:/m" --entrypoint promtool prom/prometheus:v3.16.0 check rules /m/rules.yml
docker run --rm -v "$PWD/monitoring:/m" --entrypoint amtool prom/alertmanager:v0.35.0 check-config /m/alertmanager.yml
curl -X POST localhost:9090/-/reload
curl -X POST localhost:9093/-/reload
```

![Screenshot 3.3: rollback to 1.0.0 at 07:30:52 UTC, final rules and alertmanager copied, promtool SUCCESS (8 rules), amtool SUCCESS (2 receivers), both reloads](screenshots/3.3-checks-and-reload.png)

*Figure 3.3 — rollback of payments to 1.0.0 (`date -u` = 07:30:52 UTC), then the final `rules.yml` and `alertmanager.yml` are installed. `promtool check rules` → **SUCCESS: 8 rules found**; `amtool check-config` → **SUCCESS** (route, 2 receivers); both services are reloaded with `curl -X POST …/-/reload`.*

![Screenshot 3.3b: Prometheus rules page after the reload with groups availability (TargetDown, HighErrorRatio) and checkout-slo, all rules OK](screenshots/3.3b-rules-after-reload.png)

*Figure 3.3b — Prometheus after the reload: group `availability` contains `TargetDown` and the new `HighErrorRatio`; `ErrorsDetected` is gone. The group `checkout-slo` is unchanged. Every rule has health OK.*

**Routing test (short rehearsal stop of payments).** To check the new routing before the official run, payments was stopped at 11:29:20 UTC and started again at 11:30:50 UTC (1 min 30 s) while it was running version 1.1.0 (deployed at 11:26:13 UTC). This test is **not** the official Final Challenge run (see POSTMORTEM.md); it only proves the alert routing.

![Screenshot 3.3c: Prometheus alerts page, HighErrorRatio expanded with its expression, for 2m, severity page, runbook_url and summary; all alerts inactive](screenshots/3.3c-highratio-rule-inactive.png)

*Figure 3.3c — the new `HighErrorRatio` alert: ratio of 5xx over all requests per `job` above 5 %, **and** more than 0.1 req/s (minimum traffic), `for: 2m`, `severity="page"`, a `runbook_url` and a summary with the percentage. Before the test all groups are INACTIVE: with payments on 1.0.0 nothing alerts.*

![Screenshot 3.3d: Prometheus alerts page, TargetDown FIRING for payments:8000 after 37 seconds, HighErrorRatio PENDING](screenshots/3.3d-targetdown-firing.png)

*Figure 3.3d — with payments stopped, `TargetDown` for `payments:8000` is FIRING (active for 37 s, `for: 30s`, severity `page`), and `HighErrorRatio` is PENDING.*

![Screenshot 3.3e: Alertmanager UI, alert TargetDown job payments grouped under the receiver pager](screenshots/3.3e-alertmanager-pager.png)

*Figure 3.3e — Alertmanager groups the alert by `alertname` and `job` and routes it to the receiver **`pager`** (because `severity="page"`), no longer to `/everyone`.*

### 3.3 AFTER — same 30 minutes

Roll back to 1.0.0 for 15 minutes, then deploy 1.1.0 for 15 minutes, and count again between the same kind of window.

| Event | Time (UTC) |
|---|---|
| Window start (15 min of 1.0.0) | 2026-11-27 11:24:31 UTC |
| Deploy 1.1.0 (official run, `fc.sh`) | 2026-11-27 11:39:30 UTC |
| Window end (15 min after deploy) | 2026-11-27 11:54:33 UTC |

![Screenshot 3.4: Prometheus alerts page with the new alerts during the 1.1.0 phase, HighErrorRatio FIRING](screenshots/3.4-alerts-during-1.1.0.png)

*Figure 3.4 — Prometheus alerts page while payments runs 1.1.0 (after the fix): the new `HighErrorRatio` is FIRING (one alert for the service instead of one notification per label combination), `CheckoutSlowBurn` is FIRING as well, `TargetDown` and `CheckoutFastBurn` are inactive.*
![Screenshot 3.5: output of fc.sh, count of notifications in the after window 11:24:31 to 11:54:33 UTC: FIRING 4, RESOLVED 2, then stop and start of payments](screenshots/3.5-fc-count-stop-start.png)

*Figure 3.5 — output of `fc.sh` (the script that runs the Final Challenge and records every time). After 15 minutes on 1.1.0 it counts the notifications of the window **11:24:31–11:54:33 UTC**: **FIRING 4, RESOLVED 2**. Note: this window also contains the short test stop of payments (11:29:20–11:30:50, see Figures 3.3c–3.3e), so the real number for the official run is not higher than these 6 notifications. Then the script stops payments at 11:54:34 and starts it again at 11:56:36 UTC.*

### 3.4 Before / after

| | Before (starter) | After (fixed) |
|---|---|---|
| FIRING notifications in 30 min | 51 | 4 |
| RESOLVED notifications | 14 | 2 |
| Total notifications | 65 | 6 |
| Distinct alert names | 2 (`ErrorsDetected` ×60, `CheckoutSlowBurn` ×5) | <…> |
| Notifications that needed a human | <1 incident, buried in noise> | <1, with a number and runbook> |
| Delay before first useful notification | <…> | <≈2–3 min (`for: 2m` + `group_wait: 30s`)> |

### Explain — Task 3

**What is alert fatigue and why is it dangerous?**
Alert fatigue is what happens when people receive so many alerts, mostly useless or repeated, that they start ignoring or muting them (the on-call engineer muted the channel). It is dangerous because the one alert that matters is lost in the noise, so real incidents are noticed late or not at all, and responders burn out.

**What makes an alert actionable?**
It signals a user-visible symptom that needs a human now, it is rare and not duplicated, it carries context (service, number, threshold, window), it links to a runbook that says what to check first, and it goes to the right channel (page vs ticket). If nobody can do anything about it, it should not be an alert.

**Why does a single 500 on `/api/search` not deserve a page?**
Search has a small background error rate (about 0.5 %). One failure is within the SLO, usually fixed by a retry, affects almost nobody, and there is nothing to do. It belongs on a dashboard or a ticket-level ratio alert, not on a pager.

---

## Task 4 — Follow one checkout across two services

**Goal:** use `request_id` to reconstruct one request from the logs of both services. Payments must be on 1.1.0 so that failures exist.

### 4.1 Find a failing checkout in the shop logs

```logql
{service="shop"} | json | status=502
```
![Screenshot 4.1: failing checkouts in the shop logs (status 502), one line expanded showing request_id e79399fee1304e33, card unionpay and upstream_status 500](screenshots/4.1-shop-502.png)

*Figure 4.1 — 168 failing checkouts (`status=502`) in the last 30 minutes. The expanded line is a `POST /api/checkout` with `card: unionpay` and `upstream_status: 500`, i.e. the shop received a 500 from payments. Note that `version` is still `1.0.0` here because only payments was upgraded.*

**Chosen request_id:** `e79399fee1304e33`

### 4.2 All lines of that request from both services

```logql
{service=~"shop|payments"} |= "<request_id>"
```
![Screenshot 4.2: LogQL for request_id e79399fee1304e33 returns 3 lines, from shop (502, upstream_status 500) and payments (1.1.0, ERROR)](screenshots/4.2-follow-request-id.png)

*Figure 4.2 — `{service=~"shop|payments"} |= "e79399fee1304e33"` returns exactly 3 lines (last 1 hour): the shop line (`status 502`, `upstream_status 500`) and the two payments lines (version `1.1.0`, level `ERROR`). One ID tells the whole story across both services.*

| Service | Level | Status | Message |
|---|---|---|---|
| payments | ERROR | – | currency KZT not supported by the new unionpay client |
| payments | INFO/ERROR | 500 | request |
| shop | ERROR | 502 | request (`upstream_status`: 500) |

### 4.3 My own request with a chosen ID

```bash
curl -si -X POST localhost:8000/api/checkout \
  -H 'X-Request-ID: lab-inria-1' \
  -H 'Content-Type: application/json' \
  -d '{"card":"unionpay","amount":1000,"card_number":"4000000000000000"}'
```
```logql
{service=~"shop|payments"} |= "lab-inria-1"
```
![Screenshot 4.3: curl with X-Request-ID lab-inria-1 returns HTTP 502 and echoes the same X-Request-ID header](screenshots/4.3-curl-own-request.png)

*Figure 4.3 — my own checkout with `X-Request-ID: lab-inria-1` and the `unionpay` card (payments 1.1.0): the shop answers `HTTP/1.1 502 BAD GATEWAY` with `{"error":"payment failed","order":"failed"}` (sent at 07:03:34 GMT) and returns the same ID in the `X-Request-ID` response header.*
![Screenshot 4.4: LogQL for lab-inria-1 returns 3 lines, from shop (502, upstream_status 500) and payments (1.1.0, ERROR)](screenshots/4.4-follow-own-request.png)

*Figure 4.4 — `{service=~"shop|payments"} |= "lab-inria-1"` (last 15 minutes) finds my own request: 3 lines, the shop line (`status 502`, `upstream_status 500`, timestamp 07:03:34.162) and the payments lines (version `1.1.0`, level `ERROR`, 07:03:34.154). The ID I chose travelled through both services.*

### 4.4 Where the ID is passed on

In `app.py`, `checkout()` calls payments with this header:
```python
req = urllib.request.Request(f"{PAYMENTS_URL}/api/pay", data=json.dumps(order).encode(),
                             headers={"Content-Type": "application/json",
                                      "X-Request-ID": g.request_id})  # pass it on!
```
**What would break without it:** payments would not receive the ID and `before_request` would generate a **new random ID** for that call, so the shop line and the payments lines would carry different `request_id`s. The query above would return only the shop line, and nobody could connect "payment failed" to the payments error.

### Explain — Task 4

**How does a `request_id` turn logs from two services into one story?**
Every service writes the same ID in each log line of one user action, so a single filter returns the whole path, in time order: the shop received the checkout, payments failed on the unionpay client, the shop answered 502. It acts like a poor man's trace.

**What would a trace add?**
Real distributed tracing adds the structure and timing: parent/child spans, how many milliseconds each hop and each function took, which call is on the critical path, and automatic propagation across many services without grepping.

**Why is `service` a Loki label but `request_id` is not?**
Loki indexes only labels, and each unique label combination creates a new stream. `service` has a few values (low cardinality), so it keeps the index small and queries fast. `request_id` is unique for every request (high cardinality), so as a label it would create millions of tiny streams and destroy performance. It stays in the log line and is found with a line filter (`|= "id"`) or `| json | request_id="…"`.

---

## Task 5 — The dashboard, as code

**Goal:** a "ShopLab — RED" dashboard kept in git, loaded automatically by provisioning.

**Files**
- `dashboards/shoplab.json` (the dashboard, uid `shoplab-red`)
- `monitoring/grafana/dashboards/provider.yml` (from the lab, points to `/var/lib/grafana/dashboards`)
- `compose.yaml` mounts `./dashboards` into the Grafana container

**Panels**

| # | Panel | Datasource | Query | Unit |
|---|---|---|---|---|
| 1 | Request rate by service / route | Prometheus | `sum by (job, route) (rate(http_requests_total[5m]))` | req/s |
| 2 | 5xx ratio by service | Prometheus | `sum by (job) (rate(http_requests_total{status=~"5.."}[5m])) / sum by (job) (rate(http_requests_total[5m]))` | percentunit |
| 3 | p95 latency by route | Prometheus | `histogram_quantile(0.95, sum by (job, route, le) (rate(http_request_duration_seconds_bucket[5m])))` | s |
| 4 | Checkout error budget: burn rate | Prometheus | `checkout:error_ratio:rate1h / 0.005` and `…rate5m / 0.005`, threshold lines at **6** and **14.4** | none |
| 5 | Errors in logs (shop + payments) | Loki | `{service=~"shop\|payments"} \| json \| level="ERROR"` | – |

All time-series panels have the y-axis minimum at 0.

![Screenshot 5.1: ShopLab — RED dashboard with five panels, last 1 hour UTC, while payments runs 1.1.0](screenshots/5.1-dashboard-full.png)

*Figure 5.1 — the provisioned dashboard `ShopLab — RED` (folder `lab14`) with all five panels filled: request rate by service/route, 5xx ratio by service (payments about 10 %, shop a few percent), p95 latency by route (`/api/search` around 1–1.5 s), checkout burn rate, and errors in logs. The change at about 06:35 UTC is the payments 1.1.0 deploy.*
![Screenshot 5.2: checkout error budget burn rate panel, burn rate 1h in green and 5m in yellow, with threshold lines at 6 (orange) and 14.4 (red)](screenshots/5.2-burn-rate-panel.png)

*Figure 5.2 — burn-rate panel with the threshold lines at **6** (orange, ticket) and **14.4** (red, page). The 5-minute burn rate (yellow) jumps to about 20–27× right after the deploy at 06:35 UTC, while the 1-hour burn rate (green) climbs slowly toward the 14.4 line. The y-axis starts at 0.*
![Screenshot 5.3: logs panel with ERROR lines from shop (502) and payments 1.1.0 (500, currency KZT not supported) sharing the same request_id](screenshots/5.3-logs-panel.png)

*Figure 5.3 — the logs panel shows `ERROR` lines from both services. The three lines at 07:13:35 share `request_id` `27f3e5a10abe4f8b`: the shop answers 502 for `unionpay`, payments 1.1.0 answers 500 with "currency KZT not supported by the new unionpay client", and also writes the full `card_number` into the log (a simulated number).*

**Proof that it loads by itself** (run only after all other evidence is collected, because without volumes `down` wipes metrics and logs):
```bash
docker compose down && docker compose up -d
```
📸 **[SCREENSHOT 5.4: Grafana → Dashboards → folder `lab14` → "ShopLab — RED" present right after the restart]**

### Explain — Task 5

**Why keep dashboards in git instead of only in Grafana?**
Git gives version history and diffs (who changed which query and why), code review, rollback, and reproducibility: the whole monitoring stack can be rebuilt on a new machine or after a disaster with `docker compose up`, and the same dashboard can be reused in other environments. A dashboard that exists only in the Grafana database is lost with the container and cannot be reviewed.

**Who is each row of the dashboard for?**
- *Top row (rate, 5xx ratio, p95)* — the on-call engineer and service owners: the RED signals tell in seconds which service or route is unhealthy.
- *Bottom-left (checkout burn rate)* — SRE and product/business owners: how fast the error budget is being spent against the SLO.
- *Bottom-right (errors in logs)* — developers during debugging: the concrete error messages and `request_id`s behind the symptom.

---

## Final Challenge

The full story is in **[POSTMORTEM.md](POSTMORTEM.md)**. Reproduction steps (UTC times recorded with `date -u`):

```bash
PAYMENTS_VERSION=1.1.0 docker compose up -d payments   # deploy 1.1.0
# wait 15 minutes
docker compose stop payments                           # outage
# wait 2 minutes
docker compose start payments
# wait 5 minutes
docker compose up -d payments                          # rollback to 1.0.0
```

📸 **[SCREENSHOT F.1: webhook log (`docker compose logs -t webhook`) for the whole night]**
📸 **[SCREENSHOT F.2: Prometheus `ALERTS` graph over the whole period]**
📸 **[SCREENSHOT F.3: `changes(process_start_time_seconds{job="payments"}[1h])`]**
📸 **[SCREENSHOT F.4: Grafana dashboard over the whole period]**

---

## Conclusion

<2–4 sentences: what you learned, e.g. percentiles vs averages, metrics find where and logs find why, burn-rate alerts reduce noise, request_id links services.>

## Cleanup

```bash
git status                       # no .env, no secrets
docker compose down
docker image rm shoplab-app:1
```
