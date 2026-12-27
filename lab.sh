#!/bin/sh
set -eu
cd "$(dirname "$0")"
umask 077
mkdir -p .lab logs
app=.build/debug/i3modoki
case "${1:-watch}" in
    swap|switch|lifecycle|split)
        exec "$app" --submit "$1" "${2:-2}" ;;
    stop)
        : >.lab/stop
        exit 0 ;;
    status)
        cat .lab/status 2>/dev/null || echo offline
        if [ -f .lab/commands.json ]; then cat .lab/commands.json; fi
        exit 0 ;;
    watch) ;;
    *) echo "usage: sh lab.sh [watch|swap N|switch N|lifecycle N|split N|status|stop]" >&2; exit 2 ;;
esac
if pgrep -ix 'i3modoki|mini-wm|AeroSpace' >/dev/null; then
    echo '先に i3modoki と AeroSpace を終了してください。' >&2
    exit 1
else
    code=$?
    [ "$code" -eq 1 ] || exit "$code"
fi
[ -x "$app" ] || { echo 'sh check.sh build を先に実行してください。'; exit 1; }
mkdir .lab/lock || { echo 'lab lock exists'; exit 1; }
trap 'echo offline >.lab/status; rmdir .lab/lock' EXIT
trap 'touch .lab/stop; exit 130' INT TERM HUP
if [ -f .lab/running.json ]; then
    mv .lab/running.json ".lab/interrupted-$$.json"
fi
rm -f .lab/stop .lab/rebuilt
echo "watching .lab/commands.json (stop: sh lab.sh stop)"
# Each job starts a fresh process. Run the first round-trip on startup.
if [ ! -f .lab/commands.json ]; then "$app" --submit swap 2; fi
while [ ! -e .lab/stop ]; do
    echo "idle $$" >.lab/status
    echo "待機中（正常） 次のテスト指示またはビルドを待っています。終了は別ターミナルで sh lab.sh stop"
    while [ ! -e .lab/stop ] && [ ! -f .lab/commands.json ]; do
        if [ -e .lab/rebuilt ]; then
            rm -f .lab/rebuilt
            "$app" --submit swap 2 || [ -f .lab/commands.json ]
        else
            sleep 0.4
        fi
    done
    [ ! -e .lab/stop ] || break
    mv .lab/commands.json .lab/running.json
    echo "running $$" >.lab/status
    echo "実機テスト実行中"
    echo "lab started $(date) $(shasum -a 256 "$app")" >>logs/lab.log
    code=0
    "$app" --lab --hide-apps >>logs/lab.log 2>&1 || code=$?
    mv .lab/running.json .lab/last-command.json
    echo "lab exit=$code  logs/lab.log  .lab/results.json"
    if [ "$code" -ge 2 ]; then exit "$code"; fi
done
if [ -f .lab/commands.json ]; then mv .lab/commands.json ".lab/cancelled-$$.json"; fi
