#!/usr/bin/env bash
# Relève le certificat WinRM d'un serveur et l'enregistre pour épinglage.
# L'empreinte DOIT être comparée à la console du serveur avant tout usage.
set -euo pipefail
umask 077

[[ $# -eq 2 ]] || { echo "usage: $0 <nom> <ip>" >&2; exit 2; }
name="${1,,}"
ip="$2"
dir="${DAC_CERT_DIR:-$HOME/dac-certs}"
mkdir -p "$dir"

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
openssl s_client -connect "$ip:5986" </dev/null 2>/dev/null | openssl x509 >"$tmp"
openssl x509 -in "$tmp" -noout -checkip "$ip" | grep -q 'does match' || { echo "ERREUR: le certificat ne couvre pas $ip" >&2; exit 1; }

echo "Empreinte SHA-1 présentée par $ip :"
openssl x509 -in "$tmp" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d ':'
echo "Sur la console de ${1}, elle doit être identique à :"
echo "  (Get-ChildItem Cert:\\LocalMachine\\My | Where-Object FriendlyName -like 'DAC-WinRM*').Thumbprint"
read -rp "Identique ? [o/N] " ok
[[ "$ok" == [oO] ]] || { echo "Certificat NON enregistré." >&2; exit 1; }
cp "$tmp" "$dir/$name.pem"
echo "Enregistré : $dir/$name.pem"
