#!/usr/bin/env bash
# Единый установщик dotfiles zev1ce для минимального Arch Linux.
# Запускать от обычного пользователя: ./setup.sh
set -Eeuo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=installer/lib/ui.sh
source "$REPO_DIR/installer/lib/ui.sh"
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
WALLPAPERS_ONLY=0
REMOVE_GNOME=0
ASSUME_YES=0
VERBOSE=0
PROFILE=""
BRANCH=""
GPU_OVERRIDE=""
NVIDIA_DRIVER_OVERRIDE="${DOTFILES_NVIDIA_DRIVER:-}"
DOTFILES_LANG="${DOTFILES_LANG:-}"
CACHY=0
PACMAN_CONF="${DOTFILES_TEST_PACMAN_CONF:-/etc/pacman.conf}"
CACHY_KEY="F3B607488DB35A47"
CACHY_KERNEL="${CACHY_KERNEL:-linux-cachyos}"
CACHY_EXTRA_PKGS=(cachyos-settings cachyos-hooks cachyos-rate-mirrors)
CACHY_BOOTSTRAP_PKGS=(cachyos-keyring cachyos-mirrorlist cachyos-v3-mirrorlist cachyos-v4-mirrorlist)
CACHY_BOOTSTRAP_URLS=(
    "https://mirror.cachyos.org/repo/x86_64/cachyos/cachyos-keyring-20240331-1-any.pkg.tar.zst"
    "https://mirror.cachyos.org/repo/x86_64/cachyos/cachyos-mirrorlist-27-1-any.pkg.tar.zst"
    "https://mirror.cachyos.org/repo/x86_64/cachyos/cachyos-v3-mirrorlist-27-1-any.pkg.tar.zst"
    "https://mirror.cachyos.org/repo/x86_64/cachyos/cachyos-v4-mirrorlist-27-1-any.pkg.tar.zst"
)

LOG_FILE="/dev/null"
BACKUP_SESSION=""
STEP=0
TOTAL_STEPS=1
DONE=0
SKIPPED=0
FAILED=0
PROCESSED=0
STEP_RESULTS=()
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
  --nvidia open|closed|580|470|390
                          драйвер NVIDIA (по умолчанию закрытый под поколение)
  --lang en|ru            язык интерфейса и шрифт (ru — с кириллицей)
  --cachy                 подключить репозитории CachyOS, ядро и настройки
  --profile minimal|full  профиль пакетов
  --branch main|niri|hyprland
                          конфигурация окружения
  --monitor-only          только настроить мониторы (из графической сессии)
  --wallpapers-only       только скачать или обновить обои
  --remove-gnome          снести необязательные компоненты GNOME (оставить Nautilus) и включить SDDM
  --yes                   не задавать вопросов, использовать значения по умолчанию
  --verbose, -v           показывать полный вывод команд

Конфигурации:
  main       — MangoWC, актуальная и рекомендуемая
  niri       — Niri, legacy-конфигурация репозитория
  hyprland   — Hyprland, legacy-конфигурация репозитория
EOF
}

log() {
    local line="$*" plain="$*"
    if [[ "$line" == *$'\033'* ]] && { [[ ! -t 1 ]] || [[ "$LOG_FILE" != /dev/null ]]; }; then
        plain="$(printf '%s' "$line" | sed $'s/\033\\[[0-9;]*[mK]//g')"
    fi
    if [[ -t 1 ]]; then printf '%s\n' "$line"; else printf '%s\n' "$plain"; fi
    if [[ -n "${LOG_FILE:-}" && "$LOG_FILE" != "/dev/null" ]]; then
        printf '%s\n' "$plain" >> "$LOG_FILE" || true
    fi
}
info() { log "  ${C_GREY}${UI_INFO}${C_RESET} $*"; }
warn() { log "  ${C_YELLOW}${UI_WARN} Внимание${C_RESET} $*"; }
err() { log "  ${C_RED}${UI_FAIL} Ошибка${C_RESET} $*" >&2; }
die() {
    if (( STEP_START > 0 )); then step_fail "$CURRENT_STEP" >&2; fi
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



_command() {
    if (( DRY_RUN )); then
        log "  ${C_YELLOW}dry-run:${C_RESET} $*"
    else
        log "  ${C_DIM}${UI_ARROW} $*${C_RESET}"
    fi
}

_package_list() {
    local width=0 columns=1 i=0 pkg row="" cell
    for pkg; do
        if (( ${#pkg} > width )); then width=${#pkg}; fi
    done
    width=$((width + 3))
    if (( UI_TTY && UI_COLS > width + 4 )); then columns=$(((UI_COLS - 5) / width)); fi
    for pkg; do
        if (( i == 0 )); then row="$pkg"
        else
            printf -v cell '%*s%s' "$((i * width - ${#row}))" '' "$pkg"
            row+="$cell"
        fi
        i=$((i + 1))
        if (( i == columns )); then info "$row"; i=0; fi
    done
    if (( i > 0 )); then info "$row"; fi
}

run() {
    _command "$*"
    (( DRY_RUN )) && return 0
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
    _command "(cd $dir && $*)"
    (( DRY_RUN )) && return 0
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
        _command "sudo $*"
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
    info "$label"
    { printf '\n[%s] ' "$label"; printf '%q ' "$@"; printf '\n'; } >> "$LOG_FILE"
    local tmp rc pid
    tmp="$(mktemp)"
    set +e
    "$@" >"$tmp" 2>&1 &
    pid=$!
    if (( UI_TTY && UI_COLS >= 24 )) && [[ -t 2 && -n "$C_CYAN" ]]; then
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
            --wallpapers-only) WALLPAPERS_ONLY=1; SKIP_PACKAGES=1; shift ;;
            --remove-gnome) REMOVE_GNOME=1; shift ;;
            --yes) ASSUME_YES=1; shift ;;
            --verbose|-v) VERBOSE=1; shift ;;
            --gpu) [[ -n "${2:-}" ]] || die "для --gpu нужно значение"; GPU_OVERRIDE="$2"; shift 2 ;;
            --nvidia) [[ -n "${2:-}" ]] || die "для --nvidia нужно значение"; NVIDIA_DRIVER_OVERRIDE="$2"; shift 2 ;;
            --lang) [[ -n "${2:-}" ]] || die "для --lang нужно значение"; DOTFILES_LANG="$2"; shift 2 ;;
            --cachy) CACHY=1; shift ;;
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
    if [[ -n "$NVIDIA_DRIVER_OVERRIDE" ]]; then
        case "$NVIDIA_DRIVER_OVERRIDE" in
            open|closed|580|470|390) ;;
            *) die "--nvidia: поддерживаются open, closed, 580, 470, 390" ;;
        esac
    fi
    if [[ -n "$DOTFILES_LANG" ]]; then
        case "$DOTFILES_LANG" in
            en|ru) ;;
            *) die "--lang: поддерживаются en и ru" ;;
        esac
    fi
    if (( MONITOR_ONLY && WALLPAPERS_ONLY )); then
        die "--monitor-only и --wallpapers-only несовместимы"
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

