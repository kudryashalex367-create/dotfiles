# Показываем fastfetch ТОЛЬКО в интерактивном терминале и ТОЛЬКО если нас не вызвал AI-агент
if [[ $- == *i* ]] && [[ -z "$AI_AGENT_RUNNING" ]] && [[ ! "$(< /proc/$PPID/cmdline 2>/dev/null)" =~ (opencode|agy|aider) ]]; then
    fastfetch -l arch_small
fi

export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME=""

plugins=(git zsh-autosuggestions zsh-syntax-highlighting)

source $ZSH/oh-my-zsh.sh

# Неквотированные URL с ? (например, youtu.be/...?si=...) не должны ломать glob
setopt no_nomatch

# ── Useful Aliases ───────────────────────────────────────────────
# ── yt-dlp: прогресс и итоги ошибок ─────────────────────────────
zmodload zsh/datetime 2>/dev/null || true
_ytp_progress_template=$'download:__YTP__\t%(progress._percent_str)s\t%(progress._downloaded_bytes_str)s\t%(progress._total_bytes_str)s\t%(progress._total_bytes_estimate_str)s\t%(progress._speed_str)s\t%(progress._eta_str)s\t%(info.title)s'

_ytp_is_tty() {
    [[ -z "${NO_TUI:-}" && "${TERM:-dumb}" != "dumb" ]] || return 1
    [[ -t 1 || -n "${YTP_FORCE_TTY:-}" ]]
}

_ytp_width() {
    local w="${COLUMNS:-}"
    [[ "$w" =~ '^[1-9][0-9]{0,3}$' ]] || w="$(tput cols 2>/dev/null || true)"
    [[ "$w" =~ '^[1-9][0-9]{0,3}$' ]] || w=80
    (( w < 20 )) && w=20
    print -rn -- "$w"
}

_ytp_fit() {
    local text="$1" w
    w=$(_ytp_width)
    (( w > 4 )) && w=$((w - 1))
    if (( ${#text} > w )); then
        text="${text:0:$((w - 1))}…"
    fi
    print -rn -- "$text"
}

_ytp_fit_w() {
    local text="$1" w="${2:-80}"
    (( w < 2 )) && w=2
    (( ${#text} > w )) && text="${text:0:$((w - 1))}…"
    print -rn -- "$text"
}

_ytp_tui_init() {
    [[ -n "${_YTP_TUI_READY:-}" ]] && return 0
    _YTP_TUI_READY=1
    _YTP_C_RESET=""; _YTP_C_BOLD=""; _YTP_C_DIM=""; _YTP_C_VIOLET=""
    if [[ -z "${NO_COLOR:-}" ]]; then
        _YTP_C_RESET=$'\033[0m'; _YTP_C_BOLD=$'\033[1m'; _YTP_C_DIM=$'\033[2m'
        if [[ "${COLORTERM:-}" == *truecolor* || "${COLORTERM:-}" == *24bit* ]]; then
            _YTP_C_VIOLET=$'\033[38;2;149;127;184m'
        elif [[ "${TERM:-}" == *256color* ]]; then
            _YTP_C_VIOLET=$'\033[38;5;140m'
        else
            _YTP_C_VIOLET=$'\033[35m'
        fi
    fi
    case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
        *UTF-8*|*utf8*|*UTF8*) _YTP_FRAMES=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏) ;;
        *) _YTP_FRAMES=('|' '/' '-' '\\') ;;
    esac
}

_ytp_size_ok() {
    [[ "$1" =~ '^[0-9]+([.][0-9]+)?[KMGTPE]?i?B$' ]]
}

_ytp_remaining() {
    local dl="$1" tot="$2" dn tn unit r
    local LC_NUMERIC=C
    _ytp_size_ok "$dl" && _ytp_size_ok "$tot" || return 0
    dn=${dl%%[A-Za-z]*}; unit=${dl#"$dn"}
    [[ "$unit" == *iB ]] && unit="${unit%iB}" || unit="${unit%B}"
    case "$unit" in
        K) dn=$(( dn * 1024 ));; M) dn=$(( dn * 1048576 ));;
        G) dn=$(( dn * 1073741824 ));; T) dn=$(( dn * 1099511627776 ));;
        P) dn=$(( dn * 1125899906842624 ));;
    esac
    tn=${tot%%[A-Za-z]*}; unit=${tot#"$tn"}
    [[ "$unit" == *iB ]] && unit="${unit%iB}" || unit="${unit%B}"
    case "$unit" in
        K) tn=$(( tn * 1024 ));; M) tn=$(( tn * 1048576 ));;
        G) tn=$(( tn * 1073741824 ));; T) tn=$(( tn * 1099511627776 ));;
        P) tn=$(( tn * 1125899906842624 ));;
    esac
    r=$(( tn - dn ))
    (( r > 0 )) || return 0
    if (( r >= 1125899906842624 )); then printf '%.2fPiB' $(( r / 1125899906842624.0 ))
    elif (( r >= 1099511627776 )); then printf '%.2fTiB' $(( r / 1099511627776.0 ))
    elif (( r >= 1073741824 )); then printf '%.2fGiB' $(( r / 1073741824.0 ))
    elif (( r >= 1048576 )); then printf '%.2fMiB' $(( r / 1048576.0 ))
    elif (( r >= 1024 )); then printf '%.2fKiB' $(( r / 1024.0 ))
    else printf '%.0fB' "$r"; fi
}

