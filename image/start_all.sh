#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
for dir in */; do
    [[ -f "$dir/docker-compose.yml" || -f "$dir/compose.yml" ]] || continue
    (cd "$dir" && docker compose up -d --no-build --pull never --wait --wait-timeout 90)
done
