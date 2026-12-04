#!/usr/bin/env bash
# Единый установщик dotfiles zev1ce для минимального Arch Linux.
# Запускать от обычного пользователя: ./setup.sh
set -Eeuo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles-installer"
STATE_FILE="$STATE_DIR/state.env"
WORKTREE_ROOT="${XDG_DATA_HOME:-$HOME/.local/share}/dotfiles-worktrees"
BACKUP_ROOT="${DOTFILES_BACKUP_ROOT:-$HOME/dotfiles-backup}"
WALLPAPERS_DIR="$HOME/wallpapers"
WALLPAPERS_MANIFEST="$REPO_DIR/installer/wallpapers.manifest"
WALLPAPERS_PIN="537f6a9251ad935090a6151a9433d4d606e6cad8"

DRY_RUN=0
SKIP_PACKAGES=0
MONITOR_ONLY=0
ASSUME_YES=0
VERBOSE=0
PROFILE=""
BRANCH=""
GPU_OVERRIDE=""
NVIDIA_DRIVER_OVERRIDE="${DOTFILES_NVIDIA_DRIVER:-}"

LOG_FILE="/dev/null"
BACKUP_SESSION=""
STEP=0
TOTAL_STEPS=1
DONE=0
SKIPPED=0
FAILED=0
PROCESSED=0
TOTAL_START=0
STEP_START=0
CURRENT_STEP=""
ENV_DIR=""
DEPLOYED_ENV_DIR=""
DEPLOYED_PACKAGES=""
MONITORS_DEFERRED=0
NETWORK_MANAGER_CONFLICT=0
AUR_HELPER=""
SUDO_KEEPALIVE_PID=""

UI_TTY=0
UI_COLS="${COLUMNS:-80}"
UI_UTF8=0
if [[ -t 1 && "${TERM:-dumb}" != "dumb" ]]; then
    UI_TTY=1
fi
[[ "$UI_COLS" =~ ^[0-9]+$ ]] || UI_COLS=80
case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
    *UTF-8*|*utf8*|*UTF8*) UI_UTF8=1 ;;
esac
if (( UI_UTF8 )); then
    UI_OK="✓"; UI_SKIP="↷"; UI_FAIL="✗"; UI_ARROW="→"; UI_SEP="·"
    UI_BAR_FILLED="█"; UI_BAR_EMPTY="░"; UI_RULE_CHAR="─"
else
    UI_OK="OK"; UI_SKIP="--"; UI_FAIL="!!"; UI_ARROW="->"; UI_SEP="|"
    UI_BAR_FILLED="#"; UI_BAR_EMPTY="-"; UI_RULE_CHAR="-"
fi
_rule_width=$((UI_COLS - 4))
(( _rule_width > 46 )) && _rule_width=46
(( _rule_width < 20 )) && _rule_width=20
UI_RULE=""
for ((_i = 0; _i < _rule_width; _i++)); do UI_RULE+="$UI_RULE_CHAR"; done

if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-dumb}" != "dumb" ]]; then
    C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'; C_DIM=$'\033[2m'
    C_RED=$'\033[31m'; C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'
    C_BLUE=$'\033[34m'; C_CYAN=$'\033[36m'
else
    C_RESET=""; C_BOLD=""; C_DIM=""; C_RED=""; C_GREEN=""; C_YELLOW=""
    C_BLUE=""; C_CYAN=""
fi

usage() {
    cat <<'EOF'
Единый установщик dotfiles zev1ce для Arch Linux.

Использование:
  ./setup.sh [опции]

Опции:
  --help                  эта справка
  --dry-run               показать план и команды, ничего не менять
  --skip-packages         не устанавливать пакеты и не обновлять систему
  --gpu amd|intel|nvidia|qemu[,..]
                          переопределить автоопределение GPU
  --profile minimal|full  профиль пакетов
  --branch main|niri|hyprland
                          конфигурация окружения
  --monitor-only          только настроить мониторы (из графической сессии)
  --yes                   не задавать вопросов, использовать значения по умолчанию
  --verbose, -v           показывать полный вывод команд

Конфигурации:
  main       — MangoWC, актуальная и рекомендуемая
  niri       — Niri, legacy-конфигурация репозитория
  hyprland   — Hyprland, legacy-конфигурация репозитория
EOF
}

log() {
    printf '%s\n' "$*"
    if [[ -n "${LOG_FILE:-}" && "$LOG_FILE" != "/dev/null" ]]; then
        local line="$*"
        if [[ "$line" == *$'\033'* ]]; then
            line="$(printf '%s' "$line" | sed $'s/\033\\[[0-9;]*[mK]//g')"
        fi
        printf '%s\n' "$line" >> "$LOG_FILE" || true
    fi
}
info() { log "${C_BLUE}$*${C_RESET}"; }
warn() { log "${C_YELLOW}предупреждение:${C_RESET} $*"; }
err() { log "${C_RED}ошибка:${C_RESET} $*" >&2; }
die() {
    err "$*"
    [[ -n "${CURRENT_STEP:-}" ]] && err "шаг: $CURRENT_STEP"
    [[ -n "${LOG_FILE:-}" && "$LOG_FILE" != "/dev/null" ]] && err "лог: $LOG_FILE"
    exit 1
}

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

_rule() { log "${C_DIM}  ${UI_RULE}${C_RESET}"; }
_section() {
    log ""
    log "${C_BOLD}${C_CYAN}$*${C_RESET}"
    _rule
}

_spinner() {
    local pid="$1" label="$2" frames='|/-\' i=0 start
    start=$(_now)
    while kill -0 "$pid" 2>/dev/null; do
        printf '\r\033[K  %s%s%s %s %s%s%s' \
            "$C_CYAN" "${frames:i%4:1}" "$C_RESET" "$label" \
            "$C_DIM" "$(_format_duration "$(( $(_now) - start ))")" "$C_RESET" >&2
        i=$((i + 1))
        sleep 0.2
    done
    printf '\r\033[K' >&2
}

step() {
    STEP=$((STEP + 1))
    CURRENT_STEP="$*"
    STEP_START=$(_now)
    local pct=0 filled empty filled_bar empty_bar bar_width=20
    (( TOTAL_STEPS > 0 )) && pct=$((PROCESSED * 100 / TOTAL_STEPS))
    (( pct > 100 )) && pct=100
    if (( UI_COLS >= 100 )); then
        bar_width=28
    elif (( UI_COLS < 70 )); then
        bar_width=12
    fi
    filled=$((pct * bar_width / 100)); empty=$((bar_width - filled))
    printf -v filled_bar '%*s' "$filled" ''
    printf -v empty_bar '%*s' "$empty" ''
    filled_bar=${filled_bar// /$UI_BAR_FILLED}
    empty_bar=${empty_bar// /$UI_BAR_EMPTY}
    log ""
    log "${C_BOLD}${C_CYAN}[$STEP/$TOTAL_STEPS]${C_RESET} ${C_BOLD}$*${C_RESET}"
    log "  ${C_CYAN}${filled_bar}${C_DIM}${empty_bar}${C_RESET} ${C_CYAN}${pct}%${C_RESET} ${C_DIM}${UI_SEP} $(_elapsed_since "$TOTAL_START")${C_RESET}"
}
step_done() {
    DONE=$((DONE + 1)); PROCESSED=$((PROCESSED + 1))
    log "  ${C_GREEN}${UI_OK}${C_RESET} $* ${C_DIM}($(_elapsed_since "$STEP_START"))${C_RESET}"
}
step_skip() {
    SKIPPED=$((SKIPPED + 1)); PROCESSED=$((PROCESSED + 1))
    log "  ${C_YELLOW}${UI_SKIP}${C_RESET} $* ${C_DIM}($(_elapsed_since "$STEP_START"))${C_RESET}"
}
step_fail() {
    FAILED=$((FAILED + 1)); PROCESSED=$((PROCESSED + 1))
    log "  ${C_RED}${UI_FAIL}${C_RESET} $* ${C_DIM}($(_elapsed_since "$STEP_START"))${C_RESET}"
}

run() {
    log "${C_DIM}${UI_ARROW} $*${C_RESET}"
    if (( DRY_RUN )); then
        log "${C_YELLOW}dry-run:${C_RESET} $*"
        return 0
    fi
    local rc=0
    set +e
    "$@" 2>&1 | tee -a "$LOG_FILE"
    rc=${PIPESTATUS[0]}
    set -e
    (( rc == 0 )) || err "команда завершилась с кодом $rc: $*"
    return "$rc"
}

run_in() {
    local dir="$1"; shift
    log "${C_DIM}${UI_ARROW} (cd $dir && $*)${C_RESET}"
    if (( DRY_RUN )); then
        log "${C_YELLOW}dry-run:${C_RESET} (cd $dir && $*)"
        return 0
    fi
    local rc=0
    set +e
    ( cd "$dir" && "$@" ) 2>&1 | tee -a "$LOG_FILE"
    rc=${PIPESTATUS[0]}
    set -e
    (( rc == 0 )) || err "команда завершилась с кодом $rc: (cd $dir && $*)"
    return "$rc"
}

run_root() {
    if (( DRY_RUN )); then
        log "${C_DIM}${UI_ARROW} sudo $*${C_RESET}"
        log "${C_YELLOW}dry-run:${C_RESET} sudo $*"
        return 0
    fi
    sudo -v || die "не удалось получить sudo"
    run sudo "$@"
}

sudo_keepalive() {
    (( DRY_RUN || MONITOR_ONLY || SKIP_PACKAGES )) && return 0
    command -v sudo >/dev/null 2>&1 || return 0
    ( while kill -0 "$$" 2>/dev/null; do sudo -n true 2>/dev/null || exit 0; sleep 50; done ) &
    SUDO_KEEPALIVE_PID=$!
    trap 'kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true' EXIT
}

run_quiet() {
    local label="$1"; shift
    if (( VERBOSE || DRY_RUN )); then
        info "$label"
        run "$@"
        return $?
    fi
    log "  ${C_DIM}${UI_ARROW}${C_RESET} $label"
    { printf '\n[%s] ' "$label"; printf '%q ' "$@"; printf '\n'; } >> "$LOG_FILE"
    local tmp rc pid
    tmp="$(mktemp)"
    set +e
    "$@" >"$tmp" 2>&1 &
    pid=$!
    if (( UI_TTY )); then
        _spinner "$pid" "$label"
    fi
    wait "$pid"
    rc=$?
    set -e
    cat "$tmp" >> "$LOG_FILE" 2>/dev/null || true
    if (( rc != 0 )); then
        err "$label: код $rc"
        if [[ -s "$tmp" ]]; then
            err "последние строки вывода:"
            tail -n 20 "$tmp" | sed 's/^/  /' >&2
        fi
        err "полный лог: $LOG_FILE"
        rm -f "$tmp"
        return "$rc"
    fi
    rm -f "$tmp"
    return 0
}

run_root_quiet() {
    local label="$1"; shift
    if (( DRY_RUN )); then
        info "$label"
        run_root "$@"
        return 0
    fi
    sudo -v || die "не удалось получить sudo"
    run_quiet "$label" sudo "$@"
}

run_in_quiet() {
    local dir="$1" label="$2"; shift 2
    run_quiet "$label" env -C "$dir" "$@"
}

parse_args() {
    while (($#)); do
        case "$1" in
            --help|-h) usage; exit 0 ;;
            --dry-run) DRY_RUN=1; shift ;;
            --skip-packages) SKIP_PACKAGES=1; shift ;;
            --monitor-only) MONITOR_ONLY=1; SKIP_PACKAGES=1; shift ;;
            --yes) ASSUME_YES=1; shift ;;
            --verbose|-v) VERBOSE=1; shift ;;
            --gpu) [[ -n "${2:-}" ]] || die "для --gpu нужно значение"; GPU_OVERRIDE="$2"; shift 2 ;;
            --profile) [[ -n "${2:-}" ]] || die "для --profile нужно значение"; PROFILE="$2"; shift 2 ;;
            --branch) [[ -n "${2:-}" ]] || die "для --branch нужно значение"; BRANCH="$2"; shift 2 ;;
            *) die "неизвестная опция: $1 (см. --help)" ;;
        esac
    done

    if [[ -n "$PROFILE" && "$PROFILE" != "minimal" && "$PROFILE" != "full" ]]; then
        die "--profile: ожидается minimal или full"
    fi
    if [[ -n "$BRANCH" ]]; then
        case "$BRANCH" in
            main|mango|mangowc) BRANCH="main" ;;
            niri) BRANCH="niri" ;;
            hyprland) BRANCH="hyprland" ;;
            *) die "--branch: поддерживаются main, niri, hyprland" ;;
        esac
    fi
    if [[ -n "$GPU_OVERRIDE" ]]; then
        local g
        IFS=',' read -r -a _gpus <<< "$GPU_OVERRIDE"
        for g in "${_gpus[@]}"; do
            case "$g" in amd|intel|nvidia|qemu) ;; *) die "--gpu: поддерживаются amd, intel, nvidia, qemu" ;; esac
        done
    fi
}