_ytp_speed_ok() {
    [[ "$1" =~ '^[0-9]+([.][0-9]+)?[KMGTPE]?i?B/s$' ]] || return 1
    [[ "$1" =~ '^0+([.]0+)?[KMGTPE]?i?B/s$' ]] && return 1
    return 0
}

_ytp_eta_ok() {
    [[ "$1" =~ '^[0-9]{1,3}:[0-9]{2}(:[0-9]{2})?$' ]]
}

_ytp_pct_clean() {
    local p="${1//[[:space:]]/}"
    [[ -n "$p" && "$p" != *% ]] && p+="%"
    [[ "$p" =~ '^[0-9]+([.][0-9]+)?%$' ]] || { print -rn -- ""; return; }
    if [[ "$p" =~ '^100([.]0+)?%$' ]]; then p="100%"; fi
    print -rn -- "$p"
}

_ytp_trim() {
    local v="$1"
    v="${v#"${v%%[![:space:]]*}"}"
    v="${v%"${v##*[![:space:]]}"}"
    print -rn -- "$v"
}

_ytp_item() {
    local item=""
    [[ -n "$_YTP_POS" ]] && item="[$_YTP_POS] "
    if [[ -n "$_YTP_BASE" ]]; then
        item+="$_YTP_BASE"
        if [[ -n "$_YTP_TITLE" ]]; then
            item+=" · $_YTP_TITLE"
        elif [[ -n "$_YTP_URL" ]]; then
            item+=" · $_YTP_URL"
        fi
    elif [[ -n "$_YTP_TITLE" ]]; then
        item+="$_YTP_TITLE"
    elif [[ -n "$_YTP_URL" ]]; then
        item+="$_YTP_URL"
    else
        item+="yt-dlp"
    fi
    print -rn -- "$item"
}

_ytp_detail() {
    local -a parts=()
    local p out=""
    [[ -n "$_YTP_STAGE" ]] && parts+=("$_YTP_STAGE")
    [[ -n "$_YTP_PCT" ]] && parts+=("$_YTP_PCT")
    if [[ -n "$_YTP_DL" && -n "$_YTP_TOTAL" ]]; then
        parts+=("$_YTP_DL/$_YTP_TOTAL")
        local rem
        rem=$(_ytp_remaining "$_YTP_DL" "$_YTP_TOTAL")
        [[ -n "$rem" ]] && parts+=("осталось $rem")
    elif [[ -n "$_YTP_DL" ]]; then
        parts+=("$_YTP_DL")
    elif [[ -n "$_YTP_TOTAL" ]]; then
        parts+=("из $_YTP_TOTAL")
    fi
    [[ -n "$_YTP_SPEED" ]] && parts+=("$_YTP_SPEED")
    [[ -n "$_YTP_ETA" ]] && parts+=("ETA $_YTP_ETA")
    for p in "${parts[@]}"; do out+="${out:+ · }$p"; done
    print -rn -- "$out"
}

_ytp_clear_live() {
    if (( _YTP_DRAWN )); then
        printf '\r\033[2K\033[1A\r\033[2K' >&1
        _YTP_DRAWN=0
    fi
}

_ytp_draw_live() {
    local item detail l1 l2 key bucket pint frame item_w w secs
    item=$(_ytp_item)
    detail=$(_ytp_detail)
    if _ytp_is_tty; then
        _ytp_tui_init
        w=$(_ytp_width)
        item_w=$(( w - 5 ))
        (( item_w < 8 )) && item_w=8
        secs=$(( ${EPOCHSECONDS:-0} - ${_YTP_START_SEC:-${EPOCHSECONDS:-0}} ))
        (( secs < 0 )) && secs=0
        frame="${_YTP_FRAMES[$(( (secs % ${#_YTP_FRAMES[@]}) + 1 ))]}"
        item=$(_ytp_fit_w "$item" "$item_w")
        l1="  ${_YTP_C_VIOLET}${frame}${_YTP_C_RESET} ${_YTP_C_BOLD}${item}${_YTP_C_RESET}"
        l2="${_YTP_C_DIM}$(_ytp_fit "  $detail")${_YTP_C_RESET}"
        _ytp_clear_live
        printf '%s\n%s' "$l1" "$l2" >&1
        _YTP_DRAWN=1
        return 0
    fi
    l1="▶ $item"
    l2="  $detail"
    bucket="-"
    if [[ -n "$_YTP_PCT" ]]; then
        pint="${_YTP_PCT%%%*}"
        pint="${pint%%.*}"
        [[ "$pint" =~ '^[0-9]+$' ]] && bucket=$((pint / 10))
    fi
    key="$_YTP_STAGE|$_YTP_POS|$_YTP_BASE|$_YTP_TITLE|$_YTP_URL|$bucket"
    [[ "$key" == "$_YTP_LAST_KEY" ]] && return 0
    _YTP_LAST_KEY="$key"
    if [[ -n "$detail" ]]; then
        print -r -- "$l1 — $detail"
    else
        print -r -- "$l1"
    fi
}

_ytp_stage_line() {
    local stage="$1" item
    _YTP_STAGE="$stage"
    _YTP_PCT=""; _YTP_DL=""; _YTP_TOTAL=""; _YTP_SPEED=""; _YTP_ETA=""
    if _ytp_is_tty; then
        _ytp_draw_live
        return 0
    fi
    item=$(_ytp_item)
    print -r -- "⚙ $stage${item:+ · $item}"
    _YTP_LAST_KEY="stage|$stage|$item"
}

_ytp_error_line() {
    local msg="$1" errfile="$2" ctx=""
    msg=$(_ytp_trim "$msg")
    _ytp_clear_live
    print -r -- "✖ $msg"
    [[ -n "$_YTP_BASE" ]] && ctx="$_YTP_BASE"
    if [[ -n "$_YTP_TITLE" ]]; then
        [[ -n "$ctx" ]] && ctx+=" · "
        ctx+="$_YTP_TITLE"
    fi
    if [[ -n "$_YTP_URL" ]]; then
        if [[ -n "$ctx" ]]; then ctx+=" ($_YTP_URL)"; else ctx="$_YTP_URL"; fi
    fi
    [[ -z "$ctx" ]] && ctx="элемент"
    printf '%s\t%s\n' "$ctx" "$msg" >> "$errfile"
    _YTP_LAST_KEY=""
}

_ytp_process_line() {
    local line="$1" rest pct dl tot tote sp eta title m1 m2 fpath base stage u

    if [[ "$line" == __YTP__$'\t'* ]]; then
        rest="${line#__YTP__}"
        rest="${rest#$'\t'}"
        local IFS=$'\t'
        read -r pct dl tot tote sp eta title <<< "$rest"
        _YTP_STAGE="загрузка"
        _YTP_PCT=$(_ytp_pct_clean "$pct")
        dl="${dl//[[:space:]]/}"
        tot="${tot//[[:space:]]/}"
        tote="${tote//[[:space:]]/}"
        sp="${sp//[[:space:]]/}"
        eta="${eta//[[:space:]]/}"
        _YTP_DL=""
        _ytp_size_ok "$dl" && _YTP_DL="$dl"
        _YTP_TOTAL=""
        if _ytp_size_ok "$tot"; then
            _YTP_TOTAL="$tot"
        elif _ytp_size_ok "$tote"; then
            _YTP_TOTAL="$tote"
        fi
        _YTP_SPEED=""
        if _ytp_speed_ok "$sp"; then _YTP_SPEED="$sp"; fi
        _YTP_ETA=""
        if [[ -n "$_YTP_SPEED" ]] && _ytp_eta_ok "$eta"; then _YTP_ETA="$eta"; fi
        title=$(_ytp_trim "$title")
        if [[ -n "$title" && "$title" != "NA" && "$title" != "N/A" && "$title" != "None" ]]; then
            _YTP_TITLE="$title"
        fi
        _ytp_draw_live
        return 0
    fi

    if [[ "$line" =~ '^\[download\][[:space:]]+Downloading item ([0-9]+) of ([0-9]+)' ]]; then
        m1="${match[1]}"; m2="${match[2]}"
        _YTP_POS="$m1/$m2"
        _YTP_ITEM_SIGNALED=1
        _YTP_TITLE=""; _YTP_URL=""; _YTP_CACHED=0
        _YTP_PCT=""; _YTP_DL=""; _YTP_TOTAL=""; _YTP_SPEED=""; _YTP_ETA=""
        _YTP_STAGE="подготовка"
        _YTP_LAST_KEY=""
        _ytp_draw_live
        return 0
    fi

    if [[ "$line" =~ '^\[download\][[:space:]]+Destination:[[:space:]]+(.+)$' ]]; then
        fpath="${match[1]}"
        fpath=$(_ytp_trim "$fpath")
        base="${fpath:t}"
        if [[ -z "$_YTP_BASE" && -z "$_YTP_TITLE" && -n "$base" ]]; then
            _YTP_TITLE="${base%.*}"
        fi
        _YTP_STAGE="загрузка"
        _ytp_draw_live
        return 0
    fi

    if [[ "$line" =~ '^\[download\][[:space:]]+(.+)[[:space:]]+has already been downloaded' ]]; then
        fpath="${match[1]}"
        fpath=$(_ytp_trim "$fpath")
        base="${fpath:t}"
        _YTP_CACHED=1
        if [[ -z "$_YTP_BASE" && -z "$_YTP_TITLE" && -n "$base" ]]; then
            _YTP_TITLE="${base%.*}"
        fi
        _ytp_stage_line "уже скачано"
        return 0
    fi

    if [[ "$line" =~ '^\[[^]]+\][[:space:]]+Extracting URL:[[:space:]]+(.+)$' ]]; then
        u="${match[1]}"
        u=$(_ytp_trim "$u")
        if (( _YTP_ITEM_SIGNALED )); then
            _YTP_ITEM_SIGNALED=0
        else
            (( _YTP_OWN_IDX++ ))
            if (( _YTP_OWN_TOTAL > 1 )); then
                _YTP_POS="${_YTP_OWN_IDX}/${_YTP_OWN_TOTAL}"
            fi
        fi
        if [[ -n "$u" && "$u" != "$_YTP_URL" ]]; then
            if [[ -n "$_YTP_URL" || -n "$_YTP_TITLE" ]]; then
                _YTP_TITLE=""
                _YTP_PCT=""; _YTP_DL=""; _YTP_TOTAL=""; _YTP_SPEED=""; _YTP_ETA=""
            fi
            _YTP_URL="$u"
            _YTP_STAGE="подготовка"
            _YTP_CACHED=0
            _YTP_LAST_KEY=""
        fi
        _ytp_draw_live
        return 0
    fi

    if [[ "$line" =~ '^\[(Merger|ExtractAudio|EmbedThumbnail|ThumbnailsConvertor|Metadata|SponsorBlock|ModifyChapters|EmbedSubs|WriteSubs|EmbedChapters|ffmpeg|VideoRemuxer|Fixup[^]]*)\]' ]]; then
        m1="${match[1]}"
        case "$m1" in
            Merger) stage="слияние" ;;
            ExtractAudio) stage="извлечение аудио" ;;
            EmbedThumbnail|ThumbnailsConvertor) stage="обложка" ;;
            Metadata) stage="метаданные" ;;
            SponsorBlock|ModifyChapters) stage="SponsorBlock" ;;
            EmbedSubs|WriteSubs) stage="субтитры" ;;
            EmbedChapters) stage="главы" ;;
            ffmpeg) stage="ffmpeg" ;;
            *) stage="обработка" ;;
        esac
        _ytp_stage_line "$stage"
        return 0
    fi

    if [[ "$line" =~ '^[[:space:]]*(\[[^]]+\][[:space:]]+)?ERROR:[[:space:]]*(.*)$' ]]; then
        m2="${match[2]}"
        [[ -n "$m2" ]] || m2="$line"
        # Уже скачанный файл мог быть обрезан старыми сегментами SponsorBlock;
        # не считаем расхождение длительности ошибкой повторного запуска.
        if (( _YTP_CACHED )) && [[ "$m2" == 'Cannot cut video since the real and expected durations mismatch.'* ]]; then
            _YTP_IGNORED_ERR=$(( _YTP_IGNORED_ERR + 1 ))
            return 0
        fi
        _ytp_error_line "$m2" "$_YTP_ERRFILE"
        return 0
    fi
}

