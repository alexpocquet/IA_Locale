#!/usr/bin/env bash
# Surveillance périodique des réserves disque et RAM (lancée par ia_demarrer).
# Si une réserve est franchie : arrêt du serveur IA ou simple avertissement,
# selon action_depassement dans parametre.ini.
set -uo pipefail
RACINE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$RACINE/lib/commun.sh"; source "$RACINE/lib/serveur.sh"
alerte() {
  echo "$(date '+%F %T') $*"
  command -v notify-send >/dev/null 2>&1 && notify-send -u critical "IA locale" "$*" 2>/dev/null
}
sleep "$IA_SURVEILLANCE_S"
while ia_actif; do
  d=$(disque_libre_pct "$IA_DIR"); r=$(ram_dispo_pct); msg=""
  [ "$d" -lt "$IA_R_DISQUE" ] && msg="disque libre $d % < réserve $IA_R_DISQUE %"
  [ "$r" -lt "$IA_R_RAM" ] && msg="${msg:+$msg ; }RAM disponible $r % < réserve $IA_R_RAM %"
  if [ -n "$msg" ]; then
    if [ "$IA_ACTION_DEPASSEMENT" = arreter ]; then
      alerte "$msg : arrêt du serveur IA."
      rm -f "$IA_DIR/run/surveillance.pid"; ia_arreter; exit 0
    fi
    alerte "$msg"
  fi
  sleep "$IA_SURVEILLANCE_S"
done