init_logging() {
    BACKUP_SESSION="$BACKUP_ROOT/setup-$(date +%F_%H%M%S)"
    if (( DRY_RUN )); then
        LOG_FILE="/dev/null"
        return
    fi
    mkdir -p "$STATE_DIR/logs"
    LOG_FILE="$STATE_DIR/logs/setup-$(date +%F_%H%M%S).log"
    printf 'setup.sh: %s\n' "$(date '+%F %T %Z')" > "$LOG_FILE"
}

preflight() {
    (( EUID == 0 )) && die "не запускайте setup.sh от root: используйте обычного пользователя"
    [[ "$(uname -m)" == "x86_64" ]] || die "поддерживается только x86_64"
    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        . /etc/os-release
    fi
    [[ "${ID:-}" == "arch" ]] || die "нужен Arch Linux (ID=arch)"
    command -v pacman >/dev/null 2>&1 || die "pacman не найден"
    command -v git >/dev/null 2>&1 || die "git не найден"
    command -v sudo >/dev/null 2>&1 || die "sudo не найден"
    git -C "$REPO_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "setup.sh должен лежать в git-репозитории dotfiles"

    local current_branch
    current_branch="$(git -C "$REPO_DIR" symbolic-ref --short HEAD 2>/dev/null || true)"
    [[ "$current_branch" == "main" ]] || die "запустите setup.sh из ветки main (сейчас: ${current_branch:-detached HEAD})"
    [[ ! -L "$HOME/.config" ]] || die "$HOME/.config является симлинком; Stow не сможет безопасно развернуть конфиги"

    if (( ! DRY_RUN && ! MONITOR_ONLY && ! SKIP_PACKAGES )); then
        sudo -v || die "не удалось получить sudo"
        sudo_keepalive
    fi
}

load_state() {
    if [[ -f "$STATE_FILE" ]]; then
        # shellcheck disable=SC1090
        . "$STATE_FILE"
    fi
    DEPLOYED_ENV_DIR="${STATE_DEPLOYED_ENV_DIR:-}"
    DEPLOYED_PACKAGES="${STATE_DEPLOYED_PACKAGES:-}"
}

save_state() {
    (( DRY_RUN )) && return 0
    mkdir -p "$STATE_DIR"
    local gpu_csv
    gpu_csv="$(IFS=,; echo "${GPU_PROFILES[*]}")"
    cat > "$STATE_FILE" <<EOF
STATE_BRANCH='$BRANCH'
STATE_ENV_DIR='$ENV_DIR'
STATE_PROFILE='$PROFILE'
STATE_GPU='$gpu_csv'
STATE_PRIMARY='$GPU_PRIMARY'
STATE_DEPLOYED_ENV_DIR='$DEPLOYED_ENV_DIR'
STATE_DEPLOYED_PACKAGES='$DEPLOYED_PACKAGES'
STATE_MONITORS_DEFERRED='$MONITORS_DEFERRED'
EOF
}

branch_status() {
    case "$1" in
        main) echo "Current / Recommended" ;;
        niri|hyprland) echo "Legacy / Not actively maintained" ;;
        *) echo "unknown" ;;
    esac
}

choose_branch() {
    [[ -n "$BRANCH" ]] && return 0
    if [[ -n "${STATE_BRANCH:-}" && "$ASSUME_YES" -eq 1 ]]; then BRANCH="$STATE_BRANCH"; return 0; fi
    if (( ASSUME_YES )); then BRANCH="main"; return 0; fi

    cat <<'EOF'
Выберите конфигурацию окружения:
  1) MangoWC   — Current / Recommended
  2) Niri      — Legacy / Not actively maintained
  3) Hyprland  — Legacy / Not actively maintained
EOF
    local default_choice="1" answer
    [[ "${STATE_BRANCH:-}" == "niri" ]] && default_choice="2"
    [[ "${STATE_BRANCH:-}" == "hyprland" ]] && default_choice="3"
    read -r -p "Выбор [$default_choice]: " answer || true
    answer="${answer:-$default_choice}"
    case "$answer" in
        1|main|mango|mangowc) BRANCH="main" ;;
        2|niri) BRANCH="niri" ;;
        3|hyprland) BRANCH="hyprland" ;;
        *) die "неизвестная конфигурация: $answer" ;;
    esac
}

choose_profile() {
    [[ -n "$PROFILE" ]] && return 0
    if [[ -n "${STATE_PROFILE:-}" && "$ASSUME_YES" -eq 1 ]]; then PROFILE="$STATE_PROFILE"; return 0; fi
    if (( ASSUME_YES )); then PROFILE="minimal"; return 0; fi

    cat <<'EOF'
Выберите профиль пакетов:
  1) Minimal — обязательные зависимости, композитор, Wayland, звук, Firefox
  2) Full    — Minimal + Steam, Telegram, Vesktop, TeamSpeak, nvtop и другое
EOF
    local default_choice="1" answer
    [[ "${STATE_PROFILE:-}" == "full" ]] && default_choice="2"
    read -r -p "Профиль [$default_choice]: " answer || true
    answer="${answer:-$default_choice}"
    case "$answer" in
        1|minimal) PROFILE="minimal" ;;
        2|full) PROFILE="full" ;;
        *) die "неизвестный профиль: $answer" ;;
    esac
}

is_virtualized() {
    if [[ -n "${DOTFILES_TEST_VIRT:-}" ]]; then [[ "$DOTFILES_TEST_VIRT" == "1" ]]; return; fi
    systemd-detect-virt -q 2>/dev/null && return 0
    grep -qi 'hypervisor' /proc/cpuinfo 2>/dev/null && return 0
    [[ -r /sys/class/dmi/id/product_name ]] && grep -qiE 'qemu|kvm|virtualbox|vmware|hyper-v|bochs' /sys/class/dmi/id/product_name 2>/dev/null && return 0
    return 1
}

pci_lines() {
    if [[ -n "${DOTFILES_TEST_PCI:-}" ]]; then cat "$DOTFILES_TEST_PCI"; return 0; fi
    local dev class vendor device driver boot name bdf
    for dev in /sys/bus/pci/devices/*; do
        [[ -r "$dev/class" ]] || continue
        class="$(<"$dev/class")"
        case "$class" in 0x0300*|0x0302*|0x0380*) ;; *) continue ;; esac
        vendor="$(<"$dev/vendor")"; device="$(<"$dev/device")"
        driver=""
        [[ -L "$dev/driver" ]] && driver="$(basename "$(readlink "$dev/driver")")"
        boot=0; [[ -r "$dev/boot_vga" ]] && boot="$(<"$dev/boot_vga")"
        bdf="${dev##*/}"; name=""
        command -v lspci >/dev/null 2>&1 && name="$(lspci -nnk -s "$bdf" 2>/dev/null | head -n 1)"
        printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$vendor" "$device" "$class" "$driver" "$boot" "$name"
    done
}

declare -A GPU_SET=()
declare -a GPU_PROFILES=()
GPU_PRIMARY=""
GPU_VIRTIO=0
GPU_QXL=0
GPU_NVIDIA_NAME=""
INTEL_OLD=0

