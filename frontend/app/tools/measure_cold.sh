#!/bin/zsh
# measure_cold.sh [rounds]: what the launch warm-up (Warm.swift) saves on the first scan after the file cache is emptied.
# Each round: sudo purge, then a scan of a fresh copy of docs/design/assets/photos/*.jpg (no warm-up); sudo purge, then the
# warm-up's two steps (read the model 1 MB at a time; run the engine with no folder), then the same scan. "model ready" is
# spawn to .story/ existing (the engine makes it right after loading the model); "scan" is spawn to exit. Seconds.
# Run it yourself (it asks for your password once): frontend/app/tools/measure_cold.sh 3
# ENGINE=/Applications/afterimg.app/Contents/MacOS/story to time the app's copy. PURGE=true for a dry run without sudo.
# purge empties the file cache only: code-signature and syspolicy caches stay warm, so a real boot can be slower than this.
set -uo pipefail
zmodload zsh/datetime
REPO=${REPO:-${0:A:h:h:h:h}}   # this file is <repo>/frontend/app/tools/measure_cold.sh
ENGINE=${ENGINE:-$REPO/backend/build/release/story}
MODEL=$REPO/backend/models/clipiqa_img.onnx
PURGE=${PURGE:-sudo purge}
P=($REPO/docs/design/assets/photos/*.jpg(N))
[[ -x $ENGINE && -f $MODEL && $#P -gt 0 ]] || { echo "need $ENGINE, $MODEL and photos in docs/design/assets/photos"; exit 1 }
T=$(mktemp -d)
trap 'rm -rf $T' EXIT
[[ $PURGE == "sudo purge" ]] && sudo -v

scan() {   # scan <dir>: prints "model ready X s, scan Y s"
  local t0=$EPOCHREALTIME ready=""
  $ENGINE $1 >/dev/null 2>$T/err & local pid=$!
  while kill -0 $pid 2>/dev/null; do
    [[ -z $ready && -d $1/.story ]] && ready=$(( EPOCHREALTIME - t0 ))
    sleep 0.005
  done
  wait $pid || { echo "engine failed: $(tail -1 $T/err)"; exit 1 }
  [[ -z $ready ]] && ready=$(( EPOCHREALTIME - t0 ))
  printf "model ready %.2f s, scan %.2f s" $ready $(( EPOCHREALTIME - t0 ))
}
fresh() { rm -rf $T/p; mkdir $T/p; cp $P $T/p/; }

for r in $(seq 1 ${1:-1}); do
  fresh; eval $PURGE; sleep 2
  echo "round $r  no warm-up:   $(scan $T/p)"
  fresh; eval $PURGE; sleep 2
  t0=$EPOCHREALTIME; dd if=$MODEL of=/dev/null bs=1m 2>/dev/null; t1=$EPOCHREALTIME
  $ENGINE >/dev/null 2>&1 || true; t2=$EPOCHREALTIME
  w=$(printf "(warm-up: read %.2f s, engine %.2f s)" $(( t1 - t0 )) $(( t2 - t1 )))
  echo "round $r  with warm-up: $(scan $T/p)  $w"
done
echo "cached, for reference: $(fresh; scan $T/p)"