_ytp_tick() {
    (( _YTP_DRAWN )) || return 0
    [[ "${EPOCHSECONDS:-}" == "$_YTP_TICK_SEC" ]] && return 0
    _YTP_TICK_SEC="${EPOCHSECONDS:-}"
    _ytp_draw_live
}

_ytp_filter() {
    local base="$1" errfile="$2" line t0
    _YTP_BASE="$base"
    _YTP_ERRFILE="$errfile"
    _YTP_TITLE=""; _YTP_URL=""; _YTP_POS=""; _YTP_STAGE=""; _YTP_CACHED=0
    _YTP_PCT=""; _YTP_DL=""; _YTP_TOTAL=""; _YTP_SPEED=""; _YTP_ETA=""
    _YTP_DRAWN=0; _YTP_LAST_KEY=""
    _YTP_START_SEC="${EPOCHSECONDS:-0}"
    _YTP_TICK_SEC="$_YTP_START_SEC"
    _YTP_OWN_IDX=0
    _YTP_OWN_TOTAL="${_YTP_INPUT_TOTAL:-1}"
    _YTP_ITEM_SIGNALED=0
    _YTP_IGNORED_ERR=0
    while :; do
        t0="${EPOCHREALTIME:-0}"
        if IFS= read -r -t 0.2 line; then
            line="${line//$'\r'/}"
            if [[ "$line" == $'__YTP_DONE__\t'* ]]; then
                break
            fi
            [[ -z "$line" ]] && continue
            _ytp_process_line "$line"
        else
            # read -t 0.2: EOF возвращается мгновенно, таймаут — через ~0.2 с
            if (( ${EPOCHREALTIME:-0} - t0 < 0.05 )); then
                break
            fi
        fi
        _ytp_tick
    done
    _ytp_clear_live
}

