#!/usr/bin/env bash
# =====================================================================
#  install.sh - Installe une IA locale (Ollama + Aider + modèle de code)
#  dans le dossier de ce script, en respectant les limites de parametre.ini.
#
#  Usage : ./install.sh [--oui] [--force]
#    --oui    ne pose pas de question
#    --force  installe même si l'analyse est bloquante (modèle hors limites)
#  Aucun droit root nécessaire.
# =====================================================================
set -euo pipefail
RACINE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$RACINE/lib/commun.sh"
D="$RACINE"   # dossier d'installation = dossier du script

OUI=0; FORCE=0
for a in "$@"; do
  case "$a" in
    --oui|-y) OUI=1 ;; --force) FORCE=1 ;;
    -h|--help) sed -n '3,10p' "$0"; exit 0 ;;
    *) mourir "Option inconnue : $a" ;;
  esac
done
[ "$(id -u)" -ne 0 ] || avert "Inutile d'être root : tout s'installe dans $D."

# ---------------------------------------------------------------- 1. Analyse
RAPPORT="$D/rapport_analyse.json"
code=0; "$RACINE/analyse_system.sh" --sortie "$RAPPORT" || code=$?
if [ $code -eq 2 ] && [ $FORCE = 0 ]; then
  mourir "Analyse bloquante (voir $RAPPORT). Ajustez parametre.ini ou relancez avec --force."
elif [ $code -ne 0 ] && [ $code -ne 2 ]; then
  mourir "Échec de l'analyse (code $code)."
fi
j() { json_lire "$RAPPORT" "$1"; }
MODELE=$(j modele.retenu); [ -n "$MODELE" ] || mourir "Aucun modèle retenu."
DISQUE_BUDGET_MO=$(j budget_ia.disque_installable_mo)
GPU_PILOTE=$(j gpu.pilote)

V_OLLAMA=$(ini_lire installation version_ollama latest)
V_AIDER=$(ini_lire installation version_aider "")
NOM_LOCAL=$(ini_lire modele nom_local ia-proto)
CTX=$(ini_lire modele contexte_tokens 16384)
PORT=$(ini_lire modele port 11435)

titre "Plan d'installation dans $D"
info "Modèle        : $MODELE  (exposé sous le nom « $NOM_LOCAL »)"
info "Serveur       : Ollama $V_OLLAMA sur 127.0.0.1:$PORT"
info "Assistant     : Aider ${V_AIDER:-dernière version}"
if [ $OUI = 0 ]; then
  read -r -p "  Continuer ? [O/n] " rep
  case "${rep,,}" in n|non) echo "Annulé."; exit 0 ;; esac
fi

# Vérifie qu'une écriture de $1 Mo laisse la réserve disque intacte.
verifier_disque() {
  local libre_mo total_mo reserve
  read -r total_mo libre_mo < <(df -Pm "$D" | awk 'NR==2 {print $2, $4}')
  reserve=$(ini_lire limites disque_restant_min_pct 20)
  if [ $(( libre_mo - $1 )) -lt $(( total_mo * reserve / 100 )) ]; then
    mourir "$2 : $1 Mo feraient passer le disque sous la réserve de $reserve %."
  fi
}

# ---------------------------------------------------------------- 2. Ollama
titre "Ollama"
ARCH=$(uname -m); case "$ARCH" in x86_64) ARCH=amd64 ;; aarch64) ARCH=arm64 ;; esac
# Numéro de version seul : sans serveur lancé, « ollama --version » n'affiche que des avertissements.
version_ollama() { "$D/ollama/bin/ollama" --version 2>/dev/null | grep -oE '[0-9]+(\.[0-9]+)+' | tail -1; }
if [ -x "$D/ollama/bin/ollama" ]; then
  ok "déjà installé (version $(version_ollama))"
else
  verifier_disque "$(j besoins_disque_mo.ollama)" "Téléchargement d'Ollama"
  if [ "$V_OLLAMA" = latest ]; then URL="https://ollama.com/download"
  else URL="https://github.com/ollama/ollama/releases/download/$V_OLLAMA"; fi
  mkdir -p "$D/ollama.tmp"
  archives=("ollama-linux-$ARCH.tar.zst")
  [ "$GPU_PILOTE" = rocm ] && archives+=("ollama-linux-$ARCH-rocm.tar.zst")
  for a in "${archives[@]}"; do
    info "téléchargement de $URL/$a..."
    curl -fL --progress-bar "$URL/$a" | zstd -dc | tar -x -C "$D/ollama.tmp" \
      || { rm -rf "$D/ollama.tmp"; mourir "Téléchargement d'Ollama échoué."; }
  done
  mv "$D/ollama.tmp" "$D/ollama"
  ok "installé (version $(version_ollama))"
