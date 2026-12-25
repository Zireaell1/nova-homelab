#!/usr/bin/env bash
#
# One-line status values for fastfetch's `command` modules.
# Reads only local files and local tools.
#
#   fastfetch-status.sh storage           / 41% · immich 41% · backup 17%
#   fastfetch-status.sh backup DIR        ok, 6h ago · offsite ok
#   fastfetch-status.sh ups NAME          online · 100% · 42 min
#   fastfetch-status.sh updates DIR       3 pending (1 security) · reboot needed
#   fastfetch-status.sh containers DIR    24/25 running · frigate down · immich unhealthy
#   fastfetch-status.sh vms DIR           dev-vm 3.10 GiB / 8.00 GiB (nothing while no VM runs: fastfetch then drops the line)
#
# DIR is the Alloy textfile directory (*.prom), for containers the Quadlet directory.
# Missing data prints "unknown", never an error.
#
# ==============================================================================
# Commands used in this script:
#
# * df --output=target,pcent           : Usage of every real filesystem (tmpfs, overlays, /boot left out).
# * awk on *.prom                      : Reads single metric values written by the backup and updates collectors.
# * upsc NAME ups.status ...           : NUT's read-only client: on line / on battery, charge, runtime.
# * podman ps --format ...             : Names and health of the running containers, compared with the *.container files.
# ==============================================================================

set -u

GREEN=$'\e[32m'
RED=$'\e[91m'
YELLOW=$'\e[93m'
RESET=$'\e[0m'

# metric FILE NAME [LABELS]: value of a metric line, empty if missing.
metric() {
    [ -r "$1" ] || return 0
    awk -v m="$2${3:-}" '$1 == m { print $2; exit }' "$1"
}

# ago EPOCH: "6h ago" / "35m ago" / "2d ago".
ago() {
    local s=$(($(date +%s) - ${1%.*}))
    if [ "$s" -lt 3600 ]; then
        echo "$((s / 60))m ago"
    elif [ "$s" -lt 172800 ]; then
        echo "$((s / 3600))h ago"
    else
        echo "$((s / 86400))d ago"
    fi
}

storage() {
    df -x tmpfs -x devtmpfs -x efivarfs -x overlay -x squashfs --output=target,pcent 2>/dev/null |
        awk -v green="$GREEN" -v red="$RED" -v yellow="$YELLOW" -v reset="$RESET" '
            NR > 1 && $1 !~ "^/boot" {
                name = $1; sub(".*/", "", name); if (name == "") name = "/"
                pct = $2 + 0
                col = pct >= 95 ? red : (pct >= 80 ? yellow : green)
                printf "%s%s %s%s%s", (n++ ? " · " : ""), name, col, $2, reset
            }
            END { print "" }'
}

backup() {
    local dir=$1 ok last sync verify out
    ok=$(metric "$dir/homelab_backup.prom" homelab_backup_success)
    last=$(metric "$dir/homelab_backup.prom" homelab_backup_last_run_timestamp_seconds)
    sync=$(metric "$dir/homelab_backup.prom" homelab_backup_cloud_sync_success)
    verify=$(metric "$dir/homelab_backup_verify.prom" homelab_backup_verify_success)
    if [ -z "$ok" ] || [ -z "$last" ]; then
        echo "unknown"
        return
    fi
    if [ "$ok" != "1" ]; then
        out="${RED}FAILED${RESET}, $(ago "$last")"
    elif [ $(($(date +%s) - ${last%.*})) -gt 93600 ]; then
        out="${YELLOW}$(ago "$last")${RESET}"
    else
        out="${GREEN}ok${RESET}, $(ago "$last")"
    fi
    if [ "$sync" = "0" ]; then
        out+=" · ${RED}B2 sync failed${RESET}"
    elif [ "$verify" = "1" ]; then
        out+=" · offsite ok"
    elif [ "$verify" = "0" ]; then
        out+=" · ${YELLOW}offsite stale${RESET}"
    fi
    echo "$out"
}

