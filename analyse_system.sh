#!/usr/bin/env bash
# =====================================================================
#  analyse_system.sh - Analyse les capacités de la machine, applique les
#  limites de parametre.ini et choisit le modèle d'IA adapté.
#
#  Usage : ./analyse_system.sh [--sortie fichier.json] [--silencieux]
#  Produit : rapport_analyse.json (à côté de ce script)
#  Code retour : 0 = OK ou attention, 2 = bloquant (installation impossible)
# =====================================================================
set -euo pipefail
RACINE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$RACINE/lib/commun.sh"

SORTIE=""; SILENCE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --sortie) SORTIE="$2"; shift 2 ;;
    --silencieux) SILENCE=1; shift ;;
    -h|--help) sed -n '3,9p' "$0"; exit 0 ;;
    *) mourir "Option inconnue : $1" ;;
  esac
done
[ -f "$INI" ] || mourir "Fichier de paramètres introuvable : $INI"

DOSSIER=$RACINE   # installation dans le dossier du script
SORTIE="${SORTIE:-$DOSSIER/rapport_analyse.json}"
R_DISQUE=$(ini_lire limites disque_restant_min_pct 20)
R_CPU=$(ini_lire limites cpu_restant_min_pct 25)
R_RAM=$(ini_lire limites ram_restant_min_pct 20)
R_VRAM=$(ini_lire limites vram_restant_min_pct 20)
MODELE_DEMANDE=$(ini_lire modele modele auto)
UTILISER_GPU=$(ini_lire modele utiliser_gpu auto)
for v in R_DISQUE R_CPU R_RAM R_VRAM; do
  [[ "${!v}" =~ ^[0-9]+$ ]] && [ "${!v}" -le 95 ] || mourir "Limite $v invalide (${!v}) : entier de 0 à 95 attendu."
done

# Échappement JSON minimal pour les chaînes.
js() { local s=${1//\\/\\\\}; s=${s//\"/\\\"}; printf '"%s"' "${s//$'\t'/ }"; }

VERIFS=()   # éléments JSON {ressource, statut, message}
NIVEAU=0    # 0 ok, 1 attention, 2 bloquant
verif() {   # verif ressource statut message
  VERIFS+=("{\"ressource\": $(js "$1"), \"statut\": $(js "$2"), \"message\": $(js "$3")}")
  case "$2" in attention) [ $NIVEAU -lt 1 ] && NIVEAU=1 ;; bloquant) NIVEAU=2 ;; esac
  [ $SILENCE = 1 ] && return
  case "$2" in ok) ok "$1 : $3" ;; attention) avert "$1 : $3" ;; *) erreur "$1 : $3" ;; esac
}

# ---------------------------------------------------------------- Système
OS_NOM=$( (. /etc/os-release 2>/dev/null && echo "${PRETTY_NAME:-Linux}") || echo Linux)
NOYAU=$(uname -r); ARCH=$(uname -m)

# ---------------------------------------------------------------- CPU
CPU_MODELE=$(awk -F': ' '/^model name/ {print $2; exit}' /proc/cpuinfo)
CPU_MODELE=${CPU_MODELE:-$(uname -p)}
CPU_THREADS=$(nproc)
CPU_COEURS=$(lscpu -p=CORE,SOCKET 2>/dev/null | grep -v '^#' | sort -u | wc -l)
[ "${CPU_COEURS:-0}" -gt 0 ] || CPU_COEURS=$CPU_THREADS
grep -qw avx2 /proc/cpuinfo && CPU_AVX2=true || CPU_AVX2=false
# Utilisation CPU actuelle (échantillon d'une seconde).
read -r _ a1 b1 c1 d1 e1 f1 g1 h1 _ < /proc/stat; sleep 1
read -r _ a2 b2 c2 d2 e2 f2 g2 h2 _ < /proc/stat
TOT=$(( (a2+b2+c2+d2+e2+f2+g2+h2) - (a1+b1+c1+d1+e1+f1+g1+h1) )); IDLE=$(( (d2+e2) - (d1+e1) ))
CPU_UTILISE_PCT=$(( TOT > 0 ? (TOT - IDLE) * 100 / TOT : 0 ))
CPU_THREADS_IA=$(( CPU_THREADS * (100 - R_CPU) / 100 )); [ $CPU_THREADS_IA -ge 1 ] || CPU_THREADS_IA=1
CPU_QUOTA_PCT=$(( CPU_THREADS_IA * 100 ))
# llama.cpp est plus efficace sur les cœurs physiques.
NUM_THREAD=$(( CPU_THREADS_IA < CPU_COEURS ? CPU_THREADS_IA : CPU_COEURS ))

