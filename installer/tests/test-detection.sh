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
check_eq "ru font" "$(language_font_mono)" "FiraCode Nerd Font"
check_eq "ru font package" "$(language_packages)" "ttf-firacode-nerd"
DOTFILES_LANG=en
check_eq "en font" "$(language_font_mono)" "JetBrainsMono Nerd Font"
check_eq "en font package" "$(language_packages)" ""
DOTFILES_LANG=""
ASSUME_YES=1 STATE_LANGUAGE=ru choose_language
check_eq "language from state" "$DOTFILES_LANG" "ru"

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
