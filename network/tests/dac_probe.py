#!/usr/bin/env python3
"""Contrôle d'étanchéité du jalon J0 (bibliothèque standard uniquement).

serve : écoute TCP et UDP (écho) sur les adresses données, pour simuler les serveurs absents.
probe : teste la liste de cas d'un rôle et compare au résultat attendu.

Refus par défaut = paquet jeté : un refus se voit comme un délai dépassé. Un "refused"
TCP signifie que le paquet est passé mais que rien n'écoute (montage de test incomplet).
Délai par défaut de 5 s : au-delà de l'échec ARP, un paquet transmis vers un hôte absent
revient en erreur et n'est donc pas compté comme bloqué.
"""
import argparse
import selectors
import socket
import sys

DC, SUBCA, PKI = "10.10.10.11", "10.10.10.21", "10.10.10.22"
T1_HOTE, T2_HOTE, MGMT_HOTE = "10.10.20.50", "10.10.30.101", "10.10.40.200"
TCP_PORTS = [53, 80, 88, 135, 389, 443, 445, 464, 636, 902, 3269, 3389, 5986, 49152, 65535]
UDP_PORTS = [53, 88, 123, 389, 464]


def cases(ip, proto, allow=(), deny=()):
    return [(ip, proto, p, True) for p in allow] + [(ip, proto, p, False) for p in deny]


MEMBRE = (
    cases(DC, "tcp", [53, 88, 135, 389, 445, 464, 636, 3269, 49152, 65535], [80, 443, 3389, 5986])
    + cases(DC, "udp", [53, 88, 123, 389, 464])
    + cases(PKI, "tcp", [80], [443, 445, 3389, 5986])
    + cases(SUBCA, "tcp", [135, 49152], [80, 445, 3389, 5986])
)

ROLES = {
    "t1": MEMBRE + cases(T2_HOTE, "tcp", deny=[445, 3389, 5986]) + cases(MGMT_HOTE, "tcp", deny=[443]),
    "t2": MEMBRE + cases(T1_HOTE, "tcp", deny=[445, 3389, 5986]) + cases(MGMT_HOTE, "tcp", deny=[443]),
    "ans01": (
        cases(T1_HOTE, "tcp", deny=[135, 445, 3389, 5986])
        + cases(T2_HOTE, "tcp", deny=[135, 445, 3389, 5986])
        + cases(MGMT_HOTE, "tcp", [443], [902, 5986])
    ),
    "paw-t0": cases(MGMT_HOTE, "tcp", [443, 902], [5986])
    + cases(T1_HOTE, "tcp", deny=[3389, 5986]),
    "mgmt": cases(DC, "tcp", [53], [88, 389, 445, 5986]) + cases(DC, "udp", [53, 123], [88]),
}


def probe(ip, proto, port, timeout):
    kind = socket.SOCK_STREAM if proto == "tcp" else socket.SOCK_DGRAM
    with socket.socket(socket.AF_INET, kind) as s:
        s.settimeout(timeout)
        try:
            s.connect((ip, port))
            if proto == "udp":
                s.send(b"dac")
                if s.recv(16) != b"dac":
                    return "autre"
            return "ouvert"
        except socket.timeout:
            return "jete"
        except ConnectionRefusedError:
            return "refused"
        except OSError as exc:
            return f"erreur:{exc.errno}"


def run_probe(args):
    extra = []
    for spec in args.extra_deny:
        ip, port = spec.rsplit(":", 1)
        extra.append((ip, "tcp", int(port), False))
    failures = 0
    todo = ROLES[args.role] + extra
    for ip, proto, port, allowed in todo:
        result = probe(ip, proto, port, args.timeout)
        ok = result == ("ouvert" if allowed else "jete")
        failures += not ok
        print(f"{'OK  ' if ok else 'FAIL'} {proto} {ip}:{port} attendu={'passe' if allowed else 'bloque'} obtenu={result}")
    print(f"--- {len(todo)} cas, {failures} échec(s)")
    return 1 if failures else 0


def run_serve(args):
    sel = selectors.DefaultSelector()
    for ip in args.ip:
        for proto, ports in (("tcp", TCP_PORTS), ("udp", UDP_PORTS)):
            for port in ports:
                kind = socket.SOCK_STREAM if proto == "tcp" else socket.SOCK_DGRAM
                s = socket.socket(socket.AF_INET, kind)
                s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                s.bind((ip, port))
                if proto == "tcp":
                    s.listen()
                s.setblocking(False)
                sel.register(s, selectors.EVENT_READ, proto)
    print(f"En écoute sur {', '.join(args.ip)} (Ctrl+C pour arrêter)", flush=True)
    while True:
        for key, _ in sel.select():
            try:
                if key.data == "tcp":
                    conn, _addr = key.fileobj.accept()
                    conn.close()
                else:
                    data, addr = key.fileobj.recvfrom(16)
                    key.fileobj.sendto(data, addr)
            except OSError as exc:
                print(exc, file=sys.stderr)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="mode", required=True)
    s = sub.add_parser("serve")
    s.add_argument("ip", nargs="+")
    p = sub.add_parser("probe")
    p.add_argument("role", choices=sorted(ROLES))
    p.add_argument("--timeout", type=float, default=5.0)
    p.add_argument("--extra-deny", action="append", default=[], metavar="IP:PORT")
    args = parser.parse_args()
    try:
        return run_serve(args) if args.mode == "serve" else run_probe(args)
    except KeyboardInterrupt:
        return 0


if __name__ == "__main__":
    sys.exit(main())
