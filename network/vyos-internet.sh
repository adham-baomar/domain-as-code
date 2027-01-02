#!/bin/vbash
# Active ou coupe la sortie Internet temporaire de FW-DAC01.
# Usage : /config/scripts/vyos-internet.sh on|off
if [ "$(id -g -n)" != 'vyattacfg' ]; then
    exec sg vyattacfg -c "/bin/vbash $(readlink -f "$0") $*"
fi
case "${1:-}" in
    on) op=delete ;;
    off) op='set' ;;
    *) echo "Usage : $0 on|off" >&2; exit 1 ;;
esac

# Wrapper et non script-template : sous VyOS Rolling, "$op ..." y échoue (Invalid command).
cfg=/opt/vyatta/sbin/vyatta-cfg-cmd-wrapper

"$cfg" begin || exit 1
# "|| true" : nœud déjà dans l'état voulu (script rejouable).
"$cfg" "$op" interfaces ethernet eth5 disable || true
"$cfg" "$op" nat source rule 900 disable || true
"$cfg" "$op" firewall ipv4 forward filter rule 890 disable || true
"$cfg" "$op" firewall ipv4 forward filter rule 910 disable || true
if "$cfg" commit; then
    "$cfg" save
else
    echo "Commit sans effet ou refusé" >&2
    "$cfg" discard || true
fi
"$cfg" end

# Les erreurs ci-dessus sont tolérées : contrôler l'état réel de la carte Internet.
state=off
if ip -o link show eth5 | grep -q '[<,]UP[,>]'; then
    state=on
fi
if [ "$state" != "$1" ]; then
    echo "ECHEC : Internet est '$state', '$1' demandé" >&2
    exit 1
fi
echo "Internet : $state"
