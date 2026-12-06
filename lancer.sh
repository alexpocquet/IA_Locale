#!/usr/bin/env bash
# =====================================================================
#  lancer.sh - Ouvre l'agent de l'IA locale (Aider) dans un dossier.
#
#  Usage : ./lancer.sh [dossier_projet] [fichiers / options aider...]
#    sans dossier : dossier courant (ou ~ en cas de double-clic)
#  Lancé hors d'un terminal (double-clic), ouvre une fenêtre de terminal.
#  Si l'IA n'est pas encore installée, propose de lancer install.sh.
# =====================================================================
set -euo pipefail
RACINE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"

# Hors terminal : se relancer dans une fenêtre de terminal.
if [ ! -t 0 ] || [ ! -t 1 ]; then
  [ "$PWD" = "$RACINE" ] && cd "$HOME"   # double-clic : partir du dossier personnel
  for t in x-terminal-emulator gnome-terminal xfce4-terminal mate-terminal konsole xterm; do
    command -v "$t" >/dev/null 2>&1 || continue
    case "$t" in
      gnome-terminal) exec "$t" -- env IA_FENETRE=1 "$RACINE/lancer.sh" "$@" ;;
      *)              exec "$t" -e env IA_FENETRE=1 "$RACINE/lancer.sh" "$@" ;;
    esac
  done
  echo "Aucun terminal graphique trouvé : lancez $0 depuis un terminal." >&2; exit 1
fi

# Installation manquante : la proposer.
if [ ! -f "$RACINE/config/ia.env" ]; then
  echo "L'IA locale n'est pas encore installée dans $RACINE."
  read -r -p "Lancer l'installation maintenant ? [O/n] " rep
  case "${rep,,}" in n|non) exit 0 ;; esac
  "$RACINE/install.sh" || { [ "${IA_FENETRE:-0}" = 1 ] && read -r -p "Entrée pour fermer..." _; exit 1; }
fi

# Premier argument = dossier du projet, s'il s'agit d'un dossier.
if [ $# -gt 0 ] && [ -d "$1" ]; then cd "$1"; shift; fi
echo "Agent IA locale dans : $PWD   (/exit pour quitter, /help pour l'aide)"
if [ "${IA_FENETRE:-0}" = 1 ]; then
  # Fenêtre ouverte par double-clic : laisser lire un éventuel message avant fermeture.
  code=0; "$RACINE/bin/ialocale" "$@" || code=$?
  read -r -p "Appuyez sur Entrée pour fermer..." _; exit $code
fi
exec "$RACINE/bin/ialocale" "$@"
