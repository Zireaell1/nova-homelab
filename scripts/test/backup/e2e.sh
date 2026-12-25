#!/usr/bin/env bash
#
# End-to-end test of the nightly backup, from snapshot to restore.
#
# Renders the backup role's real scripts, runs them with real restic and rclone against a temp
# directory ("B2" is a plain local folder), then restores with the real nova_restore.yml (which
# installs and runs homelab-restore) and compares every restored file with its source (content,
# mode, size). systemctl, podman and mountpoint are stand-ins from shims/: nothing on the machine
# running the test is touched. Everything runs as the user running the test (no root, as on
# Nova); the restore runs as the real transient user unit where a user manager runs (CI), else
# through shims/systemd-run.
# restic is the real one, behind a shim that can kill a run halfway (scenario 10) or fail the prune (15).
#
#   scripts/test/backup/e2e.sh            # needs restic, rclone, jq, flock, ansible-playbook
#   E2E_KEEP=1 scripts/test/backup/e2e.sh # keep the work directory for a look afterwards
#
# Exit 0 when every check passes. Each check prints one `ok` / `FAIL` line.

set -Eeuo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/backup-e2e.XXXXXX")
export E2E_WORK="$WORK"

PASS=0
FAIL=0

cleanup() {
    local log
    if [ "$FAIL" -gt 0 ] && [ "${GITHUB_ACTIONS:-}" = "true" ]; then
        for log in "$WORK"/*.log "$WORK"/diff.txt; do
            [ -f "$log" ] || continue
            echo "::group::$(basename "$log")"
            tail -n 120 "$log"
            echo "::endgroup::"
        done
    fi
    if [ "${E2E_KEEP:-0}" = "1" ] || [ "$FAIL" -gt 0 ]; then
        echo "# work directory kept: $WORK"
    else
        rm -rf "$WORK"
    fi
}
trap cleanup EXIT

# ------------------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------------------
ok()   { PASS=$((PASS + 1)); echo "ok   $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "FAIL $*"; }
check() { local what="$1"; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }
section() { echo; echo "# $*"; }

# metric NAME [FILE]: the value of an unlabelled metric in a .prom file.
metric() {
    awk -v m="$1" '$1 == m { print $2 }' "${2:-$WORK/metrics/homelab_backup.prom}"
}

# summary LOG TEXT: the run's last line (the stage summary) contains TEXT.
summary() { grep -E 'Backup (routine completed|finished with errors)' "$WORK/$1" | tail -n 1 | grep -qF -- "$2"; }

# Runs ansible-playbook from the work directory (no repo ansible.cfg: no vault, no inventory).
playbook() {
    (cd "$WORK" && ANSIBLE_ROLES_PATH="$ROOT/ansible/roles" ANSIBLE_STDOUT_CALLBACK=default \
        ANSIBLE_LOCALHOST_WARNING=false ANSIBLE_INVENTORY_UNPARSED_WARNING=false \
        ansible-playbook -i "$WORK/inventory" -e "work=$WORK" -e "homelab_user=$(id -un)" -e "homelab_uid=$(id -u)" -e "@$HERE/vars.yml" "$@")
}

render() {
    playbook "$HERE/render.yml" "$@" > "$WORK/render.log" 2>&1 \
        || { cat "$WORK/render.log"; echo "render failed"; exit 1; }
}

# backup LOG: one nightly run; its exit code is left in RC. In its own process group, so a test
# can SIGTERM the run (and its restic) the way systemd stops a unit, without hitting this script.
backup() {
    RC=0
    setsid -w "$WORK/bin/homelab-backup.sh" > "$WORK/$1" 2>&1 || RC=$?
}

verify() {
    RC=0
    "$WORK/bin/homelab-verify-backup.sh" > "$WORK/$1" 2>&1 || RC=$?
}

snapshots() { restic -r "$WORK/repo" snapshots --json 2>/dev/null | jq length; }
# The newest snapshot's ID. "No new snapshot" is checked with this, not with a count: retention keeps
# one snapshot per day, so a same-day snapshot can replace another and leave the count unchanged.
latest() { restic -r "$WORK/repo" snapshots --json latest 2>/dev/null | jq -r '.[0].short_id // "none"'; }

# A file listing of a directory tree (names + sizes + content hashes), to prove it was not touched.
fingerprint() { (cd "$1" && find . -type f -print0 | sort -z | xargs -0 sha256sum); }

# downtime_from_log: first stop to the last service being up again (`start` returned).
downtime_from_log() {
    awk '/ stop /{ if (!s) s=$1 } / done-start /{ e=$1 } END { if (s && e) printf "%d\n", int(e) - int(s); else print -1 }' \
        "$WORK/systemctl.log"
}

downtime_close() {
    [ "$2" -ge 0 ] && [ "$1" -ge $(($2 - 1)) ] && [ "$1" -le $(($2 + 1)) ]
}

latest_restore() { find "$WORK/mnt/restore" -mindepth 1 -maxdepth 1 | sort | tail -n 1; }

# restore_and_compare REPO TARGETS PATH...: make nova_restore (TARGETS empty = all), then compare
# what came back with the source PATHs; every other target path must not have come back.
restore_and_compare() {
    local repo="$1" targets="$2" before dest label p
    shift 2
    label="restore ${targets:-all} from $repo"
    sleep 1 # restore folders are named by the second
    before=$(find "$WORK/mnt/restore" -mindepth 1 -maxdepth 1 | wc -l)
    playbook "$ROOT/ansible/playbooks/nova_restore.yml" \
        -e "restore_repo=$repo" -e "restore_targets=$targets" -e restore_wait=true "${RESTORE_RUNNER[@]}" \
        > "$WORK/restore-$repo.log" 2>&1 \
        || { bad "$label ran (see restore-$repo.log)"; return; }
    ok "$label ran"
    check "$label: RESTORE-INFO.txt says it finished with exit 0" \
        grep -q "^finished: .*(exit 0)$" "$(latest_restore)/RESTORE-INFO.txt"
    check "$label made one new folder" \
        test "$(find "$WORK/mnt/restore" -mindepth 1 -maxdepth 1 | wc -l)" -eq $((before + 1))
    dest=$(find "$WORK/mnt/restore" -mindepth 1 -maxdepth 1 | sort | tail -n 1)
    python3 "$HERE/tree_digest.py" "${EXCLUDES[@]}" "$@" > "$WORK/expected.txt"
    python3 "$HERE/tree_digest.py" --root "$dest" "${EXCLUDES[@]}" "$@" > "$WORK/restored.txt"
    if diff -u "$WORK/expected.txt" "$WORK/restored.txt" > "$WORK/diff.txt"; then
        ok "$label: every file identical to its source (content, size, mode)"
    else
        bad "$label differs from the source (diff.txt)"
        head -20 "$WORK/diff.txt"
    fi
    for p in "${PATHS[@]}"; do
        case " $* " in *" $p "*) continue ;; esac
        check "$label: $(basename "$p") (not asked for) is absent" test ! -e "$dest$p"
    done
    for p in "${EXCLUDED_SAMPLES[@]}"; do
        case "$p" in "$D/homeassistant/"*) [[ " $* " == *" $D/homeassistant "* ]] || continue ;;
                     "$D/vaultwarden/"*) [[ " $* " == *" $D/vaultwarden "* ]] || continue ;; esac
        check "$label: excluded ${p#"$D"/} is absent" test ! -e "$dest$p"
    done
    check "$label: RESTORE-INFO.txt written" test -s "$dest/RESTORE-INFO.txt"

    # The markers come back with every restore, from the same snapshot as the data.
    local repo_url="$WORK/repo" snap
    [ "$repo" = "b2" ] && repo_url="rclone:$WORK/b2/homelab"
    snap=$(restic -r "$repo_url" snapshots --json latest 2>/dev/null | jq -r '.[0].short_id')
    check "$label: canary.txt restored, the snapshot's own" \
        test "$(cat "$dest$WORK/backups/canary.txt" 2>/dev/null)" \
             = "$(restic -r "$repo_url" dump latest "$WORK/backups/canary.txt" 2>/dev/null)"
    check "$label: versions.txt restored" grep -q "e2e-container" "$dest$WORK/backups/versions.txt"
    check "$label: RESTORE.md restored" grep -q "^# Restoring " "$dest$WORK/backups/RESTORE.md"
    check "$label: ...and copied to the folder's top with the folder filled in" \
        bash -c "grep -q 'cp -a $dest/' '$dest/RESTORE.md' && ! grep -q '<time>' '$dest/RESTORE.md'"
    check "$label: RESTORE-INFO.txt names snapshot $snap" grep -q "^from: *$snap " "$dest/RESTORE-INFO.txt"
}

# ------------------------------------------------------------------------------
# Setup
# ------------------------------------------------------------------------------
for tool in restic rclone jq flock python3 ansible-playbook; do
    command -v "$tool" > /dev/null || { echo "missing: $tool"; exit 2; }
done
echo "# restic $(restic version | awk '{print $2}'), rclone $(rclone version | awk 'NR==1 {print $2}')"
echo "# work: $WORK"

mkdir -p "$WORK"/{bin,run,metrics,backups,config,mnt/restore,b2,devices}
cp "$HERE"/shims/* "$WORK/bin/"
chmod +x "$WORK"/bin/*
export PATH="$WORK/bin:$PATH"
export XDG_RUNTIME_DIR="$WORK/run"

# The restore runs as a transient user unit. With a user manager running (CI enables linger) it is
# the real one; without (a container, a sandbox) the stand-in from shims/ runs it in the foreground.
RESTORE_RUNNER=()
USER_SYSTEMD=0
if [ -S "/run/user/$(id -u)/bus" ]; then
    USER_SYSTEMD=1
else
    RESTORE_RUNNER=(-e "restore_systemd_run=$WORK/bin/systemd-run")
    echo "# no user systemd running: the restore unit is emulated (shims/systemd-run)"
fi

printf 'localhost ansible_connection=local ansible_python_interpreter=%s\nnova ansible_connection=local ansible_python_interpreter=%s\n' \
    "$(command -v python3)" "$(command -v python3)" > "$WORK/inventory"

# Data: the shapes a real backup meets (nested dirs, spaces, unicode, a symlink, an empty dir,
# modes, a binary file, files that must be excluded).
D="$WORK/data"
mkdir -p "$D/homeassistant/.storage" "$D/homeassistant/.cache" "$D/vaultwarden/icon_cache" \
    "$D/vaultwarden/attachments/empty dir" "$D/immich/library/2026/11" "$D/immich/backups" "$D/git/nova.git"
echo '{"version": 1}' > "$D/homeassistant/.storage/core.config_entries"
echo "automation: !include automations.yaml" > "$D/homeassistant/configuration.yaml"
echo "log line" > "$D/homeassistant/home-assistant.log"
echo "old log" > "$D/homeassistant/home-assistant.log.1"
echo "cache" > "$D/homeassistant/.cache/blob"
head -c 300000 /dev/urandom > "$D/vaultwarden/db.sqlite3"
chmod 600 "$D/vaultwarden/db.sqlite3"
echo "icon" > "$D/vaultwarden/icon_cache/x.png"
echo "attachment" > "$D/vaultwarden/attachments/file with spaces.txt"
head -c 2000000 /dev/urandom > "$D/immich/library/2026/11/IMG_0001.jpg"
echo "zdjęcie" > "$D/immich/library/2026/11/żółw ąę.txt"
ln -s IMG_0001.jpg "$D/immich/library/2026/11/latest.jpg"
echo "SELECT 1;" | gzip > "$D/immich/backups/immich-db-backup-1.sql.gz"
echo "ref: refs/heads/main" > "$D/git/nova.git/HEAD"
chmod 750 "$D/git/nova.git"

PATHS=("$D/homeassistant" "$D/vaultwarden" "$D/immich/library" "$D/immich/backups" "$D/git")
EXCLUDES=(--exclude "$D/homeassistant/home-assistant.log*" --exclude "$D/homeassistant/.cache"
    --exclude "$D/vaultwarden/icon_cache")
EXCLUDED_SAMPLES=("$D/homeassistant/home-assistant.log" "$D/homeassistant/home-assistant.log.1"
    "$D/homeassistant/.cache/blob" "$D/vaultwarden/icon_cache/x.png")

# Same password nova_restore.yml writes from vault_backup_restic_password (vars.yml).
echo "e2e-not-a-secret" > "$WORK/restic.pass"
chmod 600 "$WORK/restic.pass"
export RESTIC_PASSWORD_FILE="$WORK/restic.pass"
restic init -q -r "$WORK/repo"
mkdir -p "$WORK/devices/alice/cloud" "$WORK/devices/alice/local"
restic init -q -r "$WORK/devices/alice/cloud/pc"
restic init -q -r "$WORK/devices/alice/local/pc"

render

# ------------------------------------------------------------------------------
section "1. A normal night"
# ------------------------------------------------------------------------------
E2E_SLOW_START=3 backup run1.log
check "backup exits 0" test "$RC" -eq 0
check "metric homelab_backup_success = 1" test "$(metric homelab_backup_success)" = 1
check "metric homelab_backup_cloud_sync_success = 1" test "$(metric homelab_backup_cloud_sync_success)" = 1
check "metric homelab_backup_services_down = 0" test "$(metric homelab_backup_services_down)" = 0
check "one snapshot in the local repository" test "$(snapshots)" -eq 1
check "the last line sums up every stage as ok" \
    summary run1.log "snapshot ok · check ok · B2 homelab ok · B2 devices ok · prune ok"
check "B2 holds the same repository (config byte-equal)" cmp -s "$WORK/repo/config" "$WORK/b2/homelab/config"
check "B2 holds the cloud-tier device repo" test -f "$WORK/b2/devices/alice/cloud/pc/config"
check "B2 does not hold the local-tier device repo" test ! -e "$WORK/b2/devices/alice/local"
check "the snapshot contains canary.txt" bash -c "restic -r '$WORK/repo' ls latest | grep -qx '$WORK/backups/canary.txt'"
check "the snapshot contains versions.txt" bash -c "restic -r '$WORK/repo' ls latest | grep -qx '$WORK/backups/versions.txt'"
check "the snapshot contains RESTORE.md" bash -c "restic -r '$WORK/repo' ls latest | grep -qx '$WORK/backups/RESTORE.md'"
check "RESTORE.md has a section and the table row for every target" \
    bash -c "g=\$(restic -r '$WORK/repo' dump latest '$WORK/backups/RESTORE.md'); for t in homeassistant vaultwarden immich restic; do grep -qx \"### \$t\" <<< \"\$g\" && grep -q \"^| \$t |\" <<< \"\$g\" || exit 1; done"
check "the snapshot leaves out the excludes" bash -c "! restic -r '$WORK/repo' ls latest | grep -qE 'home-assistant.log|/.cache|icon_cache'"
check "the canary in the snapshot is this run's start time" \
    test "$(restic -r "$WORK/repo" dump latest "$WORK/backups/canary.txt")" = "$(cat "$WORK/backups/canary.txt")"

# Both stop: true services stopped before the snapshot and started after it.
SNAP_TIME=$(restic -r "$WORK/repo" snapshots --json latest | jq -r '.[0].time' | xargs -I{} date -d {} +%s.%N)
LAST_STOP=$(awk '/ stop /{t=$1} END{print t}' "$WORK/systemctl.log")
FIRST_START=$(awk '/ start /{print $1; exit}' "$WORK/systemctl.log")
check "homeassistant and vaultwarden were stopped" \
    bash -c "grep -q 'stop homeassistant.service' '$WORK/systemctl.log' && grep -q 'stop vaultwarden.service' '$WORK/systemctl.log'"
check "both were started again" \
    bash -c "grep -q 'start homeassistant.service' '$WORK/systemctl.log' && grep -q 'start vaultwarden.service' '$WORK/systemctl.log'"
check "the snapshot was taken after the last stop and before the first start" \
    python3 -c "import sys; s,a,b=map(float,sys.argv[1:]); sys.exit(0 if a < s < b else 1)" "$SNAP_TIME" "$LAST_STOP" "$FIRST_START"
DOWNTIME=$(metric homelab_backup_services_downtime_seconds)
check "metric homelab_backup_services_downtime_seconds ($DOWNTIME s) = first stop to last start ($(downtime_from_log) s, ±1)" \
    downtime_close "$DOWNTIME" "$(downtime_from_log)"
check "...and covers both slow starts (at least 6 s)" test "$DOWNTIME" -ge 6

verify verify1.log
check "verify exits 0 (canary read back from B2, fresh)" test "$RC" -eq 0
check "metric homelab_backup_verify_success = 1" \
    test "$(metric homelab_backup_verify_success "$WORK/metrics/homelab_backup_verify.prom")" = 1

restore_and_compare local "" "${PATHS[@]}"
restore_and_compare b2 "" "${PATHS[@]}"

# ------------------------------------------------------------------------------
section "2. A second night with changes"
# ------------------------------------------------------------------------------
echo "changed" >> "$D/homeassistant/configuration.yaml"
head -c 500000 /dev/urandom > "$D/immich/library/2026/11/IMG_0002.jpg"
rm "$D/vaultwarden/attachments/file with spaces.txt"
sleep 1
backup run2.log
check "backup exits 0" test "$RC" -eq 0
check "B2 identity guard passed (no 'DIFFERENT repository')" bash -c "! grep -q DIFFERENT '$WORK/run2.log'"
check "B2 copy has the same snapshots as the local repo" \
    test "$(restic -r "rclone:$WORK/b2/homelab" snapshots --json 2>/dev/null | jq length)" -eq "$(snapshots)"
restore_and_compare b2 "" "${PATHS[@]}"
restore_and_compare local "vaultwarden" "$D/vaultwarden"
restore_and_compare b2 "immich,restic" "$D/immich/library" "$D/immich/backups" "$D/git"

# ------------------------------------------------------------------------------
section "3. A service refuses to stop"
# ------------------------------------------------------------------------------
: > "$WORK/systemctl.log"
BEFORE=$(latest)
E2E_FAIL_STOP=vaultwarden.service backup run3.log
check "backup exits non-zero" test "$RC" -ne 0
check "metric homelab_backup_success = 0" test "$(metric homelab_backup_success)" = 0
check "no snapshot was taken with a service still running" test "$(latest)" = "$BEFORE"
check "homeassistant (already stopped) was started again" grep -q 'start homeassistant.service' "$WORK/systemctl.log"
check "metric homelab_backup_services_down = 0" test "$(metric homelab_backup_services_down)" = 0
check "metric homelab_backup_services_downtime_seconds counts that stop too" \
    downtime_close "$(metric homelab_backup_services_downtime_seconds)" "$(downtime_from_log)"

# ------------------------------------------------------------------------------
section "4. A service that was already stopped stays stopped"
# ------------------------------------------------------------------------------
: > "$WORK/systemctl.log"
E2E_INACTIVE=vaultwarden.service backup run4.log
check "backup exits 0" test "$RC" -eq 0
check "vaultwarden was neither stopped nor started" bash -c "! grep -qE '(stop|start) vaultwarden.service' '$WORK/systemctl.log'"

# ------------------------------------------------------------------------------
section "5. B2 holds a different repository"
# ------------------------------------------------------------------------------
mv "$WORK/b2/homelab" "$WORK/b2/homelab.real"
restic init -q -r "$WORK/b2/homelab"
cp -r "$WORK/b2/homelab" "$WORK/b2-other.before"
backup run5.log
check "backup exits non-zero" test "$RC" -ne 0
check "metric homelab_backup_b2_repo_mismatch = 1" test "$(metric homelab_backup_b2_repo_mismatch)" = 1
check "the other repository on B2 was not touched" diff -r -q "$WORK/b2-other.before" "$WORK/b2/homelab"
check "the summary names the refused homelab sync" summary run5.log "B2 homelab REFUSED (B2 holds another repository)"
rm -rf "$WORK/b2/homelab" "$WORK/b2-other.before"
mv "$WORK/b2/homelab.real" "$WORK/b2/homelab"

# ------------------------------------------------------------------------------
section "6. Over the B2 quota"
# ------------------------------------------------------------------------------
render -e backup_b2_quota_bytes=1000
backup run6.log
check "backup exits non-zero" test "$RC" -ne 0
check "metric homelab_backup_quota_exceeded = 1" test "$(metric homelab_backup_quota_exceeded)" = 1
check "the local snapshot was still taken" grep -q "snapshot .* saved" "$WORK/run6.log"
check "nothing was synced" bash -c "! grep -q 'Syncing external device' '$WORK/run6.log'"
check "the summary names the quota" summary run6.log "B2 homelab skipped (over quota) · B2 devices skipped (over quota)"
render

# ------------------------------------------------------------------------------
section "7. An unreadable file"
# ------------------------------------------------------------------------------
if [ "$(id -u)" -eq 0 ]; then
    echo "skip (running as root: every file is readable)"
else
    echo "secret" > "$D/vaultwarden/unreadable"
    chmod 000 "$D/vaultwarden/unreadable"
    backup run7.log
    check "backup exits 0 (snapshot saved, file skipped)" test "$RC" -eq 0
    check "metric homelab_backup_incomplete = 1" test "$(metric homelab_backup_incomplete)" = 1
    check "the summary says incomplete" summary run7.log "snapshot incomplete · check ok"
    rm -f "$D/vaultwarden/unreadable"
fi

# ------------------------------------------------------------------------------
section "8. Verify notices a stale offsite copy"
# ------------------------------------------------------------------------------
render -e backup_canary_max_age=1
sleep 2
verify verify8.log
check "verify exits non-zero" test "$RC" -ne 0
check "metric homelab_backup_verify_success = 0" \
    test "$(metric homelab_backup_verify_success "$WORK/metrics/homelab_backup_verify.prom")" = 0
render

# ------------------------------------------------------------------------------
section "9. A second run while one holds the lock"
# ------------------------------------------------------------------------------
exec 8> "$WORK/run/homelab-backup.lock"
flock -n 8
backup run9.log
check "exits 0 without doing anything" bash -c "[ $RC -eq 0 ] && grep -q 'holds the lock' '$WORK/run9.log'"
BEFORE_RESTORES=$(find "$WORK/mnt/restore" -mindepth 1 -maxdepth 1 | wc -l)
check "homelab-restore refuses while the backup holds the lock" \
    bash -c "! '$WORK/bin/homelab-restore' --wait vaultwarden > '$WORK/restore9.log' 2>&1 && grep -q 'nightly backup is running' '$WORK/restore9.log'"
check "...and made no folder" \
    test "$(find "$WORK/mnt/restore" -mindepth 1 -maxdepth 1 | wc -l)" -eq "$BEFORE_RESTORES"
check "...unless --force" "$WORK/bin/homelab-restore" --force --wait vaultwarden > "$WORK/restore9b.log" 2>&1
exec 8>&-

# ------------------------------------------------------------------------------
section "10. The run is killed halfway through the snapshot (systemctl stop, shutdown, timeout)"
# ------------------------------------------------------------------------------
: > "$WORK/systemctl.log"
BEFORE=$(latest)
head -c 40000000 /dev/urandom > "$D/vaultwarden/big.bin"
E2E_KILL_SNAPSHOT=1 backup run10.log
check "the kill landed during the snapshot" test -s "$WORK/kill.log"
check "backup exits non-zero" test "$RC" -ne 0
check "metric homelab_backup_success = 0" test "$(metric homelab_backup_success)" = 0
check "no half snapshot was saved" test "$(latest)" = "$BEFORE"
check "the summary shows where the run stopped" summary run10.log "snapshot FAILED · check not run · B2 homelab not run"
check "both stopped services were started again" \
    bash -c "grep -q 'start homeassistant.service' '$WORK/systemctl.log' && grep -q 'start vaultwarden.service' '$WORK/systemctl.log'"
check "metric homelab_backup_services_down = 0" test "$(metric homelab_backup_services_down)" = 0
check "the repository is still sound (restic check)" restic -r "$WORK/repo" check -q
backup run10b.log
check "the next night runs normally" test "$RC" -eq 0
check "...and its snapshot has the file that was cut off" \
    bash -c "restic -r '$WORK/repo' ls latest | grep -qx '$D/vaultwarden/big.bin'"
rm -f "$D/vaultwarden/big.bin"
backup run10c.log

# ------------------------------------------------------------------------------
section "10b. GitHub stops answering while the mirrors update"
# ------------------------------------------------------------------------------
RC=0
timeout 20 "$WORK/bin/homelab-git-sync.sh" > "$WORK/git10a.log" 2>&1 || RC=$?
check "a working mirror: exits 0" test "$RC" -eq 0
RC=0
E2E_HANG_GIT=1 timeout 20 "$WORK/bin/homelab-git-sync.sh" > "$WORK/git10b.log" 2>&1 || RC=$?
check "a hung one is cut off (the script ends by itself, exit 1)" test "$RC" -eq 1
check "...and counts as failed" \
    grep -qx 'homelab_git_mirror_success{repo="one.git"} 0' "$WORK/metrics/homelab_git_mirror.prom"

# ------------------------------------------------------------------------------
section "11. B2 cannot be reached"
# ------------------------------------------------------------------------------
fingerprint "$WORK/b2" > "$WORK/b2.before"
render -e "backup_rclone_target=e2e-missing-remote:bucket"
backup run11.log
check "backup exits non-zero" test "$RC" -ne 0
SAVED=$(sed -n 's/^snapshot \([0-9a-f]*\) saved$/\1/p' "$WORK/run11.log")
check "the local snapshot was still taken" \
    test -n "$SAVED" -a "$(latest)" = "$SAVED"
check "metric homelab_backup_success = 1 (the local backup is fine)" test "$(metric homelab_backup_success)" = 1
check "metric homelab_backup_cloud_sync_success = 0" test "$(metric homelab_backup_cloud_sync_success)" = 0
check "the sync refused to run blind" grep -q "not syncing blind" "$WORK/run11.log"
check "the summary names B2 as not reachable" summary run11.log "B2 homelab FAILED (B2 not reachable) · B2 devices FAILED"
render
fingerprint "$WORK/b2" > "$WORK/b2.after"
check "nothing on B2 changed" cmp -s "$WORK/b2.before" "$WORK/b2.after"
backup run11b.log
check "B2 back: the next night syncs again" test "$RC" -eq 0

# ------------------------------------------------------------------------------
section "12. The local repository is damaged (a data pack lost)"
# ------------------------------------------------------------------------------
PACK=$(find "$WORK/repo/data" -type f | sort | head -n 1)
PACK_REL=${PACK#"$WORK/repo/"}
mv "$PACK" "$WORK/lost-pack"
fingerprint "$WORK/b2/homelab" > "$WORK/b2.before"
backup run12.log
check "backup exits non-zero" test "$RC" -ne 0
check "metric homelab_backup_success = 0" test "$(metric homelab_backup_success)" = 0
check "restic check caught it" grep -q "Repository check failed" "$WORK/run12.log"
check "the damaged repository was not synced over B2" grep -q "Skipping the homelab repo sync" "$WORK/run12.log"
check "the summary names the check and the skipped sync" summary run12.log "check FAILED · B2 homelab skipped (local stage failed)"
check "no prune on the damaged repository" summary run12.log "prune skipped (local stage failed)"
check "B2 still holds the lost pack" test -f "$WORK/b2/homelab/$PACK_REL"
fingerprint "$WORK/b2/homelab" > "$WORK/b2.after"
check "nothing in B2's homelab copy changed" cmp -s "$WORK/b2.before" "$WORK/b2.after"
restore_and_compare b2 "" "${PATHS[@]}"
rclone copy "$WORK/b2/homelab/$PACK_REL" "$(dirname "$PACK")" 2>/dev/null
backup run12b.log
check "pack copied back from B2 with rclone: the next night is clean" test "$RC" -eq 0

# ------------------------------------------------------------------------------
section "13. homelab-restore on its own (as on Nova, without the repo)"
# ------------------------------------------------------------------------------
TOOL="$WORK/bin/homelab-restore"
check "--list shows the snapshots and the targets" \
    bash -c "'$TOOL' --list > '$WORK/restore13.log' 2>&1 && grep -q '$(latest)' '$WORK/restore13.log' && grep -q '^Targets: homeassistant vaultwarden immich restic$' '$WORK/restore13.log'"
check "--list --repo b2 reads the B2 copy" "$TOOL" --list --repo b2 > "$WORK/restore13b.log" 2>&1
BEFORE_RESTORES=$(find "$WORK/mnt/restore" -mindepth 1 -maxdepth 1 | wc -l)
check "an unknown target is refused" \
    bash -c "! '$TOOL' nosuch > '$WORK/restore13c.log' 2>&1 && grep -q 'unknown target nosuch' '$WORK/restore13c.log'"
check "an unknown snapshot is refused" \
    bash -c "! '$TOOL' --snapshot deadbeef vaultwarden > '$WORK/restore13d.log' 2>&1"
check "...and neither made a folder" \
    test "$(find "$WORK/mnt/restore" -mindepth 1 -maxdepth 1 | wc -l)" -eq "$BEFORE_RESTORES"
sleep 1
check "a,b as one argument and --wait: restores, exit 0" \
    "$TOOL" --wait vaultwarden,restic > "$WORK/restore13e.log" 2>&1
DEST=$(latest_restore)
check "...both targets came back" test -d "$DEST$D/vaultwarden" -a -d "$DEST$D/git"
check "...nothing else did" test ! -e "$DEST$D/homeassistant"
check "...RESTORE-INFO.txt has started, finished (exit 0) and size" \
    bash -c "cat '$DEST/RESTORE-INFO.txt' | grep -c -E '^(started|finished|size): ' | grep -qx 3"
check "...the folder is yours only (0700)" test "$(stat -c %a "$DEST")" = 700
check "...the restic cache went to restore_cache" test -d "$WORK/restore-cache"
if [ "$USER_SYSTEMD" -eq 0 ]; then
    sleep 1
    check "without --wait it starts the unit and returns" \
        bash -c "'$TOOL' vaultwarden > '$WORK/restore13f.log' 2>&1 && grep -q 'Follow: journalctl --user -u homelab-restore -f' '$WORK/restore13f.log'"
    check "...as homelab-restore, with the same command (systemd-run.log)" \
        bash -c "tail -n 1 '$WORK/systemd-run.log' | grep -q -- '--user --unit=homelab-restore .* --run $WORK/mnt/restore/'"
fi
# The same tool rendered for another owner: sudo (root) or a second account is refused.
sed 's/^OWNER_UID=.*/OWNER_UID=99999/' "$TOOL" > "$WORK/bin/homelab-restore-other"
chmod 0700 "$WORK/bin/homelab-restore-other"
check "it refuses to run as another user (sudo)" \
    bash -c "! '$WORK/bin/homelab-restore-other' --list > '$WORK/restore13g.log' 2>&1 && grep -q 'without sudo' '$WORK/restore13g.log'"

# ------------------------------------------------------------------------------
section "14. Following RESTORE.md puts a target back"
# ------------------------------------------------------------------------------
GUIDE="$DEST/RESTORE.md"
echo "changed after the backup" > "$D/vaultwarden/attachments/file with spaces.txt"
echo "stray" > "$D/vaultwarden/db.sqlite3-wal"
awk '$0 == "### vaultwarden" { f = 1; next } f && /^```sh$/ { c = 1; next } c && /^```$/ { exit } c' "$GUIDE" \
    > "$WORK/guide-vaultwarden.sh"
check "the guide's vaultwarden block stops, moves aside, copies back, relabels, starts" \
    bash -c "grep -c -E '^(systemctl --user stop vaultwarden|test -e .* && mv -T |cp -a |restorecon -RF |systemctl --user start vaultwarden)' '$WORK/guide-vaultwarden.sh' | grep -qx 5"
: > "$WORK/systemctl.log"
check "running it exits 0" bash -e "$WORK/guide-vaultwarden.sh"
check "...the live folder is now exactly the restored one" diff -r "$DEST$D/vaultwarden" "$D/vaultwarden"
check "...the stray -wal is gone from it (replaced, not merged)" test ! -e "$D/vaultwarden/db.sqlite3-wal"
check "...the old folder is kept as .before-restore, stray file included" \
    test -f "$D/vaultwarden.before-restore/db.sqlite3-wal"
check "...vaultwarden was stopped before and started after" \
    bash -c "grep -q 'stop vaultwarden' '$WORK/systemctl.log' && grep -q 'start vaultwarden' '$WORK/systemctl.log'"
check "...and relabelled" grep -qx -- "-RF $D/vaultwarden" "$WORK/restorecon.log"
check "a second run stops at the move (an old .before-restore is in the way), live data untouched" \
    bash -c "! bash -e '$WORK/guide-vaultwarden.sh' > /dev/null 2>&1 && diff -r '$DEST$D/vaultwarden' '$D/vaultwarden' > /dev/null"
rm -rf "$D/vaultwarden.before-restore"

# ------------------------------------------------------------------------------
section "15. The prune fails, the backup still counts"
# ------------------------------------------------------------------------------
sleep 1
E2E_FAIL_PRUNE=1 backup run15.log
SAVED=$(sed -n 's/^snapshot \([0-9a-f]*\) saved$/\1/p' "$WORK/run15.log")
check "backup exits 0 (so the verify still runs)" test "$RC" -eq 0
check "the snapshot was taken" test -n "$SAVED" -a "$(latest)" = "$SAVED"
check "B2 got it" \
    bash -c "restic -r 'rclone:$WORK/b2/homelab' snapshots --json 2>/dev/null | jq -e --arg s '$SAVED' 'map(.short_id) | index(\$s) != null' > /dev/null"
check "metric homelab_backup_success = 1" test "$(metric homelab_backup_success)" = 1
check "metric homelab_backup_cloud_sync_success = 1" test "$(metric homelab_backup_cloud_sync_success)" = 1
check "metric homelab_backup_prune_success = 0" test "$(metric homelab_backup_prune_success)" = 0
check "the last line is a warning that names the prune" \
    bash -c "grep -q 'Backup routine completed in .*but the prune failed' '$WORK/run15.log'"
check "the summary says prune FAILED" summary run15.log "B2 devices ok · prune FAILED"
backup run15b.log
check "the next night runs normally" test "$RC" -eq 0
check "...and prunes again" test "$(metric homelab_backup_prune_success)" = 1
# ------------------------------------------------------------------------------
echo
echo "# $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
