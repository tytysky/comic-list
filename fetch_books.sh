#!/usr/bin/env bash
# 从漫画详情接口按 id 顺序扫描，生成：
#   1 名字
#   2 名字
#   ...
#
# 用法：
#   ./fetch_books.sh                       # 全量：从 id=1 扫到尾，覆盖 Book.txt
#   APPEND=1 ./fetch_books.sh              # 增量：从 Book.txt 最后一条之后接着扫，追加
#   START=30000 OUT=my.txt ./fetch_books.sh
#   MAX_ID=60000 ./fetch_books.sh          # 只扫到 60000（试跑）
#
# 可调环境变量：
#   BASE        接口前缀（默认 http://cdn.xn--49sp21ev1t.com/app/api/v2/detail）
#   START       起始 id（默认：全量 1；增量从最后一条往前 50 个开始复查）
#   MAX_ID      最大 id，0 表示不限制（默认 0）
#   OUT         输出文件（默认 Book.txt）
#   APPEND      1 = 增量追加（默认 0，全量覆盖）
#   BATCH       每批 id 数（默认 4000）
#   PM          并发连接数（默认 1000；实测 800~1200 最快）
#   MISS_LIMIT  连续多少个“漫画不存在”就认为到头（默认 6000，数据里有 2000+ 的空洞）
#   TIMEOUT     单次请求超时秒数（默认 30）
#
# 速度关键：不用 xargs（每个 id 都要 fork 一个 curl 进程），
# 改成 curl 配置文件 + --parallel 多路复用，进程只起一次。

set -uo pipefail

for bin in curl jq; do
    command -v "$bin" >/dev/null 2>&1 || { echo "缺少依赖：$bin" >&2; exit 1; }
done

BASE="${BASE:-http://cdn.xn--49sp21ev1t.com/app/api/v2/detail}"
START="${START:-}"
MAX_ID="${MAX_ID:-0}"
OUT="${OUT:-Book.txt}"
APPEND="${APPEND:-0}"
BATCH="${BATCH:-4000}"
PM="${PM:-1000}"
MISS_LIMIT="${MISS_LIMIT:-6000}"
TIMEOUT="${TIMEOUT:-30}"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir -p "$(dirname "$OUT")"

# 增量模式：从已有文件的最后一条接着扫（往前回退 50 个，顺手更新末尾）
if [ "$APPEND" = "1" ] && [ -s "$OUT" ]; then
    last=$(awk 'NF { id = $1 + 0; if (id > max) max = id } END { print max + 0 }' "$OUT")
    if [ -z "$START" ]; then
        START=$((last - 50))
        [ "$START" -lt 1 ] && START=1
    fi
    mode="增量"
else
    APPEND=0
    [ -z "$START" ] && START=1
    mode="全量"
fi

t0=$(date +%s)
printf '%s扫描 %s/%s .. %s  (每批 %s, 并发 %s) -> %s\n' \
    "$mode" "$BASE" "$START" "${MAX_ID:-∞}" "$BATCH" "$PM" "$OUT" >&2

new="$work/new.txt"
: > "$new"
start0=$START
cur=$START
miss_run=0
total=0
scanned=0
batch=0

