# Runbook: HighErrorRatio and TargetDown

**Alerts:** `HighErrorRatio` (more than 5 % of a service's requests return 5xx for 2 minutes, at least 0.1 req/s) and `TargetDown` (a scrape target has been unreachable for 30 s).

## Impact
Users of the affected service get errors. `shop` errors are visible to customers; `payments` errors turn into `502` on `/api/checkout`.

## Diagnose
```promql
sum by (job, route, status) (rate(http_requests_total{status=~"5.."}[5m]))
up
```
```logql
{service="<job>"} | json | level="ERROR" | msg != "request"
```

## Mitigate
- Recent deploy of the failing service: roll it back to the previous version.
- `TargetDown`: `docker compose ps`, then `docker compose start <service>`.

## Escalate
Owner of the failing service if the ratio is still above 5 % 15 minutes after mitigation.