ups() {
    local status charge runtime out
    if ! command -v upsc >/dev/null 2>&1; then
        echo "unknown"
        return
    fi
    status=$(upsc "$1" ups.status 2>/dev/null)
    charge=$(upsc "$1" battery.charge 2>/dev/null)
    runtime=$(upsc "$1" battery.runtime 2>/dev/null)
    case "$status" in
        "") echo "unknown"; return ;;
        *OB*) out="${RED}on battery${RESET}" ;;
        *OL*) out="${GREEN}online${RESET}" ;;
        *) out="$status" ;;
    esac
    [[ " $status " == *" RB "* ]] && out+=" · ${YELLOW}replace battery${RESET}"
    [ -n "$charge" ] && out+=" · ${charge%.*}%"
    [ -n "$runtime" ] && out+=" · $((${runtime%.*} / 60)) min"
    echo "$out"
}

updates() {
    local file="$1/homelab_updates.prom" all sec reboot out
    all=$(metric "$file" homelab_updates_pending '{severity="all"}')
    sec=$(metric "$file" homelab_updates_pending '{severity="security"}')
    reboot=$(metric "$file" homelab_updates_reboot_required)
    if [ -z "$all" ]; then
        echo "unknown"
        return
    fi
    if [ "$all" = "0" ]; then out="${GREEN}up to date${RESET}"; else out="$all pending"; fi
    [ -n "$sec" ] && [ "$sec" != "0" ] && out+=" (${YELLOW}$sec security${RESET})"
    [ "$reboot" = "1" ] && out+=" · ${YELLOW}reboot needed${RESET}"
    echo "$out"
}

# problem COLOUR WORD NAME...: " · frigate down", or " · 5 down" when there are more than three.
problem() {
    local colour=$1 word=$2 names
    shift 2
    [ $# -gt 0 ] || return 0
    if [ $# -gt 3 ]; then names=$#; else names=$(printf '%s, ' "$@"); names=${names%, }; fi
    printf ' · %s%s %s%s' "$colour" "$names" "$word" "$RESET"
}

containers() {
    local running name count total=0 down=() unhealthy=()
    if ! running=$(timeout 3 podman ps --format '{{.Names}} {{.Status}}' 2>/dev/null); then
        echo "unknown"
        return
    fi
    for name in "$1"/*.container; do
        [ -e "$name" ] || continue
        name=$(basename "$name" .container)
        total=$((total + 1))
        case "$(grep "^$name " <<<"$running")" in
            "") down+=("$name") ;;
            *"(unhealthy)"*) unhealthy+=("$name") ;;
        esac
    done
    count="$((total - ${#down[@]}))/$total"
    [ $((${#down[@]} + ${#unhealthy[@]})) -eq 0 ] && count="$GREEN$count$RESET"
    echo "$count running$(problem "$RED" down "${down[@]}")$(problem "$YELLOW" unhealthy "${unhealthy[@]}")"
}

vms() {
    [ -r "$1/homelab_vm.prom" ] || return 0
    awk -F'[{}" ]+' '
        function size(b) { return b < 1024 ^ 3 ? sprintf("%.2f MiB", b / 1024 ^ 2) : sprintf("%.2f GiB", b / 1024 ^ 3) }
        /^homelab_vm_up/ && $4 == 1 { up[$3] = 1 }
        /^homelab_vm_memory_bytes/ { used[$3] = $4 }
        /^homelab_vm_memory_limit_bytes/ { limit[$3] = $4 }
        END { for (vm in up) printf "%s%s %s / %s", (n++ ? " · " : ""), vm, size(used[vm]), size(limit[vm]) }' "$1/homelab_vm.prom"
}

case "${1:-}" in
    storage) storage ;;
    backup) backup "${2:?textfile dir}" ;;
    ups) ups "${2:?ups name}" ;;
    updates) updates "${2:?textfile dir}" ;;
    containers) containers "${2:?quadlet dir}" ;;
    vms) vms "${2:?textfile dir}" ;;
    *) echo "usage: $0 storage | backup DIR | ups NAME | updates DIR | containers DIR | vms DIR" >&2; exit 2 ;;
esac
