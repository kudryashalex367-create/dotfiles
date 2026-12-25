#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT/setup.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fails=0
check_eq() {
    local name="$1" got="$2" want="$3"
    if [[ "$got" == "$want" ]]; then
        printf 'ok   %s\n' "$name"
    else
        printf 'FAIL %s (got: %q, want: %q)\n' "$name" "$got" "$want" >&2
        fails=$((fails + 1))
    fi
}
check_contains() {
    local name="$1" got="$2" want="$3"
    if [[ "$got" == *"$want"* ]]; then
        printf 'ok   %s\n' "$name"
    else
        printf 'FAIL %s (нет: %q)\n---\n%s\n---\n' "$name" "$want" "$got" >&2
        fails=$((fails + 1))
    fi
}
check_not_contains() {
    local name="$1" got="$2" bad="$3"
    if [[ "$got" != *"$bad"* ]]; then
        printf 'ok   %s\n' "$name"
    else
        printf 'FAIL %s (лишнее: %q)\n---\n%s\n---\n' "$name" "$bad" "$got" >&2
        fails=$((fails + 1))
    fi
}

# ── ParallelDownloads ───────────────────────────────────────────────────────
check_parallel() {
    local name="$1" initial="$2" want="$3"
    local conf="$WORK/$name.conf" expected="$WORK/$name.expected"
    printf '%s' "$initial" > "$conf"
    printf '%s' "$want" > "$expected"
    DOTFILES_TEST_CPU_THREADS=8
    DOTFILES_TEST_PACMAN_CONF="$conf"
    PACMAN_CONF="$conf"
    DRY_RUN=0
    ensure_parallel_downloads > "$WORK/$name.out"
    if diff -u "$expected" "$conf" > "$WORK/$name.diff"; then
        printf 'ok   %s\n' "$name"
    else
        printf 'FAIL %s\n' "$name" >&2
        cat "$WORK/$name.diff" >&2
        fails=$((fails + 1))
    fi
}

check_parallel "pd missing inserted in options" \
$'# keep comment\n[options]\nArchitecture = x86_64\nCheckSpace\n\n[core]\nInclude = /etc/pacman.d/mirrorlist\n' \
$'# keep comment\n[options]\nParallelDownloads = 8\nArchitecture = x86_64\nCheckSpace\n\n[core]\nInclude = /etc/pacman.d/mirrorlist\n'

check_parallel "pd 5 replaced with threads" \
$'[options]\nParallelDownloads = 5\nColor\n\n[extra]\nSigLevel = Optional TrustAll\n' \
$'[options]\nParallelDownloads = 8\nColor\n\n[extra]\nSigLevel = Optional TrustAll\n'

# пользовательское значение не трогаем
custom="$WORK/pd-custom.conf"
printf '[options]\nParallelDownloads = 12\nColor\n' > "$custom"
cp "$custom" "$WORK/pd-custom.before"
DOTFILES_TEST_CPU_THREADS=8
DOTFILES_TEST_PACMAN_CONF="$custom"
PACMAN_CONF="$custom"
DRY_RUN=0
out="$(ensure_parallel_downloads 2>&1)"
check_eq "pd custom untouched" "$(cat "$custom")" "$(cat "$WORK/pd-custom.before")"
check_contains "pd custom message" "$out" "оставляю пользовательское значение"

# идемпотентность: повторный запуск не меняет файл
idem="$WORK/pd-idem.conf"
printf '[options]\nColor\n' > "$idem"
DOTFILES_TEST_PACMAN_CONF="$idem"
PACMAN_CONF="$idem"
ensure_parallel_downloads >/dev/null
cp "$idem" "$WORK/pd-idem.after1"
ensure_parallel_downloads >/dev/null
check_eq "pd idempotent" "$(cat "$idem")" "$(cat "$WORK/pd-idem.after1")"

