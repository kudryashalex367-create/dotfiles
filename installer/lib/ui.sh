# shellcheck shell=bash
# Общий визуальный слой установщика (стиль arch-install-kit): палитра Kanagawa,
# глифы с ASCII-фолбэком, unibox-баннер, шаги, прогресс и сводка.
#
#   source installer/lib/ui.sh
#
# Контракт с вызывающим скриптом:
#   log()  должен быть определён до первого вызова UI-функций.
#   Переменные STEP/TOTAL_STEPS/... можно предварительно задать; иначе берутся значения по умолчанию.

# ── состояние шагов ─────────────────────────────────────────────────────────
: "${STEP:=0}"
: "${TOTAL_STEPS:=1}"
: "${DONE:=0}"
: "${SKIPPED:=0}"
: "${FAILED:=0}"
: "${PROCESSED:=0}"
: "${STEP_START:=0}"
: "${CURRENT_STEP:=}"
: "${MONITOR_ONLY:=0}"
: "${WALLPAPERS_ONLY:=0}"
: "${DRY_RUN:=0}"
STEP_RESULTS=()

# ── определение терминала и глифов ─────────────────────────────────────────
UI_TTY=0
UI_COLS="${COLUMNS:-}"
UI_UTF8=0
if [[ -t 1 && "${TERM:-dumb}" != "dumb" ]]; then
    UI_TTY=1
    [[ -n "$UI_COLS" ]] || UI_COLS="$(tput cols 2>/dev/null || true)"
fi
if [[ "$UI_COLS" =~ ^[1-9][0-9]{0,3}$ ]]; then :; else UI_COLS=80; fi
case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
    *UTF-8*|*utf8*|*UTF8*) (( UI_TTY )) && [[ "${TERM:-}" != linux ]] && UI_UTF8=1 ;;
esac
if (( UI_UTF8 )); then
    UI_STEP="◆"; UI_OK="✔"; UI_SKIP="↷"; UI_FAIL="✖"; UI_WARN="⚠"
    UI_INFO="›"; UI_DRY="◇"; UI_ARROW="›"; UI_SEP="·"
    UI_BAR_FILLED="━"; UI_BAR_EMPTY="─"; UI_RULE_CHAR="─"; UI_RAIL="│"
    UI_FRAMES=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