fi

# ---------------------------------------------------------------- 3. Aider
titre "Aider"
if [ -x "$D/aider-venv/bin/aider" ]; then
  ok "déjà installé ($("$D/aider-venv/bin/aider" --version 2>/dev/null))"
else
  verifier_disque "$(j besoins_disque_mo.aider)" "Installation d'Aider"
  info "création de l'environnement Python et installation (quelques minutes)..."
  python3 -m venv "$D/aider-venv"
  "$D/aider-venv/bin/pip" install -q --upgrade pip
  if "$D/aider-venv/bin/pip" install -q "aider-chat${V_AIDER:+==$V_AIDER}"; then
    ok "installé ($("$D/aider-venv/bin/aider" --version))"
  else
    rm -rf "$D/aider-venv"; mourir "Installation d'Aider échouée (connexion internet ?)."
  fi
fi

# ---------------------------------------------------------------- 4. Configuration
titre "Configuration"
mkdir -p "$D/config" "$D/modeles" "$D/logs" "$D/run"
UTILISER_GPU=$(ini_lire modele utiliser_gpu auto)
{
  echo "# Généré par install.sh le $(date '+%F %T') - ne pas modifier :"
  echo "# changez parametre.ini puis relancez ./install.sh"
  echo "export IA_DIR=\"$D\""
  echo "export IA_MODELE=\"$MODELE\""
  echo "export IA_NOM_LOCAL=\"$NOM_LOCAL\""
  echo "export IA_LANGUE=\"$(ini_lire modele langue French)\""
  echo "export IA_UNITE=\"ia-locale-$(echo "$D" | md5sum | cut -c1-8)\""
  echo "export IA_R_DISQUE=$(j limites.disque_restant_min_pct)"
  echo "export IA_R_RAM=$(j limites.ram_restant_min_pct)"
  echo "export IA_CPU_THREADS=$(j budget_ia.cpu_threads)"
  echo "export IA_CPU_QUOTA_PCT=$(j budget_ia.cpu_quota_pct)"
  echo "export IA_RAM_MAX_MO=$(j budget_ia.ram_max_mo)"
  echo "export IA_LIMITES_CGROUP=$(j budget_ia.limites_cgroup)"
  echo "export IA_ACTION_DEPASSEMENT=$(ini_lire limites action_depassement arreter)"
  echo "export IA_SURVEILLANCE_S=$(ini_lire limites intervalle_surveillance_s 30)"
  echo "export OLLAMA_HOST=127.0.0.1:$PORT"
  echo "export OLLAMA_API_BASE=http://127.0.0.1:$PORT"
  echo "export OLLAMA_MODELS=\"$D/modeles\""
  echo "export OLLAMA_CONTEXT_LENGTH=$CTX"
  echo "export OLLAMA_KEEP_ALIVE=$(ini_lire modele keep_alive 30m)"
  echo "export OLLAMA_NUM_PARALLEL=1"
  echo "export OLLAMA_MAX_LOADED_MODELS=1"
  echo "export OLLAMA_GPU_OVERHEAD=$(j budget_ia.vram_reservee_octets)"
  if [ "$(j gpu.utilisable)" != true ]; then
    echo "export CUDA_VISIBLE_DEVICES=-1 HIP_VISIBLE_DEVICES=-1 ROCR_VISIBLE_DEVICES=-1 GGML_VK_VISIBLE_DEVICES=-1"
  elif [ "$UTILISER_GPU" = oui ]; then
    echo "export OLLAMA_IGPU_ENABLE=1"
  fi
  echo "# Hors-ligne : pas de télémétrie ni de vérification de mise à jour"
  echo "export LITELLM_LOCAL_MODEL_COST_MAP=True AIDER_ANALYTICS_DISABLE=1 AIDER_CHECK_UPDATE=false AIDER_SHOW_RELEASE_NOTES=false"
} > "$D/config/ia.env"
# Réglages Aider : contexte fixe (évite les rechargements du modèle à chaque requête).
cat > "$D/config/aider.model.settings.yml" <<EOF
- name: ollama_chat/$NOM_LOCAL
  extra_params:
    num_ctx: $CTX
