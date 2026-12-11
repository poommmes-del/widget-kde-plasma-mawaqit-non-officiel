#!/bin/sh
# install-icon.sh — installe l'icône du widget dans le thème d'icônes de
# l'utilisateur (hicolor).
#
# Pourquoi : KPackage n'installe PAS `icon.png` du paquet. L'`"Icon"` de
# metadata.json (`mawaqit-native`) est un nom de THÈME (QIcon::fromTheme) :
# sans cette copie, le widget affiche l'icône générique après une
# installation neuve. Corrige le constat I5 de l'audit 2026-10-15.
#
# Idempotent : réinstaller écrase simplement la copie.
#
# REL-06 : DESTDIR (packaging/staging) préfixe le chemin d'installation ;
# HOME/XDG_DATA_HOME absents = erreur explicite plutôt que chemin cassé
# du type `/icons/hicolor/...` à la racine.
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
SRC="$ROOT/icon.png"

if [ ! -f "$SRC" ]; then
    echo "install-icon.sh: $SRC introuvable" >&2
    exit 1
fi

# XDG_DATA_HOME prime sur HOME (spec XDG) ; sans les deux, on ne peut pas
# deviner une destination — erreur claire, jamais d'écriture à un chemin
# relatif ou racine deviné.
if [ -n "${XDG_DATA_HOME:-}" ]; then
    DATA_HOME="$XDG_DATA_HOME"
elif [ -n "${HOME:-}" ]; then
    DATA_HOME="$HOME/.local/share"
else
    echo "install-icon.sh: ni XDG_DATA_HOME ni HOME ne sont définis ;" >&2
    echo "  définissez l'un des deux (ou posez DESTDIR avec XDG_DATA_HOME absolu)" >&2
    exit 1
fi

DEST="${DESTDIR:-}$DATA_HOME/icons/hicolor/96x96/apps/mawaqit-native.png"

mkdir -p "$(dirname -- "$DEST")"
install -m 644 "$SRC" "$DEST"
echo "install-icon.sh: $SRC -> $DEST"

# Rafraîchissement du cache d'icônes : best-effort et seulement hors
# staging DESTDIR (un staging n'a pas à invalider le cache de la machine
# qui emballe). gtk-update-icon-cache peut être absent : pas un échec.
if [ -z "${DESTDIR:-}" ] && command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -f "$DATA_HOME/icons/hicolor" 2>/dev/null || true
fi
