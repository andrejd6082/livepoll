#!/usr/bin/env bash
# Makes the two QR codes the audience scans: the vote page and the live results.
# The laptop's IP changes on every Wi-Fi network, so run this again on the day,
# once connected to the network the phones will use.
#
#   ./scripts/make-qr.sh             # uses this Mac's Wi-Fi IP
#   ./scripts/make-qr.sh 10.0.0.42   # or give the IP yourself
#
# Needs qrencode (macOS: brew install qrencode; Debian/Ubuntu: apt install qrencode).
set -euo pipefail

IP="${1:-$(ipconfig getifaddr en0 2>/dev/null || hostname -I 2>/dev/null | awk '{print $1}')}"
if [ -z "$IP" ]; then
  echo "Could not find the Wi-Fi IP; pass it as the first argument." >&2
  exit 1
fi

OUT="$(cd "$(dirname "$0")/.." && pwd)/docs/qr"
mkdir -p "$OUT"

qrencode -s 12 -m 2 -o "$OUT/vote.png"   "http://$IP:8080"
qrencode -s 12 -m 2 -o "$OUT/result.png" "http://$IP:8081"

echo "Vote:    http://$IP:8080  -> $OUT/vote.png"
echo "Results: http://$IP:8081  -> $OUT/result.png"
