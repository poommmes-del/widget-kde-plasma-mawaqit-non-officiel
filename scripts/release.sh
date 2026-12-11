#!/bin/sh
# scripts/release.sh — construit l'archive blanche de distribution.
#
# Liste blanche (F-28) : metadata.json, contents/, notifyrc, README.md,
# LICENSE, CREDITS, icon.png. Tout le reste est exclu (VCS, .codegraph,
# .headroom, .serena, tests/, review.md, node_modules, .superpowers/,
# .agents/, .codex/, .github/, scripts/).
#
# Format : `.zip`. NB l'audit affirmait que `kpackagetool6 --install` refuse
# un `.tar.gz` (« KPackage n'accepte qu'un repertoire ou un .zip ») : c'est
# FAUX sur KF6. kpackagetool6 2.0 installe un .tar.gz sans erreur (verifie
# ici : `Installation reussie`, metadata.json present apres extraction).
# Le `.zip` est retenu parce qu'il est le format de distribution du KDE Store,
# qu'il est lui aussi accepte (verifie), et qu'il se fige plus simplement
# (mtime + ordre + attributs fixes) qu'un tar + gzip.
#
# Reproductible : entrees triees, mtimes a zero, uid/gid nuls, pas de champ
# extra, niveau de compression fixe. Deux builds du meme arbre donnent le
# meme sha256.
#
# Etapes : staging copie sur liste blanche -> validation d'installabilite via
# kpackagetool6 (root isole, sans toucher au systeme) -> .zip -> auto-test
# du contenu (la liste reelle DOIT etre exactement la liste blanche) ->
# somme de controle sha256 a cote de l'artefact.
#
# Note : le brief prescrivait `kpackagetool6 --package <dir>`, option
# inexistante dans kpackagetool6 6.x ; l'equivalent strict est
# `--install` avec `--packageroot` isole (meme validation du paquet).
#
# Usage : ./scripts/release.sh [--outdir=dist] [--bump=X.Y.Z]
#                               [--allow-downgrade] [--require-tag]
#   --bump : semver STRICT (X.Y.Z), strictement supérieur à la version
#            courante (sauf --allow-downgrade). Toutes les gardes (égalité des
#            versions, semver courant, arbre propre hors les deux fichiers de
#            version) passent AVANT la moindre écriture ; l'écriture de
#            metadata.json + package.json est atomique (fichiers temporaires
#            + os.replace). Puis s'arrête — flux en 2 temps : committer ce
#            bump, puis relancer sans --bump pour builder (une archive ne
#            peut pas être bâtie sur l'arbre que le bump vient de muter).
#   --require-tag : (builder) exige que HEAD soit exactement tagué
#            v<version> (`git describe --exact-match`).
# Sortie : <outdir>/mawaqit-native-<version>.zip
#          <outdir>/mawaqit-native-<version>.zip.sha256

set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
OUTDIR="$ROOT/dist"
VERSION=""
BUMP=""
ALLOW_DOWNGRADE=""
REQUIRE_TAG=""

for arg in "$@"; do
    case "$arg" in
        --outdir=*)
            OUTDIR="${arg#--outdir=}"
            if [ -z "$OUTDIR" ]; then
                echo "release.sh: --outdir= vide" >&2
                exit 2
            fi
            ;;
        --outdir)
            echo "release.sh: --outdir attend une valeur (--outdir=dist)" >&2
            exit 2
            ;;
        --bump=*) BUMP="${arg#--bump=}" ;;
        --bump)
            echo "release.sh: --bump attend une valeur (--bump=0.2.0)" >&2
            exit 2
            ;;
        --allow-downgrade) ALLOW_DOWNGRADE=1 ;;
        --require-tag) REQUIRE_TAG=1 ;;
        -h|--help)
            echo "usage: scripts/release.sh [--outdir=dist] [--bump=X.Y.Z] [--allow-downgrade] [--require-tag]" >&2
            exit 0
            ;;
        *)
            echo "release.sh: argument inconnu '$arg'" >&2
            exit 2
            ;;
    esac
done

