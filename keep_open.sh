#!/usr/bin/env bash
# Keep the job (and so the tunnel) alive for $MINUTES minutes. GitHub ends any
# job after 6 hours, so cap it below that.
set -euo pipefail

minutes=${MINUTES:-120}
minutes=${minutes%.*}
if (( minutes > 350 )); then
  minutes=350
fi
echo "Keeping the tunnel open for $minutes minutes. Cancel the run to end it sooner."
sleep $(( minutes * 60 ))