# dry-run не меняет файл
dry="$WORK/pd-dry.conf"
printf '[options]\nParallelDownloads = 5\n' > "$dry"
DOTFILES_TEST_PACMAN_CONF="$dry"
PACMAN_CONF="$dry"
DRY_RUN=1
out="$(ensure_parallel_downloads 2>&1)"
check_eq "pd dry-run untouched" "$(cat "$dry")" $'[options]\nParallelDownloads = 5'
check_contains "pd dry-run message" "$out" "dry-run: ParallelDownloads = 8"
DRY_RUN=0

# ── парсеры прогресса ──────────────────────────────────────────────────────
UI_LIVE_TTY=0
UI_TTY=0
NO_TUI=1
LOG_FILE=/dev/null

_ui_progress_reset pacman "Установка" 5
_ui_progress_feed 'Total Download Size:   123.45 MiB'
check_eq "pacman total size" "$_UI_P_TOTAL_SIZE" "123.45MiB"
_ui_progress_feed 'Packages (5) a b c d e'
check_eq "pacman total" "$_UI_P_TOTAL" "5"
_ui_progress_feed '( 1/5) downloading a-1-1-x86_64'
_ui_progress_feed '( 2/5) downloading b-2-1-x86_64'
_ui_progress_feed '( 3/5) downloading c-3-1-x86_64'
_ui_progress_feed '( 4/5) downloading d-4-1-x86_64'
check_eq "pacman active max 3 +N" "$(_ui_progress_active_text)" "a, b, c +1"
_ui_progress_feed ' a-1-1-x86_64 25% 1.5MiB/s 00:10 [##--]'
check_eq "pacman pct" "$_UI_P_PCT" "25%"
check_eq "pacman speed" "$_UI_P_SPEED" "1.5MiB/s"
check_eq "pacman eta" "$_UI_P_ETA" "00:10"
check_eq "pacman pkg pct" "${_UI_P_PKG_PCT[a]:-}" "25%"
check_eq "pacman pkg speed" "${_UI_P_PKG_SPEED[a]:-}" "1.5MiB/s"
check_eq "pacman pkg eta" "${_UI_P_PKG_ETA[a]:-}" "00:10"
detail="$(_ui_progress_detail)"
check_contains "pacman detail stage" "$detail" "загрузка"
check_contains "pacman detail done/total" "$detail" "3/5"
check_contains "pacman detail active" "$detail" "a, b, c +1"
check_contains "pacman detail pct" "$detail" "25%"
check_contains "pacman detail speed" "$detail" "1.5MiB/s"
check_contains "pacman detail eta" "$detail" "ETA 00:10"
_ui_progress_feed ' b-2-1-x86_64 100% 1.5MiB/s 00:00 [####]'
check_eq "pacman active after done" "$(_ui_progress_active_text)" "a, c, d"
_ui_progress_feed '( 5/5) installing e-5-1-any'
check_eq "pacman installing active" "$(_ui_progress_active_text)" "e"
check_eq "pacman installing phase" "$_UI_P_PHASE" "установка"
_ui_progress_feed ':: Running post-transaction hooks...'
check_eq "pacman hooks done" "$_UI_P_DONE/$_UI_P_TOTAL" "5/5"
check_eq "pacman hooks phase" "$_UI_P_PHASE" "завершение"

_ui_progress_reset apt "apt" 0
_ui_progress_feed 'Get:1 http://example bookworm InRelease [3 kB]'
check_eq "apt release no package" "$(_ui_progress_active_text)" ""
_ui_progress_feed 'Get:1 http://example bookworm/main amd64 foo 1.0 [10 kB]'
check_eq "apt fetch phase" "$_UI_P_PHASE" "загрузка"
check_eq "apt fetch active" "$(_ui_progress_active_text)" "foo"
_ui_progress_feed 'Preparing to unpack .../bar_2.0_amd64.deb ...'
check_eq "apt prepare active" "$(_ui_progress_active_text)" "bar"
_ui_progress_feed 'Unpacking foo (1.0) ...'
check_eq "apt unpack active" "$(_ui_progress_active_text)" "foo"
_ui_progress_feed 'Setting up foo (1.0) ...'
_ui_progress_feed 'Setting up foo (1.0) ...'
_ui_progress_feed 'Setting up bar (2.0) ...'
check_eq "apt setup phase" "$_UI_P_PHASE" "настройка"
check_eq "apt done count" "$_UI_P_DONE" "2"
check_eq "apt setup active" "$(_ui_progress_active_text)" "bar"
_ui_progress_feed 'Processing triggers for man-db (2.11) ...'
check_eq "apt triggers phase" "$_UI_P_PHASE" "завершение"
check_eq "apt triggers clear active" "$(_ui_progress_active_text)" ""

