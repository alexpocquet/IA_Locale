#!/usr/bin/env bash
# Assistant de code (Aider + modèle local) dans un projet.
# Usage : bin/coder.sh [dossier_projet] [options aider...]   (défaut : dossier courant)
set -euo pipefail
RACINE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$RACINE/lib/commun.sh"; source "$RACINE/lib/serveur.sh"
ia_demarrer
cd "${1:-.}"; shift || true
exec aider --model "ollama_chat/$IA_NOM_LOCAL" \
  --model-settings-file "$IA_DIR/config/aider.model.settings.yml" \
  --model-metadata-file "$IA_DIR/config/aider.model.metadata.json" \
  --chat-language "$IA_LANGUE" --dark-mode --map-tokens 2048 "$@"
