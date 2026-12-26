#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
ZSHRC="$ROOT/zsh/.zshrc"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fails=0
check_contains() {
    local name="$1" got="$2" want="$3"
    if [[ "$got" == *"$want"* ]]; then
        printf 'ok   %s\n' "$name"
    else
        printf 'FAIL %s (нет: %q)\n--- вывод ---\n%s\n-------------\n' "$name" "$want" "$got" >&2
        fails=$((fails + 1))
    fi
}
check_not_contains() {
    local name="$1" got="$2" bad="$3"
    if [[ "$got" != *"$bad"* ]]; then
        printf 'ok   %s\n' "$name"
    else
        printf 'FAIL %s (лишнее: %q)\n--- вывод ---\n%s\n-------------\n' "$name" "$bad" "$got" >&2
        fails=$((fails + 1))
    fi
}
check_eq() {
    local name="$1" got="$2" want="$3"
    if [[ "$got" == "$want" ]]; then
        printf 'ok   %s\n' "$name"
    else
        printf 'FAIL %s (got: %q, want: %q)\n' "$name" "$got" "$want" >&2
        fails=$((fails + 1))
    fi
}

PLATFORM=desktop
if grep -q '^# ── Медиа (yt-dlp' "$ZSHRC"; then PLATFORM=termux; fi

sed -n '/^# ── yt-dlp: прогресс/,/^# ── \/yt-dlp/p' "$ZSHRC" > "$WORK/media.zsh"
mkdir -p "$WORK/bin" "$WORK/tmp" "$WORK/home"

cat > "$WORK/bin/yt-dlp" <<'MOCK'
#!/usr/bin/env bash
if [[ -n "${MOCK_ARGS:-}" ]]; then
    printf '%s\n' "---" >> "$MOCK_ARGS"
    printf '%s\n' "$@" >> "$MOCK_ARGS"
fi
url="${*: -1}"
case "${MOCK_MODE:-ok}" in
  ok)
    printf '[youtube] Extracting URL: %s\n' "$url"
    printf '__YTP__\t 12.3%%\t 12.34MiB\t 123.45MiB\t N/A\t 1.23MiB/s\t 01:23\t My Track\n'
    printf '__YTP__\t 100.0%%\t 123.45MiB\t 123.45MiB\t N/A\t 8.00MiB/s\t N/A\t My Track\n'
    printf '%s\n' '[Merger] Merging formats into "/tmp/My Track.mp4"'
    printf '%s\n' '[Metadata] Adding metadata to "/tmp/My Track.mp4"'
    ;;
  playlist)
    printf '%s\n' '[download] Downloading item 1 of 2'
    printf '%s\n' '[youtube] Extracting URL: https://example/ok1'
    printf '__YTP__\t 50.0%%\t 50.00MiB\t 100.00MiB\t N/A\t 2.00MiB/s\t 00:25\t First Track\n'
    printf '%s\n' '[Merger] Merging formats'
    printf '%s\n' '[download] Downloading item 2 of 2'
    printf '%s\n' '[youtube] Extracting URL: https://example/bad'
    printf '%s\n' 'ERROR: [youtube] bad: Video unavailable'
    exit 1
    ;;
  fail_silent)
    exit 3
    ;;
  nya)
    case "$url" in
      *bad)
        printf '[youtube] Extracting URL: %s\n' "$url"
        printf '%s\n' 'ERROR: [youtube] bad: Private video'
        exit 1
        ;;
      *second)
        printf '[youtube] Extracting URL: %s\n' "$url"
        printf '__YTP__\t 100.0%%\t 10.00MiB\t 10.00MiB\t N/A\t 5.00MiB/s\t N/A\t Episode Two\n'
        ;;
      *)
        printf '[youtube] Extracting URL: %s\n' "$url"
        printf '__YTP__\t 40.0%%\t 4.00MiB\t 10.00MiB\t N/A\t 1.00MiB/s\t 00:06\t Episode One\n'
        ;;
    esac
    ;;
  no_progress)
    printf '[youtube] Extracting URL: %s\n' "$url"
    printf '%s\n' '[download] Destination: /tmp/already.mp4'
    printf '%s\n' '[download] /tmp/already.mp4 has already been downloaded'
    ;;
  multi)
    local arg
    for arg in "$@"; do
        case "$arg" in
          http://*|https://*)
            printf '[youtube] Extracting URL: %s\n' "$arg"
            printf '__YTP__\t 50.0%%\t 5.00MiB\t 10.00MiB\t N/A\t 1.00MiB/s\t 00:05\t Track %s\n' "${arg##*/}"
            ;;
        esac
    done
    ;;
esac
MOCK
chmod +x "$WORK/bin/yt-dlp"

cat > "$WORK/bin/termux-media-scan" <<'MOCK'
#!/usr/bin/env bash
[[ -n "${MOCK_SCAN:-}" ]] && printf '%s\n' "$*" >> "$MOCK_SCAN"
MOCK
chmod +x "$WORK/bin/termux-media-scan"

