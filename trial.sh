#!/bin/sh
set -eu
cd "$(dirname "$0")"
if pgrep -ix 'i3modoki|mini-wm|AeroSpace' >/dev/null; then
    echo 'i3modoki または AeroSpace が実行中です。メニューから終了してください。' >&2
    exit 1
else
    code=$?
    [ "$code" -eq 1 ] || exit "$code"
fi
nohup .build/debug/i3modoki --balance "$@" </dev/null >>logs/trial-run.log 2>&1 &
pid=$!
sleep 2
kill -0 "$pid"
echo "i3modoki PID $pid"