else
    UI_STEP="==>"; UI_OK="[ok]"; UI_SKIP="[--]"; UI_FAIL="[x]"; UI_WARN="[!]"
    UI_INFO="-"; UI_DRY="[dry]"; UI_ARROW=">"; UI_SEP="|"
    UI_BAR_FILLED="#"; UI_BAR_EMPTY="-"; UI_RULE_CHAR="-"; UI_RAIL="|"
    UI_FRAMES=('|' / - '\')
fi

# ── палитра (truecolor / 256 / 16 / без цвета) ──────────────────────────────
if (( UI_TTY )) && [[ -z "${NO_COLOR:-}" ]]; then
    C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'; C_DIM=$'\033[2m'
    if [[ "${COLORTERM:-}" == *truecolor* || "${COLORTERM:-}" == *24bit* ]]; then
        C_VIOLET=$'\033[38;2;149;127;184m'
        C_BLUE=$'\033[38;2;126;156;216m'
        C_GREEN=$'\033[38;2;152;187;108m'
        C_YELLOW=$'\033[38;2;230;195;132m'
        C_RED=$'\033[38;2;232;36;36m'
        C_GREY=$'\033[38;2;114;113;105m'
    elif [[ "${TERM:-}" == *256color* ]]; then
        C_VIOLET=$'\033[38;5;140m'
        C_BLUE=$'\033[38;5;110m'
        C_GREEN=$'\033[38;5;149m'
        C_YELLOW=$'\033[38;5;223m'
        C_RED=$'\033[38;5;160m'
        C_GREY=$'\033[38;5;243m'
    else
        C_VIOLET=$'\033[35m'; C_BLUE=$'\033[34m'; C_GREEN=$'\033[32m'
        C_YELLOW=$'\033[33m'; C_RED=$'\033[31m'; C_GREY=$'\033[90m'
    fi
    C_CYAN="$C_VIOLET"
else
    C_RESET=""; C_BOLD=""; C_DIM=""; C_RED=""; C_GREEN=""; C_YELLOW=""
    C_BLUE=""; C_CYAN=""; C_VIOLET=""; C_GREY=""
fi

# ── время ──────────────────────────────────────────────────────────────────
_now() { date +%s; }
_format_duration() {
    local total="${1:-0}"
    (( total < 0 )) && total=0
    if (( total < 60 )); then
        printf '%ss' "$total"
    elif (( total < 3600 )); then
        printf '%sm %02ss' "$((total / 60))" "$((total % 60))"
    else
        printf '%sh %02sm' "$((total / 3600))" "$(((total % 3600) / 60))"
    fi
}
_elapsed_since() {
    local start="${1:-0}"
    (( start > 0 )) || { printf '0s'; return; }
    _format_duration "$(( $(_now) - start ))"
}

# ── рамки и заголовки ───────────────────────────────────────────────────────
_rule() {
    local width=$((UI_COLS - 4)) line
    (( width > 58 )) && width=58
    (( width < 1 )) && width=1
    printf -v line '%*s' "$width" ''
    log "  ${C_GREY}${line// /$UI_RULE_CHAR}${C_RESET}"
}

_banner_line() {
    local color="$1" text="$2" pad blank
    pad=$((35 - ${#text}))
    (( pad < 0 )) && pad=0
    printf -v blank '%*s' "$pad" ''
    log "  ${C_VIOLET}${UI_RAIL}${C_RESET} ${color}${text}${C_RESET}${blank}${C_VIOLET}${UI_RAIL}${C_RESET}"
}

_banner() {
    local title="${UI_TITLE:-zev1ce / dotfiles}"
    local subtitle="${UI_SUBTITLE:-Arch Linux ${UI_SEP} Mango}"
    local mode="Установка"
    if (( MONITOR_ONLY )); then mode="Настройка мониторов"; fi
    if (( WALLPAPERS_ONLY )); then mode="Обновление обоев"; fi
    if (( DRY_RUN )); then
        if (( WALLPAPERS_ONLY )); then mode="Обои ${UI_SEP} DRY RUN"
        elif (( MONITOR_ONLY )); then mode="Мониторы ${UI_SEP} DRY RUN"
        else mode="DRY RUN"; fi
    fi
    log ""
    if (( UI_TTY && UI_UTF8 && UI_COLS >= 44 )); then
        local top
        printf -v top '%*s' 36 ''
        log "  ${C_VIOLET}╭${top// /$UI_RULE_CHAR}╮${C_RESET}"
        _banner_line "$C_BOLD"   "${UI_STEP}  ${title}"
        _banner_line "$C_GREY"   "   ${subtitle}"
        _banner_line "$C_YELLOW" "   ${mode}"
        log "  ${C_VIOLET}╰${top// /$UI_RULE_CHAR}╯${C_RESET}"
    else
        log "  ${C_BOLD}${title}${C_RESET}"
        log "  ${subtitle} ${UI_SEP} ${mode}"
    fi
}

_section() {
    log ""
    log "  ${C_VIOLET}${UI_STEP} ${C_BOLD}$*${C_RESET}"
    _rule
}

_field() {
    log "  ${C_DIM}${UI_RAIL} $1:${C_RESET} $2"
}

_option() {
    local marker=" " color="$C_DIM" detail="${4:-}"
    if [[ "$1" == "$2" ]]; then marker="$UI_ARROW"; color="$C_VIOLET"; fi
    local title="  ${color}${marker} [$1]${C_RESET} ${C_BOLD}$3${C_RESET}"
    if [[ -n "$detail" ]] && (( ${#1} + ${#3} + ${#detail} + 10 >= UI_COLS )); then
        log "$title"
        log "        ${C_DIM}$detail${C_RESET}"
    else
        log "$title${detail:+ ${C_DIM}${UI_SEP} $detail${C_RESET}}"
    fi
}

# ── ввод ───────────────────────────────────────────────────────────────────
_prompt() {
    if [[ -t 2 && -n "$C_VIOLET" ]]; then
        printf '  %s%s%s %s ' "$C_VIOLET" "$UI_ARROW" "$C_RESET" "$1"
    else
        printf '  %s %s ' "$UI_ARROW" "$1"
    fi
}

_confirm() {
    local question="$1" default="${2:-y}" answer
    if [[ -t 0 && -t 1 && -z "${NO_TUI:-}" ]] && command -v gum >/dev/null 2>&1; then
        if [[ "$default" == "y" ]]; then
            gum confirm --affirmative "Да" --negative "Нет" "$question" && return 0
        else
            gum confirm --default=false --affirmative "Да" --negative "Нет" "$question" && return 0
        fi
        return 1
    fi
    read -r -p "$(_prompt "$question [Y/n]: ")" answer || true
    case "${answer:-$default}" in
        y|Y|yes|YES) return 0 ;;
        *) return 1 ;;
    esac
}

# ── спиннер ────────────────────────────────────────────────────────────────
_spinner() {
    local pid="$1" label="$2" i=0 start=$SECONDS elapsed budget text
    while kill -0 "$pid" 2>/dev/null; do
        elapsed="$((SECONDS - start))s"
        budget=$((UI_COLS - ${#elapsed} - 7))
        text="$label"
        if (( ${#label} > budget )); then text="${label:0:budget-3}..."; fi
        printf '\r\033[K  %s%s%s %s %s%s%s' \
            "$C_VIOLET" "${UI_FRAMES[i % ${#UI_FRAMES[@]}]}" "$C_RESET" "$text" \
            "$C_DIM" "$elapsed" "$C_RESET" >&2
        i=$((i + 1))
        sleep 0.1
    done
    printf '\r\033[K' >&2
}

# ── шаги и прогресс ────────────────────────────────────────────────────────
step() {
    STEP=$((STEP + 1))
    CURRENT_STEP="$*"
    STEP_START=$(_now)
    log ""
    log "  ${C_VIOLET}${UI_STEP} ${C_BOLD}$*${C_RESET}  ${C_GREY}${STEP}/${TOTAL_STEPS}${C_RESET}"
}

_progress() {
    local pct=$((PROCESSED * 100 / TOTAL_STEPS)) filled empty filled_bar empty_bar
    local bar_width=$((UI_COLS - 12))
    (( bar_width > 32 )) && bar_width=32
    if (( ! UI_TTY || bar_width < 6 )) || [[ ! -t 1 ]]; then return 0; fi
    (( pct > 100 )) && pct=100
    filled=$((pct * bar_width / 100)); empty=$((bar_width - filled))
    printf -v filled_bar '%*s' "$filled" ''
    printf -v empty_bar '%*s' "$empty" ''
    printf '  %s%s%s%s%s %3d%%\n' "$C_VIOLET" "${filled_bar// /$UI_BAR_FILLED}" \
        "$C_DIM" "${empty_bar// /$UI_BAR_EMPTY}" "$C_RESET" "$pct"
}

_step_result() {
    local color="$1" icon="$2" text="$3" status="${4:-ok}" name el
    name="${CURRENT_STEP:-$text}"
    el="$(_elapsed_since "$STEP_START")"
    STEP_RESULTS+=("$status|$name|$el")
    PROCESSED=$((PROCESSED + 1))
    log "  ${color}${icon}${C_RESET} $text ${C_DIM}${UI_SEP} ${el}${C_RESET}"
    STEP_START=0
    _progress
}
step_done() {
    DONE=$((DONE + 1))
    _step_result "$C_GREEN" "$UI_OK" "$*" ok
}
step_skip() {
    SKIPPED=$((SKIPPED + 1))
    _step_result "$C_YELLOW" "$UI_SKIP" "$*" skip
}
step_fail() {
    FAILED=$((FAILED + 1))
    _step_result "$C_RED" "$UI_FAIL" "$*" fail
}