EOF
cat > "$D/config/aider.model.metadata.json" <<EOF
{"ollama_chat/$NOM_LOCAL": {"max_input_tokens": $CTX, "max_output_tokens": 4096, "max_tokens": 4096,
  "input_cost_per_token": 0, "output_cost_per_token": 0, "litellm_provider": "ollama_chat", "mode": "chat"}}
EOF
ok "config/ia.env, config/aider.model.*"

# Le serveur a besoin de la configuration : on le démarre maintenant.
source "$RACINE/lib/serveur.sh"
ia_arreter >/dev/null 2>&1 || true   # relance propre avec les nouvelles limites
ia_demarrer || mourir "Impossible de démarrer le serveur IA."

# ---------------------------------------------------------------- 5. Modèle
titre "Modèle $MODELE"
n=${MODELE%%:*}; t=${MODELE#*:}; [ "$t" = "$MODELE" ] && t=latest
MANIF="manifests/registry.ollama.ai/library/$n/$t"
if [ -f "$D/modeles/$MANIF" ]; then
  ok "déjà présent"
else
  taille=$(python3 -I -c 'import json,sys
for m in json.load(open(sys.argv[1]))["catalogue"]:
    if m["nom"]==sys.argv[2]: print(m["disque_mo"])' "$RAPPORT" "$MODELE")
  verifier_disque "${taille:-0}" "Téléchargement du modèle"
  info "téléchargement de $MODELE (${taille:-?} Mo)..."
  ollama pull "$MODELE" || mourir "Téléchargement du modèle échoué."
  ok "téléchargé"
fi

# Modèle dérivé : nombre de threads et contexte figés selon les limites.
cat > "$D/config/Modelfile" <<EOF
FROM $MODELE
PARAMETER num_thread $(j budget_ia.num_thread)
PARAMETER num_ctx $CTX
EOF
ollama create "$NOM_LOCAL" -f "$D/config/Modelfile" >/dev/null 2>&1 || mourir "Création de $NOM_LOCAL échouée."
ok "modèle local « $NOM_LOCAL » créé (num_thread=$(j budget_ia.num_thread), num_ctx=$CTX)"

# ---------------------------------------------------------------- 6. Commande terminal
CMD=$(ini_lire installation commande_terminal "")
if [ -n "$CMD" ]; then
  titre "Commande « $CMD »"
  DCMD=$(ini_lire installation dossier_commandes "~/.local/bin"); DCMD=${DCMD/#\~/$HOME}
  LIEN="$DCMD/$CMD"
  mkdir -p "$DCMD"
  if [ -e "$LIEN" ] && [ "$(readlink -f "$LIEN")" != "$D/bin/ialocale" ]; then
    avert "$LIEN existe déjà et n'appartient pas à cette installation : non modifié."
  else
    ln -sfn "$D/bin/ialocale" "$LIEN"
    ok "$LIEN -> $D/bin/ialocale"
    case ":$PATH:" in *":$DCMD:"*) ;; *)
      avert "$DCMD n'est pas dans le PATH : ajoutez à ~/.bashrc : export PATH=\"$DCMD:\$PATH\"" ;;
    esac
  fi
fi

# ---------------------------------------------------------------- 7. Test
titre "Test"
rep=$(curl -s -m 300 "http://$OLLAMA_HOST/api/generate" \
  -d "{\"model\": \"$NOM_LOCAL\", \"prompt\": \"Réponds juste: OK\", \"stream\": false}" \
  | python3 -I -c 'import json,sys; print(json.load(sys.stdin).get("response","").strip()[:60])' 2>/dev/null || true)
[ -n "$rep" ] && ok "le modèle répond : $rep" || avert "pas de réponse au test (voir logs/ollama.log)"
ia_arreter

titre "Installation terminée"
[ -n "$CMD" ] && echo "  $CMD [fichiers]                  terminal de l'IA dans le dossier courant"
cat <<EOF
  $D/bin/coder.sh [projet]   assistant de code (Aider) dans un projet
  $D/bin/discuter.sh         discussion simple
  $D/bin/etat.sh             consommation de l'IA face aux limites
  $D/bin/arreter.sh          arrêter l'IA et libérer la mémoire
EOF