detect_gpu() {
    local virt=0 first_physical="" boot_physical="" vendor device class driver boot name profile intel_name=""
    GPU_SET=(); GPU_PROFILES=(); GPU_VIRTIO=0; GPU_QXL=0; GPU_NVIDIA_NAME=""; INTEL_OLD=0
    NVIDIA_DRIVER_PKG=""; NVIDIA_DRIVER_AUR=0; NVIDIA_LEGACY_SERIES=""
    is_virtualized && virt=1

    while IFS=$'\t' read -r vendor device class driver boot name; do
        [[ -n "$vendor" ]] || continue
        profile=""
        case "$vendor" in
            0x1002) profile="amd" ;;
            0x8086) profile="intel" ;;
            0x10de) profile="nvidia" ;;
            0x1af4|0x1b36|0x1234|0x15ad|0x80ee|0x1013) profile="qemu" ;;
            *) case "$driver" in virtio_gpu|virtio-gpu|qxl|vmwgfx|bochs-drm|cirrus) profile="qemu" ;; esac ;;
        esac
        if [[ "$profile" == "qemu" ]]; then
            case "$driver:$name" in *virtio*|*Virtio*) GPU_VIRTIO=1 ;; esac
            case "$driver:$name" in *qxl*|*QXL*) GPU_QXL=1 ;; esac
        fi
        if [[ -n "$profile" ]]; then
            GPU_SET["$profile"]=1
            [[ "$profile" == "nvidia" && -z "$GPU_NVIDIA_NAME" ]] && GPU_NVIDIA_NAME="$name"
            if [[ "$profile" == "intel" && -z "$intel_name" ]]; then intel_name="$name"; fi
            if [[ "$profile" != "qemu" ]]; then
                [[ -z "$first_physical" ]] && first_physical="$profile"
                [[ "$boot" == "1" && -z "$boot_physical" ]] && boot_physical="$profile"
            fi
        fi
    done < <(pci_lines)

    if ((${#GPU_SET[@]} == 0)); then
        if (( virt )); then GPU_SET["qemu"]=1; else die "не найден ни один GPU (VGA/3D/display)"; fi
    fi

    if [[ -n "$GPU_OVERRIDE" ]]; then
        GPU_SET=()
        local g
        IFS=',' read -r -a _gpus <<< "$GPU_OVERRIDE"
        for g in "${_gpus[@]}"; do GPU_SET["$g"]=1; done
    fi

    mapfile -t GPU_PROFILES < <(printf '%s\n' "${!GPU_SET[@]}" | sort)
    if [[ -n "$GPU_OVERRIDE" ]]; then
        GPU_PRIMARY="${_gpus[0]}"
    elif [[ -n "$boot_physical" ]]; then
        GPU_PRIMARY="$boot_physical"
    elif [[ -n "$first_physical" ]]; then
        GPU_PRIMARY="$first_physical"
    else
        GPU_PRIMARY="qemu"
    fi

    [[ -n "$intel_name" ]] && grep -qiE 'GMA|HD Graphics (2|3|4)[0-9]{3}' <<< "$intel_name" && INTEL_OLD=1
    if [[ "$GPU_PRIMARY" == "qemu" ]]; then
        case "$(pci_lines | awk -F'\t' '$3 ~ /^0x0300/ {print $4; exit}')" in
            virtio_gpu|virtio-gpu) GPU_VIRTIO=1 ;;
            qxl) GPU_QXL=1 ;;
        esac
    fi
}

detect_nvidia_series() {
    local name
    name="$(tr '[:upper:]' '[:lower:]' <<< "$GPU_NVIDIA_NAME")"
    [[ -n "$name" ]] || { echo unknown; return; }
    case "$name" in
        *"rtx"*|*"gtx 16"*|*"gtx 20"*|*"gtx 30"*|*"gtx 40"*|*"gtx 50"*|*"a100"*|*"h100"*|*"l40"*|*"t4"*) echo turing ;;
        *"gtx 10"*|*"quadro p"*|*"tesla p"*) echo pascal ;;
        *"gtx 9"*|*"gtx 750"*|*"quadro k"*|*"tesla k"*) echo maxwell ;;
        *"gtx 6"*|*"gtx 7"*|*"geforce 6"*|*"geforce 7"*) echo kepler ;;
        *"geforce 4"*|*"geforce 5"*|*"geforce 8"*|*"geforce 9"*|*"geforce 2"*|*"geforce 3"*) echo legacy ;;
        *) echo unknown ;;
    esac
}

NVIDIA_DRIVER_PKG=""
NVIDIA_DRIVER_AUR=0
NVIDIA_LEGACY_SERIES=""

resolve_nvidia_driver() {
    [[ " ${GPU_PROFILES[*]} " == *" nvidia "* ]] || return 0
    local series choice answer
    series="$(detect_nvidia_series)"
    if [[ -n "$NVIDIA_DRIVER_OVERRIDE" ]]; then
        choice="$NVIDIA_DRIVER_OVERRIDE"
    elif [[ "$series" != "unknown" ]]; then
        case "$series" in
            turing) choice="open" ;;
            pascal|maxwell) choice="580" ;;
            kepler) choice="470" ;;
            legacy) choice="390" ;;
        esac
    elif (( ASSUME_YES )); then
        die "не удалось определить поколение NVIDIA; укажите DOTFILES_NVIDIA_DRIVER=open|580|470|390"
    else
        cat <<'EOF'
Не удалось однозначно определить поколение NVIDIA. Выберите драйвер:
  1) nvidia-open-dkms  — Turing (RTX 20xx/GTX 16xx) и новее
  2) nvidia-580xx-dkms — Maxwell / Pascal / Volta (AUR)
  3) nvidia-470xx-dkms — Kepler (AUR)
  4) nvidia-390xx-dkms — Fermi и старее (AUR)
EOF
        read -r -p "Драйвер [1]: " answer || true
        case "${answer:-1}" in
            1|open) choice="open" ;; 2|580) choice="580" ;; 3|470) choice="470" ;; 4|390) choice="390" ;;
            *) die "неизвестный вариант драйвера NVIDIA" ;;
        esac
    fi
    case "$choice" in
        open) NVIDIA_DRIVER_PKG="nvidia-open-dkms"; NVIDIA_DRIVER_AUR=0; NVIDIA_LEGACY_SERIES="" ;;
        580) NVIDIA_DRIVER_PKG="nvidia-580xx-dkms"; NVIDIA_DRIVER_AUR=1; NVIDIA_LEGACY_SERIES="580" ;;
        470) NVIDIA_DRIVER_PKG="nvidia-470xx-dkms"; NVIDIA_DRIVER_AUR=1; NVIDIA_LEGACY_SERIES="470" ;;
        390) NVIDIA_DRIVER_PKG="nvidia-390xx-dkms"; NVIDIA_DRIVER_AUR=1; NVIDIA_LEGACY_SERIES="390" ;;
        *) die "неизвестный драйвер NVIDIA: $choice" ;;
    esac
}

cpu_packages() {
    local vendor
    vendor="$(awk -F': ' '/vendor_id/{print $2; exit}' /proc/cpuinfo 2>/dev/null || true)"
    case "$vendor" in
        AuthenticAMD) echo amd-ucode; echo linux-firmware-amd ;;
        GenuineIntel) echo intel-ucode; echo linux-firmware-intel ;;
    esac
}

common_packages() {
    cat <<'EOF'
base-devel
git
stow
sudo
linux-zen
linux-zen-headers
linux-firmware-other
linux-firmware-realtek
linux-firmware-atheros
linux-firmware-broadcom
linux-firmware-mediatek
pciutils
usbutils
wayland
wayland-utils
wlr-randr
xdg-desktop-portal
xdg-desktop-portal-gtk
qt6-wayland
qt6ct
gtk3
gtk4
glib2
gsettings-desktop-schemas
python-gobject
gnome-keyring
libsecret
polkit-gnome
dbus
networkmanager
bluez
bluez-utils
pipewire
pipewire-pulse
pipewire-alsa
wireplumber
pavucontrol
playerctl
swh-plugins
mako
libnotify
fuzzel
kitty
nautilus
gvfs
gvfs-mtp
gvfs-gphoto2
firefox
grim
slurp
wl-clipboard
cliphist
wf-recorder
ffmpeg
wlopm
awww
matugen
starship
fastfetch
zsh
jq
ripgrep
fd
eza
bat
less
btop
wget
curl
zram-generator
gdm
noto-fonts
noto-fonts-cjk
noto-fonts-emoji
adwaita-fonts
ttf-jetbrains-mono-nerd
ttf-nerd-fonts-symbols
ttf-nerd-fonts-symbols-mono
EOF
}

full_packages() {
    cat <<'EOF'
android-tools
android-udev
aria2
gamemode
steam
teamspeak3
telegram-desktop
nvtop
vlc
uv
tealdeer
ttyper
yt-dlp
EOF
}

branch_packages() {
    case "$BRANCH" in
        main) echo mangowm; echo xdg-desktop-portal-wlr; echo hypridle; echo hyprlock ;;
        niri) echo niri; echo xwayland-satellite; echo xdg-desktop-portal-gnome; echo hyprlock ;;
        hyprland) echo hyprland; echo xdg-desktop-portal-hyprland; echo hypridle; echo hyprlock ;;
    esac
}

gpu_official_packages() {
    local p
    for p in "${GPU_PROFILES[@]}"; do
        case "$p" in
            amd) echo mesa; echo vulkan-radeon; echo linux-firmware-amdgpu ;;
            intel)
                echo mesa; echo vulkan-intel; echo linux-firmware-intel
                if (( INTEL_OLD )); then echo libva-intel-driver; else echo intel-media-driver; fi ;;
            nvidia)
                if (( NVIDIA_DRIVER_AUR == 0 )); then
                    echo "$NVIDIA_DRIVER_PKG"
                    echo nvidia-utils; echo nvidia-settings; echo libva-nvidia-driver
                fi
                echo mesa ;;
            qemu)
                echo mesa; echo qemu-guest-agent; echo spice-vdagent; echo virglrenderer
                (( GPU_VIRTIO )) && echo vulkan-virtio
                (( GPU_QXL )) && echo xf86-video-qxl ;;
        esac
    done
}

multilib_packages() {
    local p
    for p in "${GPU_PROFILES[@]}"; do
        case "$p" in
            amd) echo lib32-mesa; echo lib32-vulkan-radeon ;;
            intel)
                echo lib32-mesa; echo lib32-vulkan-intel
                (( INTEL_OLD )) && echo lib32-libva-intel-driver ;;
            nvidia)
                if (( NVIDIA_DRIVER_AUR == 0 )); then echo lib32-nvidia-utils; fi ;;
            qemu)
                echo lib32-mesa
                (( GPU_VIRTIO )) && echo lib32-vulkan-virtio ;;
        esac
    done
    if [[ "$PROFILE" == "full" ]]; then echo lib32-gamemode; fi
    return 0
}