run_cmd() {
    local mode="$1" line="$2"
    MOCK_MODE="$mode" \
    MOCK_ARGS="$WORK/args.txt" \
    MOCK_SCAN="$WORK/scan.txt" \
    PATH="$WORK/bin:$PATH" \
    HOME="$WORK/home" \
    TMPDIR="$WORK/tmp" \
    NO_TUI=1 \
    TERM=dumb \
    zsh -f -c "source '$WORK/media.zsh'; $line"
}

# ── 1. y: прогресс, этапы постобработки, флаги ────────────────────────────
out="$(run_cmd ok 'y https://example/good')"
check_contains "y title" "$out" "▶ My Track"
check_contains "y pct" "$out" "12.3%"
check_contains "y downloaded/total" "$out" "12.34MiB/123.45MiB"
check_contains "y remaining" "$out" "осталось 111.11MiB"
check_contains "y speed" "$out" "1.23MiB/s"
check_contains "y eta" "$out" "ETA 01:23"
check_contains "y merge status" "$out" "⚙ слияние · My Track"
check_contains "y metadata status" "$out" "⚙ метаданные · My Track"
check_contains "y done" "$out" "✔ Готово"
check_not_contains "y no raw template" "$out" "__YTP__"
check_not_contains "y no cr" "$out" $'\r'
check_not_contains "y no ansi" "$out" $'\033'
merge_line="$(grep '⚙ слияние' <<< "$out" | head -n1)"
check_not_contains "y merge no metrics" "$merge_line" "MiB/s"
meta_line="$(grep '⚙ метаданные' <<< "$out" | head -n1)"
check_not_contains "y meta no pct" "$meta_line" "%"

args="$(cat "$WORK/args.txt")"
check_contains "y newline flag" "$args" "--newline"
check_contains "y progress template flag" "$args" "--progress-template"
check_contains "y template info title" "$args" "%(info.title)s"
check_contains "y ignore errors" "$args" "--ignore-errors"
check_contains "y extractor client" "$args" "youtube:player_client=tv_samsung"
check_contains "y download archive" "$args" "--download-archive"
check_contains "y outtmpl" "$args" "%(title)s.%(ext)s"
if [[ "$PLATFORM" == "termux" ]]; then
    check_contains "termux y dir" "$args" "/sdcard/Download/Video"
    check_contains "termux y continue" "$args" "--continue"
    check_contains "termux y no-overwrites" "$args" "--no-overwrites"
    check_contains "termux y exec scan" "$args" "termux-media-scan {} || true"
else
    check_contains "desktop y merge format" "$args" "--merge-output-format"
    check_not_contains "desktop y no scan" "$args" "termux-media-scan"
fi

# ── 2. playlist: текущий элемент + всего, продолжение после ошибки ─────────
rm -f "$WORK/args.txt"
set +e
out="$(run_cmd playlist 'y https://example/list')"
rc=$?
set -e
check_eq "playlist rc" "$rc" "1"
check_contains "playlist item prefix" "$out" "[1/2] First Track"
check_contains "playlist second item" "$out" "[2/2] https://example/bad"
check_contains "playlist continues after error" "$out" "✖ [youtube] bad: Video unavailable"
check_contains "playlist final error header" "$out" "✖ Ошибки:"
check_contains "playlist final error item" "$out" "https://example/bad"
check_not_contains "playlist no success line" "$out" "✔ Готово"

# ── 2b. несколько URL: счётчик видео 1/2 и 2/2 ──────────────────────────────
out="$(run_cmd multi 'y https://example/one https://example/two')"
check_contains "y multi first count" "$out" "[1/2] Track one"
check_contains "y multi second count" "$out" "[2/2] Track two"
check_contains "y multi remaining" "$out" "осталось 5.00MiB"

# ── 3. ошибка без ERROR-строки: код возврата попадает в сводку ─────────────
set +e
out="$(run_cmd fail_silent 'y https://example/silent')"
rc=$?
set -e
check_eq "silent fail rc" "$rc" "1"
check_contains "silent fail fallback" "$out" "yt-dlp завершился с кодом 3"
check_contains "silent fail summary" "$out" "✖ Ошибки:"

# ── 4. ya: флаги и постобработка ───────────────────────────────────────────
rm -f "$WORK/args.txt"
out="$(run_cmd ok 'ya https://example/song')"
check_contains "ya title" "$out" "▶ My Track"
check_contains "ya remaining" "$out" "осталось 111.11MiB"
check_contains "ya metadata" "$out" "⚙ метаданные · My Track"
check_contains "ya done" "$out" "✔ Готово"
args="$(cat "$WORK/args.txt")"
check_contains "ya sponsorblock" "$args" "--sponsorblock-remove"
check_contains "ya newline" "$args" "--newline"
check_contains "ya template" "$args" "--progress-template"
check_contains "ya continue" "$args" "--continue"
check_contains "ya no-overwrites" "$args" "--no-overwrites"
check_contains "ya ignore-errors" "$args" "--ignore-errors"
check_contains "ya extractor client" "$args" "youtube:player_client=tv_samsung"
check_contains "ya download archive" "$args" "--download-archive"
if [[ "$PLATFORM" == "termux" ]]; then
    check_contains "termux ya dir" "$args" "/sdcard/Download/Audio"
    check_contains "termux ya thumbnails jpg" "$args" "--convert-thumbnails"
    check_contains "termux ya embed metadata" "$args" "--embed-metadata"
    check_contains "termux ya exec scan" "$args" "termux-media-scan {} || true"
