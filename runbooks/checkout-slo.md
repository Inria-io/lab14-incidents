# Runbook: Checkout SLO burn-rate alerts

**Alerts:** `CheckoutFastBurn` (severity `page`, 14.4x) and `CheckoutSlowBurn` (severity `ticket`, 6x)

## SLO
99.5 % of checkouts succeed over 30 days. Error budget = 0.5 % = **216 minutes** of full outage.
Burn rate = checkout error ratio / 0.005.

| Alert | Windows | Burn rate | Budget consumed if it continues | Action |
|---|---|---|---|---|
| CheckoutFastBurn | 1h and 5m | > 14.4 | 2 % of the monthly budget per hour | Page, act now |
| CheckoutSlowBurn | 6h and 30m | > 6 | 5 % of the monthly budget per 6 hours | Ticket, look today |

## Impact
Customers cannot complete payment. Revenue is lost for every failed checkout.

## Diagnose (5 minutes)
1. Which service returns the errors, and which one causes them?
   ```promql
   sum by (job, route, status) (rate(http_requests_total{status=~"5.."}[5m]))
   ```
   `shop /api/checkout 502` together with `payments /api/pay 500` means the cause is **payments**.
2. Did a deploy happen just before the errors started?
   ```promql
   changes(process_start_time_seconds{job="payments"}[1h])
   ```
   ```logql
   {service="payments"} | json | version != "" | line_format "{{.version}}"
   ```
3. What do the failing requests have in common?
   ```logql
   sum by (card) (count_over_time({service="payments"} | json | status >= 500 [10m]))
   {service="payments"} | json | level="ERROR" | msg != "request"
   ```
4. Follow one failing request across both services (take `request_id` from the shop logs):
   ```logql
   {service=~"shop|payments"} |= "<request_id>"
   ```

## Mitigate
- If a payments release is the cause: **roll back** (`docker compose up -d payments`, version 1.0.0). Burn rate drops within minutes.
- If payments is down (`TargetDown`): restart it (`docker compose start payments`) and check `docker compose logs payments`.

## Escalate
Payments team on-call if rollback does not restore the ratio below 0.5 % within 15 minutes.

## After the incident
Write a blameless postmortem and record how much of the 30-day budget was consumed.
