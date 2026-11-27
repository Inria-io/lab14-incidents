#!/bin/bash
mark() { echo "$(date -u +%FT%TZ) $*" | tee -a times.log; }
mark "deploy 1.1.0 (official run)"
D3=$(date -u +%FT%TZ)
S=$(date -u -d "$D3 - 15 minutes" +%FT%TZ)
PAYMENTS_VERSION=1.1.0 docker compose up -d payments
echo ">>> menunggu 15 menit (jangan tutup terminal)..."
sleep 900
E=$(date -u +%FT%TZ)
echo ">>> HITUNGAN AFTER, jendela $S sampai $E"
echo -n "FIRING:   "; docker compose logs --since "$S" --until "$E" webhook | grep -c FIRING
echo -n "RESOLVED: "; docker compose logs --since "$S" --until "$E" webhook | grep -c RESOLVED
docker compose logs -t --since "$S" --until "$E" webhook > after_window.log
mark "stop payments"
docker compose stop payments
sleep 120
mark "start payments"
docker compose start payments
sleep 300
mark "rollback 1.0.0 (final)"
docker compose up -d payments
mark "selesai"