_ytp_run() {
    local label="$1" errfile="$2"; shift 2
    local before=0 after=0 rc=0 ignored=0
    local rcf="${TMPDIR:-/tmp}/yt-dlp-rc.$$.$RANDOM"
    if [[ -f "$errfile" ]]; then
        before=$(wc -l < "$errfile" 2>/dev/null || true)
        before="${before//[[:space:]]/}"
        [[ "$before" =~ '^[0-9]+$' ]] || before=0
    fi
    rm -f "$rcf"
    _ytp_filter "$label" "$errfile" < <(
        "$@" 2>&1
        local _rc=$?
        printf '%s\n' "$_rc" >| "$rcf"
        printf '\n__YTP_DONE__\t%s\n' "$_rc"
        exit $_rc
    )
    if [[ -r "$rcf" ]]; then
        rc=$(< "$rcf")
        rm -f "$rcf"
    else
        rc=1
    fi
    [[ "$rc" =~ '^[0-9]+$' ]] || rc=1
    ignored=${_YTP_IGNORED_ERR:-0}
    if [[ -f "$errfile" ]]; then
        after=$(wc -l < "$errfile" 2>/dev/null || true)
        after="${after//[[:space:]]/}"
        [[ "$after" =~ '^[0-9]+$' ]] || after=0
    fi
    if (( rc != 0 && after == before )); then
        if (( ignored > 0 )); then
            rc=0
        else
            printf '%s\t%s\n' "${label:-элемент}" "yt-dlp завершился с кодом $rc" >> "$errfile"
        fi
    fi
    return $rc
}

