# shellcheck shell=bash
# Démarrage / arrêt du serveur Ollama sous les limites de parametre.ini.
# À sourcer après lib/commun.sh. Nécessite config/ia.env (créé par install.sh).

CONF="$RACINE/config/ia.env"
[ -f "$CONF" ] || mourir "Configuration absente ($CONF) : lancez d'abord ./install.sh"
# shellcheck source=/dev/null
source "$CONF"
export PATH="$IA_DIR/ollama/bin:$IA_DIR/aider-venv/bin:$PATH"
mkdir -p "$IA_DIR/logs" "$IA_DIR/run"

ia_actif() { curl -s -m 2 "http://$OLLAMA_HOST/api/version" >/dev/null 2>&1; }

# Contrôle des réserves avant démarrage : refuse si le système est déjà sous les seuils.
ia_controler_reserves() {
  local d r
  d=$(disque_libre_pct "$IA_DIR"); r=$(ram_dispo_pct)
  if [ "$d" -lt "$IA_R_DISQUE" ]; then
    erreur "Disque : $d % libres, sous la réserve de $IA_R_DISQUE % : démarrage refusé."; return 1
  fi
  if [ "$r" -lt "$IA_R_RAM" ]; then
    erreur "RAM : $r % disponibles, sous la réserve de $IA_R_RAM % : démarrage refusé."; return 1
  fi
}

ia_demarrer() {
  ia_actif && return 0
  ia_controler_reserves || return 1
  echo "Démarrage du serveur IA (port ${OLLAMA_HOST##*:}, CPU ≤ $IA_CPU_QUOTA_PCT %, RAM ≤ $((IA_RAM_MAX_MO/1024)) Go)..."
  local lanceur=()
  if [ "$IA_LIMITES_CGROUP" = true ]; then
    systemctl --user stop "$IA_UNITE.scope" >/dev/null 2>&1 || true
    lanceur=(systemd-run --user --scope -q --unit="$IA_UNITE"
      -p CPUQuota="${IA_CPU_QUOTA_PCT}%" -p MemoryMax="${IA_RAM_MAX_MO}M"
      -p MemoryHigh="$(( IA_RAM_MAX_MO * 95 / 100 ))M" -p MemorySwapMax=0)
  else
    # Repli sans cgroup : restriction aux N premiers processeurs, priorité basse.
    lanceur=(taskset -c "0-$(( IA_CPU_THREADS - 1 ))" nice -n 10)
  fi
  nohup "${lanceur[@]}" "$IA_DIR/ollama/bin/ollama" serve >>"$IA_DIR/logs/ollama.log" 2>&1 &
  echo $! > "$IA_DIR/run/ollama.pid"; disown
  local i; for i in $(seq 1 30); do ia_actif && break; sleep 1; done
  ia_actif || { erreur "Le serveur n'a pas démarré : voir $IA_DIR/logs/ollama.log"; return 1; }
  if [ "${IA_SURVEILLANCE_S:-0}" -gt 0 ]; then
    nohup "$RACINE/bin/surveillance.sh" >>"$IA_DIR/logs/surveillance.log" 2>&1 &
    echo $! > "$IA_DIR/run/surveillance.pid"; disown
  fi
}

ia_arreter() {
  local f
  for f in surveillance ollama; do
    [ -f "$IA_DIR/run/$f.pid" ] && kill "$(cat "$IA_DIR/run/$f.pid")" 2>/dev/null
    rm -f "$IA_DIR/run/$f.pid"
  done
  systemctl --user stop "$IA_UNITE.scope" >/dev/null 2>&1 || true
  # Repli : tout processus ollama lancé depuis ce dossier.
  pkill -f "$IA_DIR/ollama/bin/ollama" 2>/dev/null || true
}