# ---------------------------------------------------------------- RAM
RAM_TOTAL_MO=$(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo)
RAM_DISPO_MO=$(awk '/MemAvailable/ {printf "%d", $2/1024}' /proc/meminfo)
RAM_BUDGET_MO=$(( RAM_TOTAL_MO * (100 - R_RAM) / 100 ))
RAM_RESERVE_MO=$(( RAM_TOTAL_MO - RAM_BUDGET_MO ))
# RAM réellement utilisable maintenant sans entamer la réserve
# (les applications déjà ouvertes comptent).
RAM_UTILISABLE_MO=$(( RAM_DISPO_MO - RAM_RESERVE_MO ))
[ $RAM_UTILISABLE_MO -lt $RAM_BUDGET_MO ] || RAM_UTILISABLE_MO=$RAM_BUDGET_MO
[ $RAM_UTILISABLE_MO -gt 0 ] || RAM_UTILISABLE_MO=0

# ---------------------------------------------------------------- Disque
CHEMIN=$DOSSIER; while [ ! -e "$CHEMIN" ]; do CHEMIN=$(dirname "$CHEMIN"); done
read -r DISQUE_TOTAL_MO DISQUE_LIBRE_MO DISQUE_FS < <(df -Pm "$CHEMIN" | awk 'NR==2 {print $2, $4, $6}')
DISQUE_LIBRE_PCT=$(( DISQUE_LIBRE_MO * 100 / DISQUE_TOTAL_MO ))
DISQUE_BUDGET_MO=$(( DISQUE_LIBRE_MO - DISQUE_TOTAL_MO * R_DISQUE / 100 ))
[ $DISQUE_BUDGET_MO -gt 0 ] || DISQUE_BUDGET_MO=0

# ---------------------------------------------------------------- GPU
GPU_JSON=(); GPU_UTILISABLE=false; VRAM_TOTAL_MO=0; VRAM_LIBRE_MO=0; GPU_PILOTE=aucun
if command -v nvidia-smi >/dev/null 2>&1; then
  while IFS=',' read -r nom tot util; do
    nom=$(echo "$nom" | xargs); tot=${tot// /}; util=${util// /}
    GPU_JSON+=("{\"fabricant\": \"NVIDIA\", \"nom\": $(js "$nom"), \"integre\": false, \"vram_total_mo\": $tot, \"vram_utilisee_mo\": $util}")
    VRAM_TOTAL_MO=$(( VRAM_TOTAL_MO + tot )); VRAM_LIBRE_MO=$(( VRAM_LIBRE_MO + tot - util )); GPU_PILOTE=cuda
  done < <(nvidia-smi --query-gpu=name,memory.total,memory.used --format=csv,noheader,nounits 2>/dev/null || true)
fi
for dev in /sys/class/drm/card[0-9]*/device; do
  [ -f "$dev/vendor" ] || continue
  case "$(cat "$dev/vendor")" in 0x1002) fab=AMD ;; 0x8086) fab=Intel ;; *) continue ;; esac
  slot=$(basename "$(readlink -f "$dev")")
  nom=$(lspci -s "$slot" -mm 2>/dev/null | awk -F'"' '{print $6}'); nom=${nom:-$fab GPU}
  tot=0; util=0
  [ -f "$dev/mem_info_vram_total" ] && tot=$(( $(cat "$dev/mem_info_vram_total") / 1048576 ))
  [ -f "$dev/mem_info_vram_used" ]  && util=$(( $(cat "$dev/mem_info_vram_used") / 1048576 ))
  # Heuristique : moins de 2 Go de VRAM = GPU intégré (mémoire prise sur la RAM).
  integre=false; { [ "$fab" = Intel ] || [ $tot -lt 2048 ]; } && integre=true
  GPU_JSON+=("{\"fabricant\": \"$fab\", \"nom\": $(js "$nom"), \"integre\": $integre, \"vram_total_mo\": $tot, \"vram_utilisee_mo\": $util}")
  if [ $integre = false ] || [ "$UTILISER_GPU" = oui ]; then
    VRAM_TOTAL_MO=$(( VRAM_TOTAL_MO + tot )); VRAM_LIBRE_MO=$(( VRAM_LIBRE_MO + tot - util ))
    [ "$fab" = AMD ] && [ $GPU_PILOTE = aucun ] && GPU_PILOTE=rocm
  fi
