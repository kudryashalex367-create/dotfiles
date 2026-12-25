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
: "${VERBOSE:=0}"
STEP_RESULTS=()

# ── определение терминала и глифов ─────────────────────────────────────────
UI_TTY=0
UI_COLS=""
UI_UTF8=0
if [[ -t 1 && "${TERM:-dumb}" != "dumb" ]]; then
    UI_TTY=1
    # Размер запрашиваем у терминала: унаследованный COLUMNS бывает устаревшим
    # и тогда строки переносятся, ломая перерисовку статуса.
    UI_COLS="$(unset COLUMNS; tput cols 2>/dev/null || true)"
    if [[ ! "$UI_COLS" =~ ^[1-9][0-9]{0,3}$ ]]; then
        UI_COLS="${COLUMNS:-}"
    fi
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

# ── прогресс длительных команд ──────────────────────────────────────────────
# Одна живая строка в TTY (детали обновляются на месте); в non-TTY — короткие
# строки этапов. Полный вывод команд пишется в LOG_FILE вызывающим скриптом.
UI_LIVE_TTY=0
if (( UI_TTY )) && [[ -t 2 && -z "${NO_TUI:-}" ]]; then
    UI_LIVE_TTY=1
fi

_UI_P_ENGINE="generic"
_UI_P_LABEL=""
_UI_P_PHASE=""
_UI_P_TOTAL=0
_UI_P_DONE=0
_UI_P_ACTIVE=()
_UI_P_PCT=""
_UI_P_SPEED=""
_UI_P_ETA=""
_UI_P_TOTAL_SIZE=""
_UI_P_LAST_EMIT_KEY=""
_UI_P_APT_DONE=""
declare -gA _UI_P_PKG_PCT=()
declare -gA _UI_P_PKG_SPEED=()
declare -gA _UI_P_PKG_ETA=()
_UI_STREAM_FRAME=0
_UI_STREAM_START=0
_UI_LAST_RENDER_SIG=""
_UI_STATUS_SHOWN=0
_UI_STATUS_BLOCK=()
_UI_STEP_LIVE=0
_UI_STEP_TITLE=""
_UI_STEP_NUM=""
_UI_STEP_NOTE=""
_UI_STEP_FRAME=0

_ui_progress_reset() {
    _UI_P_ENGINE="${1:-generic}"
    _UI_P_LABEL="${2:-}"
    _UI_P_PHASE=""
    _UI_P_TOTAL="${3:-0}"
    [[ "$_UI_P_TOTAL" =~ ^[0-9]+$ ]] || _UI_P_TOTAL=0
    _UI_P_DONE=0
    _UI_P_ACTIVE=()
    _UI_P_PCT=""
    _UI_P_SPEED=""
    _UI_P_ETA=""
    _UI_P_TOTAL_SIZE=""
    _UI_P_LAST_EMIT_KEY=""
    _UI_P_APT_DONE=""
    _UI_P_PKG_PCT=()
    _UI_P_PKG_SPEED=()
    _UI_P_PKG_ETA=()
    _UI_LAST_RENDER_SIG=""
}

_ui_progress_pkg_update() {
    local name="$1" pct="${2:-}" speed="${3:-}" eta="${4:-}"
    [[ -n "$name" ]] || return 0
    _UI_P_PKG_PCT["$name"]="$pct"
    _UI_P_PKG_SPEED["$name"]="$speed"
    _UI_P_PKG_ETA["$name"]="$eta"
}

_ui_progress_set_phase() {
    local phase="$1"
    [[ "$phase" == "$_UI_P_PHASE" ]] && return 0
    _UI_P_PHASE="$phase"
    _UI_P_ACTIVE=()
    _UI_P_PCT=""
    _UI_P_SPEED=""
    _UI_P_ETA=""
    _UI_P_PKG_PCT=()
    _UI_P_PKG_SPEED=()
    _UI_P_PKG_ETA=()
}

_ui_progress_active_add() {
    local name="$1" x
    [[ -n "$name" ]] || return 0
    for x in "${_UI_P_ACTIVE[@]}"; do
        [[ "$x" == "$name" ]] && return 0
    done
    _UI_P_ACTIVE+=("$name")
}