_ui_progress_reset git "clone" 0
_ui_progress_feed 'Cloning into x...'
_ui_progress_feed 'Receiving objects:  45% (12/30), 1.20 MiB | 2.50 MiB/s'
check_eq "git phase" "$_UI_P_PHASE" "загрузка"
check_eq "git done/total" "$_UI_P_DONE/$_UI_P_TOTAL" "12/30"
check_eq "git pct" "$_UI_P_PCT" "45%"
check_eq "git speed" "$_UI_P_SPEED" "2.50MiB/s"
check_eq "git no eta" "$_UI_P_ETA" ""
_ui_progress_feed 'Resolving deltas:  50% (5/10)'
check_eq "git deltas phase" "$_UI_P_PHASE" "сборка"
check_eq "git deltas pct" "$_UI_P_PCT" "50%"

# ── многострочный статус TTY: перерисовка не теряет следующий блок ─────────
UI_LIVE_TTY=1
tty_block="$WORK/tty-block.err"
_UI_STATUS_SHOWN=0
_UI_STATUS_BLOCK=("первый блок")
_ui_status_draw_block 2> "$tty_block"
_UI_STATUS_BLOCK=("второй блок")
_ui_status_draw_block 2>> "$tty_block"
block_out="$(cat "$tty_block")"
check_contains "tty block redraw second" "$block_out" "второй блок"
check_eq "tty block shown count" "$_UI_STATUS_SHOWN" "1"
_ui_status_clear 2>/dev/null
UI_LIVE_TTY=0

# ── потоковый вывод: лог + non-TTY ─────────────────────────────────────────
raw="$WORK/raw.txt"
log="$WORK/setup.log"
: > "$log"
LOG_FILE="$log"
UI_LIVE_TTY=0
out="$(ui_stream_run pacman "Установка" "$raw" 5 bash -c '
printf "%s\n" ":: Synchronizing package databases..."
printf "%s\n" "Packages (5) a b c d e"
printf "%s\n" "( 1/5) downloading a-1-1-x86_64"
printf " a-1-1-x86_64 25%% 1.5MiB/s 00:10 [##--]\r"
printf " b-2-1-x86_64 50%% 2.0MiB/s 00:05 [###-]\r"
printf "%s\n" "( 2/5) installing b-2-1-x86_64"
printf "%s\n" ":: Running post-transaction hooks..."
')"
check_contains "stream non-tty label" "$out" "Установка"
check_contains "stream non-tty phase" "$out" "загрузка"
check_contains "stream non-tty pct" "$out" "25%"
check_contains "stream non-tty speed" "$out" "1.5MiB/s"
check_contains "stream non-tty eta" "$out" "ETA 00:10"
check_not_contains "stream non-tty no cr" "$out" $'\r'
check_not_contains "stream non-tty no ansi" "$out" $'\033'
check_contains "raw tmp full output" "$(cat "$raw")" ":: Running post-transaction hooks..."
check_contains "log full output" "$(cat "$log")" ":: Synchronizing package databases..."
check_contains "log active packages" "$(cat "$log")" "a-1-1-x86_64"