is_cachyos() {
    [[ "${ID:-}" == "cachyos" ]]
}

is_arch_family() {
    [[ "${ID:-}" == "arch" || "${ID:-}" == "cachyos" || " ${ID_LIKE:-} " == *" arch "* ]]
}

preflight() {
    (( EUID == 0 )) && die "не запускайте setup.sh от root: используйте обычного пользователя"
    [[ "$(uname -m)" == "x86_64" ]] || die "поддерживается только x86_64"
    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        . /etc/os-release
    fi
    is_arch_family || die "нужен Arch Linux или CachyOS (ID=arch/cachyos)"
    is_cachyos && CACHY=1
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

ensure_tty_console_font() {
    [[ "${TERM:-}" == "linux" ]] || return 0
    [[ -t 1 ]] || return 0
    local font="cyr-sun16"
    [[ -f "/usr/share/kbd/consolefonts/$font.psfu.gz" ]] || {
        warn "в TTY нет консольного шрифта $font (пакет kbd)"
        return 0
    }
    if (( DRY_RUN )); then
        info "dry-run: включил бы UTF-8 и шрифт $font в TTY"
        return 0
    fi
    if command -v setfont >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
        sudo -n kbd_mode -u >/dev/null 2>&1 || true
        if sudo -n setfont -u "$font" >/dev/null 2>&1; then
            info "TTY: включён кириллический шрифт $font"
        else
            warn "не удалось включить шрифт $font в TTY"
        fi
    else
        warn "кириллица в TTY может не отображаться; выполните: sudo setfont -u $font"
    fi
}

load_state() {
    if [[ -f "$STATE_FILE" ]]; then
        # shellcheck disable=SC1090
        . "$STATE_FILE"
    fi
    DEPLOYED_ENV_DIR="${STATE_DEPLOYED_ENV_DIR:-}"
    DEPLOYED_PACKAGES="${STATE_DEPLOYED_PACKAGES:-}"
    if [[ -z "$DOTFILES_LANG" && -n "${STATE_LANGUAGE:-}" ]]; then
        DOTFILES_LANG="$STATE_LANGUAGE"
    fi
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
STATE_LANGUAGE='$DOTFILES_LANG'
STATE_DEPLOYED_ENV_DIR='$DEPLOYED_ENV_DIR'
STATE_DEPLOYED_PACKAGES='$DEPLOYED_PACKAGES'
STATE_MONITORS_DEFERRED='$MONITORS_DEFERRED'
EOF
}

branch_status() {
    case "$1" in
        main) echo "MangoWC (main)" ;;
        niri) echo "Niri (legacy)" ;;
        hyprland) echo "Hyprland (legacy)" ;;
        *) echo "$1" ;;
    esac
}

choose_branch() {
    [[ -n "$BRANCH" ]] && return 0
    if [[ -n "${STATE_BRANCH:-}" && "$ASSUME_YES" -eq 1 ]]; then BRANCH="$STATE_BRANCH"; return 0; fi
    if (( ASSUME_YES )); then BRANCH="main"; return 0; fi

    local default_choice="1" answer
    [[ "${STATE_BRANCH:-}" == "niri" ]] && default_choice="2"
    [[ "${STATE_BRANCH:-}" == "hyprland" ]] && default_choice="3"
    _section "Выбор окружения"
    _option 1 "$default_choice" MangoWC "рекомендуется"
    _option 2 "$default_choice" Niri "legacy"
    _option 3 "$default_choice" Hyprland "legacy"
    read -r -p "$(_prompt "Окружение [$default_choice]:")" answer || true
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

    local default_choice="1" answer
    [[ "${STATE_PROFILE:-}" == "full" ]] && default_choice="2"
    _section "Профиль пакетов"
    _option 1 "$default_choice" Minimal "Wayland, звук, Firefox"
    _option 2 "$default_choice" Full "Minimal + Steam, Telegram и другое"
    read -r -p "$(_prompt "Профиль [$default_choice]:")" answer || true
    answer="${answer:-$default_choice}"
    case "$answer" in
        1|minimal) PROFILE="minimal" ;;
        2|full) PROFILE="full" ;;
        *) die "неизвестный профиль: $answer" ;;
    esac
}

choose_cachy() {
    (( CACHY )) && return 0
    if cachy_repo_enabled; then CACHY=1; return 0; fi
    (( ASSUME_YES )) && return 0

    local default_choice="1" answer
    _section "Компоненты CachyOS"
    _option 1 "$default_choice" "Не добавлять" "чистый Arch"
    _option 2 "$default_choice" "Добавить CachyOS" "репозитории, ядро и настройки"
    read -r -p "$(_prompt "CachyOS [$default_choice]:")" answer || true
    case "${answer:-$default_choice}" in
        1|no|нет|arch) CACHY=0 ;;
        2|yes|да|cachy|cachyos) CACHY=1 ;;
        *) die "неизвестный выбор CachyOS: $answer" ;;
    esac
}