done
case "$UTILISER_GPU" in
  non) GPU_UTILISABLE=false ;;
  oui) [ $VRAM_TOTAL_MO -gt 0 ] && GPU_UTILISABLE=true ;;
  *)   [ $VRAM_TOTAL_MO -ge 4096 ] && GPU_UTILISABLE=true ;;
esac
[ $GPU_UTILISABLE = true ] || GPU_PILOTE=aucun
VRAM_BUDGET_MO=$(( VRAM_TOTAL_MO * (100 - R_VRAM) / 100 ))
[ $GPU_UTILISABLE = true ] || VRAM_BUDGET_MO=0
VRAM_RESERVE_OCTETS=$(( VRAM_TOTAL_MO * R_VRAM / 100 * 1048576 ))

# Mémoire utilisable par le modèle : RAM utilisable + VRAM permise.
MEMOIRE_MODELE_MO=$(( RAM_UTILISABLE_MO + VRAM_BUDGET_MO ))

# ---------------------------------------------------------------- Besoins disque
besoin_comp() { # dossier taille_Mo -> 0 si déjà installé
  if [ -e "$DOSSIER/$1" ]; then echo 0; else echo "$2"; fi
}
BESOIN_OLLAMA_MO=$(besoin_comp ollama/bin/ollama 2800)
[ "$GPU_PILOTE" = rocm ] && [ "$BESOIN_OLLAMA_MO" -gt 0 ] && BESOIN_OLLAMA_MO=$(( BESOIN_OLLAMA_MO + 3000 ))
BESOIN_AIDER_MO=$(besoin_comp aider-venv/bin/aider 900)
BESOIN_BASE_MO=$(( BESOIN_OLLAMA_MO + BESOIN_AIDER_MO ))

