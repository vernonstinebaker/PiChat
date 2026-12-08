#!/bin/bash
# Micro-benchmark for the PiChat CLI against an OpenAI-compatible endpoint.
#
# Runs a fixed prompt set through `PiChatCLI` (one fresh Agent per prompt,
# unless the prompt contains newlines, which become multiple turns in one
# process) and records wall time plus the CLI's usage line to CSV.
#
# Usage:
#   Scripts/bench.sh model1 [model2 ...]
#   Scripts/bench.sh --reps 3 --out /tmp/bench.csv mlx-community/Qwen3.8-27B-4bit
#   Scripts/bench.sh --prompt "Say OK" --prompt $'Read PLAN.md\nSummarize it' <model>
#   Scripts/bench.sh --models-file models.txt --timeout 600
#
# Notes:
# - Build happens once (release by default). Use --debug or --no-build.
# - The first run per model includes model load time on the server; use
#   --reps > 1 and treat rep 1 as warm-up.
# - The CLI runs with AgentConfig defaults (compaction disabled), so this
#   measures the thin loop, not long-context behavior.

set -u

BASE_URL="http://127.0.0.1:5801"
REPS=1
TIMEOUT=300
OUT=""
CONFIG="release"
DO_BUILD=1
KEEP_ARTIFACTS=0
MODELS_FILE=""
PROMPTS=()
MODELS=()

DEFAULT_PROMPTS=(
    "Reply with exactly: OK"
    "Run the shell command \"pwd\" and then reply with its output only."
    "What is 17 * 23? Reply with the number only."
)

usage() {
    sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

die() {
    echo "bench: $*" >&2
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --base) BASE_URL="$2"; shift 2 ;;
        --reps) REPS="$2"; shift 2 ;;
        --timeout) TIMEOUT="$2"; shift 2 ;;
        --out) OUT="$2"; shift 2 ;;
        --models-file) MODELS_FILE="$2"; shift 2 ;;
        --prompt) PROMPTS+=("$2"); shift 2 ;;
        --debug) CONFIG="debug"; shift ;;
        --no-build) DO_BUILD=0; shift ;;
        --keep-artifacts) KEEP_ARTIFACTS=1; shift ;;
        -h|--help) usage 0 ;;
        --*) die "unknown option: $1" ;;
        *) MODELS+=("$1"); shift ;;
    esac
done

if [[ -n "$MODELS_FILE" ]]; then
    [[ -f "$MODELS_FILE" ]] || die "models file not found: $MODELS_FILE"
    while IFS= read -r line; do
        line="${line%%#*}"
        line="$(echo "$line" | xargs)"
        [[ -n "$line" ]] && MODELS+=("$line")
    done < "$MODELS_FILE"