# 下载一批 id 到 $dir，失败的 id 打印到 stdout
fetch_batch() {
    local dir="$1" s="$2" e="$3" pm="$4" i
    mkdir -p "$dir"
    local cfg="$dir/cfg.txt"
    : > "$cfg"
    for ((i = s; i <= e; i++)); do
        printf 'url = "%s/%d"\noutput = "%s/%d.json"\n' "$BASE" "$i" "$dir" "$i" >> "$cfg"
    done
    curl -s -K "$cfg" --parallel --parallel-max "$pm" --parallel-immediate \
        -m "$TIMEOUT" --compressed 2>/dev/null

    # 一次性解析本批：id \t code \t name
    jq -r '[(input_filename | capture("(?<id>[0-9]+)\\.json$").id),
            (.code // 0 | tostring),
            ((.data.name // "") | gsub("[\\n\\r\\t]+"; " "))]
           | @tsv' "$dir"/*.json 2>/dev/null \
        | sort -n -k1,1 > "$dir/parsed.tsv"

    # 找出没拿到结果的 id（下载失败/文件损坏），交给补抓
    cut -f1 "$dir/parsed.tsv" > "$dir/have.txt"
    seq "$s" "$e" | grep -vxF -f "$dir/have.txt" || true
}

while :; do
    if [ "$MAX_ID" -gt 0 ] && [ "$cur" -gt "$MAX_ID" ]; then
        break
    fi
    end=$((cur + BATCH - 1))
    if [ "$MAX_ID" -gt 0 ] && [ "$end" -gt "$MAX_ID" ]; then
        end=$MAX_ID
    fi
    batch=$((batch + 1))
    dir="$work/b$batch"

    # 主抓 + 最多 2 轮补抓失败项（补抓用小并发，避免再次被限流）
    failed=$(fetch_batch "$dir" "$cur" "$end" "$PM")
    rnd=0
    while [ -n "$failed" ] && [ "$rnd" -lt 2 ]; do
        rnd=$((rnd + 1))
        printf '\n补抓 %s 个失败 id（第 %s 轮）...\n' \
            "$(echo "$failed" | wc -l)" "$rnd" >&2
        rdir="$work/r$batch-$rnd"
        mkdir -p "$rdir"
        cfg="$rdir/cfg.txt"
        : > "$cfg"
        for i in $failed; do
            printf 'url = "%s/%d"\noutput = "%s/%d.json"\n' "$BASE" "$i" "$rdir" "$i" >> "$cfg"
        done
        curl -s -K "$cfg" --parallel --parallel-max 32 -m "$TIMEOUT" --compressed 2>/dev/null \
            || true
        jq -r '[(input_filename | capture("(?<id>[0-9]+)\\.json$").id),
                (.code // 0 | tostring),
                ((.data.name // "") | gsub("[\\n\\r\\t]+"; " "))]
               | @tsv' "$rdir"/*.json 2>/dev/null >> "$dir/parsed.tsv"
        sort -n -o "$dir/parsed.tsv" -k1,1 "$dir/parsed.tsv"
        cut -f1 "$dir/parsed.tsv" > "$dir/have.txt"
        failed=$(seq "$cur" "$end" | grep -vxF -f "$dir/have.txt" || true)
    done

    # 顺序写入，遇到连续 MISS_LIMIT 个 404 停止
    stop=0
    while IFS=$'\t' read -r id code name; do
        [ -z "${id:-}" ] && continue
        if [ "$code" = "201" ]; then
            printf '%s %s\n' "$id" "$name" >> "$new"
            total=$((total + 1))
            miss_run=0
        elif [ "$code" = "404" ]; then
            miss_run=$((miss_run + 1))
            if [ "$miss_run" -ge "$MISS_LIMIT" ]; then
                stop=1
                break
            fi
        else
            printf '\n警告：id=%s 拿不到有效结果，已跳过\n' "$id" >&2
        fi
    done < "$dir/parsed.tsv"

    scanned=$((end - start0 + 1))
    el=$(( $(date +%s) - t0 + 1 ))
    printf '\r已扫到 id=%s  本次新增 %s 条  %s 个/秒   ' \
        "$end" "$total" "$((scanned / el))" >&2

    [ "$stop" -eq 1 ] && break
    cur=$((end + 1))
done

# 合并：按 id 数字升序，重复 id 只保留一条
merged="$work/merged.txt"
if [ "$APPEND" = "1" ] && [ -s "$OUT" ]; then
    cat "$OUT" "$new" | sort -n -k1,1 -u > "$merged"
else
    sort -n -k1,1 -u "$new" > "$merged"
fi
cat "$merged" > "$OUT"

lines=$(wc -l < "$OUT")
printf '\n完成：本次写入 %s 条，Book 共 %s 条 -> %s（共扫 %s 个 id，用时 %ss）\n' \
    "$total" "$lines" "$OUT" "$scanned" "$(( $(date +%s) - t0 ))" >&2