# REL-09 : --outdir ne doit pas fuir l'arbre par une composante '..', et un
# chemin relatif est ancré sur la racine (pas sur le cwd de l'appelant).
case "/$OUTDIR/" in
    */../*)
        echo "release.sh: --outdir ne doit pas contenir de composante '..': '$OUTDIR'" >&2
        exit 2
        ;;
esac
case "$OUTDIR" in
    /*) ;;
    *) OUTDIR="$ROOT/$OUTDIR" ;;
esac

# --- Preconditions -----------------------------------------------------------
for f in metadata.json package.json README.md LICENSE CREDITS \
         org.kde.plasma.mawaqit.native.notifyrc icon.png; do
    if [ ! -f "$ROOT/$f" ]; then
        echo "release.sh: manque $f à la racine" >&2
        exit 1
    fi
done
if [ ! -d "$ROOT/contents" ]; then
    echo "release.sh: manque contents/ à la racine" >&2
    exit 1
fi
if ! command -v kpackagetool6 >/dev/null 2>&1; then
    echo "release.sh: kpackagetool6 introuvable (paquet Plasma requis)" >&2
    exit 127
fi

# --- Lecture des versions (chemin passe en argv, jamais interpole) -----------
read_version() {
    python3 -c 'import json,sys
try:
    node = json.load(open(sys.argv[1]))
    for key in sys.argv[2].split("."):
        node = node[key]
    print(node)
except (OSError, ValueError, KeyError, TypeError) as e:
    sys.exit("release.sh: %s : %s illisible (%s)" % (sys.argv[1], sys.argv[2], e))' \
        "$1" "$2"
}

VERSION="$(read_version "$ROOT/metadata.json" KPlugin.Version)"
PKG_VERSION="$(read_version "$ROOT/package.json" version)"

# --- Garde-fous release (AVANT toute écriture, y compris --bump) -------------
# Cohérence metadata.json <-> package.json : les deux fichiers portent la
# version, donc une archive peut être estampillée 0.1.0 alors que son contenu
# est un 0.2.0 en gestation. Refusé ici, pas découvert à l'installation.
if [ "$PKG_VERSION" != "$VERSION" ]; then
    echo "release.sh: metadata.json=$VERSION != package.json=$PKG_VERSION" >&2
    exit 1
fi
# Validation stricte : `[0-9]*.[0-9]*.[0-9]*` laissait passer '1.2.3.4'.
if ! printf '%s\n' "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    echo "release.sh: version non-semver: '$VERSION'" >&2
    exit 1
fi
# Un `../` dans la version s'echapperait de OUTDIR — et la ligne de rejet
# plus bas fait `rm -f "$ARCHIVE"`, donc une suppression hors du repertoire
# choisi par l'operateur. On valide la chaine ET on verifie le confinement.
case "$VERSION" in
    */*|*..*|'') echo "release.sh: version non sur: '$VERSION'" >&2; exit 1 ;;
esac

if [ -n "$BUMP" ]; then
    # REL-04 : toutes les gardes ont déjà passé ; le bump ne peut que réussir
    # ou échouer sans rien écrire (écriture atomique ci-dessous).
    if ! printf '%s\n' "$BUMP" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
        echo "release.sh: version non-semver: '$BUMP' (attendu X.Y.Z)" >&2
        exit 1
    fi
    if [ -z "$ALLOW_DOWNGRADE" ]; then
        if ! python3 -c 'import sys
bump = tuple(int(x) for x in sys.argv[1].split("."))
current = tuple(int(x) for x in sys.argv[2].split("."))
sys.exit(0 if bump > current else 1)' "$BUMP" "$VERSION"; then
            echo "release.sh: --bump=$BUMP doit être strictement supérieur à la version courante $VERSION (ou --allow-downgrade)" >&2
            exit 1
        fi
    fi
    if [ -d "$ROOT/.git" ]; then
        if [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=all -- . ':(exclude)metadata.json' ':(exclude)package.json')" ]; then
            echo "release.sh: worktree sale (hors metadata.json/package.json) — commite ou stash avant de bumper" >&2
            exit 1
        fi
    fi
    python3 -c 'import json, os, sys
