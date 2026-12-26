"""Generate one WireGuard hub, the managed clients and the team kits locally."""
import json
import os
import secrets
import subprocess
import sys
from pathlib import Path
from zipfile import ZipFile


def secret(path, generate):
    if not path.exists():
        path.write_text(generate() + "\n")
    return path.read_text().strip()


def keypair(name):
    key = secret(Path("vpn-configs") / f"{name}.key",
                 lambda: subprocess.check_output(["wg", "genkey"], text=True).strip())
    public = subprocess.check_output(["wg", "pubkey"], input=key + "\n", text=True)
    return key, public.strip()


def generate(public_ip, private_ip, team_count, players_count):
    os.umask(0o077)
    vpn = Path("vpn-configs")
    release = Path("release")
    for folder in (vpn, release):
        folder.mkdir(exist_ok=True)
        folder.chmod(0o700)

    hub_key, hub_public = keypair("jury")
    token_file = vpn / "tokens.json"
    tokens = json.loads(token_file.read_text()) if token_file.exists() else {}
    teams = range(1, team_count + 1)
    addresses = ["10.10.10.1/32"] + [f"10.80.{t}.1/32" for t in teams]
    server = [f"""[Interface]
Address = {', '.join(addresses)}
PrivateKey = {hub_key}
ListenPort = 51820
PreUp = nft -f /etc/wireguard/closed.nft
"""]

    def peer(name, address, keepalive=25):
        key, public = keypair(name)
        server.append(f"""
[Peer]
# {name}
PublicKey = {public}
AllowedIPs = {address}/32
""")
        return f"""[Interface]
PrivateKey = {key}
Address = {address}/32

[Peer]
PublicKey = {hub_public}
PersistentKeepalive = {keepalive}
"""

    forcad = peer("forcad", "10.10.10.10")
    (vpn / "forcad.conf").write_text(forcad + f"""AllowedIPs = 10.80.0.0/16, 10.60.0.0/16
Endpoint = {private_ip}:51820
""")
    routes = "AllowedIPs = 10.80.0.0/16, 10.10.10.10/32\n"
    endpoint = f"Endpoint = {public_ip}:51820\n"
    for team in teams:
        name = f"vlnbx_{team}"
        password = secret(vpn / f"{name}.password", lambda: secrets.token_urlsafe(16))
        box = peer(name, f"10.80.{team}.2") + routes
        (vpn / f"{name}.conf").write_text(box + f"Endpoint = {private_ip}:51820\n")
        with ZipFile(release / f"team-{team}.zip", "w") as archive:
            for n in range(1, players_count + 1):
                # Keep the return path active between scoreboard updates.
                player = peer(f"player-{team}-{n}", f"10.60.{team}.{n+1}", keepalive=1)
                archive.writestr(f"player-{n}.conf", player + routes + endpoint)
            archive.writestr("vuln.conf", box + endpoint)
            if tokens:
                archive.writestr("token.txt", tokens[f"10.80.{team}.2"] + "\n")
            archive.writestr("README.txt", f"""Каждому игроку нужен отдельный файл player-N.conf.
Импортируйте свой файл в WireGuard или выполните sudo wg-quick up ./player-1.conf
с номером своего файла.

ssh ubuntu@10.80.{team}.2
Пароль для SSH — {password}
ForcAD доступен по адресу http://10.10.10.10/

Файл vuln.conf нужен только для переноса бокса на свой сервер.
Сначала остановите wg-quick@game на выданной ВМ. Одновременно
подключать оба бокса нельзя, у них один ключ.
""")
    (vpn / "jury.conf").write_text("".join(server))


if __name__ == "__main__":
    generate(sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]))