_ui_progress_active_replace() {
    local name="$1"
    _UI_P_ACTIVE=()
    if [[ -n "$name" ]]; then _UI_P_ACTIVE+=("$name"); fi
}

_ui_progress_active_remove() {
    local name="$1" x
    local -a out=()
    for x in "${_UI_P_ACTIVE[@]}"; do
        [[ "$x" == "$name" ]] || out+=("$x")
    done
    if ((${#out[@]})); then _UI_P_ACTIVE=("${out[@]}"); else _UI_P_ACTIVE=(); fi
    unset "_UI_P_PKG_PCT[$name]" "_UI_P_PKG_SPEED[$name]" "_UI_P_PKG_ETA[$name]" 2>/dev/null || true
}

_ui_progress_pkg_name() {
    local n="$1"
    n="${n%%.pkg.tar*}"
    if [[ "$n" =~ ^(.*)-[0-9][^/]*-[0-9]+-(x86_64|any|aarch64|arm)$ ]]; then
        n="${BASH_REMATCH[1]}"
    fi
    printf '%s' "$n"
}

_ui_progress_active_text() {
    local -a shown=()
    local i extra=0 joined="" s
    for i in "${!_UI_P_ACTIVE[@]}"; do
        if (( i < 3 )); then shown+=("${_UI_P_ACTIVE[$i]}"); else extra=$((extra + 1)); fi
    done
    ((${#shown[@]})) || return 0
    for s in "${shown[@]}"; do joined+="${joined:+, }$s"; done
    (( extra > 0 )) && joined+=" +$extra"
    printf '%s' "$joined"
}

_ui_progress_active_labeled() {
    local active
    active="$(_ui_progress_active_text)"
    [[ -n "$active" ]] || return 0
    if (( ${#_UI_P_ACTIVE[@]} == 1 )); then
        printf 'пакет %s' "$active"
    else
        printf 'пакеты %s' "$active"
    fi
}

_ui_progress_detail() {
    local -a parts=()
    local active out="" p
    [[ -n "$_UI_P_PHASE" ]] && parts+=("$_UI_P_PHASE")
    if (( _UI_P_TOTAL > 0 )); then
        parts+=("$_UI_P_DONE/$_UI_P_TOTAL")
    elif (( _UI_P_DONE > 0 )); then
        parts+=("$_UI_P_DONE")
    fi
    active="$(_ui_progress_active_labeled)"
    [[ -n "$active" ]] && parts+=("$active")
    [[ -n "$_UI_P_PCT" ]] && parts+=("$_UI_P_PCT")
    [[ -n "$_UI_P_SPEED" ]] && parts+=("$_UI_P_SPEED")
    [[ -n "$_UI_P_ETA" ]] && parts+=("ETA $_UI_P_ETA")
    for p in "${parts[@]}"; do out+="${out:+ ${UI_SEP:-·} }$p"; done
    printf '%s' "$out"
}

_ui_progress_parse_pct() {
    local p="$1"
    p="${p//[[:space:]]/}"
    [[ "$p" == *% ]] || p+="%"
    [[ "$p" =~ ^[0-9]+([.][0-9]+)?%$ ]] || p=""
    _UI_P_PCT="$p"
}

_ui_progress_parse_metrics() {
    local line="$1" speed="" eta=""
    if [[ "$line" =~ ([0-9]+([.][0-9]+)?[[:space:]]*[KMGTPE]?i?B/s) ]]; then
        speed="${BASH_REMATCH[1]// /}"
    fi
    if [[ "$line" =~ ([0-9]{1,2}:[0-9]{2}(:[0-9]{2})?) ]]; then
        eta="${BASH_REMATCH[1]}"
    fi
    if [[ -n "$speed" && "$speed" != "0B/s" && "$speed" != "0.0B/s" ]]; then
        _UI_P_SPEED="$speed"
        if [[ -n "$eta" ]]; then _UI_P_ETA="$eta"; else _UI_P_ETA=""; fi
    else
        _UI_P_SPEED=""
        _UI_P_ETA=""
    fi
}

_ui_progress_feed_pacman() {
    local line="$1" title k n verb name rest pctnum first cand

    if [[ "$line" =~ ^Total[[:space:]]+Download[[:space:]]+Size:[[:space:]]*([0-9.]+[[:space:]]*[KMGTPE]?i?B) ]]; then
        _UI_P_TOTAL_SIZE="${BASH_REMATCH[1]//[[:space:]]/}"
        return 0
    fi

    if [[ "$line" =~ ^::[[:space:]]+([^:]+)\.\.\. ]]; then
        title="${BASH_REMATCH[1]}"
        case "$title" in
            "Synchronizing package databases"*) _ui_progress_set_phase "синхронизация баз" ;;
            "Starting full system upgrade"*) _ui_progress_set_phase "обновление системы" ;;
            "Retrieving packages"*) _ui_progress_set_phase "загрузка"; _UI_P_DONE=0 ;;
            "Processing package changes"*) _ui_progress_set_phase "установка"; _UI_P_DONE=0 ;;
            "Running post-transaction hooks"*)
                _ui_progress_set_phase "завершение"
                (( _UI_P_TOTAL > 0 )) && _UI_P_DONE=$_UI_P_TOTAL
                ;;
            Checking*|"Loading package files"*) _ui_progress_set_phase "проверка" ;;
        esac
        return 0
    fi

    if [[ "$line" =~ ^Packages[[:space:]]+\(([0-9]+)\) ]]; then
        _UI_P_TOTAL=$((10#${BASH_REMATCH[1]}))
        return 0
    fi

    if [[ "$line" =~ ^\([[:space:]]*([0-9]+)/[[:space:]]*([0-9]+)\)[[:space:]]+([a-zA-Z]+)[[:space:]]+([^[:space:]]+) ]]; then
        k=$((10#${BASH_REMATCH[1]})); n=$((10#${BASH_REMATCH[2]}))
        verb="${BASH_REMATCH[3]}"; name="${BASH_REMATCH[4]}"
        _UI_P_TOTAL=$n; _UI_P_DONE=$((k - 1))
        case "$verb" in
            downloading)
                _ui_progress_set_phase "загрузка"
                _ui_progress_active_add "$(_ui_progress_pkg_name "$name")"
                ;;
            installing|upgrading|reinstalling|removing)
                _ui_progress_set_phase "установка"
                _ui_progress_active_replace "$(_ui_progress_pkg_name "$name")"
                ;;
            *) _ui_progress_active_add "$name" ;;
        esac
        _ui_progress_parse_metrics "$line"
        return 0
    fi

    if [[ "$line" =~ ^([^[:space:]]+)[[:space:]]+downloading\.\.\. ]]; then
        [[ -n "$_UI_P_PHASE" ]] || _ui_progress_set_phase "загрузка"
        _ui_progress_active_add "$(_ui_progress_pkg_name "${BASH_REMATCH[1]}")"
        return 0
    fi

    if [[ "$line" == *%* ]] && [[ "$line" == *"["* || "$line" == *downloading* || "$line" == *installing* || "$line" == *upgrading* || "$line" == *reinstalling* || "$_UI_P_PHASE" == "загрузка" || "$_UI_P_PHASE" == "установка" ]]; then
        if [[ "$line" =~ ([0-9]+)% ]]; then
            pctnum="${BASH_REMATCH[1]}"
            _UI_P_PCT="${pctnum}%"
            first="${line#"${line%%[![:space:]]*}"}"; first="${first%%[[:space:]]*}"
            _ui_progress_parse_metrics "$line"
            if [[ -n "$first" && "$first" != "["* && "$first" =~ ^[A-Za-z0-9@._+-]+$ ]]; then
                cand="$(_ui_progress_pkg_name "$first")"
                if [[ "$cand" != "::" && "$cand" != "total" && "$cand" != ":::" ]]; then
                    if [[ "$_UI_P_PHASE" == "загрузка" ]]; then
                        _ui_progress_active_add "$cand"
                    fi
                    _ui_progress_pkg_update "$cand" "$_UI_P_PCT" "$_UI_P_SPEED" "$_UI_P_ETA"
                    if [[ "$pctnum" == "100" && "$_UI_P_PHASE" == "загрузка" ]]; then
                        _ui_progress_active_remove "$cand"
                        (( _UI_P_TOTAL > 0 && _UI_P_DONE < _UI_P_TOTAL )) && _UI_P_DONE=$((_UI_P_DONE + 1))
                    fi
                elif ((${#_UI_P_ACTIVE[@]} == 1)); then
                    _ui_progress_pkg_update "${_UI_P_ACTIVE[0]}" "$_UI_P_PCT" "$_UI_P_SPEED" "$_UI_P_ETA"
                fi
            fi
        fi
        return 0
    fi

    # fallback: если pacman/yay вывел строку с процентом без контекста
    if [[ "$line" =~ ([0-9]+)% ]]; then
        _ui_progress_parse_pct "${BASH_REMATCH[1]}%"
        _ui_progress_parse_metrics "$line"
        if ((${#_UI_P_ACTIVE[@]} == 1)); then
            _ui_progress_pkg_update "${_UI_P_ACTIVE[0]}" "$_UI_P_PCT" "$_UI_P_SPEED" "$_UI_P_ETA"
        fi
    fi
}

_ui_progress_feed_apt() {
    local line="$1" pkg up newly removed clean ver
    local -a toks=()
    if [[ "$line" =~ ^(Hit|Ign): ]]; then
        _ui_progress_set_phase "загрузка"
        return 0
    fi
    if [[ "$line" =~ ^Get: ]]; then
        _ui_progress_set_phase "загрузка"
        clean="${line% \[*}"
        read -r -a toks <<< "$clean"
        if (( ${#toks[@]} >= 2 )); then
            ver="${toks[${#toks[@]}-1]}"
            pkg="${toks[${#toks[@]}-2]}"
            if [[ "$ver" =~ ^[0-9] && "$pkg" =~ ^[A-Za-z0-9][A-Za-z0-9+._-]*$ ]]; then
                _ui_progress_active_replace "$pkg"
            fi
        fi
        return 0
    fi
    if [[ "$line" =~ ^(Reading\ package\ lists|Building\ dependency\ tree|Reading\ state\ information) ]]; then
        _ui_progress_set_phase "подготовка"
        return 0
    fi
    if [[ "$line" =~ ^\(Reading\ database ]]; then
        _ui_progress_set_phase "база"
        return 0
    fi
    if [[ "$line" =~ ^([0-9]+)[[:space:]]+upgraded,[[:space:]]+([0-9]+)[[:space:]]+newly[[:space:]]+installed,[[:space:]]+([0-9]+)[[:space:]]+to[[:space:]]+remove ]]; then
        up=$((10#${BASH_REMATCH[1]}))
        newly=$((10#${BASH_REMATCH[2]}))
        removed=$((10#${BASH_REMATCH[3]}))
        _UI_P_TOTAL=$((up + newly + removed))
        _UI_P_DONE=0
        _UI_P_APT_DONE=""
        return 0
    fi
    if [[ "$line" =~ ^Unpacking[[:space:]]+([^[:space:]]+) ]]; then
        _ui_progress_set_phase "распаковка"
        pkg="${BASH_REMATCH[1]}"; pkg="${pkg%%:*}"
        _ui_progress_active_replace "$pkg"
        return 0
    fi
    if [[ "$line" =~ ^Setting\ up[[:space:]]+([^[:space:]]+) ]]; then
        _ui_progress_set_phase "настройка"
        pkg="${BASH_REMATCH[1]}"; pkg="${pkg%%:*}"
        _ui_progress_active_replace "$pkg"
        if [[ " ${_UI_P_APT_DONE} " != *" $pkg "* ]]; then
            _UI_P_APT_DONE+=" $pkg"
            _UI_P_DONE=$((_UI_P_DONE + 1))
            if (( _UI_P_TOTAL > 0 && _UI_P_DONE > _UI_P_TOTAL )); then
                _UI_P_TOTAL=$_UI_P_DONE
            fi
        fi
        return 0
    fi
    if [[ "$line" =~ ^Preparing\ to\ unpack ]]; then
        _ui_progress_set_phase "распаковка"
        if [[ "$line" =~ /([^/[:space:]_]+)_[^/[:space:]]*\.deb ]]; then
            _ui_progress_active_replace "${BASH_REMATCH[1]}"
        fi
        return 0
    fi
    if [[ "$line" =~ ^Processing\ triggers ]]; then
        _ui_progress_set_phase "завершение"
        _ui_progress_active_replace ""
        return 0
    fi
    if [[ "$line" =~ ^Fetched[[:space:]]+([0-9.]+[[:space:]]*[KMG]?B) ]]; then
        _ui_progress_set_phase "загрузка"
        if [[ "$line" =~ \(([0-9.]+[[:space:]]*[KMG]?B/s)\) ]]; then
            _UI_P_SPEED="${BASH_REMATCH[1]// /}"
        fi
        return 0
    fi
    if [[ "$line" == *%* ]]; then
        if [[ "$line" =~ ([0-9]+)% ]]; then
            _ui_progress_parse_pct "${BASH_REMATCH[1]}%"
            _ui_progress_parse_metrics "$line"
        fi
    fi
}

_ui_progress_feed_git() {
    local line="$1" rest
    if [[ "$line" =~ ^Cloning\ into ]]; then
        _ui_progress_set_phase "клон"
        return 0
    fi
    if [[ "$line" =~ ^Receiving\ objects:[[:space:]]+([0-9]+)%[[:space:]]+\(([0-9]+)/([0-9]+)\)(.*)$ ]]; then
        _ui_progress_set_phase "загрузка"
        _UI_P_PCT="${BASH_REMATCH[1]}%"
        _UI_P_DONE=$((10#${BASH_REMATCH[2]}))
        _UI_P_TOTAL=$((10#${BASH_REMATCH[3]}))
        rest="${BASH_REMATCH[4]}"
        if [[ "$rest" =~ \|[[:space:]]*([0-9.]+[[:space:]]*[KMG]?i?B/s) ]]; then
            _UI_P_SPEED="${BASH_REMATCH[1]// /}"
        else
            _UI_P_SPEED=""
        fi
        _UI_P_ETA=""
        return 0
    fi
    if [[ "$line" =~ ^Resolving\ deltas:[[:space:]]+([0-9]+)%[[:space:]]+\(([0-9]+)/([0-9]+)\) ]]; then
        _ui_progress_set_phase "сборка"
        _UI_P_PCT="${BASH_REMATCH[1]}%"
        _UI_P_DONE=$((10#${BASH_REMATCH[2]}))
        _UI_P_TOTAL=$((10#${BASH_REMATCH[3]}))
        _UI_P_SPEED=""
        _UI_P_ETA=""
        return 0
    fi
    if [[ "$line" =~ ^'(Updating|Checking out)'[[:space:]]+files:[[:space:]]+([0-9]+)%[[:space:]]+\(([0-9]+)/([0-9]+)\) ]]; then
        _ui_progress_set_phase "файлы"
        _UI_P_PCT="${BASH_REMATCH[2]}%"
        _UI_P_DONE=$((10#${BASH_REMATCH[3]}))
        _UI_P_TOTAL=$((10#${BASH_REMATCH[4]}))
        _UI_P_SPEED=""
        _UI_P_ETA=""
        return 0
    fi
    if [[ "$line" == *%* ]]; then
        if [[ "$line" =~ ([0-9]+)% ]]; then
            _ui_progress_parse_pct "${BASH_REMATCH[1]}%"
            _ui_progress_parse_metrics "$line"
        fi
    fi
}

_ui_progress_feed_generic() {
    local line="$1"
    if [[ "$line" =~ ([0-9]{1,3})% ]]; then
        _ui_progress_parse_pct "${BASH_REMATCH[1]}%"
    fi
    if [[ "$line" =~ ([0-9]+([.][0-9]+)?[[:space:]]*[KMGTPE]?i?B/s) ]]; then
        local speed="${BASH_REMATCH[1]// /}"
        if [[ "$speed" != "0B/s" && "$speed" != "0.0B/s" ]]; then _UI_P_SPEED="$speed"; fi
    fi
    if [[ "$line" =~ '(ETA|осталось)'[[:space:]]*([0-9]{1,2}:[0-9]{2}(:[0-9]{2})?) ]]; then
        [[ -n "$_UI_P_SPEED" ]] && _UI_P_ETA="${BASH_REMATCH[2]}"
    fi
}

_ui_progress_feed() {
    local line="$1"
    case "$_UI_P_ENGINE" in
        pacman) _ui_progress_feed_pacman "$line" ;;
        apt|pkg) _ui_progress_feed_apt "$line" ;;
        git) _ui_progress_feed_git "$line" ;;
        *) _ui_progress_feed_generic "$line" ;;
    esac
}

_ui_strip_ansi() {
    local s="$1" pat=$'\033\[[0-9;]*[mK]'
    while [[ "$s" =~ $pat ]]; do
        s="${s/"${BASH_REMATCH[0]}"/}"
    done
    printf '%s' "$s"
}

_ui_fit_line() {
    local text="$1" plain limit="${UI_COLS:-80}" ellipsis="…"
    (( UI_UTF8 )) || ellipsis="..."
    (( limit < 10 )) && limit=10
    limit=$((limit - 1))
    plain="$(_ui_strip_ansi "$text")"
    if (( ${#plain} > limit )); then
        text="${plain:0:limit - ${#ellipsis}}$ellipsis"
    fi
    printf '%s' "$text"
}

_ui_status_clear() {
    local i
    if (( _UI_STATUS_SHOWN )); then
        printf '\r\033[K' >&2
        for ((i = 1; i < _UI_STATUS_SHOWN; i++)); do
            printf '\033[1A\r\033[K' >&2
        done
        _UI_STATUS_SHOWN=0
    fi
}

_ui_before_log() {
    if (( UI_LIVE_TTY )) && (( _UI_STATUS_SHOWN )); then
        _ui_status_clear
    fi
}

_ui_status_draw() {
    _UI_STATUS_BLOCK=("$1")
    _ui_status_draw_block
}

_ui_status_draw_block() {
    local i line last
    (( UI_LIVE_TTY )) || return 0
    _ui_status_clear
    last=$((${#_UI_STATUS_BLOCK[@]} - 1))
    (( last < 0 )) && return 0
    for i in "${!_UI_STATUS_BLOCK[@]}"; do
        line="$(_ui_fit_line "${_UI_STATUS_BLOCK[$i]}")"
        if (( i > 0 )); then printf '\n' >&2; fi
        printf '%s' "$line" >&2
    done
    _UI_STATUS_SHOWN=${#_UI_STATUS_BLOCK[@]}
}

_ui_progress_count() {
    if (( _UI_P_TOTAL > 0 )); then
        printf '%s/%s' "$_UI_P_DONE" "$_UI_P_TOTAL"
    elif (( _UI_P_DONE > 0 )); then
        printf '%s' "$_UI_P_DONE"
    fi
}

_ui_progress_active_live() {
    local active pct joined="" extra=0 shown=0
    for active in "${_UI_P_ACTIVE[@]}"; do
        if (( shown >= 3 )); then
            extra=$((extra + 1))
            continue
        fi
        pct="${_UI_P_PKG_PCT[$active]:-}"
        if [[ -n "$pct" ]]; then active+=" $pct"; fi
        joined+="${joined:+, }$active"
        shown=$((shown + 1))
    done
    (( extra > 0 )) && joined+=" +$extra"
    printf '%s' "$joined"
}

_ui_progress_render() {
    local label="$1" elapsed="${2:-0}" frame phase count line out="" active_live="" have_pkg_pct=0 active
    local plain_label suffix suffix_plain max_label
    local -a parts=()
    (( UI_LIVE_TTY )) || return 0
    _UI_STATUS_BLOCK=()

    frame="${UI_FRAMES[_UI_STREAM_FRAME]}"
    phase="$_UI_P_PHASE"
    count="$(_ui_progress_count)"
    suffix=""
    suffix_plain=""
    if [[ -n "$phase" ]]; then
        suffix+=" ${C_DIM}—${C_RESET} $phase"
        suffix_plain+=" — $phase"
    fi
    if [[ -n "$count" ]]; then
        suffix+=" ${C_DIM}${UI_SEP}${C_RESET} $count"
        suffix_plain+=" ${UI_SEP} $count"
    fi
    # Длинное название этапа укорачиваем, чтобы этап и счётчик всегда оставались видны.
    max_label=$((UI_COLS - 4 - ${#suffix_plain}))
    (( max_label < 6 )) && max_label=6
    plain_label="$label"
    if (( ${#plain_label} > max_label )); then
        if (( UI_UTF8 )); then
            plain_label="${plain_label:0:max_label - 1}…"
        else
            plain_label="${plain_label:0:max_label - 3}..."
        fi
    fi
    line="  ${C_VIOLET}${frame}${C_RESET} ${C_BOLD}${plain_label}${C_RESET}${suffix}"
    _UI_STATUS_BLOCK+=("$line")

    for active in "${_UI_P_ACTIVE[@]}"; do
        [[ -n "${_UI_P_PKG_PCT[$active]:-}" ]] && have_pkg_pct=1
    done
    if [[ -n "$_UI_P_PCT" ]] && (( ! have_pkg_pct )); then parts+=("$_UI_P_PCT"); fi
    if [[ -n "$_UI_P_SPEED" ]]; then parts+=("$_UI_P_SPEED"); fi
    if [[ -n "$_UI_P_ETA" ]]; then parts+=("${C_DIM}осталось${C_RESET} $_UI_P_ETA"); fi
    if [[ -n "$_UI_P_TOTAL_SIZE" ]]; then parts+=("${C_DIM}всего скачать${C_RESET} $_UI_P_TOTAL_SIZE"); fi
    if ((${#parts[@]} == 0)); then
        parts+=("${C_DIM}прошло ${elapsed}s${C_RESET}")
    fi
    for line in "${parts[@]}"; do out+="${out:+ ${UI_SEP} }$line"; done

    active_live="$(_ui_progress_active_live)"
    if [[ -n "$active_live" ]]; then
        if (( ${#_UI_P_ACTIVE[@]} == 1 )); then
            active_live="пакет $active_live"
        else
            active_live="пакеты $active_live"
        fi
        out="${active_live}${out:+ ${UI_SEP} }$(_ui_strip_ansi "$out")"
    else
        out="$(_ui_strip_ansi "$out")"
    fi
    _UI_STATUS_BLOCK+=("    ${C_DIM}${out}${C_RESET}")

    local sig="${_UI_STATUS_BLOCK[*]}"
    if (( _UI_STATUS_SHOWN )) && [[ "$sig" == "$_UI_LAST_RENDER_SIG" ]]; then
        return 0
    fi
    _UI_LAST_RENDER_SIG="$sig"
    _ui_status_draw_block
}

_ui_progress_plain_emit() {
    local label="$1" detail key
    detail="$(_ui_progress_detail)"
    [[ -n "$detail" ]] || return 0
    key="$_UI_P_PHASE|$(_ui_progress_active_text)|"
    if (( _UI_P_TOTAL > 0 )); then
        key+="$(( _UI_P_DONE * 4 / _UI_P_TOTAL ))|"
    fi
    if [[ -n "$_UI_P_PCT" ]]; then
        local n="${_UI_P_PCT%%\%*}"
        [[ "$n" =~ ^[0-9]+$ ]] || n=0
        key+="$(( n / 25 ))"
    else
        key+="-"
    fi
    [[ "$key" == "$_UI_P_LAST_EMIT_KEY" ]] && return 0
    _UI_P_LAST_EMIT_KEY="$key"
    log "  ${C_GREY}${UI_INFO}${C_RESET} ${label}${detail:+ ${UI_SEP} ${detail}}"
}

_ui_stream_process_line() {
    local label="$1" tmp="$2" line="${3%$'\r'}"
    if [[ -n "${LOG_FILE:-}" && "$LOG_FILE" != "/dev/null" ]]; then
        printf '%s\n' "$line" >> "$LOG_FILE" 2>/dev/null || true
    fi
    [[ -n "$tmp" ]] && printf '%s\n' "$line" >> "$tmp" 2>/dev/null || true
    _ui_progress_feed "$line"
    if (( UI_LIVE_TTY )); then
        _ui_progress_render "$label" "$((SECONDS - _UI_STREAM_START))"
    else
        _ui_progress_plain_emit "$label"
    fi
}

ui__stream_filter() {
    local engine="${1:-generic}" label="${2:-}" tmp="${3:-}" hint="${4:-0}"
    local line="" rc=0 idle_tick=0
    _ui_progress_reset "$engine" "$label" "$hint"
    _UI_STREAM_FRAME=0
    _UI_STREAM_START=$SECONDS
    _ui_status_clear
    while :; do
        line=""
        if IFS= read -r -t 0.2 line; then
            idle_tick=0
            _ui_stream_process_line "$label" "$tmp" "$line"
        else
            rc=$?
            if (( rc > 128 )); then
                idle_tick=$((idle_tick + 1))
                # Спиннер и «прошло» обновляем раз в секунду, а не 5 раз в секунду:
                # иначе при длинной установке терминал засыпает перерисовками.
                if (( UI_LIVE_TTY && idle_tick % 5 == 0 )); then
                    _UI_STREAM_FRAME=$(( (_UI_STREAM_FRAME + 1) % ${#UI_FRAMES[@]} ))
                    _ui_progress_render "$label" "$((SECONDS - _UI_STREAM_START))"
                fi
                continue
            fi
            [[ -n "$line" ]] && _ui_stream_process_line "$label" "$tmp" "$line"
            break
        fi
    done
    _ui_status_clear
    return 0
}

_ui_detect_engine() {
    local arg base
    for arg in "$@"; do
        base="${arg##*/}"
        case "$base" in
            pacman|yay|paru|pacman-key) printf 'pacman'; return 0 ;;
            pkg|apt|apt-get|dpkg|aptitude) printf 'apt'; return 0 ;;
            git) printf 'git'; return 0 ;;
            curl|wget) printf 'download'; return 0 ;;
        esac
    done
    printf 'generic'
}

# Запуск команды с потоковой обработкой вывода.
#   ui_stream_run ENGINE LABEL TMPFILE TOTAL_HINT CMD [ARGS...]
# Сырой вывод пишется в LOG_FILE и TMPFILE; экран получает статус прогресса.
ui_stream_run() {
    local engine="$1" label="$2" tmp="$3" hint="${4:-0}" rc=0
    shift 4
    set +e
    "$@" 2>&1 | tr '\r' '\n' | ui__stream_filter "$engine" "$label" "$tmp" "$hint"
    rc=${PIPESTATUS[0]}
    set -e
    _UI_STATUS_SHOWN=0
    _UI_STATUS_BLOCK=()
    return "$rc"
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
_ui_step_draw() {
    local frame note
    (( UI_LIVE_TTY )) || return 0
    frame="${UI_FRAMES[_UI_STEP_FRAME]}"
    _UI_STATUS_BLOCK=("  ${C_VIOLET}${frame}${C_RESET} ${C_BOLD}${_UI_STEP_TITLE}${C_RESET} ${C_GREY}${_UI_STEP_NUM}${C_RESET}")
    note="${_UI_STEP_NOTE:-выполняется…}"
    _UI_STATUS_BLOCK+=("    ${C_DIM}${note}${C_RESET}")
    _ui_status_draw_block
}

_ui_step_note() {
    (( UI_LIVE_TTY && _UI_STEP_LIVE )) || return 0
    _UI_STEP_NOTE="$1"
    _UI_STEP_FRAME=$(( (_UI_STEP_FRAME + 1) % ${#UI_FRAMES[@]} ))
    _ui_step_draw
}

step() {
    STEP=$((STEP + 1))
    CURRENT_STEP="$*"
    STEP_START=$(_now)
    if (( UI_LIVE_TTY && !VERBOSE )); then
        _UI_STEP_LIVE=1
        _UI_STEP_TITLE="$*"
        _UI_STEP_NUM="${STEP}/${TOTAL_STEPS}"
        _UI_STEP_NOTE=""
        _UI_STEP_FRAME=0
        _ui_step_draw
        return 0
    fi
    log ""
    log "  ${C_VIOLET}${UI_STEP} ${C_BOLD}$*${C_RESET}  ${C_GREY}${STEP}/${TOTAL_STEPS}${C_RESET}"
}

_progress() {
    local pct=$((PROCESSED * 100 / TOTAL_STEPS)) filled empty filled_bar empty_bar
    local bar_width=$((UI_COLS - 12))
    (( bar_width > 32 )) && bar_width=32
    if (( ! UI_TTY || bar_width < 6 )) || [[ ! -t 1 ]]; then return 0; fi
    (( UI_LIVE_TTY )) && return 0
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
    if (( UI_LIVE_TTY && !VERBOSE )) && [[ "$status" != "fail" ]]; then
        _ui_status_clear
        _UI_STEP_LIVE=0
        _UI_STEP_TITLE=""
        _UI_STEP_NUM=""
        _UI_STEP_NOTE=""
        STEP_START=0
        return 0
    fi
    _ui_status_clear
    _UI_STEP_LIVE=0
    _UI_STEP_TITLE=""
    _UI_STEP_NUM=""
    _UI_STEP_NOTE=""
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