contents = []
for path, dotted in ((sys.argv[1], "KPlugin.Version"), (sys.argv[2], "version")):
    with open(path) as fh:
        data = json.load(fh)
    keys = dotted.split(".")
    node = data
    for key in keys[:-1]:
        node = node[key]
    node[keys[-1]] = sys.argv[3]
    contents.append((path, json.dumps(data, indent=2, ensure_ascii=False) + "\n"))
tmps = []
try:
    for path, text in contents:
        tmp = "%s.tmp.%d" % (path, os.getpid())
        tmps.append(tmp)
        with open(tmp, "w") as fh:
            fh.write(text)
    for (path, _text), tmp in zip(contents, tmps):
        os.replace(tmp, path)
except OSError as e:
    for tmp in tmps:
        try:
            os.remove(tmp)
        except OSError:
            pass
    sys.exit("release.sh: écriture atomique du bump échouée, fichiers inchangés (%s)" % e)
' "$ROOT/metadata.json" "$ROOT/package.json" "$BUMP"
    echo "release.sh: version bumpée vers $BUMP (metadata.json + package.json)" >&2
    # Le bump MUTE deux fichiers ; builder dans la foulée est refusé par la
    # garde « worktree sale » du mode builder. On s'arrête donc ici.
    echo "release.sh: committe ce bump, puis relance ./scripts/release.sh pour builder" >&2
    exit 0
fi

if [ -d "$ROOT/.git" ]; then
    if [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=all)" ]; then
        echo "release.sh: worktree sale — commite ou stash avant de builder" >&2
        echo "release.sh: (une archive est indiscernable d'un rebuild si elle est" >&2
        echo "release.sh:  produite depuis un arbre non commité)" >&2
        exit 1
    fi
fi

# REL-08 : --require-tag lie l'archive à un tag exact v<version> de HEAD.
if [ -n "$REQUIRE_TAG" ]; then
    if ! git -C "$ROOT" describe --exact-match --tags "v$VERSION" >/dev/null 2>&1; then
        echo "release.sh: --require-tag : HEAD n'est pas exactement tagué v$VERSION" >&2
        exit 1
    fi
fi

