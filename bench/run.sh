#!/usr/bin/env bash
#
# bench/run.sh — mesure le coût UPS de Smart Train Combinator sur une carte de test.
#
# Factorio tourne en headless dans un dossier de données isolé (jamais dans
# ~/.factorio) avec base + flib + STC (le dépôt, en lien) + stc-bench, le mod
# qui construit la carte dans son on_init.
#
# Usage :
#   bench/run.sh create          # (re)génère la sauvegarde de test
#   bench/run.sh measure [ticks] # benchmark, résumé de scriptUpdate (défaut 3600 ticks)
#   bench/run.sh check           # recâble une gare et vérifie que STC le remarque
#   bench/run.sh save            # copie la sauvegarde dans ~/.factorio/saves pour y jouer
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="${STC_BENCH_DIR:-$ROOT/bench/.work}"
FACTORIO="${FACTORIO:-$HOME/.steam/debian-installation/steamapps/common/Factorio/bin/x64/factorio}"
SAVE="$WORK/data/stc-bench.zip"
# The first ticks carry the save load and every train's first path request.
readonly WARMUP=300

setup() {
  local cachetest="${1:-false}"
  mkdir -p "$WORK/data" "$WORK/mods"
  cat > "$WORK/config.ini" <<EOF
[path]
read-data=__PATH__system-read-data__
write-data=$WORK/data
EOF
  ln -sfn "$ROOT" "$WORK/mods/smart-train-combinator"
  ln -sfn "$ROOT/bench/stc-bench" "$WORK/mods/stc-bench"
  ln -sfn "$ROOT/bench/stc-cachetest" "$WORK/mods/stc-cachetest"
  local flib
  flib="$(ls "$HOME"/.factorio/mods/flib_*.zip | sort -V | tail -1)"
  ln -sfn "$flib" "$WORK/mods/$(basename "$flib")"
  cat > "$WORK/mods/mod-list.json" <<'EOF'
{"mods":[
  {"name":"base","enabled":true},
  {"name":"space-age","enabled":false},
  {"name":"quality","enabled":false},
  {"name":"elevated-rails","enabled":false},
  {"name":"flib","enabled":true},
  {"name":"smart-train-combinator","enabled":true},
  {"name":"stc-bench","enabled":true},
  {"name":"stc-cachetest","enabled":CACHETEST}
]}
EOF
  sed -i "s/CACHETEST/$cachetest/" "$WORK/mods/mod-list.json"
}

run() { "$FACTORIO" -c "$WORK/config.ini" --mod-directory "$WORK/mods" "$@"; }

case "${1:-}" in
  create)
    setup
    rm -f "$SAVE"
    run --create "$SAVE" | grep -E "Error|Done" || true
    ;;
  measure)
    setup
    ticks="${2:-3600}"
    run --benchmark "$SAVE" --benchmark-ticks "$((ticks + WARMUP))" --benchmark-verbose all \
      | tee "$WORK/last-run.log" | python3 -c '
import sys
warmup = int(sys.argv[1])
col, script, whole = None, [], []
for line in sys.stdin:
    f = line.rstrip().split(",")
    if f[0] == "tick":
        col = {name: i for i, name in enumerate(f)}
    elif col and f[0][:1] == "t" and f[0][1:].isdigit() and int(f[0][1:]) >= warmup:
        script.append(int(f[col["scriptUpdate"]]) / 1e6)
        whole.append(int(f[col["wholeUpdate"]]) / 1e6)
if not script:
    sys.exit("no tick measured: the run failed, see the Factorio output above")
script.sort()
print("ticks %d" % len(script))
print("scriptUpdate  avg %.3f ms  p99 %.3f ms  max %.3f ms"
      % (sum(script) / len(script), script[int(len(script) * 0.99)], script[-1]))
print("wholeUpdate   avg %.3f ms  max %.3f ms  ticks over 16.7 ms: %d"
      % (sum(whole) / len(whole), max(whole), sum(1 for w in whole if w > 1000 / 60)))
' "$WARMUP" || { grep -A8 -- "-- Error --" "$WORK/last-run.log"; exit 1; }
    ;;
  check)
    setup true
    run --benchmark "$SAVE" --benchmark-ticks 800 > "$WORK/last-run.log" || true
    grep -oE "CACHETEST .*" "$WORK/last-run.log" || { grep -A8 -- "-- Error --" "$WORK/last-run.log"; exit 1; }
    ! grep -q "CACHETEST .*FAIL" "$WORK/last-run.log"
    ;;
  save)
    cp "$SAVE" "$HOME/.factorio/saves/stc-bench.zip"
    echo "Copié dans ~/.factorio/saves/stc-bench.zip (activer le mod stc-bench, lié depuis bench/stc-bench)."
    ;;
  *)
    sed -n '3,14p' "$0"
    exit 2
    ;;
esac