else
    check_contains "desktop ya dir" "$args" "$WORK/home/Music"
    check_contains "desktop ya embed thumbnail" "$args" "--embed-thumbnail"
    check_contains "desktop ya add metadata" "$args" "--add-metadata"
fi

# ── 5. nya: нумерация с N, счёт по URL, продолжение после ошибки ───────────
rm -f "$WORK/args.txt" "$WORK/scan.txt"
set +e
out="$(run_cmd nya 'nya 3 https://example/first https://example/bad https://example/second')"
rc=$?
set -e
check_eq "nya rc" "$rc" "1"
check_contains "nya start ep" "$out" "Серия 3 (1/3)"
check_contains "nya first title" "$out" "Episode One"
check_contains "nya second ep" "$out" "Серия 4 (2/3)"
check_contains "nya third ep" "$out" "Серия 5 (3/3)"
check_contains "nya third title" "$out" "Episode Two"
check_contains "nya remaining" "$out" "осталось 6.00MiB"
check_contains "nya continues after error" "$out" "Episode Two"
check_contains "nya error summary" "$out" "✖ Ошибки:"
check_contains "nya error episode" "$out" "Серия 4 (2/3)"
check_contains "nya error url" "$out" "https://example/bad"
check_not_contains "nya no success line" "$out" "✔ Готово"
check_contains "nya output numbering" "$(cat "$WORK/args.txt")" "Серия_3.%(ext)s"
check_contains "nya output numbering 4" "$(cat "$WORK/args.txt")" "Серия_4.%(ext)s"
check_contains "nya output numbering 5" "$(cat "$WORK/args.txt")" "Серия_5.%(ext)s"
check_not_contains "nya no external downloader" "$(cat "$WORK/args.txt")" "--downloader"
check_contains "nya concurrent fragments" "$(cat "$WORK/args.txt")" "--concurrent-fragments"
check_contains "nya extractor client" "$(cat "$WORK/args.txt")" "youtube:player_client=tv_samsung"
check_contains "nya download archive" "$(cat "$WORK/args.txt")" "--download-archive"
if [[ "$PLATFORM" == "termux" ]]; then
    check_contains "termux nya scan output" "$out" "==> Сканирование папки Anime..."
    check_contains "termux nya media scan" "$(cat "$WORK/scan.txt")" "-r /sdcard/Download/Anime"
    check_contains "termux nya exec scan" "$(cat "$WORK/args.txt")" "termux-media-scan {} || true"
else
    check_not_contains "desktop nya no scan" "$out" "Сканирование папки Anime"
fi

# ── 6. nya без стартового номера: с единицы, успешный запуск ───────────────
rm -f "$WORK/args.txt"
out="$(run_cmd nya 'nya https://example/first https://example/second')"
check_contains "nya default start" "$out" "Серия 1 (1/2)"
check_contains "nya default start second" "$out" "Серия 2 (2/2)"
check_contains "nya success" "$out" "✔ Готово"

# ── 7. TTY: перерисовка в две строки без мусора ────────────────────────────
MOCK_MODE=ok \
MOCK_ARGS="$WORK/args-tty.txt" \
PATH="$WORK/bin:$PATH" \
HOME="$WORK/home" \
TMPDIR="$WORK/tmp" \
YTP_FORCE_TTY=1 \
TERM=xterm-256color \
COLORTERM= \
COLUMNS=80 \
NO_TUI= \
NO_COLOR= \
zsh -f -c "source '$WORK/media.zsh'; y https://example/good" > "$WORK/tty.out"
tty_out="$(cat "$WORK/tty.out")"
check_contains "tty progress line" "$tty_out" "My Track"
check_contains "tty title bold" "$tty_out" $'\033[1mMy Track\033[0m'
check_contains "tty spinner violet" "$tty_out" $'\033[38;5;140m'
check_contains "tty detail dim" "$tty_out" $'\033[2m  загрузка'
check_contains "tty clear/redraw" "$tty_out" $'\r\033[2K'
check_contains "tty cursor up" "$tty_out" $'\033[1A'
check_not_contains "tty no old marker" "$tty_out" "▶ My Track"
check_not_contains "tty no stale merge line" "$tty_out" "⚙ слияние"
check_not_contains "tty no stale metadata line" "$tty_out" "⚙ метаданные"
check_not_contains "tty no raw template" "$tty_out" "__YTP__"

# ── 8. уже скачанное: короткий статус без сети ─────────────────────────────
out="$(run_cmd no_progress 'y https://example/already')"
check_contains "already downloaded status" "$out" "⚙ уже скачано · already"

if (( fails > 0 )); then
    printf '%s checks failed\n' "$fails" >&2
    exit 1
fi
echo "all media progress checks passed"
