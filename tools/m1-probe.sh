#!/bin/bash
# M1 probe for Unraid 7.x. Read-only: changes nothing on the server.
# Prints allow-listed values only; serials in disk ids are masked.
# Run it from RAM (/tmp), never from a share, which could wake a disk.

EMHTTP=/var/local/emhttp

section() { printf '\n== %s\n' "$1"; }

# Key names only, no values.
key_names() { grep -oE '^[A-Za-z0-9_]+=' "$1" | tr -d '=' | sort -u | tr '\n' ' '; echo; }

# Section headers plus the listed keys; every other value stays private.
pick() {
    awk -F= -v keys="$2" '
        BEGIN { n = split(keys, list, " "); for (i = 1; i <= n; i++) allowed[list[i]] = 1 }
        /^\[/ { print; next }
        ($1 in allowed) {
            if ($1 == "id") { gsub(/[A-Za-z]/, "X", $2); gsub(/[0-9]/, "0", $2); print $1 "=" $2 }
            else print
        }' "$1"
}

# Rotational, non-removable SATA/SAS disks.
hard_disks() {
    local path
    for path in /sys/block/sd*; do
        [ -e "$path/queue/rotational" ] || continue
        [ "$(cat "$path/queue/rotational")" = 1 ] || continue
        [ "$(cat "$path/removable")" = 0 ] || continue
        basename "$path"
    done
}

power_states() {
    local disk
    for disk in $(hard_disks); do
        printf '%s: %s\n' "$disk" \
            "$(timeout 10 hdparm -C "/dev/$disk" 2>/dev/null | awk -F: '/drive state/ { gsub(/ /, "", $2); print $2 }')"
    done
}

section 'power before'
power_states

section 'node'
for node in /usr/local/bin/node "$(command -v node)"; do
    [ -x "$node" ] && echo "$node $("$node" --version)"
done

section 'proc'
cat /proc/loadavg
grep -E '^(MemTotal|MemAvailable):' /proc/meminfo
head -n 2 /proc/stat
grep -c '^processor' /proc/cpuinfo

section 'var.ini'
ls -l "$EMHTTP/var.ini"
pick "$EMHTTP/var.ini" 'version mdState fsState mdNumDisks mdResyncAction mdResyncPos mdResyncSize mdResyncDt mdResyncDb sbSynced sbSynced2 sbSyncErrs sbSyncExit'
echo '-- keys:'
key_names "$EMHTTP/var.ini"

section 'disks.ini'
ls -l "$EMHTTP/disks.ini"
pick "$EMHTTP/disks.ini" 'idx name device id type transport rotational size status temp spundown numErrors color fsStatus fsType fsSize fsFree fsUsed'
echo '-- keys:'
key_names "$EMHTTP/disks.ini"

section 'smartctl -n standby'
for disk in $(hard_disks); do
    output=$(timeout 15 smartctl -n standby -H -j "/dev/$disk" 2>/dev/null)
    code=$?
    echo "$disk exit=$code $(printf '%s' "$output" | tr -d ' \n' | grep -oE '"passed":(true|false)')"
done

section 'docker'
[ -S /var/run/docker.sock ] && echo 'socket present'
timeout 10 docker version --format 'server {{.Server.Version}} api {{.Server.APIVersion}}' 2>&1 | head -n 1
timeout 10 docker ps -a --format '{{.State}}' 2>/dev/null | sort | uniq -c

section 'libvirt'
timeout 10 virsh --version 2>&1 | head -n 1
for state in running paused shutoff; do
    echo "$state: $(timeout 10 virsh list --all --name "--state-$state" 2>/dev/null | grep -c .)"
done

section 'power after'
sleep 5
power_states