detect_default_language() {
    case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
        ru*|*_RU*|*_RU.*) echo ru ;;
        *) echo en ;;
    esac
}

language_font_mono() {
    if [[ "${DOTFILES_LANG:-$(detect_default_language)}" == "ru" ]]; then
        echo "FiraCode Nerd Font"
    else
        echo "JetBrainsMono Nerd Font"
    fi
}

language_packages() {
    if [[ "${DOTFILES_LANG:-$(detect_default_language)}" == "ru" ]]; then
        echo "ttf-firacode-nerd"
    fi
    return 0
}

choose_language() {
    if [[ -n "$DOTFILES_LANG" ]]; then
        case "$DOTFILES_LANG" in
            en|ru) return 0 ;;
            *) die "неизвестный язык: $DOTFILES_LANG" ;;
        esac
    fi
    if [[ -n "${STATE_LANGUAGE:-}" && "$ASSUME_YES" -eq 1 ]]; then DOTFILES_LANG="$STATE_LANGUAGE"; return 0; fi

    local default_choice="1" answer
    [[ "$(detect_default_language)" == "ru" ]] && default_choice="2"
    if (( ASSUME_YES )); then
        if [[ "$default_choice" == "2" ]]; then DOTFILES_LANG="ru"; else DOTFILES_LANG="en"; fi
        return 0
    fi

    _section "Язык и шрифт"
    _option 1 "$default_choice" English "JetBrainsMono Nerd Font"
    _option 2 "$default_choice" Русский "FiraCode Nerd Font (кириллица)"
    read -r -p "$(_prompt "Язык [$default_choice]:")" answer || true
    case "${answer:-$default_choice}" in
        1|en|english) DOTFILES_LANG="en" ;;
        2|ru|русский|russian) DOTFILES_LANG="ru" ;;
        *) die "неизвестный язык: $answer" ;;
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
    NVIDIA_DRIVER_PKG=""; NVIDIA_DRIVER_AUR=0; NVIDIA_LEGACY_SERIES=""; NVIDIA_DRIVER_KIND=""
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
NVIDIA_DRIVER_KIND=""

nvidia_closed_choice() {
    case "$1" in
        pascal|maxwell) echo 580 ;;
        kepler) echo 470 ;;
        legacy) echo 390 ;;
        *) echo closed ;;
    esac
}

prompt_nvidia_legacy() {
    local answer
    read -r -p "$(_prompt "Легаси-серия NVIDIA (580/470/390):")" answer || true
    case "$answer" in
        580|470|390) printf '%s\n' "$answer" ;;
        *) die "неизвестная серия NVIDIA: ${answer:-пусто}" ;;
    esac
}

apply_nvidia_driver() {
    case "$1" in
        closed) NVIDIA_DRIVER_KIND="closed"; NVIDIA_DRIVER_PKG="nvidia-dkms"; NVIDIA_DRIVER_AUR=0; NVIDIA_LEGACY_SERIES="" ;;
        open) NVIDIA_DRIVER_KIND="open"; NVIDIA_DRIVER_PKG="nvidia-open-dkms"; NVIDIA_DRIVER_AUR=0; NVIDIA_LEGACY_SERIES="" ;;
        580|470|390)
            NVIDIA_DRIVER_KIND="legacy"
            NVIDIA_DRIVER_PKG="nvidia-${1}xx-dkms"
            NVIDIA_DRIVER_AUR=1
            NVIDIA_LEGACY_SERIES="$1" ;;
        *) die "неизвестный драйвер NVIDIA: $1" ;;
    esac
}

nvidia_driver_label() {
    case "$NVIDIA_DRIVER_KIND" in
        closed) printf '%s (закрытый)' "$NVIDIA_DRIVER_PKG" ;;
        open) printf '%s (открытый)' "$NVIDIA_DRIVER_PKG" ;;
        legacy) printf '%s (legacy %sxx)' "$NVIDIA_DRIVER_PKG" "$NVIDIA_LEGACY_SERIES" ;;
        *) printf '%s' "$NVIDIA_DRIVER_PKG" ;;
    esac
}

