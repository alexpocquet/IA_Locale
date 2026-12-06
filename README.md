# IA locale prototype

Installe une IA de programmation **100 % locale** (hors-ligne après installation,
sans compte, sans droits root) et la **bride selon les limites que vous fixez** :
part de disque, de CPU, de RAM et de VRAM qui doit toujours rester au système.

- **Serveur de modèles** : [Ollama](https://ollama.com)
- **Assistant de code** : [Aider](https://aider.chat) (modifie vos fichiers, un commit git par modification)
- **Modèle** : choisi automatiquement dans un catalogue (Qwen2.5-Coder, DeepSeek-Coder-V2…)
  selon les capacités de la machine et les limites de `parametre.ini`.

## Installation

```bash
git clone https://github.com/alexpocquet/IA_Locale.git /opt/IA_locale_prototype
cd /opt/IA_locale_prototype
nano parametre.ini          # (facultatif) ajuster les limites
./analyse_system.sh         # (facultatif) voir ce qui sera installé
./install.sh
./lancer.sh ~/mon_projet    # ouvrir l'agent
```

L'IA est installée **dans le dossier du dépôt**, quel qu'il soit : il suffit de le cloner
où on veut. Prérequis : Linux x86_64 ou arm64, `curl`, `tar`, `zstd`, `python3` avec
`python3-venv`. L'analyse signale ce qui manque.

## Utilisation

| Commande | Rôle |
|---|---|
| `./lancer.sh [projet] [fichiers]` | ouvre l'agent dans un projet ; propose l'installation si besoin ; double-clic = ouvre un terminal |
| `ialocale [fichiers]` | terminal de l'IA (Aider) dans le dossier courant, disponible partout |
| `bin/coder.sh [projet]` | assistant de code Aider dans un projet (défaut : dossier courant) |
| `bin/discuter.sh` | discussion simple avec le modèle |
| `bin/etat.sh` | consommation de l'IA face aux limites |
| `bin/arreter.sh` | arrête l'IA et libère la mémoire |

La commande `ialocale` est un lien créé dans `~/.local/bin` (nom et dossier
réglables dans `parametre.ini`, `commande_terminal` vide = pas de commande).
Un fichier existant du même nom qui n'appartient pas à l'installation n'est jamais écrasé.

Le serveur démarre tout seul au premier appel et reste chargé `keep_alive` (30 min par défaut).

## Les fichiers

| Fichier | Rôle |
|---|---|
| `parametre.ini` | limites d'utilisation, choix du modèle, versions, catalogue |
| `analyse_system.sh` | mesure CPU, RAM, disque, GPU/VRAM, applique les limites, choisit le modèle, écrit `rapport_analyse.json` |
| `lancer.sh` | ouvre l'agent (Aider) dans un dossier |
| `install.sh` | lance l'analyse puis télécharge et configure Ollama, Aider et le modèle |
| `bin/` | scripts d'utilisation (dont `surveillance.sh`, lancé automatiquement) |
| `lib/` | fonctions communes |

Créés par l'installation (ignorés par git) : `ollama/`, `aider-venv/`, `modeles/`,
`config/`, `logs/`, `run/`, `rapport_analyse.json`.

## Comment les limites sont appliquées

Chaque limite de `[limites]` est la part de la ressource qui **reste au système**.

| Limite | Effet |
|---|---|
| `cpu_restant_min_pct` | plafond `CPUQuota` cgroup sur le serveur IA + nombre de threads du modèle (`num_thread`) |
| `ram_restant_min_pct` | plafond `MemoryMax` cgroup ; le modèle doit tenir dans *RAM disponible − réserve* ; la surveillance arrête l'IA si la RAM disponible passe sous la réserve |
| `vram_restant_min_pct` | marge réservée par Ollama sur chaque GPU (`OLLAMA_GPU_OVERHEAD`) |
| `disque_restant_min_pct` | vérifiée avant chaque téléchargement, au démarrage, et en continu par la surveillance |

Les plafonds cgroup passent par `systemd-run --user` (sans root). Sans systemd, le
CPU est limité par `taskset` + `nice` et la RAM n'est pas plafonnée (signalé par l'analyse).

`action_depassement = arreter` stoppe le serveur IA si une réserve est franchie en
cours d'utilisation ; `avertir` se contente d'une notification et d'une ligne dans
`logs/surveillance.log`.

## Le rapport d'analyse

`rapport_analyse.json` contient le matériel détecté, les limites, le budget calculé
pour l'IA, la compatibilité de chaque modèle du catalogue (avec les raisons d'un refus)
et la liste des vérifications. Code de retour de `analyse_system.sh` : `0` installable,
`2` bloquant.

```bash
python3 -m json.tool rapport_analyse.json
jq '.catalogue[] | {nom, compatible, raisons}' rapport_analyse.json
```

## Changer de modèle ou de limites

Modifiez `parametre.ini` (par exemple `modele = qwen2.5-coder:3b`, ou une autre
réserve) puis relancez `./install.sh` : ce qui est déjà installé est conservé,
seuls la configuration et le modèle changent. Un modèle imposé qui dépasse les
limites est refusé, sauf avec `./install.sh --force`.

## Désinstaller

```bash
bin/arreter.sh && rm -f ~/.local/bin/ialocale && rm -rf ollama aider-venv modeles config logs run rapport_analyse.json
```
