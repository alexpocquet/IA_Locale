#!/usr/bin/env bash
# Discussion simple avec le modèle local (sans accès aux fichiers).
set -euo pipefail
RACINE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$RACINE/lib/commun.sh"; source "$RACINE/lib/serveur.sh"
ia_demarrer
exec ollama run "${1:-$IA_NOM_LOCAL}"
