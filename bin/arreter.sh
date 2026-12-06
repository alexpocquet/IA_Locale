#!/usr/bin/env bash
# Arrête le serveur IA et la surveillance, libère la mémoire.
set -uo pipefail
RACINE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$RACINE/lib/commun.sh"; source "$RACINE/lib/serveur.sh"
if ia_actif; then ia_arreter; echo "IA arrêtée."; else ia_arreter; echo "IA déjà arrêtée."; fi
