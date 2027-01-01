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
source /opt/vyatta/etc/functions/script-template
configure
$op interfaces ethernet eth5 disable
$op nat source rule 900 disable
$op firewall ipv4 forward filter rule 890 disable
$op firewall ipv4 forward filter rule 910 disable
if ! commit; then
    echo "Commit refusé (ou aucun changement à appliquer) : état inchangé" >&2
    # shellcheck disable=SC2242  # "exit discard" est la commande VyOS, pas celle du shell
    exit discard
    builtin exit 1
fi
save
exit
