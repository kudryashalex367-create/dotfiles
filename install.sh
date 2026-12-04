#!/usr/bin/env bash
# Разворачивание пакетов dotfiles через GNU Stow.
#
#   ./install.sh [--dry-run] [--dir DIR] [--target DIR] [--backup-root DIR] [пакеты...]
#   ./install.sh --unstow [--dir DIR] [--target DIR] [пакеты...]
#
# По умолчанию пакеты берутся из каталогов верхнего уровня этого репозитория.
# Конфликтующие файлы не удаляются: они переносятся в backup-root.
set -euo pipefail

DRY_RUN=0
[[ "${DOTFILES_DRY_RUN:-0}" == "1" ]] && DRY_RUN=1
UNSTOW=0
DOTFILES_DIR=""
TARGET="$HOME"
BACKUP_ROOT="${DOTFILES_BACKUP_ROOT:-$HOME/dotfiles-backup}"
PKGS=()

usage() {
    cat <<'EOF'
Использование: ./install.sh [опции] [пакеты...]

Опции:
  --dry-run              показать действия, ничего не менять
  --unstow               удалить ссылки выбранных пакетов
  --dir DIR              каталог с пакетами (по умолчанию — каталог install.sh)
  --target DIR           куда разворачивать (по умолчанию $HOME)
  --backup-root DIR      каталог резервных копий (по умолчанию ~/dotfiles-backup)
  -h, --help             эта справка

Без списка пакетов разворачиваются все каталоги верхнего уровня.
EOF
}

while (($#)); do
    case "$1" in
        --dry-run) DRY_RUN=1; shift ;;
        --unstow) UNSTOW=1; shift ;;
        --dir) DOTFILES_DIR="${2:-}"; [[ -n "$DOTFILES_DIR" ]] || { echo "install.sh: для --dir нужен каталог" >&2; exit 2; }; shift 2 ;;
        --target) TARGET="${2:-}"; [[ -n "$TARGET" ]] || { echo "install.sh: для --target нужен каталог" >&2; exit 2; }; shift 2 ;;
        --backup-root) BACKUP_ROOT="${2:-}"; [[ -n "$BACKUP_ROOT" ]] || { echo "install.sh: для --backup-root нужен каталог" >&2; exit 2; }; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        --) shift; PKGS+=("$@"); break ;;
        -*) echo "install.sh: неизвестная опция: $1" >&2; usage >&2; exit 2 ;;
        *) PKGS+=("$1"); shift ;;
    esac
done

if [[ -z "$DOTFILES_DIR" ]]; then
    DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi
if [[ ! -d "$DOTFILES_DIR" ]]; then
    echo "install.sh: каталог не найден: $DOTFILES_DIR" >&2
    exit 1
fi
if [[ ! -d "$TARGET" ]]; then
    echo "install.sh: целевой каталог не найден: $TARGET" >&2
    exit 1
fi
if ! command -v stow >/dev/null 2>&1; then
    echo "install.sh: GNU Stow не установлен (пакет stow)" >&2
    exit 1
fi

if ((${#PKGS[@]} == 0)); then
    mapfile -t PKGS < <(find "$DOTFILES_DIR" -maxdepth 1 -mindepth 1 -type d ! -name '.*' ! -name 'installer' -printf '%f\n' | sort)
fi

BK="$BACKUP_ROOT/stow-$(date +%F_%H%M%S)"
BACKED_UP=0

backup_conflict() {
    local source="$1" rel="$2" dst="$TARGET/$rel"
    [[ -e "$dst" || -L "$dst" ]] || return 0

    if [[ -L "$dst" ]]; then
        local dest_real source_real
        dest_real="$(readlink -f "$dst" 2>/dev/null || true)"
        source_real="$(readlink -f "$source" 2>/dev/null || true)"
        [[ -n "$dest_real" && "$dest_real" == "$source_real" ]] && return 0
    fi

    if (( DRY_RUN )); then
        printf 'dry-run: резервная копия %s -> %s/%s\n' "$dst" "$BK" "$rel"
        return 0
    fi

    mkdir -p "$BK/$(dirname "$rel")"
    mv "$dst" "$BK/$rel"
    BACKED_UP=1
}

stow_args=(--no-folding -d "$DOTFILES_DIR" -t "$TARGET")

for p in "${PKGS[@]}"; do
    [[ -d "$DOTFILES_DIR/$p" ]] || continue

    if (( UNSTOW )); then
        if (( DRY_RUN )); then
            stow -n -v "${stow_args[@]}" -D "$p"
        else
            stow "${stow_args[@]}" -D "$p" || {
                echo "install.sh: не удалось удалить ссылки пакета $p" >&2
                exit 1
            }
        fi
        continue
    fi

    # Сначала убираем конфликты на уровне файлов, затем каталоги-симлинки.
    while IFS= read -r -d '' dir; do
        rel="${dir#"$DOTFILES_DIR/$p"/}"
        [[ "$rel" == "$dir" || -z "$rel" ]] && continue
        if [[ -L "$TARGET/$rel" ]]; then
            backup_conflict "$dir" "$rel"
        fi
    done < <(find "$DOTFILES_DIR/$p" -mindepth 1 -type d -print0)

    while IFS= read -r -d '' f; do
        rel="${f#"$DOTFILES_DIR/$p"/}"
        backup_conflict "$f" "$rel"
    done < <(find "$DOTFILES_DIR/$p" -type f -print0)

    if (( DRY_RUN )); then
        stow -n -v "${stow_args[@]}" -R "$p"
    else
        stow "${stow_args[@]}" -R "$p" || {
            echo "install.sh: Stow не смог развернуть пакет $p" >&2
            (( BACKED_UP )) && echo "install.sh: конфликты сохранены в $BK" >&2
            exit 1
        }
    fi
done

if (( BACKED_UP )); then
    echo "готово (резервные копии конфликтов: $BK)"
else
    echo "готово"
fi
