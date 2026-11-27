# lab14-incidents — Observability: incidents, alerts, SLOs and logs

**Student:** Inria Altje Kalalo — **Variant A** (Tasks 1–5) + Final Challenge

ShopLab stack: `shop` and `payments` (one Flask app, two services), a traffic generator,
Prometheus, Alertmanager, a webhook receiver, Loki, Alloy and Grafana, all in Docker Compose.

## Start the stack

```bash
docker compose up -d --build
docker compose ps            # 9 services, all Up
```

| What | URL |
|---|---|
| Prometheus | http://localhost:9090 |
| Alertmanager | http://localhost:9093 |
| Grafana (no login, local only) | http://localhost:3000 — dashboard `lab14 / ShopLab — RED` |
| Loki API | http://localhost:3100 |

Notifications are printed by the webhook receiver: `docker compose logs -f webhook`.

## Deploy / rollback payments

```bash
PAYMENTS_VERSION=1.1.0 docker compose up -d payments   # deploy 1.1.0
docker compose up -d payments                          # roll back to 1.0.0
```

## Repository map

| Path | Content |
|---|---|
| `app/` | `app.py`, `traffic.py`, `Dockerfile`, `requirements.txt` |
| `monitoring/rules.yml` | final rules (`HighErrorRatio` replaces the noisy starter alert, checkout SLO recording rules and burn-rate alerts) |
| `monitoring/alertmanager.yml` | final routing (`group_by [alertname, job]`, `severity=page` → `/pager`, rest → `/tickets`) |
| `monitoring/rules.before.yml`, `alertmanager.before.yml` | starter configuration used for the "before" measurements |
| `dashboards/shoplab.json` | Grafana dashboard "ShopLab — RED" (provisioned automatically) |
| `runbooks/` | one runbook per alert |
| `fc.sh`, `times.log` | script and timestamps of the Final Challenge run |
| `REPORT.md` | report of Variant A (queries, commands, screenshots, answers) |
| `POSTMORTEM.md` | blameless postmortem of the Final Challenge |

## Stop

```bash
docker compose down
docker image rm shoplab-app:1
```