# ── потоковый вывод: TTY обновляет одну строку на месте ────────────────────
tty_log="$WORK/tty.log"
tty_err="$WORK/tty.err"
: > "$tty_log"
: > "$tty_err"
LOG_FILE="$tty_log"
UI_LIVE_TTY=1
ui_stream_run pacman "Установка" "$WORK/raw-tty.txt" 5 bash -c '
printf "%s\n" ":: Synchronizing package databases..."
printf "%s\n" "Packages (5) a b c d e"
printf "%s\n" "Total Download Size:   123.45 MiB"
printf "%s\n" "( 1/5) downloading a-1-1-x86_64"
printf " a-1-1-x86_64 25%% 1.5MiB/s 00:10 [##--]\r"
printf " b-2-1-x86_64 50%% 2.0MiB/s 00:05 [###-]\r"
printf "%s\n" ":: Running post-transaction hooks..."
' 2> "$tty_err" > /dev/null
tty_out="$(cat "$tty_err")"
check_contains "tty uses carriage return" "$tty_out" $'\r'
check_contains "tty clears line" "$tty_out" $'\033[K'
check_contains "tty progress pct" "$tty_out" "25%"
check_contains "tty package speed" "$tty_out" "1.5MiB/s"
check_contains "tty package eta" "$tty_out" "осталось 00:10"
check_contains "tty total size" "$tty_out" "всего скачать 123.45MiB"
check_not_contains "tty no raw output" "$tty_out" "Synchronizing package databases"
check_contains "tty raw still logged" "$(cat "$tty_log")" "Synchronizing package databases"
UI_LIVE_TTY=0

# ── компактный live-блок: одна-две строки, как в медиа-командах ─────────────
UI_LIVE_TTY=1
UI_TTY=1
UI_UTF8=1
UI_COLS=80
_UI_STEP_LIVE=1
_UI_STEP_TITLE="Тест"
_UI_STEP_NUM="1/1"
_ui_progress_reset pacman "Установка" 5
_ui_progress_feed 'Total Download Size:   123.45 MiB'
_ui_progress_feed 'Packages (5) a b c d e'
_ui_progress_feed '( 1/5) downloading a-1-1-x86_64'
_ui_progress_feed ' b-2-1-x86_64 50% 2.0MiB/s 00:05 [###-]'
_ui_progress_feed ' a-1-1-x86_64 25% 1.5MiB/s 00:10 [##--]'
_ui_progress_render "Установка пакетов" 0 2>/dev/null
check_eq "tty compact block max 2 lines" "${#_UI_STATUS_BLOCK[@]}" "2"
compact_out="$(printf '%s\n' "${_UI_STATUS_BLOCK[@]}" | sed $'s/\033\\[[0-9;]*[mK]//g')"
check_contains "tty compact block label" "$compact_out" "Установка пакетов"
check_contains "tty compact block active pct" "$compact_out" "a 25%, b 50%"
check_contains "tty compact block package label" "$compact_out" "пакеты a 25%, b 50%"
check_contains "tty compact block speed" "$compact_out" "1.5MiB/s"
check_contains "tty compact block eta" "$compact_out" "осталось 00:10"
check_contains "tty compact block total" "$compact_out" "всего скачать 123.45MiB"

# узкий терминал: название шага укорачивается, но этап, счётчик и пакет видны
UI_COLS=42
_ui_progress_reset apt "Установка пакетов Termux (15)" 5
_ui_progress_feed 'Setting up ffmpeg (1.0) ...'
_UI_STREAM_FRAME=0
_ui_progress_render "Установка пакетов Termux (15)" 12 2>/dev/null
narrow_out="$(printf '%s\n' "${_UI_STATUS_BLOCK[@]}" | sed $'s/\033\\[[0-9;]*[mK]//g')"
narrow_first="${narrow_out%%$'\n'*}"
check_contains "narrow keeps phase" "$narrow_out" "настройка"
check_contains "narrow keeps count" "$narrow_out" "1/5"
check_contains "narrow keeps package" "$narrow_out" "пакет ffmpeg"
check_eq "narrow first line fits" "$(( ${#narrow_first} <= UI_COLS ))" "1"
UI_COLS=80