fi
[[ ${#MODELS[@]} -gt 0 ]] || usage 1
[[ ${#PROMPTS[@]} -gt 0 ]] || PROMPTS=("${DEFAULT_PROMPTS[@]}")

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT" || die "cannot cd to repo root"

curl -fsS --max-time 5 "$BASE_URL/v1/models" >/dev/null 2>&1 \
    || die "no OpenAI-compatible server at $BASE_URL"

if [[ $DO_BUILD -eq 1 ]]; then
    echo "bench: building PiChatCLI ($CONFIG)" >&2
    swift build -c "$CONFIG" --product PiChatCLI >&2 || die "build failed"
fi
BIN="$(swift build -c "$CONFIG" --show-bin-path)/PiChatCLI"
[[ -x "$BIN" ]] || die "CLI binary not found: $BIN"

if [[ -z "$OUT" ]]; then
    OUT="$REPO_ROOT/bench-$(date +%Y%m%d-%H%M%S).csv"
fi
echo "model,prompt_id,rep,elapsed_s,prompt_tokens,cached_tokens,completion_tokens,total_tokens,schemas,exit_code,timed_out,error" > "$OUT"

ARTIFACTS="$(mktemp -d "${TMPDIR:-/tmp}/pichat-bench.XXXXXX")"
cleanup() {
    if [[ $KEEP_ARTIFACTS -eq 0 ]]; then
        rm -rf "$ARTIFACTS"
    else
        echo "bench: artifacts kept in $ARTIFACTS" >&2
    fi
}
trap cleanup EXIT

now() {
    perl -MTime::HiRes=time -e 'printf "%.3f\n", time'
}

# Runs "$@" with stdin/stdout/stderr inherited, killed after $TIMEOUT seconds.
# `perl alarm` keeps the command in the foreground so the caller's stdin
# redirection is preserved (a bash background job would get /dev/null).
run_with_timeout() {
    local secs="$1"
    shift
    perl -e 'alarm shift; exec @ARGV' "$secs" "$@"
}

field() {
    local key="$1" line="$2"
    sed -n "s/.*${key}=\\([0-9]*\\).*/\\1/p" <<<"$line" | head -1
}

# Per model × prompt means from the CSV, printed to stderr so stdout stays
# the CSV path. Runs without usage are excluded from the token means.
summarize() {
    awk -F, '
    NR == 1 { next }
    {
        key = $1 SUBSEP $2
        if (!(key in seen)) { seen[key] = 1; order[++nkeys] = key }
        runs[key]++
        elapsed[key] += $4
        if ($5 != "") {
            used[key]++
            prompt[key] += $5
            cached[key] += $6
            completion[key] += $7
        }
        if ($11 == 1) timeouts[key]++
        if ($12 == 1) errors[key]++
    }
    END {
        printf "%-46s %-3s %4s %8s %9s %9s %9s %4s %4s\n",
            "model", "id", "n", "mean_s", "prompt", "cached", "compl", "to", "err"
        for (i = 1; i <= nkeys; i++) {
            key = order[i]
            split(key, parts, SUBSEP)
            if (used[key] > 0) {
                printf "%-46s %-3s %4d %8.1f %9d %9d %9d %4d %4d\n",
                    parts[1], parts[2], runs[key], elapsed[key] / runs[key],
                    prompt[key] / used[key], cached[key] / used[key],
                    completion[key] / used[key], timeouts[key], errors[key]
            } else {
                printf "%-46s %-3s %4d %8.1f %9s %9s %9s %4d %4d\n",
                    parts[1], parts[2], runs[key], elapsed[key] / runs[key],
                    "-", "-", "-", timeouts[key], errors[key]
            }
        }
    }' "$OUT" >&2
}

echo "bench: base=$BASE_URL reps=$REPS timeout=${TIMEOUT}s prompts=${#PROMPTS[@]} models=${#MODELS[@]}" >&2

for model in "${MODELS[@]}"; do
    for p_index in "${!PROMPTS[@]}"; do
        prompt_id="P$((p_index + 1))"
        for rep in $(seq 1 "$REPS"); do
            tag="${prompt_id}-r${rep}"
            input="$ARTIFACTS/${model//\//_}-${tag}.in"
            out="$ARTIFACTS/${model//\//_}-${tag}.out"
            err="$ARTIFACTS/${model//\//_}-${tag}.err"
            printf '%s\n' "${PROMPTS[$p_index]}" > "$input"

            start="$(now)"
            run_with_timeout "$TIMEOUT" "$BIN" "$BASE_URL" "$model" \
                < "$input" > "$out" 2> "$err"
            rc=$?
            end="$(now)"
            elapsed="$(perl -e "printf '%.2f', $end - $start")"

            timed_out=0
            [[ $rc -eq 137 || $rc -eq 142 || $rc -eq 143 ]] && timed_out=1
            error_flag=0
            grep -q '^Error: ' "$out" && error_flag=1
            usage_line="$(grep -m1 '^\[usage ' "$out" || true)"
            if [[ -n "$usage_line" ]]; then
                prompt_tokens="$(field prompt "$usage_line")"
                cached_tokens="$(field cached "$usage_line")"
                completion_tokens="$(field completion "$usage_line")"
                total_tokens=$((prompt_tokens + completion_tokens))
                schemas="$(field schemas "$usage_line")"
            else
                prompt_tokens=""; cached_tokens=""; completion_tokens=""; total_tokens=""; schemas=""
            fi

            printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' \
                "$model" "$prompt_id" "$rep" "$elapsed" \
                "$prompt_tokens" "$cached_tokens" "$completion_tokens" "$total_tokens" \
                "$schemas" "$rc" "$timed_out" "$error_flag" >> "$OUT"

            printf '  %-48s %s rep %s  %6ss  %s\n' \
                "$model" "$prompt_id" "$rep" "$elapsed" \
                "${usage_line:-no usage (exit $rc)}" >&2
        done
    done
done

echo "bench: wrote $OUT" >&2
summarize
echo "$OUT"