aur_packages() {
    echo bibata-cursor-theme
    if [[ "$PROFILE" == "full" ]]; then
        echo vesktop-bin; echo opencode-bin; echo happ-desktop-bin
    fi
    if [[ " ${GPU_PROFILES[*]} " == *" nvidia "* ]] && (( NVIDIA_DRIVER_AUR )); then
        echo "$NVIDIA_DRIVER_PKG"
        echo "nvidia-${NVIDIA_LEGACY_SERIES}xx-utils"
        echo "nvidia-${NVIDIA_LEGACY_SERIES}xx-settings"
        echo "lib32-nvidia-${NVIDIA_LEGACY_SERIES}xx-utils"
    fi
    return 0
}

build_official_list() {
    {
        common_packages
        cpu_packages
        branch_packages
        gpu_official_packages
        if [[ "$PROFILE" == "full" ]]; then full_packages; fi
    } | sort -u
}
build_multilib_list() { multilib_packages | sort -u; }
build_aur_list() { aur_packages | sort -u; }

multilib_enabled() {
    awk '
        /^\[multilib\]/ { in_ml=1; next }
        in_ml && /^Include[[:space:]]*=/ { found=1; exit }
        in_ml && /^\[/ { exit }
        END { exit(found ? 0 : 1) }
    ' /etc/pacman.conf 2>/dev/null
}

enable_multilib() {
    if multilib_enabled; then info "multilib уже включён"; return 0; fi
    if (( DRY_RUN )); then info "dry-run: включил бы [multilib] в /etc/pacman.conf"; return 0; fi

    local conf="/etc/pacman.conf" tmp
    tmp="$(mktemp)"
    awk '
        BEGIN { active=0; done=0 }
        /^\[multilib\]/ { print; active=1; next }
        active && /^Include[[:space:]]*=/ { print; active=0; done=1; next }
        active && /^\[/ { print "Include = /etc/pacman.d/mirrorlist"; print; active=0; done=1; next }
        active && /^#Include[[:space:]]*=/ { sub(/^#/, ""); print; active=0; done=1; next }
        /^#\[multilib\]/ && !done { print "[multilib]"; active=1; next }
        { print }
        END { if (active) print "Include = /etc/pacman.d/mirrorlist" }
    ' "$conf" > "$tmp"

    sudo cp -a "$conf" "$conf.bak.$(date +%Y%m%d-%H%M%S)"
    sudo tee "$conf" < "$tmp" >/dev/null
    rm -f "$tmp"
    multilib_enabled || die "не удалось включить [multilib] в /etc/pacman.conf"
    info "multilib включён"
}

validate_official_packages() {
    local -a pkgs=("$@") missing=()
    local p
    for p in "${pkgs[@]}"; do
        if ! pacman -Si "$p" >/dev/null 2>&1 && ! pacman -Sg "$p" >/dev/null 2>&1; then
            missing+=("$p")
        fi
    done
    if ((${#missing[@]} > 0)); then
        local hint=""
        (( DRY_RUN )) && hint=" (проверка по локальной базе pacman; при устаревшей базе возможны ложные срабатывания)"
        die "не найдены официальные пакеты: ${missing[*]}${hint}"
    fi
}

systemd_boot_has_linux_zen() {
    local entry
    for entry in /boot/loader/entries/*.conf; do
        [[ -f "$entry" ]] || continue
        grep -q 'linux-zen' "$entry" && return 0
    done
    return 1
}

refresh_bootloader() {
    if command -v grub-mkconfig >/dev/null 2>&1 && [[ -f /boot/grub/grub.cfg ]]; then
        run_root_quiet "Обновление GRUB" grub-mkconfig -o /boot/grub/grub.cfg \
            || warn "grub-mkconfig завершился с ошибкой"
    fi
    if command -v bootctl >/dev/null 2>&1 && [[ -d /boot/loader ]]; then
        run_root_quiet "Обновление systemd-boot" bootctl update \
            || warn "bootctl update завершился с ошибкой"
        systemd_boot_has_linux_zen \
            || warn "systemd-boot: записи для linux-zen нет; создайте её вручную в /boot/loader/entries"
    fi
}

install_official() {
    local -a pkgs
    mapfile -t pkgs < <(build_official_list)
    ((${#pkgs[@]})) || return 0
    if (( DRY_RUN )); then
        if (( ! SKIP_PACKAGES )); then
            info "Проверяю имена ${#pkgs[@]} официальных пакетов"
            validate_official_packages "${pkgs[@]}"
        fi
        info "dry-run: официальные пакеты (${#pkgs[@]}):"
        printf '  %s\n' "${pkgs[@]}"
        return 0
    fi
    if (( SKIP_PACKAGES )); then step_skip "установка официальных пакетов пропущена (--skip-packages)"; return 0; fi
    info "Проверяю имена ${#pkgs[@]} официальных пакетов"
    validate_official_packages "${pkgs[@]}"
    run_root_quiet "Установка официальных пакетов (${#pkgs[@]})" \
        pacman -S --needed --noconfirm "${pkgs[@]}" || die "не удалось установить официальные пакеты"
}

install_multilib() {
    local -a pkgs
    mapfile -t pkgs < <(build_multilib_list)
    ((${#pkgs[@]})) || return 0
    if (( DRY_RUN )); then
        if (( ! SKIP_PACKAGES )); then
            if multilib_enabled; then
                info "Проверяю имена ${#pkgs[@]} 32-битных пакетов"
                validate_official_packages "${pkgs[@]}"
            else
                warn "multilib не включён: проверка 32-битных пакетов пропущена"
            fi
        fi
        info "dry-run: 32-битные пакеты (${#pkgs[@]}):"
        printf '  %s\n' "${pkgs[@]}"
        return 0
    fi
    (( SKIP_PACKAGES )) && return 0
    info "Проверяю имена ${#pkgs[@]} 32-битных пакетов"
    validate_official_packages "${pkgs[@]}"
    run_root_quiet "Установка 32-битных пакетов (${#pkgs[@]})" \
        pacman -S --needed --noconfirm "${pkgs[@]}" || die "не удалось установить 32-битные библиотеки"
}

ensure_aur_helper() {
    if command -v yay >/dev/null 2>&1; then AUR_HELPER="yay"; return 0; fi
    if command -v paru >/dev/null 2>&1; then AUR_HELPER="paru"; return 0; fi
    if (( DRY_RUN )); then AUR_HELPER="yay"; info "dry-run: установил бы yay из AUR"; return 0; fi

    local tmp
    tmp="$(mktemp -d)"
    run_quiet "Загрузка yay" git clone --depth=1 https://aur.archlinux.org/yay.git "$tmp/yay" \
        || { rm -rf "$tmp"; die "не удалось клонировать yay"; }
    run_in_quiet "$tmp/yay" "Сборка yay" makepkg -si --noconfirm \
        || { rm -rf "$tmp"; die "не удалось собрать yay (makepkg нельзя запускать от root)"; }
    rm -rf "$tmp"
    command -v yay >/dev/null 2>&1 || die "yay не появился в PATH после установки"
    AUR_HELPER="yay"
}

check_aur_names() {
    local -a pkgs=("$@") missing=()
    local p out
    for p in "${pkgs[@]}"; do
        out="$(curl -g -fsS --max-time 15 "https://aur.archlinux.org/rpc/v5/info?arg[]=$p" 2>/dev/null)" || return 2
        printf '%s' "$out" | jq -e '.resultcount > 0' >/dev/null 2>&1 || missing+=("$p")
    done
    ((${#missing[@]} == 0)) || die "не найдены AUR-пакеты: ${missing[*]}"
}

install_aur() {
    local -a pkgs
    mapfile -t pkgs < <(build_aur_list)
    ((${#pkgs[@]})) || return 0
    if (( DRY_RUN )); then
        if (( ! SKIP_PACKAGES )); then
            local rc=0
            info "Проверяю имена ${#pkgs[@]} AUR-пакетов"
            check_aur_names "${pkgs[@]}" || rc=$?
            (( rc == 2 )) && warn "AUR RPC недоступен, проверка имён пропущена"
        fi
        info "dry-run: AUR-пакеты (${#pkgs[@]}):"
        printf '  %s\n' "${pkgs[@]}"
        return 0
    fi
    if (( SKIP_PACKAGES )); then step_skip "установка AUR-пакетов пропущена (--skip-packages)"; return 0; fi

    local rc=0
    info "Проверяю имена ${#pkgs[@]} AUR-пакетов"
    check_aur_names "${pkgs[@]}" || rc=$?
    (( rc == 2 )) && warn "AUR RPC недоступен, проверка имён пропущена"
    ensure_aur_helper
    run_quiet "Установка AUR-пакетов (${#pkgs[@]})" \
        "$AUR_HELPER" -S --needed --noconfirm "${pkgs[@]}" || die "не удалось установить AUR-пакеты"
    if [[ " ${GPU_PROFILES[*]} " == *" nvidia "* ]] && \
       [[ " ${GPU_PROFILES[*]} " == *" amd "* || " ${GPU_PROFILES[*]} " == *" intel "* ]]; then
        run_root_quiet "Установка nvidia-prime" pacman -S --needed --noconfirm nvidia-prime \
            || warn "не удалось установить nvidia-prime"
    fi
}

ensure_worktree() {
    if [[ "$BRANCH" == "main" ]]; then ENV_DIR="$REPO_DIR"; return 0; fi
    ENV_DIR="$WORKTREE_ROOT/$BRANCH"
    local listed existing
    listed="$(git -C "$REPO_DIR" worktree list --porcelain 2>/dev/null || true)"
    if printf '%s\n' "$listed" | awk -v p="worktree $ENV_DIR" '$0==p {f=1} END{exit(f?0:1)}'; then return 0; fi
    [[ -e "$ENV_DIR/.git" ]] && return 0

    existing="$(printf '%s\n' "$listed" | awk -v b="branch refs/heads/$BRANCH" '
        $1=="worktree" { p=$2 }
        $0==b { print p; exit }
    ')"
    if [[ -n "$existing" && -d "$existing" ]]; then ENV_DIR="$existing"; return 0; fi

    if (( DRY_RUN )); then info "dry-run: git worktree add $ENV_DIR $BRANCH"; return 0; fi
    mkdir -p "$WORKTREE_ROOT"
    if git -C "$REPO_DIR" rev-parse --verify "refs/heads/$BRANCH" >/dev/null 2>&1; then
        run git -C "$REPO_DIR" worktree add "$ENV_DIR" "$BRANCH"
    elif git -C "$REPO_DIR" rev-parse --verify "refs/remotes/origin/$BRANCH" >/dev/null 2>&1; then
        run git -C "$REPO_DIR" worktree add -b "$BRANCH" "$ENV_DIR" "origin/$BRANCH"
    else
        die "ветка $BRANCH не найдена; выполните git fetch origin"
    fi
    [[ -d "$ENV_DIR" ]] || die "worktree не создан: $ENV_DIR"
}

cleanup_env() {
    local old_dir="$1" old_pkgs="$2"
    [[ -n "$old_dir" ]] || return 0
    if [[ -x "$old_dir/install.sh" && -n "$old_pkgs" && "$old_pkgs" != "(niri tree)" ]]; then
        # shellcheck disable=SC2086
        run "$old_dir/install.sh" --unstow --dir "$old_dir" --target "$HOME" $old_pkgs || true
    fi
    (( DRY_RUN )) && return 0
    while IFS= read -r -d '' link; do
        info "удаляю старую ссылку: $link"
        rm -f "$link"
    done < <(find "$HOME" -xdev -maxdepth 8 -type l -lname "$old_dir/*" -print0 2>/dev/null)
}

branch_stow_packages() {
    case "$BRANCH" in
        main) echo "bin mango hypr kitty fuzzel mako matugen starship zsh systemd ai pkglists pipewire" ;;
        hyprland) echo "hypr bin kitty fuzzel mako matugen starship zsh ai pipewire pkglists" ;;
    esac
}

safe_link() {
    local src="$1" dst="$2" rel
    rel="${dst#"$HOME"/}"
    if [[ -L "$dst" ]] && [[ "$(readlink -f "$dst" 2>/dev/null || true)" == "$(readlink -f "$src" 2>/dev/null || true)" ]]; then
        return 0
    fi
    if [[ -e "$dst" || -L "$dst" ]]; then
        if (( DRY_RUN )); then
            log "${C_YELLOW}dry-run:${C_RESET} резервная копия $dst -> $BACKUP_SESSION/$rel"
        else
            mkdir -p "$BACKUP_SESSION/$(dirname "$rel")"
            mv "$dst" "$BACKUP_SESSION/$rel"
        fi
    fi
    if (( DRY_RUN )); then
        log "${C_YELLOW}dry-run:${C_RESET} ln -s $src $dst"
    else
        mkdir -p "$(dirname "$dst")"
        ln -s "$src" "$dst"
    fi
}

deploy_niri() {
    local src rel
    while IFS= read -r -d '' src; do
        rel="${src#"$ENV_DIR"/}"
        case "$rel" in README.md|LICENSE|.aiderCode.md) continue ;; esac
        safe_link "$src" "$HOME/$rel"
    done < <(find "$ENV_DIR/.config" "$ENV_DIR/.local" -type f -print0 2>/dev/null)
    for rel in .zshrc .p10k.zsh; do
        [[ -f "$ENV_DIR/$rel" ]] && safe_link "$ENV_DIR/$rel" "$HOME/$rel"
    done
}

deploy_branch() {
    if [[ -n "$DEPLOYED_ENV_DIR" && "$DEPLOYED_ENV_DIR" != "$ENV_DIR" ]]; then
        cleanup_env "$DEPLOYED_ENV_DIR" "$DEPLOYED_PACKAGES"
    fi
    if [[ "$BRANCH" == "niri" ]]; then
        if (( DRY_RUN )) && [[ ! -d "$ENV_DIR/.config" ]]; then
            info "dry-run: worktree niri ещё не создан, развёртывание пропущено"; return 0
        fi
        deploy_niri
        DEPLOYED_ENV_DIR="$ENV_DIR"; DEPLOYED_PACKAGES="(niri tree)"
        return 0
    fi
    local -a pkgs
    read -r -a pkgs <<< "$(branch_stow_packages)"
    if (( DRY_RUN )) && [[ ! -x "$ENV_DIR/install.sh" ]]; then
        info "dry-run: worktree $BRANCH ещё не создан, развёртывание пропущено"
        info "dry-run: пакеты: ${pkgs[*]}"
        return 0
    fi
    export DOTFILES_DRY_RUN="$DRY_RUN"
    run "$ENV_DIR/install.sh" --dir "$ENV_DIR" --target "$HOME" --backup-root "$BACKUP_ROOT" "${pkgs[@]}" \
        || die "не удалось развернуть конфиги через Stow"
    if [[ "$BRANCH" == "hyprland" ]]; then
        local svc="$ENV_DIR/.config/systemd/user/audio-combine.service"
        [[ -f "$svc" ]] && safe_link "$svc" "$HOME/.config/systemd/user/audio-combine.service"
    fi
    DEPLOYED_ENV_DIR="$ENV_DIR"; DEPLOYED_PACKAGES="${pkgs[*]}"
}

require_line() {
    local file="$1" line="$2"
    [[ -f "$file" ]] || die "не найден $file"
    grep -Fxq "$line" "$file" \
        || die "в $file нет строки '$line'; обновите репозиторий"
}

write_managed_file() {
    local path="$1" content="$2"
    if (( DRY_RUN )); then
        info "dry-run: записал бы $path:"
        printf '%s\n' "$content" | sed 's/^/  /'
        return 0
    fi
    mkdir -p "$(dirname "$path")"
    if [[ -e "$path" && ! -L "$path" ]]; then
        local rel="${path#"$HOME"/}"
        mkdir -p "$BACKUP_SESSION/$(dirname "$rel")"
        cp -a "$path" "$BACKUP_SESSION/$rel"
    fi
    local tmp
    tmp="$(mktemp)"
    printf '%s\n' "$content" > "$tmp"
    mv "$tmp" "$path"
}

gpu_env_pairs() {
    case "$GPU_PRIMARY" in
        amd)
            printf '%s\t%s\n' LIBVA_DRIVER_NAME radeonsi
            printf '%s\t%s\n' RADV_PERFTEST "gpl,nggc,sam"
            printf '%s\t%s\n' MESA_VK_WSI_PRESENT_MODE mailbox
            printf '%s\t%s\n' mesa_glthread true ;;
        intel)
            if (( INTEL_OLD )); then printf '%s\t%s\n' LIBVA_DRIVER_NAME i965; else printf '%s\t%s\n' LIBVA_DRIVER_NAME iHD; fi
            printf '%s\t%s\n' MESA_VK_WSI_PRESENT_MODE mailbox
            printf '%s\t%s\n' mesa_glthread true ;;
        nvidia)
            printf '%s\t%s\n' LIBVA_DRIVER_NAME nvidia
            printf '%s\t%s\n' GBM_BACKEND nvidia-drm ;;
        qemu)
            if (( GPU_VIRTIO )); then
                printf '%s\t%s\n' MESA_VK_WSI_PRESENT_MODE mailbox
                printf '%s\t%s\n' mesa_glthread true
            fi ;;
    esac
}

fix_legacy_paths() {
    [[ -n "$ENV_DIR" && -d "$ENV_DIR" ]] || return 0
    local -a files=()
    if [[ "$BRANCH" == "niri" ]]; then
        files=(
            "$ENV_DIR/.config/hypr/hyprlock.conf"
            "$ENV_DIR/.config/matugen/templates/hyprlock.conf"
        )
    fi
    local f
    for f in "${files[@]}"; do
        [[ -f "$f" ]] || continue
        grep -q '/home/[^/]*/' "$f" || continue
        if (( DRY_RUN )); then
            info "dry-run: убрал бы абсолютные пути в $f"
            continue
        fi
        mkdir -p "$BACKUP_SESSION/$(dirname "${f#"$HOME"/}")" 2>/dev/null || true
        cp -a "$f" "$BACKUP_SESSION/${f#"$HOME"/}" 2>/dev/null || true
        sed -i 's#/home/[^/]*/#~/#' "$f"
    done
}

check_repo_configs() {
    [[ "$BRANCH" == "main" ]] || return 0
    local cfg="$ENV_DIR/mango/.config/mango/config.conf"
    require_line "$cfg" "source_optional=~/.config/mango/gpu.conf"
    require_line "$cfg" "source_optional=~/.config/mango/monitors.conf"
}

prepare_env_configs() {
    fix_legacy_paths
    local pair var val
    local -a pairs=()
    mapfile -t pairs < <(gpu_env_pairs)

    if [[ "$BRANCH" == "main" ]]; then
        local cfg="$ENV_DIR/mango/.config/mango/config.conf"
        require_line "$cfg" "source_optional=~/.config/mango/gpu.conf"
        require_line "$cfg" "source_optional=~/.config/mango/monitors.conf"
        local body="# Сгенерировано setup.sh. Правьте не этот файл, а профиль GPU."
        for pair in "${pairs[@]}"; do
            IFS=$'\t' read -r var val <<< "$pair"
            [[ -n "$var" ]] && body+=$'\n'"env=$var,$val"
        done
        write_managed_file "$HOME/.config/mango/gpu.conf" "$body"
    elif [[ "$BRANCH" == "hyprland" ]]; then
        local lua="$ENV_DIR/hypr/.config/hypr/hyprland.lua"
        if [[ -f "$lua" ]] && ! grep -q 'dotfiles-installer: local overrides' "$lua"; then
            if (( DRY_RUN )); then
                info "dry-run: добавил бы загрузку gpu.lua и monitors.local.lua в $lua"
            else
                cat >> "$lua" <<'LUA'

-- dotfiles-installer: local overrides
local function load_optional(path)
    local f = io.open(path, "r")
    if f then
        f:close()
        dofile(path)
    end
end
load_optional(dir .. "/gpu.lua")
load_optional(dir .. "/monitors.local.lua")
LUA
            fi
        fi
        local body="-- Сгенерировано setup.sh. Правьте не этот файл, а профиль GPU."
        for pair in "${pairs[@]}"; do
            IFS=$'\t' read -r var val <<< "$pair"
            [[ -n "$var" ]] && body+=$'\n'"hl.env(\"$var\", \"$val\")"
        done
        write_managed_file "$HOME/.config/hypr/gpu.lua" "$body"
    elif [[ "$BRANCH" == "niri" ]]; then
        local cfg="$ENV_DIR/.config/niri/config.kdl"
        if [[ -f "$cfg" ]]; then
            if ! grep -q 'include "monitors.kdl"' "$cfg"; then
                if (( DRY_RUN )); then
                    info "dry-run: добавил бы include \"monitors.kdl\" в $cfg"
                else
                    local tmp
                    tmp="$(mktemp)"
                    { printf '%s\n\n' 'include "monitors.kdl"'; cat "$cfg"; } > "$tmp"
                    mv "$tmp" "$cfg"
                fi
            fi
            if [[ ! -f "$HOME/.config/niri/monitors.kdl" ]]; then
                write_managed_file "$HOME/.config/niri/monitors.kdl" "# Сгенерировано setup.sh. Настройка мониторов появится после --monitor-only."
            fi
            if (( DRY_RUN )); then
                info "dry-run: обновил бы GPU-окружение в $cfg"
            else
                local gpu_lines="" tmp
                for pair in "${pairs[@]}"; do
                    IFS=$'\t' read -r var val <<< "$pair"
                    [[ -n "$var" ]] && gpu_lines+="${var} \"${val}\""$'\n' 
                done
                tmp="$(mktemp)"
                awk -v lines="$gpu_lines" '
                    BEGIN { in_env=0; in_block=0; inserted=0 }
                    /dotfiles-installer:gpu/ { in_block = !in_block; next }
                    in_block { next }
                    /^environment[[:space:]]*\{/ { in_env=1; print; next }
                    in_env && /^\}/ && !inserted {
                        print "    // dotfiles-installer:gpu"
                        n=split(lines, a, "\n")
                        for (i=1; i<=n; i++) if (a[i] != "") print "    " a[i]
                        print "    // dotfiles-installer:gpu"
                        inserted=1; in_env=0; print; next
                    }
                    { print }
                ' "$cfg" > "$tmp"
                mv "$tmp" "$cfg"
            fi
        fi
    fi

    local env_body="# Сгенерировано setup.sh."
    for pair in "${pairs[@]}"; do
        IFS=$'\t' read -r var val <<< "$pair"
        [[ -n "$var" ]] && env_body+=$'\n'"$var=$val"
    done
    write_managed_file "$HOME/.config/environment.d/90-dotfiles-gpu.conf" "$env_body"
}

configure_nvidia_system() {
    [[ " ${GPU_PROFILES[*]} " == *" nvidia "* ]] || return 0
    (( SKIP_PACKAGES )) && return 0
    local nvidia_opts="options nvidia_drm modeset=1"
    [[ "$NVIDIA_DRIVER_PKG" == "nvidia-open-dkms" || "$NVIDIA_LEGACY_SERIES" == "580" ]] && nvidia_opts+=" fbdev=1"
    if (( DRY_RUN )); then
        info "dry-run: записал бы /etc/modprobe.d/nvidia.conf ($nvidia_opts)"
        info "dry-run: добавил бы nvidia-модули в mkinitcpio и обновил initramfs"
        return 0
    fi
    [[ -f /etc/modprobe.d/nvidia.conf ]] && sudo cp -a /etc/modprobe.d/nvidia.conf "/etc/modprobe.d/nvidia.conf.bak.$(date +%Y%m%d-%H%M%S)"
    printf '%s\n' "$nvidia_opts" | sudo tee /etc/modprobe.d/nvidia.conf >/dev/null
    sudo mkdir -p /etc/mkinitcpio.conf.d
    [[ -f /etc/mkinitcpio.conf.d/nvidia.conf ]] && sudo cp -a /etc/mkinitcpio.conf.d/nvidia.conf "/etc/mkinitcpio.conf.d/nvidia.conf.bak.$(date +%Y%m%d-%H%M%S)"
    printf '%s\n' 'MODULES+=(nvidia nvidia_modeset nvidia_uvm nvidia_drm)' | sudo tee /etc/mkinitcpio.conf.d/nvidia.conf >/dev/null
    run_root_quiet "Обновление initramfs" mkinitcpio -P \
        || warn "mkinitcpio завершился с ошибкой; проверьте initramfs"

    if ! grep -q 'nvidia_drm.modeset=1' /proc/cmdline 2>/dev/null; then
        if [[ -d /boot/loader/entries ]]; then
            local entry
            for entry in /boot/loader/entries/*.conf; do
                [[ -f "$entry" ]] || continue
                grep -q 'nvidia_drm.modeset=1' "$entry" && continue
                sudo cp -a "$entry" "$entry.bak.$(date +%Y%m%d-%H%M%S)"
                if grep -q '^options ' "$entry"; then
                    sudo sed -i 's/^options \(.*\)/options \1 nvidia_drm.modeset=1/' "$entry"
                else
                    printf '%s\n' 'options nvidia_drm.modeset=1' | sudo tee -a "$entry" >/dev/null
                fi
            done
            info "добавил nvidia_drm.modeset=1 в записи systemd-boot"
        elif [[ -f /etc/default/grub ]] && command -v grub-mkconfig >/dev/null 2>&1; then
            sudo cp -a /etc/default/grub "/etc/default/grub.bak.$(date +%Y%m%d-%H%M%S)"
            if grep -q '^GRUB_CMDLINE_LINUX_DEFAULT=' /etc/default/grub; then
                sudo sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT="\(.*\)"/GRUB_CMDLINE_LINUX_DEFAULT="\1 nvidia_drm.modeset=1"/' /etc/default/grub
            else
                printf '%s\n' 'GRUB_CMDLINE_LINUX_DEFAULT="nvidia_drm.modeset=1"' | sudo tee -a /etc/default/grub >/dev/null
            fi
            run_root_quiet "Обновление GRUB" grub-mkconfig -o /boot/grub/grub.cfg \
                || warn "grub-mkconfig завершился с ошибкой"
        elif [[ -f /etc/kernel/cmdline ]]; then
            sudo cp -a /etc/kernel/cmdline "/etc/kernel/cmdline.bak.$(date +%Y%m%d-%H%M%S)"
            printf ' nvidia_drm.modeset=1\n' | sudo tee -a /etc/kernel/cmdline >/dev/null
            run_root_quiet "Обновление initramfs" mkinitcpio -P || true
        else
            warn "добавьте nvidia_drm.modeset=1 в параметры ядра вручную (Wayland)"
        fi
    fi
}

read_monitors() {
    if [[ -n "${DOTFILES_TEST_DISPLAYS:-}" ]]; then cat "$DOTFILES_TEST_DISPLAYS"; return 0; fi
    if command -v hyprctl >/dev/null 2>&1 && hyprctl monitors all -j >/dev/null 2>&1; then
        hyprctl monitors all -j 2>/dev/null | jq -r '
            .[] | .name as $n |
            (if ((.availableModes // []) | length) > 0
             then (.availableModes[] | gsub("Hz"; ""))
             else ((.width|tostring) + "x" + (.height|tostring) + "@" + ((.refreshRate|tostring)))
             end) as $m |
            [$n, $m, (if .focused then "current" else "" end)] | @tsv
        ' 2>/dev/null
        return 0
    fi
    if command -v niri >/dev/null 2>&1 && niri msg -j outputs >/dev/null 2>&1; then
        niri msg -j outputs 2>/dev/null | jq -r '
            to_entries[] | .key as $n | .value as $o |
            ($o.modes // []) | to_entries[] | .key as $i | .value |
            [$n,
             ((.width|tostring) + "x" + (.height|tostring) + "@" +
              (((.refresh_rate // 0) / (if (.refresh_rate // 0) > 1000 then 1000 else 1 end))|tostring)),
             (if ($o.current_mode == $i) then "current" else "" end)] | @tsv
        ' 2>/dev/null
        return 0
    fi
    if command -v wlr-randr >/dev/null 2>&1; then
        wlr-randr --json 2>/dev/null | jq -r '
            .[] | .name as $n | .modes[] |
            [$n,
             ((.width|tostring) + "x" + (.height|tostring) + "@" + ((.refresh // 0)|tostring)),
             (if .current then "current" else "" end)] | @tsv
        ' 2>/dev/null
        return 0
    fi
    if command -v modetest >/dev/null 2>&1; then
        local card base driver line
        local -a drm_lines=() drm_drivers=()
        for card in /sys/class/drm/card*; do
            base="${card##*/}"
            [[ "$base" =~ ^card[0-9]+$ ]] || continue
            [[ -e "$card/device/driver" ]] || continue
            driver="$(basename "$(readlink -f "$card/device/driver")")"
            [[ -n "$driver" ]] || continue
            [[ " ${drm_drivers[*]} " == *" $driver "* ]] && continue
            drm_drivers+=("$driver")
            while IFS= read -r line; do
                drm_lines+=("$line")
            done < <(modetest -c -M "$driver" 2>/dev/null | awk '
                $1 ~ /^[0-9]+$/ && ($3 == "connected" || $3 == "disconnected") {
                    name = $4; conn = $3; next
                }
                /^[[:space:]]*#/ && conn == "connected" {
                    print name "\t" $2 "@" $3 "\t"
                }
            ')
        done
        if ((${#drm_lines[@]})); then
            printf '%s\n' "${drm_lines[@]}"
            return 0
        fi
    fi
    return 1
}

graphical_session_available() {
    [[ -n "${WAYLAND_DISPLAY:-}${HYPRLAND_INSTANCE_SIGNATURE:-}${NIRI_SOCKET:-}" ]]
}

configure_monitors() {
    local -A modes_by_name=() current_by_name=()
    local -a names=()
    local name mode current
    while IFS=$'\t' read -r name mode current; do
        [[ -n "$name" && -n "$mode" ]] || continue
        if [[ -z "${modes_by_name[$name]+x}" ]]; then names+=("$name"); modes_by_name["$name"]=""; fi
        modes_by_name["$name"]+="${mode}"$'\n'
        [[ "$current" == "current" ]] && current_by_name["$name"]="$mode"
    done < <(read_monitors)
    ((${#names[@]})) || return 1

    local -a mon_names=() mon_modes=() mon_w=() mon_h=() mon_x=()
    local x=0 i res answer refresh default_res default_refresh full_mode default_idx idx
    local -a modes=() resolutions=() refreshes=()
    for name in "${names[@]}"; do
        mapfile -t modes < <(printf '%s' "${modes_by_name[$name]}" | awk 'NF && !seen[$0]++')
        ((${#modes[@]})) || continue
        mapfile -t resolutions < <(printf '%s\n' "${modes[@]}" | sed 's/@.*//' | awk 'NF && !seen[$0]++')

        if (( ! ASSUME_YES )); then
            log ""; info "Монитор: $name"
            for i in "${!resolutions[@]}"; do printf '  %d) %s\n' "$((i + 1))" "${resolutions[$i]}"; done
        fi

        default_res=""
        [[ -n "${current_by_name[$name]:-}" ]] && default_res="${current_by_name[$name]%%@*}"
        [[ -n "$default_res" ]] || default_res="${resolutions[0]}"
        default_idx=1
        for i in "${!resolutions[@]}"; do
            [[ "${resolutions[$i]}" == "$default_res" ]] && { default_idx=$((i + 1)); break; }
        done

        if (( ASSUME_YES )); then
            res="$default_res"
        else
            while true; do
                read -r -p "  Разрешение [$default_idx] (${default_res}, s — пропустить): " answer || true
                answer="${answer:-$default_idx}"
                [[ "$answer" == "s" || "$answer" == "S" ]] && { res=""; break; }
                if [[ "$answer" =~ ^[0-9]+$ ]]; then
                    idx=$((10#$answer))
                    if (( idx >= 1 && idx <= ${#resolutions[@]} )); then
                        res="${resolutions[$((idx - 1))]}"; break
                    fi
                fi
                if printf '%s\n' "${resolutions[@]}" | grep -Fxq "$answer"; then res="$answer"; break; fi
                warn "выберите номер от 1 до ${#resolutions[@]} или введите разрешение"
            done
        fi
        [[ -n "$res" ]] || continue

        mapfile -t refreshes < <(printf '%s\n' "${modes[@]}" | grep -F "${res}@" | sed 's/.*@//' | sort -u -n -r)
        default_refresh=""
        ((${#refreshes[@]})) && default_refresh="${refreshes[0]}"

        if (( ASSUME_YES )) || ((${#refreshes[@]} == 0)); then
            refresh="$default_refresh"
        else
            info "  Частоты:"
            for i in "${!refreshes[@]}"; do
                printf '  %d) %s Гц\n' "$((i + 1))" "${refreshes[$i]}"
            done
            while true; do
                read -r -p "  Частота [1] (${default_refresh} Гц): " answer || true
                answer="${answer:-1}"
                if [[ "$answer" =~ ^[0-9]+$ ]]; then
                    idx=$((10#$answer))
                    if (( idx >= 1 && idx <= ${#refreshes[@]} )); then
                        refresh="${refreshes[$((idx - 1))]}"; break
                    fi
                fi
                if printf '%s\n' "${refreshes[@]}" | grep -Fxq "$answer"; then refresh="$answer"; break; fi
                warn "выберите номер от 1 до ${#refreshes[@]} или введите частоту"
            done
        fi

        if [[ -n "$refresh" ]]; then full_mode="${res}@${refresh}"; else full_mode="$res"; fi
        mon_names+=("$name"); mon_modes+=("$full_mode")
        mon_w+=("${res%%x*}"); mon_h+=("${res##*x}"); mon_x+=("$x")
        x=$((x + ${res%%x*}))
    done

    ((${#mon_names[@]})) || { warn "не выбрано ни одного монитора"; return 1; }

    local body="" idx rr
    if [[ "$BRANCH" == "main" ]]; then
        body="# Сгенерировано setup.sh."
        for idx in "${!mon_names[@]}"; do
            rr="${mon_modes[$idx]##*@}"
            [[ "$rr" == "${mon_modes[$idx]}" ]] && rr=60
            body+=$'\n'"monitor_rule=name:^${mon_names[$idx]}$,width:${mon_w[$idx]},height:${mon_h[$idx]},refresh:${rr%%.*},x:${mon_x[$idx]},y:0,scale:1,vrr:0"
        done
        write_managed_file "$HOME/.config/mango/monitors.conf" "$body"
    elif [[ "$BRANCH" == "niri" ]]; then
        body="# Сгенерировано setup.sh."
        for idx in "${!mon_names[@]}"; do
            body+=$'\n'"output \"${mon_names[$idx]}\" {"$'\n'"    mode \"${mon_modes[$idx]}\""$'\n'"}"
        done
        write_managed_file "$HOME/.config/niri/monitors.kdl" "$body"
    elif [[ "$BRANCH" == "hyprland" ]]; then
        body="-- Сгенерировано setup.sh."
        for idx in "${!mon_names[@]}"; do
            body+=$'\n'"hl.monitor({ output = \"${mon_names[$idx]}\", mode = \"${mon_modes[$idx]}\", position = \"${mon_x[$idx]}x0\", scale = \"1\" })"
        done
        write_managed_file "$HOME/.config/hypr/monitors.local.lua" "$body"
    fi

    info "настроено мониторов: ${#mon_names[@]}"
    for idx in "${!mon_names[@]}"; do info "  ${mon_names[$idx]}: ${mon_modes[$idx]} @ x=${mon_x[$idx]}"; done
    return 0
}

maybe_configure_monitors() {
    if ! graphical_session_available; then
        MONITORS_DEFERRED=1
        step_skip "мониторы: нет графической сессии, настройка отложена"
        info "после входа в сессию выполните: $REPO_DIR/setup.sh --monitor-only"
        return 0
    fi
    if configure_monitors; then
        MONITORS_DEFERRED=0
        if (( DRY_RUN )); then step_done "мониторы: настройка запланирована"; else step_done "мониторы настроены"; fi
    else
        MONITORS_DEFERRED=1
        step_skip "мониторы: не удалось получить режимы, настройка отложена"
    fi
}

verify_sha256() {
    local file="$1" expected="$2"
    [[ "$(sha256sum "$file" | awk '{print $1}')" == "$expected" ]]
}

download_manifest_wallpapers() {
    command -v curl >/dev/null 2>&1 || { warn "curl не найден, обои не скачаны"; return 1; }
    mkdir -p "$WALLPAPERS_DIR"
    local sha name url tmp downloaded=0 failed=0
    while IFS=$'\t' read -r sha name url; do
        [[ -n "$sha" && "$sha" != \#* ]] || continue
        if [[ -f "$WALLPAPERS_DIR/$name" ]]; then
            if verify_sha256 "$WALLPAPERS_DIR/$name" "$sha"; then continue; fi
            warn "файл $name изменён, не перезаписываю"; continue
        fi
        tmp="$(mktemp)"
        if curl -fsSL --retry 3 --connect-timeout 10 --max-time 300 -o "$tmp" "$url" && verify_sha256 "$tmp" "$sha"; then
            mv "$tmp" "$WALLPAPERS_DIR/$name"; downloaded=$((downloaded + 1))
        else
            rm -f "$tmp"; failed=$((failed + 1))
        fi
    done < "$WALLPAPERS_MANIFEST"
    info "обои: скачано $downloaded, ошибок $failed"
    (( failed == 0 ))
}

ensure_wallpapers() {
    if [[ -d "$WALLPAPERS_DIR" ]]; then info "каталог обоев уже существует: $WALLPAPERS_DIR"; return 0; fi
    if (( DRY_RUN )); then info "dry-run: создал бы $WALLPAPERS_DIR и загрузил обои из проверяемого источника"; return 0; fi
    local tmp
    tmp="$(mktemp -d)"
    if git clone --depth=1 https://github.com/kudryashalex367-create/wallpapers.git "$tmp/wallpapers" >/dev/null 2>&1; then
        if git -C "$tmp/wallpapers" fetch --depth=1 origin "$WALLPAPERS_PIN" >/dev/null 2>&1 \
           && git -C "$tmp/wallpapers" checkout --detach "$WALLPAPERS_PIN" >/dev/null 2>&1; then
            mv "$tmp/wallpapers" "$WALLPAPERS_DIR"; rm -rf "$tmp"
            info "обои склонированы из github.com/kudryashalex367-create/wallpapers (коммит $WALLPAPERS_PIN)"; return 0
        fi
        warn "не удалось закрепить обои на коммите $WALLPAPERS_PIN"
    else
        warn "git clone обоев не удался"
    fi
    rm -rf "$tmp"
    warn "пробую manifest"
    if [[ -f "$WALLPAPERS_MANIFEST" ]]; then
        download_manifest_wallpapers && return 0
        warn "часть обоев не скачана (нет интернета или источник недоступен)"
    else
        mkdir -p "$WALLPAPERS_DIR"; warn "manifest обоев не найден"
    fi
    return 0
}

init_matugen() {
    local img=""
    if [[ -f "$WALLPAPERS_DIR/wallhaven-l315vy.png" ]]; then
        img="$WALLPAPERS_DIR/wallhaven-l315vy.png"
    else
        img="$(find "$WALLPAPERS_DIR" -maxdepth 1 -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) -print 2>/dev/null | sort | head -n 1)"
    fi
    [[ -n "$img" ]] || { warn "нет обоев: начальная палитра matugen не создана, останется fallback"; return 0; }
    [[ -x "$HOME/.local/bin/wall-colors" ]] || { warn "wall-colors не найден; пропускаю начальную генерацию палитры"; return 0; }
    command -v matugen >/dev/null 2>&1 || { warn "matugen не установлен; пропускаю начальную генерацию палитры"; return 0; }
    if (( DRY_RUN )); then info "dry-run: создал бы ~/.cache/wall-colors/current -> $img и запустил wall-colors"; return 0; fi
    mkdir -p "$HOME/.cache/wall-colors" "$HOME/.config/gtk-3.0" "$HOME/.config/gtk-4.0"
    ln -sfn "$img" "$HOME/.cache/wall-colors/current"
    printf '%s\n' "$img" > "$HOME/.cache/wall-colors/last"
    "$HOME/.local/bin/wall-colors" --colors-only "$img" >/dev/null 2>&1 \
        || warn "matugen не смог сгенерировать палитру (проверьте вручную)"
}

ensure_zsh_framework() {
    local base="$HOME/.oh-my-zsh"
    if (( DRY_RUN )); then
        info "dry-run: проверил бы oh-my-zsh и плагины zsh-autosuggestions / zsh-syntax-highlighting"
        return 0
    fi
    if [[ ! -d "$base" ]]; then
        run_quiet "Установка oh-my-zsh" git clone --depth=1 https://github.com/ohmyzsh/ohmyzsh.git "$base" \
            || { warn "не удалось установить oh-my-zsh"; return 0; }
    fi
    local plugin
    for plugin in zsh-autosuggestions zsh-syntax-highlighting; do
        if [[ ! -d "$base/custom/plugins/$plugin" ]]; then
            run_quiet "Установка плагина $plugin" \
                git clone --depth=1 "https://github.com/zsh-users/$plugin.git" "$base/custom/plugins/$plugin" \
                || warn "не удалось установить плагин $plugin"
        fi
    done
}

configure_services() {
    if (( SKIP_PACKAGES )); then step_skip "сервисы: пакеты не устанавливались (--skip-packages)"; return 0; fi
    if (( DRY_RUN )); then info "dry-run: включил бы NetworkManager, bluetooth, gdm, pipewire и zsh"; return 0; fi

    if pacman -Qq networkmanager >/dev/null 2>&1; then
        if systemctl is-enabled --quiet iwd.service >/dev/null 2>&1 \
           || systemctl is-enabled --quiet systemd-networkd.service >/dev/null 2>&1; then
            NETWORK_MANAGER_CONFLICT=1
            warn "включён другой сетевой менеджер (iwd/systemd-networkd); проверьте конфликт с NetworkManager"
        fi
        run_root systemctl enable NetworkManager.service || warn "не удалось включить NetworkManager"
    fi
    if pacman -Qq bluez >/dev/null 2>&1; then
        run_root systemctl enable --now bluetooth.service || warn "не удалось включить bluetooth"
    fi
    if pacman -Qq gdm >/dev/null 2>&1 && ! systemctl is-enabled display-manager.service >/dev/null 2>&1; then
        run_root systemctl enable gdm.service || warn "не удалось включить gdm"
    fi
    if [[ " ${GPU_PROFILES[*]} " == *" qemu "* ]] && pacman -Qq qemu-guest-agent >/dev/null 2>&1; then
        if [[ -e /dev/virtio-ports/org.qemu.guest_agent.0 ]]; then
            run_root systemctl enable --now qemu-guest-agent.service || warn "не удалось включить qemu-guest-agent"
        else
            info "qemu-guest-agent пропущен: нет virtio-порта"
        fi
    fi

    if [[ -n "${XDG_RUNTIME_DIR:-}" ]] && systemctl --user show-environment >/dev/null 2>&1; then
        run systemctl --user daemon-reload || true
        if pacman -Qq pipewire >/dev/null 2>&1; then
            run systemctl --user enable --now pipewire.socket pipewire-pulse.socket wireplumber.service \
                || warn "не удалось включить пользовательские сервисы PipeWire"
        fi
    fi

    if [[ "${SHELL:-}" != "/usr/bin/zsh" ]] && command -v zsh >/dev/null 2>&1; then
        run_root chsh -s /usr/bin/zsh "$USER" || warn "не удалось сменить оболочку на zsh"
    fi
    command -v fc-cache >/dev/null 2>&1 && run fc-cache -f >/dev/null || true
}

print_plan() {
    local -a official aur multilib
    mapfile -t official < <(build_official_list)
    mapfile -t aur < <(build_aur_list)
    mapfile -t multilib < <(build_multilib_list)

    _section "План установки"
    log "  Конфигурация : $BRANCH — $(branch_status "$BRANCH")"
    log "  Профиль      : $PROFILE"
    log "  GPU          : ${GPU_PROFILES[*]} (основной: $GPU_PRIMARY)"
    [[ -n "$NVIDIA_DRIVER_PKG" ]] && log "  NVIDIA       : $NVIDIA_DRIVER_PKG"
    if multilib_enabled; then log "  multilib     : включён"; else log "  multilib     : будет включён"; fi
    log "  Пакеты       : официальные ${#official[@]}, AUR ${#aur[@]}, multilib ${#multilib[@]}"
    if graphical_session_available; then
        local -a displays=()
        mapfile -t displays < <(read_monitors 2>/dev/null | cut -f1 | sort -u)
        if ((${#displays[@]})); then log "  Мониторы     : ${displays[*]}"; else log "  Мониторы     : будут настроены после входа в сессию"; fi
    else
        log "  Мониторы     : отложены до графической сессии (--monitor-only)"
    fi
    if [[ -d "$WALLPAPERS_DIR" ]]; then log "  Обои         : $WALLPAPERS_DIR (уже есть)"; else log "  Обои         : будут загружены из проверяемого источника"; fi
    if (( DRY_RUN )); then
        log "  Лог          : не создаётся (dry-run)"
    else
        log "  Лог          : $LOG_FILE"
    fi

    if (( DRY_RUN )); then
        log ""; info "Официальные пакеты:"; printf '  %s\n' "${official[@]}"
        log ""; info "AUR-пакеты:"; printf '  %s\n' "${aur[@]}"
        log ""; info "32-битные пакеты:"; printf '  %s\n' "${multilib[@]}"
        return 0
    fi

    {
        printf 'Официальные пакеты (%d):\n' "${#official[@]}"
        printf '  %s\n' "${official[@]}"
        printf 'AUR-пакеты (%d):\n' "${#aur[@]}"
        printf '  %s\n' "${aur[@]}"
        printf '32-битные пакеты (%d):\n' "${#multilib[@]}"
        printf '  %s\n' "${multilib[@]}"
    } >> "$LOG_FILE"
    log "  Списки пакетов: в логе"

    if (( ! ASSUME_YES )); then
        local answer
        log ""
        read -r -p "Выполнить установку? [Y/n]: " answer || true
        case "${answer:-y}" in
            y|Y|yes|YES|"") ;;
            *) info "отменено"; exit 0 ;;
        esac
    fi
}

print_summary() {
    log ""
    local elapsed stats
    elapsed="$(_elapsed_since "$TOTAL_START")"
    stats="выполнено: $DONE ${UI_SEP} пропущено: $SKIPPED ${UI_SEP} ошибок: $FAILED"
    if (( DRY_RUN )); then
        log "${C_BOLD}dry-run завершён${C_RESET} ${C_DIM}— изменения не вносились${C_RESET}"
        _rule
        log "  Время        : $elapsed"
        return 0
    fi
    log "${C_BOLD}${C_GREEN}Готово${C_RESET} ${C_DIM}за $elapsed${C_RESET}"
    _rule
    log "  Конфигурация : $BRANCH — $(branch_status "$BRANCH")"
    log "  Профиль      : $PROFILE"
    log "  GPU          : ${GPU_PROFILES[*]} (основной: $GPU_PRIMARY)"
    log "  Лог          : $LOG_FILE"
    if (( NETWORK_MANAGER_CONFLICT )); then
        log "  Сеть         : NetworkManager включён, но найден iwd/systemd-networkd — проверьте конфликт"
    fi
    if (( MONITORS_DEFERRED )); then
        log "  Мониторы     : отложены; после входа в графическую сессию выполните:"
        log "                 $REPO_DIR/setup.sh --monitor-only"
    fi
    [[ -d "$BACKUP_SESSION" ]] && log "  Бэкапы       : $BACKUP_SESSION"
    if (( FAILED > 0 )); then
        log "${C_RED}  Итог         : $stats${C_RESET}"
    else
        log "  Итог         : $stats"
    fi
}

run_monitor_only() {
    (( TOTAL_START > 0 )) || TOTAL_START=$(_now)
    load_state
    [[ -n "$BRANCH" ]] || BRANCH="${STATE_BRANCH:-main}"
    [[ -n "$PROFILE" ]] || PROFILE="${STATE_PROFILE:-minimal}"
    detect_gpu
    ensure_worktree
    check_repo_configs

    _section "Настройка мониторов"
    TOTAL_STEPS=3
    step "Подготовка окружения"
    deploy_branch
    prepare_env_configs
    step_done "конфиги окружения готовы"

    step "Настройка мониторов"
    if ! graphical_session_available; then
        die "нет графической сессии: запустите --monitor-only из Mango/Niri/Hyprland"
    fi
    configure_monitors || die "не удалось получить режимы мониторов"
    step_done "мониторы настроены"

    step "Сохранение состояния"
    MONITORS_DEFERRED=0
    save_state
    step_done "состояние сохранено"

    print_summary
}

main() {
    parse_args "$@"
    TOTAL_START=$(_now)
    STEP=0; DONE=0; SKIPPED=0; FAILED=0; PROCESSED=0
    init_logging
    preflight
    load_state

    if (( MONITOR_ONLY )); then
        run_monitor_only
        exit 0
    fi

    choose_branch
    choose_profile
    detect_gpu
    resolve_nvidia_driver
    ensure_worktree
    check_repo_configs

    print_plan

    TOTAL_STEPS=9
    step "Система и зависимости"
    step_done "проверка пройдена"

    step "multilib и полное обновление"
    if (( SKIP_PACKAGES )); then
        step_skip "обновление и multilib пропущены (--skip-packages)"
    else
        enable_multilib
        run_root_quiet "Обновление системы и multilib" pacman -Syu --noconfirm \
            || die "pacman -Syu завершился с ошибкой"
        if (( DRY_RUN )); then step_done "система: обновление и multilib запланированы"
        else step_done "система обновлена, multilib включён"; fi
    fi

    step "Официальные пакеты"
    install_official
    install_multilib
    if (( ! SKIP_PACKAGES && ! DRY_RUN )); then refresh_bootloader; fi
    if (( ! SKIP_PACKAGES )); then
        if (( DRY_RUN )); then step_done "официальные пакеты: установка запланирована"
        else step_done "официальные пакеты установлены"; fi
    fi

    step "AUR-пакеты"
    install_aur
    if (( ! SKIP_PACKAGES )); then
        if (( DRY_RUN )); then step_done "AUR-пакеты: установка запланирована"
        else step_done "AUR-пакеты установлены"; fi
    fi

    step "Развёртывание dotfiles"
    deploy_branch
    if (( DRY_RUN )); then step_done "развёртывание конфигов запланировано"
    else step_done "конфиги развёрнуты в $HOME"; fi

    step "GPU и окружение"
    prepare_env_configs
    if (( SKIP_PACKAGES )); then
        step_skip "GPU: настройка пакетов пропущена (--skip-packages)"
    else
        configure_nvidia_system
        if (( DRY_RUN )); then step_done "GPU: настройка запланирована"
        else step_done "GPU-настройки записаны"; fi
    fi

    step "Обои и matugen"
    ensure_wallpapers
    init_matugen
    if (( DRY_RUN )); then step_done "обои и палитра: шаг запланирован"
    else step_done "обои и палитра подготовлены"; fi

    step "Мониторы"
    maybe_configure_monitors

    step "Сервисы и финальная проверка"
    ensure_zsh_framework
    configure_services
    if (( ! SKIP_PACKAGES )); then
        if (( DRY_RUN )); then step_done "сервисы: настройка запланирована"
        else step_done "сервисы настроены"; fi
    fi

    save_state
    print_summary
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi


