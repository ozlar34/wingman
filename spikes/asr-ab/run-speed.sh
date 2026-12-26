#!/bin/bash
# Speed + live runs, one model at a time, on the Mac that runs Wingman. Three rounds, in a different order each time.
cd "$(dirname "$0")"; B=${ASRAB:-.build/release/AsrAB}; R=results; mkdir -p $R
r() { echo "$(date +%T) $1"; "$B" "$2" --out "$R/$1.jsonl" "${@:3}" 2>>"$R/run.log" || echo "FAILED $1"; }
pmset -g batt | head -1; pmset -g therm | tail -3; uptime
for m in parakeet nano cohere2; do r "prep-$m" clips --model $m --manifest data/speed3.jsonl; done   # download + first compile
n=0; for order in "parakeet nano cohere2" "nano cohere2 parakeet" "cohere2 parakeet nano"; do n=$((n+1))
  for m in $order; do r "speed-$m-$n" clips --model $m --manifest data/speed.jsonl; done; done
for m in parakeet nano cohere2; do r "live-$m" live --model $m --manifest data/live.jsonl; done
uptime; echo "$(date +%T) all done"
