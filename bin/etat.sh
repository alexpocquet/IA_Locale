#!/usr/bin/env bash
# Affiche la consommation actuelle de l'IA face aux limites de parametre.ini.
set -uo pipefail
RACINE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$RACINE/lib/commun.sh"; source "$RACINE/lib/serveur.sh"
titre "IA locale : $IA_NOM_LOCAL ($IA_MODELE)"
if ia_actif; then ok "serveur actif sur $OLLAMA_HOST"; else info "serveur arrêté"; fi
CG=$(systemctl --user show -p ControlGroup --value "$IA_UNITE.scope" 2>/dev/null)
if [ -n "$CG" ] && [ -r "/sys/fs/cgroup$CG/memory.current" ]; then
  mem=$(( $(cat "/sys/fs/cgroup$CG/memory.current") / 1048576 ))
  info "RAM IA     : $mem Mo / $IA_RAM_MAX_MO Mo autorisés"
  u1=$(awk '/usage_usec/ {print $2}' "/sys/fs/cgroup$CG/cpu.stat"); sleep 1
  u2=$(awk '/usage_usec/ {print $2}' "/sys/fs/cgroup$CG/cpu.stat")
  info "CPU IA     : $(( (u2 - u1) / 10000 )) % / $IA_CPU_QUOTA_PCT % autorisés (100 % = 1 thread)"
fi
d=$(disque_libre_pct "$IA_DIR"); r=$(ram_dispo_pct)
[ "$d" -ge "$IA_R_DISQUE" ] && ok "disque libre : $d % (réserve $IA_R_DISQUE %)" || avert "disque libre : $d % (réserve $IA_R_DISQUE %)"
[ "$r" -ge "$IA_R_RAM" ] && ok "RAM système disponible : $r % (réserve $IA_R_RAM %)" || avert "RAM système disponible : $r % (réserve $IA_R_RAM %)"
ia_actif && { echo; ollama ps; }
