# Postmortem — payments 1.1.0 release and payments outage

**Status:** resolved  **Author:** Inria Altje Kalalo  **Format:** blameless (it describes how the system allowed the failure, not who caused it)

## 1. Summary
Payments 1.1.0 was deployed and started returning HTTP 500 for every `unionpay` payment (about 10 % of checkouts), which the shop turned into 502 for the customer. In the reproduction of the night, payments was then stopped for 2 minutes, so every checkout failed with 502 "payments unreachable", and the release was finally rolled back to 1.0.0. The official reproduction started at 11:39:30 UTC on 2026-11-27; an earlier, longer run of the same release (06:34:23–07:30:52 UTC, starter alerting) provided the detection evidence below.

## 2. Impact

| Item | Value | Evidence |
|---|---|---|
| Failed checkouts (whole incident) | <N> | query below |
| Failed checkouts during the 1.1.0 phase (unionpay only) | <N> | query below |
| Failed checkouts during the 2-minute outage | <N> | query below |
| Duration of user impact | <from first error to rollback, in minutes> | timeline |
| Error budget consumed (30 days, SLO 99.5 %) | <… % / … minutes of the 216> | calculation below |

📸 **[SCREENSHOT P.1: failed checkouts `increase(...)`]**

```promql
# failed checkouts over the incident (set the window = incident duration, evaluate at the rollback time)
sum(increase(http_requests_total{job="shop",route="/api/checkout",status=~"5.."}[<duration>m]))

# all checkouts in the same window
sum(increase(http_requests_total{job="shop",route="/api/checkout"}[<duration>m]))
```

**Budget calculation**
```
checkouts expected in 30 days  ≈ checkout rate × 2 592 000 s
                                 (sum(rate(http_requests_total{job="shop",route="/api/checkout"}[1h])) × 2 592 000)
error budget in checkouts      = 0.005 × that number
share of budget consumed       = failed checkouts / error budget in checkouts
                               = <N> / <…> = <… %>   (= <… minutes> of the 216-minute budget)
```
Note: <the lab environment has far less than 30 days of traffic; the figure is calculated for a 30-day period at the observed rate.>

## 3. Timeline (UTC)

Get the evidence with: `docker compose logs -t webhook`, the Prometheus **Alerts** page / `ALERTS`, LogQL, and `changes(process_start_time_seconds{job="payments"}[1h])`.

| Time (UTC) | Event | Evidence |
|---|---|---|
| <…> | Deploy payments 1.1.0 | `times.log`; `changes(process_start_time_seconds{job="payments"}[1h])` = 1 |
| <…> | **First error** (first `unionpay` 500) | `{service="payments"} \| json \| level="ERROR" \| msg != "request"` (earliest line) |
| <…> | **First alert** (`ErrorsDetected` or `HighErrorRatio`) | webhook log line with timestamp |
| <…> | **First useful alert** (<HighErrorRatio / CheckoutFastBurn>, with a number and a runbook) | webhook log / Prometheus Alerts |
| <…> | `docker compose stop payments` → **outage begins** | `times.log`; `up{job="payments"} == 0` |
| <…> | `TargetDown` fires | webhook log |
| <…> | Checkouts return 502 "payments unreachable" | `{service="shop"} \| json \| status=502 \| upstream_error != ""` |
| <…> | `docker compose start payments` → outage ends | `times.log`; second process start in `changes(...)` |
| <…> | **Rollback** to 1.0.0 | `times.log`; `changes(process_start_time_seconds{job="payments"}[1h])` = 2 or 3 |
| <…> | **Resolved** (error ratio back to 0, alerts `RESOLVED`) | `checkout:error_ratio:rate5m` = 0; webhook `[RESOLVED]` |

📸 **[SCREENSHOT P.2: webhook log with timestamps]**
📸 **[SCREENSHOT P.3: `ALERTS` in Prometheus across the incident]**
📸 **[SCREENSHOT P.4: `changes(process_start_time_seconds{job="payments"}[1h])`]**
📸 **[SCREENSHOT P.5: LogQL showing the first error]**

## 4. Detection

Evidence from the first 1.1.0 deployment (06:34:23 UTC, starter alert configuration), see REPORT.md Tasks 2–3:

- **First alert:** `ErrorsDetected` (page) within the first minutes, but with no useful information ("errors!!!") and repeated every minute: **65 notifications in 30 minutes** (60 `ErrorsDetected` + 5 `CheckoutSlowBurn`), mostly noise from the background 0.5 % errors of `/api/search`.
- **First useful alert:** `CheckoutSlowBurn` (ticket) at **06:44:31 UTC**, 10 minutes after the deploy, burn rate 8.36× with a runbook-ready summary.
- **Page alert:** `CheckoutFastBurn` at **07:11:40 UTC**, **37 minutes** after the deploy (burn rate 14.78×). It was late on purpose: its 1h window has to fill before it crosses 14.4×.
- **Noise:** `ErrorsDetected` (starter alert) is the noisy one; it was replaced by `HighErrorRatio` (ratio, minimum traffic, `for: 2m`, per service, runbook).
- **Outage:** `TargetDown` (30 s) is the alert that covers the 2-minute stop of payments, routed to `/pager`.

## 5. Root cause

Payments **1.1.0** introduced a new `unionpay` client that does not support the KZT currency, so every payment with `card="unionpay"` returned HTTP 500. Shop translated that into 502 for the customer. About one checkout in ten uses unionpay, which matches the error ratio of about 10 %. Version 1.1.0 also added `card_number` to the log fields, leaking full card numbers into the logs.

**Queries that prove it**

```promql
# who returns the errors, who causes them
sum by (job, route, status) (rate(http_requests_total{status=~"5.."}[5m]))
# error ratio before/after the deploy
sum(rate(http_requests_total{job="shop",route="/api/checkout",status=~"5.."}[5m]))
/ sum(rate(http_requests_total{job="shop",route="/api/checkout"}[5m]))
```
```logql
# failures per card type: only unionpay
sum by (card) (count_over_time({service="payments"} | json | status >= 500 [10m]))
# the error message
{service="payments"} | json | level="ERROR" | msg != "request"
# card numbers in logs (1.1.0 only)
sum by (version) (count_over_time({service="payments"} |~ `[0-9]{16}` | json [1h]))
```

📸 **[SCREENSHOT P.6: failures by card type]**
📸 **[SCREENSHOT P.7: the error message "currency KZT not supported by the new unionpay client"]**
📸 **[SCREENSHOT P.8: error ratio before vs after the deploy]**

**Contributing factors (how the system allowed it):** no automated test for unionpay/KZT payments, no canary or gradual rollout (100 % of traffic moved at once), alerting too noisy to tell the real incident apart, and no log redaction rule for card data.

## 6. What went well / what went badly

**Went well**
- Metrics showed at once that the shop returned 502 while payments returned 500, which pointed to payments as the cause.
- The `request_id` made it possible to follow one failing checkout across both services.
- The rollback was one command and brought the error ratio back to 0.
- The new routing sends `severity=page` alerts to `/pager` and groups them by `alertname` and `job`.

**Went badly**
- The starter `ErrorsDetected` alert produced 65 notifications in 30 minutes for one incident and was muted by the team.
- The page-level burn-rate alert fired only 37 minutes after the deploy because of the 1h window.
- Payments 1.1.0 wrote the full `card_number` into the logs; the lines stay in Loki (retention 168 h).
- No canary: all traffic received 1.1.0 at once, and there was no test for the `unionpay`/KZT case.

## 7. Action items

| # | Action | Type | Owner |
|---|---|---|---|
| 1 | Add an automated test that pays with every supported card type and currency (including unionpay/KZT) in CI before release | prevent | Inria |
| 2 | Release payments through a canary (e.g. 5 % of traffic) and promote only if the 5xx ratio stays below the threshold | prevent | Inria |
| 3 | Keep `HighErrorRatio` (ratio + min traffic + `for:` + runbook) and the burn-rate alerts; delete `ErrorsDetected` | detect | Inria |
| 4 | Add an alert on `increase(http_requests_total{route="/api/pay",status=~"5.."}[5m])` by `card` label, or a log-based alert on `level="ERROR"` | detect | Inria |
| 5 | Redact card data in logs (log at most the last 4 digits), and purge already-stored lines according to policy | prevent | Inria |
| 6 | Document the one-command rollback in the runbook and rehearse it | mitigate | Inria |
