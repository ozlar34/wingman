#!/bin/bash
# Accuracy runs. Time does not matter here, so other work on the Mac is fine.
cd "$(dirname "$0")"; B=.build/release/AsrAB; R=results; mkdir -p $R
r() { echo "$(date +%T) $1"; "$B" clips --out "$R/$1.jsonl" "${@:2}" 2>>"$R/run.log" || echo "FAILED $1"; }
r clips-parakeet       --model parakeet --manifest data/clips.jsonl
r names-parakeet-vocab --model parakeet --manifest data/names.jsonl --vocab data/names.json
r clips-nano           --model nano     --manifest data/clips.jsonl
r clips-nano-lang      --model nano     --manifest data/clips.jsonl --lang given
r clips-nano-clean     --model nano     --manifest data/clips.jsonl --mode clean
r clips-cohere2        --model cohere2  --manifest data/clips.jsonl
echo "$(date +%T) all done"