resolve_nvidia_driver() {
    [[ " ${GPU_PROFILES[*]} " == *" nvidia "* ]] || return 0
    local series choice answer
    series="$(detect_nvidia_series)"

    if [[ -n "$NVIDIA_DRIVER_OVERRIDE" ]]; then
        choice="$NVIDIA_DRIVER_OVERRIDE"
    elif (( ASSUME_YES )); then
        case "$series" in
            turing|pascal|maxwell|kepler|legacy) choice="closed" ;;
            *) die "не удалось определить поколение NVIDIA; укажите --nvidia closed|open|580|470|390" ;;
        esac
    else
        _section "Драйвер NVIDIA"
        case "$series" in
            turing)
                info "Поколение: Turing / RTX 20xx и новее"
                _option 1 1 "Закрытый (nvidia-dkms)" "по умолчанию"
                _option 2 1 "Открытый (nvidia-open-dkms)" "Turing+"
                _option 3 1 "Другой legacy" "580 / 470 / 390"
                read -r -p "$(_prompt 'Драйвер [1]:')" answer || true
                case "${answer:-1}" in
                    1|closed) choice="closed" ;;
                    2|open) choice="open" ;;
                    3|other|legacy) choice="$(prompt_nvidia_legacy)" ;;
                    *) die "неизвестный вариант драйвера NVIDIA" ;;
                esac ;;
            pascal|maxwell)
                info "Поколение: Maxwell / Pascal (9xx/10xx); новый закрытый не выпускается"
                _option 1 1 "Закрытый legacy 580xx" "по умолчанию"
                _option 2 1 "Другой legacy" "470 / 390"
                read -r -p "$(_prompt 'Драйвер [1]:')" answer || true
                case "${answer:-1}" in
                    1|closed) choice="closed" ;;
                    2|other|legacy) choice="$(prompt_nvidia_legacy)" ;;
                    *) die "неизвестный вариант драйвера NVIDIA" ;;
                esac ;;
            kepler)
                info "Поколение: Kepler; новый закрытый не выпускается"
                _option 1 1 "Закрытый legacy 470xx" "по умолчанию"
                _option 2 1 "Другой legacy" "580 / 390"
                read -r -p "$(_prompt 'Драйвер [1]:')" answer || true
                case "${answer:-1}" in
                    1|closed) choice="closed" ;;
                    2|other|legacy) choice="$(prompt_nvidia_legacy)" ;;
                    *) die "неизвестный вариант драйвера NVIDIA" ;;
                esac ;;
            legacy)
                info "Поколение: Fermi и старее; новый закрытый не выпускается"
                _option 1 1 "Закрытый legacy 390xx" "по умолчанию"
                _option 2 1 "Другой legacy" "580 / 470"
                read -r -p "$(_prompt 'Драйвер [1]:')" answer || true
                case "${answer:-1}" in
                    1|closed) choice="closed" ;;
                    2|other|legacy) choice="$(prompt_nvidia_legacy)" ;;
                    *) die "неизвестный вариант драйвера NVIDIA" ;;
                esac ;;
            *)
                info "Поколение GPU не определено"
                _option 1 1 "Закрытый (nvidia-dkms)" "по умолчанию"
                _option 2 1 "Открытый (nvidia-open-dkms)" "Turing+"
                _option 3 1 "Другой legacy" "580 / 470 / 390"
                read -r -p "$(_prompt 'Драйвер [1]:')" answer || true
                case "${answer:-1}" in
                    1|closed) choice="closed" ;;
                    2|open) choice="open" ;;
                    3|other|legacy) choice="$(prompt_nvidia_legacy)" ;;
                    *) die "неизвестный вариант драйвера NVIDIA" ;;
                esac ;;
        esac
    fi

    # «Закрытый» означает проприетарный драйвер под конкретное поколение.
    if [[ "$choice" == "closed" ]]; then
        choice="$(nvidia_closed_choice "$series")"
    fi
    if [[ "$choice" == "open" ]]; then
        case "$series" in
            turing|unknown) ;;
            *) die "открытый NVIDIA-драйвер поддерживается только на Turing (RTX 20xx/GTX 16xx) и новее" ;;
        esac
    fi
    apply_nvidia_driver "$choice"
}

cpu_packages() {
    local vendor
    vendor="$(awk -F': ' '/vendor_id/{print $2; exit}' /proc/cpuinfo 2>/dev/null || true)"
    case "$vendor" in
        AuthenticAMD) echo amd-ucode; echo linux-firmware-amd ;;
        GenuineIntel) echo intel-ucode; echo linux-firmware-intel ;;
    esac
}

cachy_kernel_installed() {
    pacman -Qq 2>/dev/null | grep -E '^linux-cachyos(-[a-z0-9-]+)?$' | grep -qvE -- '-headers$'
}

kernel_packages() {
    cachy_kernel_installed && return 0
    if (( CACHY )); then
        printf '%s\n' "$CACHY_KERNEL" "$CACHY_KERNEL-headers"
    else
        printf '%s\n' linux-zen linux-zen-headers
    fi
}

cachy_extra_packages() {
    (( CACHY )) || return 0
    local p
    for p in "${CACHY_EXTRA_PKGS[@]}"; do
        pacman -Qq "$p" >/dev/null 2>&1 || printf '%s\n' "$p"
    done
}

common_packages() {
    cat <<'EOF'
base-devel
git
stow
sudo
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
sddm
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
    echo matugen-bin
    echo sddm-astronaut-theme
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
        kernel_packages
        cachy_extra_packages
        branch_packages
        gpu_official_packages
        language_packages
        if [[ "$PROFILE" == "full" ]]; then full_packages; fi
    } | sort -u
}
build_multilib_list() { multilib_packages | sort -u; }
build_aur_list() { aur_packages | sort -u; }

cachy_repo_enabled() {
    grep -Eq '^\[cachyos(-[^]]+)?\]' "$PACMAN_CONF" 2>/dev/null
}

cachy_isa_level() {
    local ld="/lib/ld-linux-x86-64.so.2" help isa="base"
    if [[ -x "$ld" ]]; then
        help="$("$ld" --help 2>/dev/null || true)"
        if grep -q 'x86-64-v3 (supported' <<< "$help"; then
            isa="v3"
            if grep -q 'x86-64-v4 (supported' <<< "$help"; then
                isa="v4"
                if command -v gcc >/dev/null 2>&1 \
                   && gcc -march=native -Q --help=target 2>/dev/null | grep -qE -- '-march=[[:space:]]*znver[45]'; then
                    isa="znver4"
                fi
            fi
        fi
    fi
    printf '%s\n' "$isa"
}

cachy_repo_block() {
    local isa="$1" repo ml
    case "$isa" in
        znver4) repo="znver4"; ml="v4" ;;
        v4) repo="v4"; ml="v4" ;;
        v3) repo="v3"; ml="v3" ;;
        *) printf '[cachyos]\nInclude = /etc/pacman.d/cachyos-mirrorlist\n'; return 0 ;;
    esac
    printf '[cachyos-%s]\nInclude = /etc/pacman.d/cachyos-%s-mirrorlist\n\n[cachyos-core-%s]\nInclude = /etc/pacman.d/cachyos-%s-mirrorlist\n\n[cachyos-extra-%s]\nInclude = /etc/pacman.d/cachyos-%s-mirrorlist\n\n[cachyos]\nInclude = /etc/pacman.d/cachyos-mirrorlist\n' \
        "$repo" "$ml" "$repo" "$ml" "$repo" "$ml"
}

