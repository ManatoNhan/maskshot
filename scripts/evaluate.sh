#!/bin/zsh
# ダミー画像（Tests/Fixtures）で検出率・誤検出・時間を測る。
#
#   scripts/evaluate.sh                              # いまの初期モデル
#   scripts/evaluate.sh --no-llm                     # 規則だけ
#   scripts/evaluate.sh --model A --model B          # モデルの比較
#   scripts/evaluate.sh --repeat 3                   # 繰り返して、ぶれを見る
#   scripts/evaluate.sh generate                     # ダミー画像と正解を作り直す
set -euo pipefail
cd "${0:A:h}/.."
swift build -c release --product maskshot-eval 2>&1 | grep -E "error|warning: unre" || true
exec "$(swift build -c release --show-bin-path)/maskshot-eval" "$@"