_ytp_summary() {
    local errfile="$1" ctx msg n=0
    if [[ -s "$errfile" ]]; then
        print -r -- "✖ Ошибки:"
        while IFS=$'\t' read -r ctx msg; do
            print -r -- "  - ${ctx}: ${msg}"
            (( n++ ))
        done < "$errfile"
    fi
    (( n > 0 ))
}

# y <url...> — видео в MP4
y() {
    if (($# == 0)); then
        echo "использование: y <url...>" >&2
        return 1
    fi
    local errfile="${TMPDIR:-/tmp}/yt-dlp-progress.$$.$RANDOM"
    : > "$errfile"
    local archive="${XDG_STATE_HOME:-$HOME/.local/state}/yt-dlp/archive-video.txt"
    mkdir -p "${archive:h}" 2>/dev/null || true
    local _YTP_INPUT_TOTAL=$#
    _ytp_run "" "$errfile" yt-dlp \
        -f "bv*[ext=mp4]+ba[ext=m4a]/b[ext=mp4]/best" \
        --extractor-args 'youtube:player_client=tv_samsung' \
        --merge-output-format mp4 \
        --download-archive "$archive" \
        --ignore-errors \
        --newline \
        --progress-template "$_ytp_progress_template" \
        -o "%(title)s.%(ext)s" \
        "$@"
    local rc=$?
    if _ytp_summary "$errfile"; then
        rm -f "$errfile"
        return 1
    fi
    rm -f "$errfile"
    (( rc == 0 )) || return $rc
    print -r -- "✔ Готово"
}

# ya <url...> — аудио (SponsorBlock вырезает рекламу/интро/аутро)
ya() {
    if (($# == 0)); then
        echo "использование: ya <url...>" >&2
        return 1
    fi
    local errfile="${TMPDIR:-/tmp}/yt-dlp-progress.$$.$RANDOM"
    : > "$errfile"
    local archive="${XDG_STATE_HOME:-$HOME/.local/state}/yt-dlp/archive.txt"
    mkdir -p "${archive:h}" 2>/dev/null || true
    local _YTP_INPUT_TOTAL=$#
    _ytp_run "" "$errfile" yt-dlp \
        -f 'ba[ext=opus]/ba[ext=m4a]/ba' \
        --extractor-args 'youtube:player_client=tv_samsung' \
        --sponsorblock-remove sponsor,selfpromo,interaction,intro,outro,music_offtopic \
        --embed-thumbnail \
        --postprocessor-args 'EmbedThumbnail+ffmpeg:-f mp4 -disposition:v:0 attached_pic' \
        --add-metadata \
        --continue \
        --no-overwrites \
        --download-archive "$archive" \
        --ignore-errors \
        --newline \
        --progress-template "$_ytp_progress_template" \
        -P "$HOME/Music" \
        -o "%(title)s.%(ext)s" \
        "$@"
    local rc=$?
    if _ytp_summary "$errfile"; then
        rm -f "$errfile"
        return 1
    fi
    rm -f "$errfile"
    (( rc == 0 )) || return $rc
    print -r -- "✔ Готово"
}

# Аниме по сериям: nya [номер_первой_серии] url1 url2 ...
nya() {
    local current_ep=1
    if [[ "${1:-}" =~ ^[0-9]+$ ]]; then
        current_ep="$1"
        shift
    fi
    if (($# == 0)); then
        echo "использование: nya [номер_серии] <url...>" >&2
        return 1
    fi
    local total=$# idx=0 url rc=0 failed=0
    local errfile="${TMPDIR:-/tmp}/yt-dlp-progress.$$.$RANDOM"
    : > "$errfile"
    local archive="${XDG_STATE_HOME:-$HOME/.local/state}/yt-dlp/archive-anime.txt"
    mkdir -p "${archive:h}" 2>/dev/null || true
    for url in "$@"; do
        (( idx++ ))
        local label="Серия $current_ep ($idx/$total)"
        local _YTP_INPUT_TOTAL=1
        _ytp_run "$label" "$errfile" yt-dlp -f "bv*+ba/best" \
          --extractor-args 'youtube:player_client=tv_samsung' \
          --download-archive "$archive" \
          --merge-output-format mkv \
          --embed-subs --embed-thumbnail --embed-chapters --add-metadata \
          --sub-langs "all" \
          --fragment-retries infinite --concurrent-fragments 8 --legacy-server-connect \
          --ignore-errors \
          --newline \
          --progress-template "$_ytp_progress_template" \
          -P "$HOME/Videos/Anime" \
          -o "Серия_${current_ep}.%(ext)s" \
          "$url"
        rc=$?
        (( rc != 0 )) && failed=1
        (( current_ep++ ))
    done
    if _ytp_summary "$errfile"; then
        rm -f "$errfile"
        return 1
    fi
    rm -f "$errfile"
    (( failed )) && return 1
    print -r -- "✔ Готово"
}

# ── /yt-dlp ──────────────────────────────────────────────────────

alias update='yay'

# Установка черно-белых обоев одной командой (через awww)
alias set-wall='awww img'

# ── Dotfiles (GNU Stow) ──────────────────────────────────────────
export DOTFILES="$HOME/dotfiles"
alias dots='cd "$DOTFILES"'

dpush() {
  git -C "$DOTFILES" add -u || return
  local new
  new=$(git -C "$DOTFILES" ls-files --others --exclude-standard)
  if [[ -n $new ]]; then
    echo "⚠ не добавлены новые файлы (git add <файл>):"
    echo "$new"
  fi
  git -C "$DOTFILES" commit -m "${1:-Update dotfiles $(date +'%F %H:%M')}" \
    && git -C "$DOTFILES" push -u origin main
}

cpull() {
  git -C "$DOTFILES" pull --no-rebase origin main \
    && "$DOTFILES/install.sh" \
    && exec zsh
}

alias phone='adb forward tcp:8022 tcp:8022 && ssh -p 8022 localhost'

recmic() {
    local dir="$HOME/Recordings"
    mkdir -p "$dir"
    local f="$dir/mic_$(date +%F_%H-%M-%S)"

    echo "(o_o) Запись в WAV. Остановка: Ctrl+C"
    trap ':' INT
    pw-record --channels=1 --rate=48000 --format=s16 "$f.wav"
    trap - INT

    if [[ -s "$f.wav" ]]; then
        echo "\n(^-^) Конвертация в Opus..."
        ffmpeg -hide_banner -loglevel error -i "$f.wav" -c:a libopus -b:a 48k -vbr on "$f.opus" && \
            rm -f "$f.wav" && \
            echo "(^_^)b Готово: $f.opus"
    fi
}

recvid() {
    local dir="$HOME/Recordings"
    mkdir -p "$dir"
    local f="$dir/rec_$(date +%F_%H-%M-%S).mp4"
    local args=(-r 60 -C aac -f "$f")
    local m1="" m2="" m3=""

    _recvid_cleanup() {
        local m
        for m in $m3 $m2 $m1; do
            pactl unload-module "$m" >/dev/null 2>&1 || true
        done
    }

    if command -v pactl >/dev/null 2>&1; then
        local def_sink def_mic
        def_sink=$(pactl get-default-sink 2>/dev/null || true)
        if pactl list short sources 2>/dev/null | awk '{print $2}' | grep -qx "source.clean_mic"; then
            def_mic="source.clean_mic"
        else
            def_mic=$(pactl get-default-source 2>/dev/null || true)
        fi
        if [[ -n "$def_sink" && -n "$def_mic" ]]; then
            m1=$(pactl load-module module-null-sink sink_name=rec_mix sink_properties=device.description=RecMix 2>/dev/null || true)
            m2=$(pactl load-module module-loopback source="${def_sink}.monitor" sink=rec_mix 2>/dev/null || true)
            m3=$(pactl load-module module-loopback source="${def_mic}" sink=rec_mix 2>/dev/null || true)
        fi
    fi

    if [[ -n "$m1" && -n "$m2" && -n "$m3" ]]; then
        args+=(--audio="rec_mix.monitor")
    else
        _recvid_cleanup
        m1=""; m2=""; m3=""
        args+=(--audio)
    fi

    if [[ "${1:-}" == "area" ]]; then
        local geom
        geom=$(slurp) || { _recvid_cleanup; return 0; }
        args+=(-g "$geom")
    fi

    if [[ -r /dev/dri/renderD128 ]]; then
        args+=(-c h264_vaapi -d /dev/dri/renderD128 -p qp=23)
    else
        args+=(-c libx264 -p preset=veryfast -p crf=23)
    fi

    echo "(o_o) Запись экрана в MP4 (видео + микрофон + звук системы). Остановка: Ctrl+C"
    trap ':' INT
    wf-recorder "${args[@]}" >/dev/null 2>&1
    trap - INT
    _recvid_cleanup

    if [[ -s "$f" ]]; then
        echo "\n(^_^)b Готово: $f"
    fi
}

# --- AI-агенты ---
[[ -f "$HOME/.zshrc_secrets" ]] && source "$HOME/.zshrc_secrets"

oc-dots()  { (cd "$DOTFILES" && AI_AGENT_RUNNING=1 opencode "$@") }
_agy_in() {
  local dir="$1"; shift
  mkdir -p "$dir" && (
    cd "$dir" && \
    http_proxy="http://127.0.0.1:10809" \
    https_proxy="http://127.0.0.1:10809" \
    HTTP_PROXY="http://127.0.0.1:10809" \
    HTTPS_PROXY="http://127.0.0.1:10809" \
    AI_AGENT_RUNNING=1 agy "$@"
  )
}
agy-dots() { _agy_in "$DOTFILES" "$@" }
agy-cad()  { _agy_in "$HOME/cad-ai" "$@" }
alias agy-full='http_proxy="http://127.0.0.1:10809" https_proxy="http://127.0.0.1:10809" HTTP_PROXY="http://127.0.0.1:10809" HTTPS_PROXY="http://127.0.0.1:10809" AI_AGENT_RUNNING=1 agy --dangerously-skip-permissions'

# Added by Antigravity CLI installer
export PATH="$HOME/.local/bin:$PATH"

# Промпт Starship (конфиг — ~/.config/starship.toml)
eval "$(starship init zsh)"

# SLSsteam: Add wrapper to PATH
export PATH="$HOME/.local/share/SLSsteam/path:$PATH"
