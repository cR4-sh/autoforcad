#!/usr/bin/env bash
# Two teams and one checker. All interfaces, routes and firewall rules are disposable.
set -eu
cd "$(dirname "$0")/../ansible"
unshare --net --mount --pid --fork --kill-child --mount-proc bash -euo pipefail <<'TEST'
umask 077
src=$PWD
mount -t tmpfs -o mode=0700 tmpfs /run
mount -t tmpfs -o mode=0700 tmpfs /etc/wireguard
cd /etc/wireguard
cp "$src/roles/jury-setup/files/open.nft" .
ip link set lo up
sysctl -q -w net.ipv4.ip_forward=1
python3 "$src/vpn.py" 127.0.0.1 127.0.0.1 2 1
python3 - "$src" <<'PY'
import sys
from pathlib import Path
from zipfile import ZipFile
from jinja2 import Template

rules = Path(sys.argv[1], 'roles/jury-setup/templates/closed.nft.j2')
Path('closed.nft').write_text(Template(rules.read_text()).render(team_count=2))
with ZipFile('release/team-1.zip') as archive:
    Path('player.conf').write_bytes(archive.read('player-1.conf'))
PY
grep -Fxq 'PersistentKeepalive = 1' player.conf
grep -Fxq 'PersistentKeepalive = 25' vpn-configs/forcad.conf
grep -Fxq 'PersistentKeepalive = 25' vpn-configs/vlnbx_1.conf
# Run PreUp separately so the test also works with Ubuntu's wg-quick AppArmor profile.
grep -Fxq 'PreUp = nft -f /etc/wireguard/closed.nft' vpn-configs/jury.conf
nft -f closed.nft
sed '/^PreUp = /d' vpn-configs/jury.conf > wg0.conf
wg-quick up ./wg0.conf

# The encrypted sockets stay on the shared loopback, each peer gets its own routes.
peer() {
    local ns=$1 file=$2
    ip netns add "$ns"
    ip link add "$ns" type wireguard
    ip link set "$ns" netns "$ns"
    wg-quick strip "$file" | ip netns exec "$ns" wg setconf "$ns" /dev/stdin
    ip -n "$ns" address add "$(awk '/^Address/ {print $3}' "$file")" dev "$ns"
    ip -n "$ns" link set "$ns" up
    for route in $(ip netns exec "$ns" wg show "$ns" allowed-ips | cut -f2-); do
        ip -n "$ns" route add "$route" dev "$ns"
    done
    ip netns exec "$ns" python3 -c '
import socket
with socket.create_server(("", 80)) as server:
    while True:
        conn, addr = server.accept()
        with conn:
            conn.sendall(addr[0].encode())
' &
}
peer one vpn-configs/vlnbx_1.conf
peer two vpn-configs/vlnbx_2.conf
peer checker vpn-configs/forcad.conf
peer player ./player.conf

switch() {
    python3 - "$src/$1.yml" <<'PY'
import subprocess, sys, yaml
with open(sys.argv[1]) as play:
    command = yaml.safe_load(play)[0]['tasks'][0]['ansible.builtin.command']
args = {'cmd': command} if isinstance(command, str) else command
subprocess.run(args['cmd'].split(), input=args.get('stdin'), text=True, check=True)
PY
}

check() {
    ip netns exec "$1" python3 - "$2" "$3" <<'PY'
import socket, sys
try:
    sock = socket.create_connection((sys.argv[1], 80), timeout=1)
except socket.timeout:
    actual = 'blocked'
else:
    with sock:
        actual = sock.recv(64).decode()
assert actual == sys.argv[2], (sys.argv[1], actual, sys.argv[2])
PY
}

matrix() {
    check player 10.80.1.2 10.80.1.1
    check player 10.10.10.10 10.60.1.2
    check checker 10.80.1.2 10.80.1.1
    check checker 10.80.2.2 10.80.2.1
    check player 10.80.2.2 "$1"
    check one 10.80.2.2 "$1"
}
matrix blocked
switch open
matrix 10.80.2.1
switch close
matrix blocked
echo 'PASS: closed -> open -> closed, checker access and SNAT'
TEST
