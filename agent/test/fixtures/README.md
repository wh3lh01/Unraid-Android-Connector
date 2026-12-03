`unraid-7/` comes from a real Unraid 7.2.4 server, collected with
`tools/m1-probe.sh` on 2026-12-02 and transcribed from its output.

It is a subset, not a raw capture: only the keys the probe allows, some of the
slots, invented disk ids and renamed pools. No real `spundown="1"` section was
captured; the spun-down case in the tests is synthetic.

Synthetic, in the real formats, until M4 is checked against the server:

- `proc/stat`, `proc/uptime` and `proc/net/dev` (the probe kept only two lines
  of `/proc/stat` and nothing of the others).
- `_commands/smartctl/*.json`: what `smartctl -n standby -H -A -j` prints, with
  its exit code. The probe recorded only `passed` and the exit code. `sdi`
  mirrors the failing disk seen there (exit 24); `sdm` is a disk in standby;
  `sdo` has no file, so smartctl counts as failing to run.

Synthetic Docker engine (M5), in the shapes Docker 27.5 (API 1.47) answers on
Unraid 7.2.4. The real server was only checked for its versions, labels
(`net.unraid.docker.icon`, `.managed`, `.webui`), `json-file` logs without a
TTY and the `var/lib/docker/unraid-autostart` format; no container data from it
is here. See `src/adapters/docker-fixture.ts` for how `_docker/` is served.

- `_docker/containers.json`: six invented containers covering host and bridge
  networks, health states, a duplicated IPv4/IPv6 port, a secret-looking label
  that must never be served, a TTY container and unsafe icon and WebUI links.
- `_docker/logs/*.log` and `_docker/stats/*.json`: per container.

Synthetic libvirt (M6). The real server was only checked for how `virsh` 11
on Unraid 7.2.4 prints `list --uuid --name` and `domstats --raw`; no VM data
from it is here. `src/adapters/libvirt-fixture.ts` turns
`_libvirt/domains.json` (four invented VMs: running, paused, shut off, one
whose start is refused and one name with an apostrophe) into that output;
actions change the state in memory only.
