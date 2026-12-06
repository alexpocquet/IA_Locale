# shellcheck shell=bash
# Fonctions communes aux scripts du projet (à sourcer).

RACINE="${RACINE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
INI="${IA_INI:-$RACINE/parametre.ini}"

if [ -t 1 ]; then
  C_OK=$'\e[32m'; C_ATT=$'\e[33m'; C_ERR=$'\e[31m'; C_TIT=$'\e[1;36m'; C_RAZ=$'\e[0m'
else
  C_OK=; C_ATT=; C_ERR=; C_TIT=; C_RAZ=
fi
titre()  { echo; echo "${C_TIT}== $* ==${C_RAZ}"; }
info()   { echo "  $*"; }
ok()     { echo "  ${C_OK}[OK]${C_RAZ} $*"; }
avert()  { echo "  ${C_ATT}[ATTENTION]${C_RAZ} $*"; }
erreur() { echo "  ${C_ERR}[ERREUR]${C_RAZ} $*" >&2; }
mourir() { erreur "$*"; exit 1; }

# ini_lire SECTION CLE [DEFAUT] : valeur d'une clé du fichier INI.
ini_lire() {
  local v
  v=$(awk -v s="$1" -v k="$2" '
    { sub(/[;#].*/, "") }
    /^[ \t]*\[/ { gsub(/[][ \t]/, ""); sec = $0; next }
    sec == s {
      i = index($0, "="); if (!i) next
      key = substr($0, 1, i - 1); gsub(/^[ \t]+|[ \t]+$/, "", key)
      if (key == k) { val = substr($0, i + 1); gsub(/^[ \t]+|[ \t]+$/, "", val); print val; exit }
    }' "$INI")
  echo "${v:-${3:-}}"
}

# ini_section SECTION : lignes "cle=valeur" d'une section, dans l'ordre.
ini_section() {
  awk -v s="$1" '
    { sub(/[;#].*/, "") }
    /^[ \t]*\[/ { gsub(/[][ \t]/, ""); sec = $0; next }
    sec == s && index($0, "=") {
      i = index($0, "="); key = substr($0, 1, i - 1); val = substr($0, i + 1)
      gsub(/^[ \t]+|[ \t]+$/, "", key); gsub(/[ \t]/, "", val); print key "=" val
    }' "$INI"
}

# Lecture d'un champ du rapport JSON : json_lire FICHIER chemin.vers.cle
json_lire() {
  python3 -I -c 'import json,sys
d=json.load(open(sys.argv[1]))
for k in sys.argv[2].split("."): d=d[int(k)] if isinstance(d,list) else d[k]
print(d if not isinstance(d,bool) else str(d).lower())' "$1" "$2"
}

# Pourcentage d'espace disque libre du système de fichiers contenant $1.
disque_libre_pct() { df -P "$1" | awk 'NR==2 { printf "%d", $4 * 100 / $2 }'; }
# Pourcentage de RAM disponible.
ram_dispo_pct() { awk '/MemTotal/ {t=$2} /MemAvailable/ {a=$2} END { printf "%d", a*100/t }' /proc/meminfo; }