ARCHIVE="$OUTDIR/mawaqit-native-$VERSION.zip"
case "$ARCHIVE" in
    *..*|/*/../*) echo "release.sh: chemin d'archive non sur: '$ARCHIVE'" >&2; exit 1 ;;
esac

# --- Staging sur liste blanche ----------------------------------------------
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/mawaqit-release-XXXXXX")"
INSTALLROOT=""
KPKG_LOG=""

cleanup() {
    rm -rf "$STAGE"
    [ -n "$INSTALLROOT" ] && rm -rf "$INSTALLROOT"
    [ -n "$KPKG_LOG" ] && rm -f "$KPKG_LOG"
    return 0
}
# n-23 : le trap INT/TERM doit aussi terminer le processus. Sans `exit`, un
# Ctrl-C pendant le zip supprimait $STAGE et le script continuait dans son
# auto-test sur un staging deja detruit.
trap cleanup EXIT
trap 'cleanup; exit 130' INT TERM

cp "$ROOT/metadata.json" "$ROOT/README.md" "$ROOT/LICENSE" "$ROOT/CREDITS" \
   "$ROOT/icon.png" "$ROOT/org.kde.plasma.mawaqit.native.notifyrc" "$STAGE/"
cp -r "$ROOT/contents" "$STAGE/contents"

# REL-05 : `cp -r contents` embarque tout — l'auto-test vérifie le manifeste
# complet, mais on purge les artefacts connus pour ne pas les livrer.
find "$STAGE/contents" \( -name '.DS_Store' -o -name '*~' -o -name '*.bak' \
     -o -name '__pycache__' -o -name '.git' \) -exec rm -rf {} + 2>/dev/null || true
find "$STAGE/contents" -mindepth 1 -type d -empty -delete 2>/dev/null || true

# --- Validation kpackagetool6 (root isolé, sans effet système) ---------------
INSTALLROOT="$(mktemp -d "${TMPDIR:-/tmp}/mawaqit-packageroot-XXXXXX")"
# n-21 : `mktemp` avec un suffixe `.log` n'est pas portable (BSD/macOS sont
# plus stricts sur la position des XXXXXX). On suffixe apres coup.
KPKG_LOG="$(mktemp "${TMPDIR:-/tmp}/mawaqit-kpackage-XXXXXX").log"
if ! kpackagetool6 --type Plasma/Applet --packageroot "$INSTALLROOT" \
        --install "$STAGE" >"$KPKG_LOG" 2>&1; then
    echo "release.sh: kpackagetool6 refuse le staging :" >&2
    cat "$KPKG_LOG" >&2
    exit 1
fi
if ! kpackagetool6 --type Plasma/Applet --packageroot "$INSTALLROOT" \
        --show org.kde.plasma.mawaqit.native >/dev/null 2>&1; then
    echo "release.sh: paquet introuvable après install isolée" >&2
    exit 1
fi

# --- Archive reproductible ---------------------------------------------------
# `zip` n'est pas garanti sur un runner minimal et le python3 est déjà une
# dependance dure du script : le zip est donc construit par la stdlib, avec
# entrees triees, mtime fige et attributs fixes.
mkdir -p "$OUTDIR"
python3 -c 'import os, sys, zipfile
stage, out = sys.argv[1], sys.argv[2]
entries = []
for root, dirs, files in os.walk(stage):
    dirs.sort()
    rel = os.path.relpath(root, stage)
    for d in dirs:
        entries.append((os.path.normpath(os.path.join(rel, d)) + "/", None))
    for f in files:
        entries.append((os.path.normpath(os.path.join(rel, f)), os.path.join(root, f)))
entries.sort()
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for name, path in entries:
        info = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
        info.compress_type = zipfile.ZIP_DEFLATED
        info.create_system = 3
        info.external_attr = ((0o40755) << 16 | 0x10) if path is None else (0o100644) << 16
        z.writestr(info, b"" if path is None else open(path, "rb").read())
' "$STAGE" "$ARCHIVE"

# --- Auto-test du contenu ----------------------------------------------------
# REL-05 : manifeste COMPLET — la liste réelle des entrées de l'archive doit
# être exactement celle du staging (fichiers + répertoires suffixés '/'),
# pas seulement ses entrées de premier niveau.
if ! python3 -c 'import os, sys, zipfile
stage, archive = sys.argv[1], sys.argv[2]
expected = set()
for root, dirs, files in os.walk(stage):
    rel = os.path.relpath(root, stage)
    for d in dirs:
        expected.add(os.path.normpath(os.path.join(rel, d)) + "/")
    for f in files:
        expected.add(os.path.normpath(os.path.join(rel, f)))
with zipfile.ZipFile(archive) as z:
    actual = set(z.namelist())
ok = True
missing = expected - actual
if missing:
    sys.stderr.write("release.sh: MANQUANT dans l archive : %s\n" % ", ".join(sorted(missing)))
    ok = False
extra = actual - expected
if extra:
    sys.stderr.write("release.sh: HORS MANIFESTE dans l archive : %s\n" % ", ".join(sorted(extra)))
    ok = False
sys.exit(0 if ok else 1)
' "$STAGE" "$ARCHIVE"; then
    rm -f "$ARCHIVE"
    echo "release.sh: archive REJETÉE (manifeste incomplet ou entrées en trop)" >&2
    exit 1
fi

# --- Somme de contrôle -------------------------------------------------------
# Sans elle, un téléchargement n'est vérifiable contre rien et un rebuild
# est indiscernable d'une vraie release.
# M12 : `sha256sum` est GNU ; sur BSD/macOS c'est `shasum -a 256`. Le script
# prend déjà soin du portable ailleurs — même contrat ici.
if command -v sha256sum >/dev/null 2>&1; then
    SHA_CMD="sha256sum"
elif command -v shasum >/dev/null 2>&1; then
    SHA_CMD="shasum -a 256"
else
    echo "release.sh: ni sha256sum ni shasum introuvables" >&2
    exit 127
fi
( cd "$OUTDIR" && $SHA_CMD "$(basename "$ARCHIVE")" > "$(basename "$ARCHIVE").sha256" )

echo "release.sh: OK $ARCHIVE ($(wc -c < "$ARCHIVE") octets)"
echo "release.sh:    sha256 $(cut -d' ' -f1 < "$ARCHIVE.sha256")"
