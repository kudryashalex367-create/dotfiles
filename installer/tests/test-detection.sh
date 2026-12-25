#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
FIX="$ROOT/installer/tests/fixtures"
# shellcheck disable=SC1091
source "$ROOT/setup.sh"

fails=0
check_eq() {
    local name="$1" got="$2" want="$3"
    if [[ "$got" == "$want" ]]; then
        printf 'ok   %s\n' "$name"
    else
        printf 'FAIL %s (got: %s, want: %s)\n' "$name" "$got" "$want" >&2
        fails=$((fails + 1))
    fi
}

check_gpu() {
    local fixture="$1" virt="$2" want="$3"
    DOTFILES_TEST_PCI="$FIX/$fixture" DOTFILES_TEST_VIRT="$virt" detect_gpu
    check_eq "$fixture" "${GPU_PROFILES[*]}" "$want"
}

check_gpu amd.tsv 0 "amd"
check_gpu intel.tsv 0 "intel"
check_gpu qemu-virtio.tsv 1 "qemu"
check_gpu hybrid-amd-nvidia.tsv 0 "amd nvidia"

DOTFILES_TEST_PCI="$FIX/nvidia-turing.tsv" DOTFILES_TEST_VIRT=0 detect_gpu
NVIDIA_DRIVER_OVERRIDE=open resolve_nvidia_driver
check_eq "nvidia turing -> open" "$NVIDIA_DRIVER_PKG/$NVIDIA_DRIVER_AUR" "nvidia-open-dkms/0"

DOTFILES_TEST_PCI="$FIX/nvidia-turing.tsv" DOTFILES_TEST_VIRT=0 detect_gpu
NVIDIA_DRIVER_OVERRIDE=closed resolve_nvidia_driver
check_eq "nvidia turing -> closed" "$NVIDIA_DRIVER_PKG/$NVIDIA_DRIVER_AUR" "nvidia-dkms/0"

DOTFILES_TEST_PCI="$FIX/nvidia-pascal.tsv" DOTFILES_TEST_VIRT=0 detect_gpu
NVIDIA_DRIVER_OVERRIDE=580 resolve_nvidia_driver
check_eq "nvidia pascal -> 580" "$NVIDIA_DRIVER_PKG/$NVIDIA_DRIVER_AUR" "nvidia-580xx-dkms/1"

for pair in \
    "nvidia-turing.tsv:nvidia-dkms/0" \
    "nvidia-pascal.tsv:nvidia-580xx-dkms/1" \
    "nvidia-maxwell.tsv:nvidia-580xx-dkms/1" \
    "nvidia-kepler.tsv:nvidia-470xx-dkms/1" \
    "nvidia-legacy.tsv:nvidia-390xx-dkms/1"; do
    fixture="${pair%%:*}"
    want="${pair#*:}"
    DOTFILES_TEST_PCI="$FIX/$fixture" DOTFILES_TEST_VIRT=0 detect_gpu
    NVIDIA_DRIVER_OVERRIDE="" ASSUME_YES=1 resolve_nvidia_driver
    check_eq "nvidia default $fixture" "$NVIDIA_DRIVER_PKG/$NVIDIA_DRIVER_AUR" "$want"
done

DOTFILES_LANG=ru
check_eq "ru official list has no firacode" "$(build_official_list | grep -c '^ttf-firacode-nerd$' || true)" "0"
DOTFILES_LANG=""
ASSUME_YES=1 STATE_LANGUAGE=ru choose_language
check_eq "language from state" "$DOTFILES_LANG" "ru"