cachy_repo_config() {
    local isa="$1" block
    block="$(cachy_repo_block "$isa")"
    CACHY_BLOCK="$block" awk '
        BEGIN { block=ENVIRON["CACHY_BLOCK"]; done=0 }
        /^Architecture = x86_64/ { print "Architecture = auto"; next }
        /^\[/ && $0 != "[options]" && !done { print block; print ""; done=1 }
        { print }
        END { if (!done) { print ""; print block } }
    ' "$PACMAN_CONF"
}

ensure_cachy_repos() {
    (( CACHY )) || return 0
    cachy_repo_enabled && return 0

    local isa
    isa="$(cachy_isa_level)"
    if (( DRY_RUN )); then
        info "dry-run: подключил бы CachyOS репозитории ($isa)"
        return 0
    fi

    if ! pacman-key --list-keys "$CACHY_KEY" >/dev/null 2>&1; then
        run_root pacman-key --recv-keys "$CACHY_KEY" --keyserver keyserver.ubuntu.com \
            || die "не удалось получить ключ CachyOS"
        run_root pacman-key --lsign-key "$CACHY_KEY" || die "не удалось подписать ключ CachyOS"
    fi

    local p missing=0
    for p in "${CACHY_BOOTSTRAP_PKGS[@]}"; do
        pacman -Qq "$p" >/dev/null 2>&1 || missing=1
    done
    if (( missing )); then
        run_root pacman -U --noconfirm "${CACHY_BOOTSTRAP_URLS[@]}" \
            || die "не удалось установить keyring/mirrorlist CachyOS"
    fi

    local tmp
    tmp="$(mktemp)"
    cachy_repo_config "$isa" > "$tmp"

    run_root cp -a "$PACMAN_CONF" "$PACMAN_CONF.bak.$(date +%Y%m%d-%H%M%S)" \
        || die "не удалось сделать бэкап $PACMAN_CONF"
    run_root tee "$PACMAN_CONF" < "$tmp" >/dev/null || die "не удалось записать $PACMAN_CONF"
    rm -f "$tmp"
    info "CachyOS репозитории подключены ($isa)"
}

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

is_cachy_package() {
    local p
    [[ "$1" == linux-cachyos* ]] && return 0
    for p in "${CACHY_EXTRA_PKGS[@]}"; do
        [[ "$1" == "$p" ]] && return 0
    done
    return 1
}

validate_official_packages() {
    local -a pkgs=("$@") missing=()
    local p
    for p in "${pkgs[@]}"; do
        if (( CACHY )) && is_cachy_package "$p" && ! cachy_repo_enabled; then
            continue
        fi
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

installed_kernel_names() {
    pacman -Qq 2>/dev/null | grep -E '^linux(-cachyos.*|-zen|-lts|-hardened)?$' || true
}

systemd_boot_has_kernel() {
    local entry k
    local -a kernels=()
    mapfile -t kernels < <(installed_kernel_names)
    ((${#kernels[@]})) || return 0
    for entry in /boot/loader/entries/*.conf; do
        [[ -f "$entry" ]] || continue
        for k in "${kernels[@]}"; do
            grep -qE "(vmlinuz|initramfs)-$k(\.img)?([[:space:]]|$)" "$entry" && return 0
        done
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
        systemd_boot_has_kernel \
            || warn "systemd-boot: записи для установленного ядра не найдены; создайте её вручную в /boot/loader/entries"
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
        _field "Официальные пакеты" "${#pkgs[@]}"
        _package_list "${pkgs[@]}"
        return 0
    fi
    (( SKIP_PACKAGES )) && return 0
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
        _field "32-битные пакеты" "${#pkgs[@]}"
        _package_list "${pkgs[@]}"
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
        _field "AUR-пакеты" "${#pkgs[@]}"
        _package_list "${pkgs[@]}"
        return 0
    fi
    (( SKIP_PACKAGES )) && return 0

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
    if [[ -d "$old_dir" && -n "$old_pkgs" && "$old_pkgs" != "(niri tree)" ]] \
       && command -v stow >/dev/null 2>&1; then
        # shellcheck disable=SC2086
        stow_deploy unstow "$old_dir" "$HOME" "$BACKUP_ROOT" $old_pkgs || true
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

stow_backup_conflict() {
    local source="$1" rel="$2" target="$3" bk="$4"
    local dst="$target/$rel"
    [[ -e "$dst" || -L "$dst" ]] || return 0

    if [[ -L "$dst" ]]; then
        local dest_real source_real
        dest_real="$(readlink -f "$dst" 2>/dev/null || true)"
        source_real="$(readlink -f "$source" 2>/dev/null || true)"
        [[ -n "$dest_real" && "$dest_real" == "$source_real" ]] && return 0
    fi

    if (( DRY_RUN )); then
        log "${C_YELLOW}dry-run:${C_RESET} резервная копия $dst -> $bk/$rel"
        return 0
    fi

    mkdir -p "$bk/$(dirname "$rel")"
    mv "$dst" "$bk/$rel"
    STOW_BACKED_UP=1
}

stow_deploy() {
    local mode="$1" dir="$2" target="$3" backup_root="$4"; shift 4
    local -a pkgs=("$@")
    command -v stow >/dev/null 2>&1 || die "GNU Stow не установлен (пакет stow)"
    [[ -d "$dir" ]] || die "каталог не найден: $dir"
    [[ -d "$target" ]] || die "целевой каталог не найден: $target"

    if ((${#pkgs[@]} == 0)); then
        mapfile -t pkgs < <(find "$dir" -maxdepth 1 -mindepth 1 -type d ! -name '.*' ! -name 'installer' -printf '%f\n' | sort)
    fi

    local bk="$backup_root/stow-$(date +%F_%H%M%S)"
    local -a stow_args=(--no-folding -d "$dir" -t "$target")
    local p rel dirpath f
    STOW_BACKED_UP=0

    for p in "${pkgs[@]}"; do
        [[ -d "$dir/$p" ]] || continue

        if [[ "$mode" == "unstow" ]]; then
            if (( DRY_RUN )); then
                stow -n -v "${stow_args[@]}" -D "$p"
            else
                run stow "${stow_args[@]}" -D "$p" || warn "не удалось удалить ссылки пакета $p"
            fi
            continue
        fi

        while IFS= read -r -d '' dirpath; do
            rel="${dirpath#"$dir/$p"/}"
            [[ "$rel" == "$dirpath" || -z "$rel" ]] && continue
            if [[ -L "$target/$rel" ]]; then
                stow_backup_conflict "$dirpath" "$rel" "$target" "$bk"
            fi
        done < <(find "$dir/$p" -mindepth 1 -type d -print0)

        while IFS= read -r -d '' f; do
            rel="${f#"$dir/$p"/}"
            stow_backup_conflict "$f" "$rel" "$target" "$bk"
        done < <(find "$dir/$p" -type f -print0)

        if (( DRY_RUN )); then
            stow -n -v "${stow_args[@]}" -R "$p"
        else
            run stow "${stow_args[@]}" -R "$p" || {
                (( STOW_BACKED_UP )) && err "конфликты сохранены в $bk"
                die "Stow не смог развернуть пакет $p"
            }
        fi
    done

    if (( STOW_BACKED_UP )); then
        info "резервные копии конфликтов: $bk"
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
    if (( DRY_RUN )) && [[ ! -d "$ENV_DIR" ]]; then
        info "dry-run: worktree $BRANCH ещё не создан, развёртывание пропущено"
        info "dry-run: пакеты: ${pkgs[*]}"
        return 0
    fi
    stow_deploy deploy "$ENV_DIR" "$HOME" "$BACKUP_ROOT" "${pkgs[@]}" \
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

apply_language_configs() {
    local mono vars conf
    mono="$(language_font_mono)"
    vars="{
  \"font_mono\": \"$mono\"
}"
    write_managed_file "$HOME/.config/matugen/vars.json" "$vars"
    conf="<?xml version=\"1.0\"?>
<!DOCTYPE fontconfig SYSTEM \"fonts.dtd\">
<fontconfig>
  <alias binding=\"same\">
    <family>sans-serif</family>
    <prefer><family>Noto Sans</family></prefer>
    <default><family>DejaVu Sans</family></default>
  </alias>
  <alias binding=\"same\">
    <family>monospace</family>
    <prefer><family>$mono</family></prefer>
    <default><family>Noto Sans Mono</family></default>
  </alias>
</fontconfig>"
    write_managed_file "$HOME/.config/fontconfig/conf.d/60-dotfiles-language.conf" "$conf"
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
    apply_language_configs
}

configure_nvidia_system() {
    [[ " ${GPU_PROFILES[*]} " == *" nvidia "* ]] || return 0
    (( SKIP_PACKAGES )) && return 0
    local nvidia_opts="options nvidia_drm modeset=1"
    case "$NVIDIA_DRIVER_KIND" in
        open|closed) nvidia_opts+=" fbdev=1" ;;
        legacy) [[ "$NVIDIA_LEGACY_SERIES" == "580" ]] && nvidia_opts+=" fbdev=1" ;;
    esac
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
            _section "Монитор $name"
            for i in "${!resolutions[@]}"; do _option "$((i + 1))" "$default_idx" "${resolutions[$i]}"; done
            while true; do
                read -r -p "$(_prompt "Разрешение [$default_idx], s — пропустить:")" answer || true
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
            for i in "${!refreshes[@]}"; do
                _option "$((i + 1))" 1 "${refreshes[$i]} Гц"
            done
            while true; do
                read -r -p "$(_prompt 'Частота [1]:')" answer || true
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

update_wallpapers() {
    local dir="$WALLPAPERS_DIR"
    if [[ ! -d "$dir/.git" ]]; then
        warn "$dir уже существует, но это не git-репозиторий; обновление пропущено"
        return 1
    fi
    if [[ -n "$(git -C "$dir" status --porcelain --untracked-files=no 2>/dev/null)" ]]; then
        warn "в $dir есть локальные изменения; обновление пропущено"
        return 1
    fi
    if (( DRY_RUN )); then
        info "dry-run: обновил бы обои в $dir из origin/main"
        return 0
    fi
    local branch
    branch="$(git -C "$dir" symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
    if [[ "$branch" != "main" ]]; then
        if ! git -C "$dir" checkout main >/dev/null 2>&1; then
            warn "не удалось переключить $dir на ветку main"
            return 1
        fi
    fi
    if ! git -C "$dir" fetch --quiet origin main; then
        warn "не удалось получить обновления обоев из origin"
        return 1
    fi
    if ! git -C "$dir" merge --ff-only --quiet origin/main; then
        warn "обои не обновлены: локальная ветка main разошлась с origin/main"
        return 1
    fi
    info "обои обновлены: $dir"
}

run_wallpapers_only() {
    if [[ -d "$WALLPAPERS_DIR" ]]; then
        update_wallpapers
    else
        ensure_wallpapers
    fi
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

remove_gnome() {
    local -a targets=(
        gdm
        gnome-shell
        gnome-control-center
        gnome-tweaks
        extension-manager
        gnome-shell-extension-appindicator
        gnome-shell-extension-blur-my-shell
        gnome-shell-extension-compiz-windows-effect-git
        gnome-shell-extension-dash-to-dock
        xdg-desktop-portal-gnome
    )
    local -a installed=()
    local p
    for p in "${targets[@]}"; do
        pacman -Qq "$p" >/dev/null 2>&1 && installed+=("$p")
    done
    if ((${#installed[@]} == 0)); then
        info "компоненты GNOME не найдены — сносить нечего"
        return 0
    fi
    if (( DRY_RUN )); then
        info "dry-run: снёс бы GNOME: ${installed[*]}"
        return 0
    fi
    info "Удаляю GNOME-компоненты: ${installed[*]}"
    run_root systemctl disable gdm.service >/dev/null 2>&1 || true
    run_root pacman -Rns --noconfirm "${installed[@]}" || warn "не удалось удалить часть GNOME"
    if pacman -Qq sddm >/dev/null 2>&1; then
        run_root systemctl enable --force sddm.service || warn "не удалось включить sddm"
    fi
}

configure_sddm() {
    local conf_dir="/etc/sddm.conf.d"
    local conf_file="$conf_dir/10-dotfiles-theme.conf"
    local content
    content="[Theme]
Current=sddm-astronaut-theme

[General]
Numlock=on"
    if (( DRY_RUN )); then
        info "dry-run: записал бы $conf_file (тема sddm-astronaut-theme)"
        return 0
    fi
    pacman -Qq sddm >/dev/null 2>&1 || return 0
    run_root mkdir -p "$conf_dir" || { warn "не удалось создать $conf_dir"; return 0; }
    printf '%s\n' "$content" | sudo tee "$conf_file" >/dev/null \
        || warn "не удалось записать $conf_file"
}

configure_services() {
    (( SKIP_PACKAGES )) && return 0
    if (( DRY_RUN )); then info "dry-run: включил бы NetworkManager, bluetooth, sddm, pipewire и zsh"; return 0; fi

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
    if pacman -Qq sddm >/dev/null 2>&1; then
        run_root systemctl enable --force sddm.service || warn "не удалось включить sddm"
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

_download_field_text() {
    local total="$1"; shift
    local -a new=("$@")
    local already preview max=10 word="новых"
    (( total == 0 )) && { printf 'не требуются'; return; }
    if ((${#new[@]} == 0)); then
        printf 'ничего %s все %d уже установлены' "$UI_SEP" "$total"
        return;
    fi
    already=$((total - ${#new[@]}))
    preview="${new[*]:0:max}"
    ((${#new[@]} > max)) && preview+=" … и ещё $((${#new[@]} - max))"
    ((${#new[@]} == 1)) && word="новый"
    printf '%d %s' "${#new[@]}" "$word"
    (( already > 0 )) && printf ', %d уже установлено' "$already"
    printf ': %s' "$preview"
}

print_plan() {
    local -a official aur multilib
    mapfile -t official < <(build_official_list)
    mapfile -t aur < <(build_aur_list)
    mapfile -t multilib < <(build_multilib_list)

    _section "План установки"
    _field "Окружение" "$(branch_status "$BRANCH")"
    _field "Профиль" "$PROFILE"
    _field "Язык" "${DOTFILES_LANG:-$(detect_default_language)} ($(language_font_mono))"
    _field "GPU" "${GPU_PROFILES[*]} (основной: $GPU_PRIMARY)"
    if [[ -n "$NVIDIA_DRIVER_PKG" ]]; then _field "NVIDIA" "$(nvidia_driver_label)"; fi
    if (( SKIP_PACKAGES )); then
        _field "Пакеты" "установка пропущена (--skip-packages)"
    else
        if multilib_enabled; then _field "multilib" "включён"; else _field "multilib" "будет включён"; fi
        _field "Пакеты" "репозитории ${#official[@]} ${UI_SEP} AUR ${#aur[@]} ${UI_SEP} 32-бит ${#multilib[@]}"
        local -A installed=()
        local p
        while IFS= read -r p; do [[ -n "$p" ]] && installed["$p"]=1; done < <(pacman -Qq 2>/dev/null || true)
        local -a new_official=() new_aur=() new_multilib=()
        for p in "${official[@]}"; do [[ -n "${installed[$p]:-}" ]] || new_official+=("$p"); done
        for p in "${aur[@]}"; do [[ -n "${installed[$p]:-}" ]] || new_aur+=("$p"); done
        for p in "${multilib[@]}"; do [[ -n "${installed[$p]:-}" ]] || new_multilib+=("$p"); done
        _field "Скачать (репо)" "$(_download_field_text "${#official[@]}" "${new_official[@]}")"
        _field "Скачать (AUR)" "$(_download_field_text "${#aur[@]}" "${new_aur[@]}")"
        _field "Скачать (32-бит)" "$(_download_field_text "${#multilib[@]}" "${new_multilib[@]}")"
    fi
    if graphical_session_available; then
        local -a displays=()
        mapfile -t displays < <(read_monitors 2>/dev/null | cut -f1 | sort -u)
        if ((${#displays[@]})); then _field "Мониторы" "${displays[*]}"; else _field "Мониторы" "будут настроены после входа в сессию"; fi
    else
        _field "Мониторы" "после входа в графическую сессию (--monitor-only)"
    fi
    if [[ -d "$WALLPAPERS_DIR" ]]; then _field "Обои" "$WALLPAPERS_DIR (уже есть)"; else _field "Обои" "github.com/kudryashalex367-create/wallpapers (загрузка)"; fi
    if (( REMOVE_GNOME )); then _field "GNOME" "будет удалён (останется Nautilus) и включён SDDM"; fi
    if (( DRY_RUN )); then
        _field "Лог" "не создаётся (dry-run)"
    else
        _field "Лог" "$LOG_FILE"
    fi

    if (( DRY_RUN )); then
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
    _field "Списки пакетов" "в логе"

    if (( ! ASSUME_YES )); then
        log ""
        if ! _confirm "Выполнить установку?" y; then
            info "отменено"
            exit 0
        fi
    fi
}

print_summary() {
    if (( DRY_RUN )); then
        _section "DRY RUN завершён"
    elif (( FAILED > 0 )); then
        _section "Завершено с ошибками"
    else
        _section "${C_GREEN}Готово${C_RESET}"
    fi
    if ((${#STEP_RESULTS[@]})); then
        local entry status name sec icon color
        for entry in "${STEP_RESULTS[@]}"; do
            IFS='|' read -r status name sec <<<"$entry"
            case "$status" in
                ok)   icon="$UI_OK";   color="$C_GREEN" ;;
                skip) icon="$UI_SKIP"; color="$C_YELLOW" ;;
                *)    icon="$UI_FAIL"; color="$C_RED" ;;
            esac
            log "  ${color}${icon}${C_RESET} ${name} ${C_DIM}${UI_SEP} ${sec}${C_RESET}"
        done
        _rule
    fi
    if (( DRY_RUN )); then _field "Режим" "изменения не вносились"; fi
    local done_label="Выполнено"
    if (( DRY_RUN )); then done_label="Запланировано"; fi
    _field "Время" "$(_elapsed_since "$TOTAL_START")"
    _field "$done_label" "${C_GREEN}$DONE${C_RESET} ${UI_SEP} Пропущено: ${C_YELLOW}$SKIPPED${C_RESET} ${UI_SEP} Ошибки: ${C_RED}$FAILED${C_RESET}"
    _field "Окружение" "$(branch_status "$BRANCH") ${UI_SEP} $PROFILE"
    _field "Язык" "${DOTFILES_LANG:-$(detect_default_language)} ($(language_font_mono))"
    _field "GPU" "${GPU_PROFILES[*]} (основной: $GPU_PRIMARY)"
    if [[ -n "$NVIDIA_DRIVER_PKG" ]]; then _field "NVIDIA" "$(nvidia_driver_label)"; fi
    if (( ! DRY_RUN )); then _field "Лог" "$LOG_FILE"; fi
    if (( NETWORK_MANAGER_CONFLICT )); then
        _field "Сеть" "NetworkManager включён, но найден iwd/systemd-networkd — проверьте конфликт"
    fi
    if (( MONITORS_DEFERRED )); then
        _field "Следующий шаг" "после входа в графическую сессию:"
        info "$REPO_DIR/setup.sh --monitor-only"
    fi
    if [[ -d "$BACKUP_SESSION" ]]; then _field "Бэкапы" "$BACKUP_SESSION"; fi
    _rule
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
    if (( DRY_RUN )); then step_done "подготовка конфигов запланирована"
    else step_done "конфиги окружения готовы"; fi

    step "Настройка мониторов"
    if ! graphical_session_available; then
        die "нет графической сессии: запустите --monitor-only из Mango/Niri/Hyprland"
    fi
    configure_monitors || die "не удалось получить режимы мониторов"
    if (( DRY_RUN )); then step_done "настройка мониторов запланирована"
    else step_done "мониторы настроены"; fi

    step "Сохранение состояния"
    MONITORS_DEFERRED=0
    save_state
    if (( DRY_RUN )); then step_done "сохранение состояния запланировано"
    else step_done "состояние сохранено"; fi

    print_summary
}

main() {
    parse_args "$@"
    TOTAL_START=$(_now)
    STEP=0; DONE=0; SKIPPED=0; FAILED=0; PROCESSED=0
    init_logging
    _banner
    preflight
    ensure_tty_console_font
    load_state

    if (( WALLPAPERS_ONLY )); then
        run_wallpapers_only || exit 1
        exit 0
    fi
    if (( MONITOR_ONLY )); then
        run_monitor_only
        exit 0
    fi

    choose_branch
    choose_profile
    choose_cachy
    choose_language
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
        ensure_cachy_repos
        run_root_quiet "Обновление системы и multilib" pacman -Syu --noconfirm \
            || die "pacman -Syu завершился с ошибкой"
        if (( DRY_RUN )); then step_done "система: обновление и multilib запланированы"
        else step_done "система обновлена, multilib включён"; fi
    fi

    step "Официальные пакеты"
    install_official
    install_multilib
    if (( ! SKIP_PACKAGES && ! DRY_RUN )); then refresh_bootloader; fi
    if (( SKIP_PACKAGES )); then
        step_skip "установка официальных пакетов пропущена (--skip-packages)"
    else
        if (( DRY_RUN )); then step_done "официальные пакеты: установка запланирована"
        else step_done "официальные пакеты установлены"; fi
    fi

    step "AUR-пакеты"
    install_aur
    if (( SKIP_PACKAGES )); then
        step_skip "установка AUR-пакетов пропущена (--skip-packages)"
    else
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
        step_skip "системная настройка GPU пропущена (--skip-packages)"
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
    if (( REMOVE_GNOME )); then remove_gnome; fi
    configure_sddm
    configure_services
    if (( SKIP_PACKAGES )); then
        step_skip "настройка сервисов пропущена (--skip-packages)"
    else
        if (( DRY_RUN )); then step_done "сервисы: настройка запланирована"
        else step_done "сервисы настроены"; fi
    fi

    save_state
    print_summary
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    _missing_functions=()
    for _fn in install_official install_aur deploy_branch configure_monitors \
               maybe_configure_monitors configure_services print_summary main; do
        declare -F "$_fn" >/dev/null 2>&1 || _missing_functions+=("$_fn")
    done
    if ((${#_missing_functions[@]})); then
        if [[ -z "${DOTFILES_SETUP_REEXEC:-}" && -f "$REPO_DIR/setup.sh" ]]; then
            export DOTFILES_SETUP_REEXEC=1
            sleep 0.2
            exec bash "$REPO_DIR/setup.sh" "$@"
        fi
        printf 'setup.sh: файл прочитан не полностью (%s). Запустите установщик ещё раз.\n' \
            "${_missing_functions[*]}" >&2
        exit 1
    fi
    main "$@"
fi
