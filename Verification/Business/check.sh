#!/usr/bin/env bash
# Run from the repository root. Compares debug and release output, then checks both against check.py.
set -euo pipefail
mkdir -p .build
python3 Verification/Business/check.py cases > .build/business-cases.jsonl
for config in debug release; do
    swift run --package-path Verification/Business -c "$config" Business < .build/business-cases.jsonl > ".build/business-$config.jsonl"
done
cmp .build/business-debug.jsonl .build/business-release.jsonl >&2
python3 Verification/Business/check.py compare .build/business-cases.jsonl .build/business-debug.jsonl