# во время обычного шага под заголовком идёт живая строка действия
_UI_STEP_LIVE=1
_UI_STEP_TITLE="Официальные пакеты"
_UI_STEP_NUM="3/9"
_UI_STEP_NOTE=""
_UI_STATUS_SHOWN=0
_ui_step_note "проверяю пакеты: 12/87" 2>/dev/null
check_eq "tty step note max 2 lines" "${#_UI_STATUS_BLOCK[@]}" "2"
note_out="$(printf '%s\n' "${_UI_STATUS_BLOCK[@]}" | sed $'s/\033\\[[0-9;]*[mK]//g')"
check_contains "tty step note title" "$note_out" "Официальные пакеты"
check_contains "tty step note action" "$note_out" "проверяю пакеты: 12/87"
_UI_STEP_LIVE=0

# ── live-поток затирает заголовок этапа, а не дописывает прогресс рядом ─────
stage_err="$WORK/stage-title.err"
: > "$stage_err"
UI_LIVE_TTY=1
UI_TTY=1
UI_UTF8=1
UI_COLS=80
LOG_FILE=/dev/null
_UI_STATUS_SHOWN=0
_UI_STATUS_BLOCK=("  step-title")
_ui_status_draw_block 2> "$stage_err"
ui_stream_run pacman "Установка" "$WORK/stage.raw" 5 bash -c '
printf " a-1-1-x86_64 25%% 1.0MiB/s 00:10 [##--]\r"
' 2>> "$stage_err" >/dev/null
stage_out="$(cat "$stage_err")"
check_contains "stream clears step title before draw" "$stage_out" $'  step-title\r\033[K'
check_eq "stream resets status after finish" "$_UI_STATUS_SHOWN" "0"
UI_LIVE_TTY=0
UI_TTY=0

# ── ошибка run_quiet: код, хвост вывода, путь к логу ────────────────────────
fail_log="$WORK/fail.log"
: > "$fail_log"
LOG_FILE="$fail_log"
VERBOSE=0
DRY_RUN=0
set +e
fail_out="$(run_quiet "Тестовая команда" bash -c 'echo fail-stdout; echo fail-stderr >&2; exit 7' 2>&1)"
fail_rc=$?
set -e
check_eq "run_quiet failure code" "$fail_rc" "7"
check_contains "run_quiet failure line" "$fail_out" "Тестовая команда: код 7"
check_contains "run_quiet failure tail" "$fail_out" "fail-stdout"
check_contains "run_quiet failure log hint" "$fail_out" "полный лог: $fail_log"
check_contains "run_quiet failure logged raw" "$(cat "$fail_log")" "fail-stderr"

# ── лог установщика: путь в ~/.cache, перезапись, dry-run без лога ─────────
old_home="$HOME"
old_xdg="${XDG_CACHE_HOME:-}"
HOME="$WORK/home"
XDG_CACHE_HOME="$WORK/cache"
mkdir -p "$HOME" "$WORK/cache"
DRY_RUN=0
printf 'old-content\n' > "$WORK/cache/dotfiles-setup.log"
init_logging
check_eq "desktop log path" "$LOG_FILE" "$WORK/cache/dotfiles-setup.log"
check_not_contains "desktop log overwritten" "$(cat "$LOG_FILE")" "old-content"
check_contains "desktop log header" "$(cat "$LOG_FILE")" "setup.sh:"
DRY_RUN=1
init_logging
check_eq "desktop dry-run no log" "$LOG_FILE" "/dev/null"
DRY_RUN=0
HOME="$old_home"
if [[ -n "$old_xdg" ]]; then XDG_CACHE_HOME="$old_xdg"; else unset XDG_CACHE_HOME; fi

if (( fails > 0 )); then
    printf '%s checks failed\n' "$fails" >&2
    exit 1
fi
echo "all installer progress checks passed"