modele_installe() { # nom:tag -> vrai si le manifeste existe dans le dossier
  local n=${1%%:*} t=${1#*:}; [ "$t" = "$1" ] && t=latest
  [ -f "$DOSSIER/modeles/manifests/registry.ollama.ai/library/$n/$t" ]
}

# ---------------------------------------------------------------- Catalogue
CATALOGUE_JSON=(); MODELE_AUTO=""; MODELE_DEM_OK=false; MODELE_DEM_TROUVE=false
while IFS='=' read -r nom val; do
  IFS='|' read -r d_go m_go gpu_req <<< "$val"
  d_mo=$(awk -v g="$d_go" 'BEGIN {printf "%d", g*1024}'); m_mo=$(awk -v g="$m_go" 'BEGIN {printf "%d", g*1024}')
  modele_installe "$nom" && { inst=true; d_besoin=0; } || { inst=false; d_besoin=$d_mo; }
  raisons=()
  [ $m_mo -le $MEMOIRE_MODELE_MO ] || raisons+=("mémoire insuffisante (${m_go} Go requis, $((MEMOIRE_MODELE_MO/1024)) Go permis)")
  [ "$gpu_req" != oui ] || [ $GPU_UTILISABLE = true ] || raisons+=("GPU dédié requis")
  [ $(( d_besoin + BESOIN_BASE_MO )) -le $DISQUE_BUDGET_MO ] || raisons+=("disque insuffisant ($(( (d_besoin + BESOIN_BASE_MO) / 1024 )) Go requis, $((DISQUE_BUDGET_MO/1024)) Go permis)")
  compat=true; [ ${#raisons[@]} -eq 0 ] || compat=false
  [ $compat = true ] && MODELE_AUTO=$nom
  if [ "$nom" = "$MODELE_DEMANDE" ]; then MODELE_DEM_TROUVE=true; MODELE_DEM_OK=$compat; fi
  r=""; for x in "${raisons[@]}"; do r+="${r:+, }$(js "$x")"; done
  CATALOGUE_JSON+=("{\"nom\": $(js "$nom"), \"disque_mo\": $d_mo, \"memoire_mo\": $m_mo, \"gpu_requis\": $([ "$gpu_req" = oui ] && echo true || echo false), \"deja_installe\": $inst, \"compatible\": $compat, \"raisons\": [$r]}")
done < <(ini_section catalogue)

# ---------------------------------------------------------------- Vérifications
[ $SILENCE = 1 ] || titre "Analyse du système ($(hostname))"
if [ $SILENCE = 0 ]; then
  info "CPU    : $CPU_MODELE - $CPU_COEURS cœurs / $CPU_THREADS threads, utilisé à $CPU_UTILISE_PCT %"
  info "RAM    : $((RAM_TOTAL_MO/1024)) Go total, $((RAM_DISPO_MO/1024)) Go disponibles"
  info "Disque : $DISQUE_FS - $((DISQUE_LIBRE_MO/1024)) Go libres sur $((DISQUE_TOTAL_MO/1024)) Go ($DISQUE_LIBRE_PCT %)"
  for g in "${GPU_JSON[@]}"; do info "GPU    : $(echo "$g" | python3 -I -c 'import json,sys; g=json.load(sys.stdin); print(g["fabricant"], g["nom"], "-", g["vram_total_mo"], "Mo VRAM", "(intégré)" if g["integre"] else "")')"; done
  [ ${#GPU_JSON[@]} -gt 0 ] || info "GPU    : aucun"
  titre "Limites appliquées (parametre.ini)"
  info "CPU    : $R_CPU % laissés au système -> IA : $CPU_THREADS_IA threads max (quota $CPU_QUOTA_PCT %), modèle sur $NUM_THREAD threads"
  info "RAM    : $R_RAM % laissés -> IA : $((RAM_BUDGET_MO/1024)) Go max (plafond cgroup), $((RAM_UTILISABLE_MO/1024)) Go utilisables maintenant"
  info "VRAM   : $R_VRAM % laissés -> IA : $((VRAM_BUDGET_MO/1024)) Go max$([ $GPU_UTILISABLE = true ] || echo ' (GPU non utilisé)')"
  info "Disque : $R_DISQUE % laissés -> IA : $((DISQUE_BUDGET_MO/1024)) Go installables"
  titre "Vérifications"
fi

[ "$ARCH" = x86_64 ] || [ "$ARCH" = aarch64 ] && verif architecture ok "$ARCH" || verif architecture bloquant "$ARCH non pris en charge par Ollama"
[ $CPU_AVX2 = true ] && verif cpu ok "AVX2 présent" || verif cpu attention "pas d'AVX2 : inférence CPU lente"
if [ $(( 100 - CPU_UTILISE_PCT )) -lt "$R_CPU" ]; then
  verif cpu attention "charge actuelle $CPU_UTILISE_PCT % : moins de $R_CPU % libres en ce moment"
else verif cpu ok "charge actuelle $CPU_UTILISE_PCT %"; fi
if [ $(( RAM_DISPO_MO * 100 / RAM_TOTAL_MO )) -lt "$R_RAM" ]; then
  verif ram attention "seulement $((RAM_DISPO_MO*100/RAM_TOTAL_MO)) % de RAM disponibles (seuil $R_RAM %)"
else verif ram ok "$((RAM_DISPO_MO*100/RAM_TOTAL_MO)) % disponibles (seuil $R_RAM %)"; fi
if [ "$DISQUE_LIBRE_PCT" -lt "$R_DISQUE" ]; then
  verif disque bloquant "$DISQUE_LIBRE_PCT % libres, sous le seuil de $R_DISQUE %"
else verif disque ok "$DISQUE_LIBRE_PCT % libres (seuil $R_DISQUE %)"; fi
if [ $GPU_UTILISABLE = true ]; then verif gpu ok "accélération $GPU_PILOTE, $((VRAM_TOTAL_MO/1024)) Go VRAM"
else verif gpu ok "inférence sur CPU uniquement"; fi
for c in curl tar zstd python3; do
  command -v $c >/dev/null 2>&1 && verif "outil $c" ok "présent" || verif "outil $c" bloquant "commande $c manquante"
done
python3 -c 'import venv, ensurepip' 2>/dev/null && verif "python3-venv" ok "présent" \
  || verif "python3-venv" bloquant "module venv/ensurepip manquant (paquet python3-venv)"
if systemd-run --user --scope -q -p CPUQuota=100% -p MemoryMax=1G true 2>/dev/null; then
  LIMITES_CGROUP=true; verif cgroups ok "plafonds CPU/RAM appliqués par systemd (cgroup utilisateur)"
else
  LIMITES_CGROUP=false; verif cgroups attention "systemd-run --user indisponible : CPU limité par taskset, RAM non plafonnée"
fi

if [ "$MODELE_DEMANDE" = auto ]; then
  MODELE_RETENU=$MODELE_AUTO
  [ -n "$MODELE_RETENU" ] && verif modele ok "auto -> $MODELE_RETENU" \
    || verif modele bloquant "aucun modèle du catalogue ne tient dans les limites"
else
  MODELE_RETENU=$MODELE_DEMANDE
  if [ $MODELE_DEM_TROUVE = false ]; then verif modele bloquant "$MODELE_DEMANDE absent du [catalogue]"
  elif [ $MODELE_DEM_OK = false ]; then verif modele bloquant "$MODELE_DEMANDE dépasse les limites (meilleur choix : ${MODELE_AUTO:-aucun})"
  else verif modele ok "$MODELE_DEMANDE (imposé)"; fi
fi

case $NIVEAU in 0) VERDICT=ok ;; 1) VERDICT=attention ;; *) VERDICT=bloquant ;; esac

# ---------------------------------------------------------------- JSON
joindre() { local IFS=,; echo "$*" | sed 's/},{/},\n    {/g'; }
mkdir -p "$(dirname "$SORTIE")"
cat > "$SORTIE" <<EOF
{
  "date": "$(date -Iseconds)",
  "machine": $(js "$(hostname)"),
  "verdict": "$VERDICT",
  "systeme": {"os": $(js "$OS_NOM"), "noyau": $(js "$NOYAU"), "architecture": "$ARCH"},
  "cpu": {"modele": $(js "$CPU_MODELE"), "coeurs": $CPU_COEURS, "threads": $CPU_THREADS, "avx2": $CPU_AVX2, "utilise_pct": $CPU_UTILISE_PCT},
  "ram": {"total_mo": $RAM_TOTAL_MO, "disponible_mo": $RAM_DISPO_MO},
  "disque": {"chemin": $(js "$DOSSIER"), "point_montage": $(js "$DISQUE_FS"), "total_mo": $DISQUE_TOTAL_MO, "libre_mo": $DISQUE_LIBRE_MO, "libre_pct": $DISQUE_LIBRE_PCT},
  "gpu": {"utilisable": $GPU_UTILISABLE, "pilote": "$GPU_PILOTE", "vram_total_mo": $VRAM_TOTAL_MO, "vram_libre_mo": $VRAM_LIBRE_MO,
    "peripheriques": [$(joindre "${GPU_JSON[@]}")]},
  "limites": {
    "disque_restant_min_pct": $R_DISQUE, "cpu_restant_min_pct": $R_CPU,
    "ram_restant_min_pct": $R_RAM, "vram_restant_min_pct": $R_VRAM
  },
  "budget_ia": {
    "cpu_threads": $CPU_THREADS_IA, "cpu_quota_pct": $CPU_QUOTA_PCT, "num_thread": $NUM_THREAD,
    "ram_max_mo": $RAM_BUDGET_MO, "ram_reservee_mo": $RAM_RESERVE_MO, "ram_utilisable_mo": $RAM_UTILISABLE_MO,
    "vram_max_mo": $VRAM_BUDGET_MO, "vram_reservee_octets": $VRAM_RESERVE_OCTETS,
    "memoire_modele_mo": $MEMOIRE_MODELE_MO, "disque_installable_mo": $DISQUE_BUDGET_MO,
    "limites_cgroup": $LIMITES_CGROUP
  },
  "besoins_disque_mo": {"ollama": $BESOIN_OLLAMA_MO, "aider": $BESOIN_AIDER_MO},
  "modele": {"demande": $(js "$MODELE_DEMANDE"), "recommande": $(js "$MODELE_AUTO"), "retenu": $(js "$MODELE_RETENU")},
  "catalogue": [
    $(joindre "${CATALOGUE_JSON[@]}")
  ],
  "verifications": [
    $(joindre "${VERIFS[@]}")
  ]
}
EOF
python3 -I -m json.tool "$SORTIE" >/dev/null || mourir "Rapport JSON invalide : $SORTIE"

if [ $SILENCE = 0 ]; then
  titre "Résultat : $VERDICT"
  info "Modèle retenu : ${MODELE_RETENU:-aucun}"
  info "Rapport       : $SORTIE"
fi
[ $NIVEAU -lt 2 ] || exit 2