lang_tmp="$(mktemp -d)"
old_home="$HOME"; old_backup="$BACKUP_SESSION"; old_dry="$DRY_RUN"; old_log="$LOG_FILE"
HOME="$lang_tmp"
BACKUP_SESSION="$lang_tmp/backup"
DRY_RUN=0
LOG_FILE=/dev/null
mkdir -p "$lang_tmp/.config/matugen" "$lang_tmp/.config/fontconfig/conf.d"
printf '{\n  "font_mono": "Iosevka Nerd Font"\n}\n' > "$lang_tmp/.config/matugen/vars.json"
printf '<fontconfig/>\n' > "$lang_tmp/.config/fontconfig/conf.d/60-dotfiles-language.conf"
apply_language_configs >/dev/null 2>&1 || true
check_eq "custom font preserved" "$(grep -c 'Iosevka Nerd Font' "$lang_tmp/.config/matugen/vars.json")" "1"
check_eq "obsolete fontconfig removed" "$([[ -e "$lang_tmp/.config/fontconfig/conf.d/60-dotfiles-language.conf" ]] && echo exists || echo gone)" "gone"
printf '{\n  "font_mono": "FiraCode Nerd Font"\n}\n' > "$lang_tmp/.config/matugen/vars.json"
apply_language_configs >/dev/null 2>&1 || true
check_eq "legacy fira code migrated" "$(grep -c 'JetBrainsMono Nerd Font' "$lang_tmp/.config/matugen/vars.json")" "1"
rm -f "$lang_tmp/.config/matugen/vars.json"
apply_language_configs >/dev/null 2>&1 || true
check_eq "missing font default" "$(grep -c 'JetBrainsMono Nerd Font' "$lang_tmp/.config/matugen/vars.json")" "1"
HOME="$old_home"; BACKUP_SESSION="$old_backup"; DRY_RUN="$old_dry"; LOG_FILE="$old_log"
rm -rf "$lang_tmp"

ID=cachyos ID_LIKE=arch
check_eq "cachyos is arch family" "$(is_arch_family && echo yes)" "yes"
ID=debian ID_LIKE=""
check_eq "debian is not arch family" "$(is_arch_family && echo yes || echo no)" "no"

tmp_conf="$(mktemp)"
printf '[options]\nArchitecture = x86_64\n\n[core]\nInclude = /etc/pacman.d/mirrorlist\n' > "$tmp_conf"
PACMAN_CONF="$tmp_conf"
check_eq "cachy repo disabled" "$(cachy_repo_enabled && echo yes || echo no)" "no"
cachy_conf="$(cachy_repo_config v3)"
check_eq "cachy v3 block" "$(grep -c '^\[cachyos-extra-v3\]$' <<< "$cachy_conf")" "1"
check_eq "cachy architecture auto" "$(grep -c '^Architecture = auto$' <<< "$cachy_conf")" "1"
printf '[options]\n[cachyos-v3]\nInclude = /etc/pacman.d/cachyos-v3-mirrorlist\n' > "$tmp_conf"
check_eq "cachy repo enabled" "$(cachy_repo_enabled && echo yes || echo no)" "yes"
check_eq "cachy repo silent skip" "$(CACHY=1 DRY_RUN=1 ensure_cachy_repos 2>&1)" ""
CACHY=0; ASSUME_YES=1; choose_cachy
check_eq "cachy repo auto selected" "$CACHY" "1"
printf '[options]\n[core]\n' > "$tmp_conf"
CACHY=0; ASSUME_YES=1; choose_cachy
check_eq "cachy assume yes default" "$CACHY" "0"
CACHY=1; ASSUME_YES=0; choose_cachy
check_eq "cachy flag kept" "$CACHY" "1"
rm -f "$tmp_conf"

pacman() { return 1; }
CACHY=1
check_eq "cachy kernel requested" "$(kernel_packages | tr '\n' ' ')" "linux-cachyos linux-cachyos-headers "
CACHY=0
check_eq "zen kernel default" "$(kernel_packages | tr '\n' ' ')" "linux-zen linux-zen-headers "
pacman() { [[ "$1" == "-Qq" ]] && printf 'linux-cachyos\n'; return 0; }
check_eq "cachy kernel already installed" "$(kernel_packages)" ""
unset -f pacman
CACHY=0

DOTFILES_TEST_PCI="$FIX/qemu-virtio.tsv" DOTFILES_TEST_VIRT=1 detect_gpu
check_eq "qemu venus/virtio" "$GPU_VIRTIO" "1"

DOTFILES_TEST_DISPLAYS="$FIX/monitors.tsv"
check_eq "monitor fixture parses" "$(read_monitors | wc -l)" "5"

DRY_RUN=1
ASSUME_YES=1
BRANCH=main
out="$(configure_monitors 2>&1)"
check_eq "monitor config mango" "$(grep -c 'monitor_rule=name:\^DP-1\$,width:1920,height:1080,refresh:144' <<< "$out")" "1"
check_eq "monitor config second" "$(grep -c 'monitor_rule=name:\^HDMI-A-1\$,width:3840,height:2160,refresh:120' <<< "$out")" "1"

if (( fails > 0 )); then
    printf '%s checks failed\n' "$fails" >&2
    exit 1
fi
echo "all detection checks passed"
