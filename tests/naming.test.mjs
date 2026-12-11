// Garde de renommage — « un symbole supprimé n'est plus référencé nulle part ».
//
// ## Ce que ce test garantit, et ce qu'il ne garantit PAS
//
// C'est une **liste de refus** (KNOWN_STALE) de symboles retirés à la suite
// d'une décision d'architecture. Un nom n'y entre qu'au moment où sa
// suppression est décidée, donc : si quelqu'un renomme `foo` en `bar` et
// oublie d'ajouter `foo` à cette liste, rien ici ne le voit. La protection
// n'est donc PAS automatique — elle repose sur la discipline d'ajouter
// l'entrée dans le commit qui supprime le symbole. C'est documenté ici
// volontairement, dans l'assertion qui échoue, plutôt que masqué.
//
// En revanche, ce qu'il couvre réellement : `contents/`, `tests/` ET
// `scripts/`. La version précédente ne scannait que `contents/`, donc un nom
// périmé réintroduit dans un test ou dans un script passait.
//
// ## Pourquoi un masque et non un `stripComments`
//
// La version précédente supprimait les commentaires, puis réutilisait
// `m.index` (un décalage dans la chaîne STRIPPÉE) pour trancher la chaîne
// BRUTE : les deux divergent dès qu'un commentaire précède la correspondance,
// et le `file:line` rapporté était donc FAUX — précisément la sortie dont un
// développeur a besoin pour aller corriger. Elle tronquait aussi toute ligne
// contenant `//` hors URL, donc `const s = "Rueil // Malmaison"` devenait
// `const s = "Rueil ` et décalait tout ce qui suivait.
//
// Ici chaque caractère qui n'est pas du CODE est remplacé par un ESPACE : la
// longueur est conservée et les retours à la ligne sont intacts. L'index d'une
// correspondance dans le masque est donc aussi son index dans le texte brut,
// et le numéro de ligne est exact par construction.
//
// Le masque couvre aussi les littéraux de chaîne et de regex : c'est ce qui
// supprime les faux positifs de la version précédente. Un littéral n'est de
// toute façon pas une référence, et le rapport affiche désormais la ligne
// source pour que le diagnostic soit actionnable.

import { strict as assert } from 'node:assert'
import { readdirSync, readFileSync } from 'node:fs'
import { join, extname, relative } from 'node:path'
import { fileURLToPath } from 'node:url'
import { test } from 'node:test'

const HERE = fileURLToPath(new URL('.', import.meta.url))
const ROOT = join(HERE, '..')
const SCAN_DIRS = ['contents', 'tests', 'scripts']
const SCAN_EXTS = new Set(['.qml', '.js', '.mjs', '.sh'])

// Ce fichier se déclare lui-même : sans l'exclusion, chaque nom de
// KNOWN_STALE serait relu dans la liste qui le contient.
const SELF = fileURLToPath(new URL('naming.test.mjs', import.meta.url))

// Symboles retirés — ajouter une entrée DANS LE COMMIT qui supprime le nom.
// Format : [nom, remplaçant ou raison de la suppression].
const KNOWN_STALE = [
  ['showNotifications', 'showAnnouncementsPanel'],
  ['configGeneral', 'configMain'],
  ['getDefaultPrayer', 'Logic.DEFAULT_PRAYER'],
  ['getDefaultIcon', 'Logic.DEFAULT_ICON'],
  ['getDefaultCity', 'Logic.DEFAULT_CITY'],
  ['getDefaultCountry', 'Logic.DEFAULT_COUNTRY'],
  ['getDefaultTimezone', 'Logic.DEFAULT_TIMEZONE'],
  ['getDefaultUrl', 'Logic.DEFAULT_URL'],
  ['getDefaultLocale', 'Logic.DEFAULT_LOCALE'],
  ['xhrObj', 'xhr (déduplication du parent TimeoutTimer)'],
  ['MAWAQIT_URL_RE', 'parseMawaqitUrl (F-06 : regex non ancrée supprimée)'],
  ['applyFridayOverride', 'supprimé — substitution Dhuhr/Jumua inlinée'],
  ['lastRefreshClickMs', 'refreshReady + refreshCooldownTimer (I-1)'],
  ['_recomposeCacheResult', 'supprimé — écriture sans lectrice (M7)'],
]

// Ancre de DÉCLARATION : redéclarer un symbole volontairement supprimé est
// toujours un bug (quelqu'un a réintroduit un nom mort), alors qu'une simple
// occurrence peut n'être qu'une référence pendante. Les deux catégories sont
// rapportées, la déclaration d'abord, car c'est elle qui accuse la
// réintroduction.
//
// Le TYPE est optionnel et indispensable : en QML la déclaration est
// `property string showNotifications: …` — un ancrage naïf
// `(?:function|property|signal)\s+<nom>` ne reconnaîtrait que les properties
// sans type et manquerait tous les cas réels. Le type est cover par
// `[\w.]+` plus un éventuel générique `list<Item>`.
// `readonly` et `default property` sont couverts : le motif démarre sur
// `property`, qui suit dans les deux cas.
const declRe = name =>
  new RegExp('(?:function|signal)\\s+' + name + '\\b'
    + '|property\\s+(?:[\\w.]+(?:<[^>\\n]*>)?\\s+)?' + name + '\\b', 'g')
const refRe = name => new RegExp('\\b' + name + '\\b', 'g')

// Un `/` ouvre un littéral de regex (et non une division) quand le dernier
// caractère significatif précédent est l'un de ces marqueurs, ou quand le
// mot-clé qui le précède est l'un de ceux-ci. Heuristique suffisante pour
// ce dépôt : il n'y a aucune division ni littéral ambigu (un littéral suit
// toujours `=`, `(`, `,`, `:`, `[`, un mot-clé, ou l'ouverture d'un bloc).
const REGEX_PREV_CHARS = /[(,=:[!&|?{};+\-*%~^<>]$/
const REGEX_PREV_KEYWORD =
  /\b(?:return|typeof|instanceof|in|of|new|delete|void|case|do|else|yield|await)$/

// Remplace tout ce qui n'est pas du code exécutable par un ESPACE.
// Longueur et retours à la ligne conservés.
function maskNonCode(raw) {
  const out = []
  const n = raw.length
  let i = 0
  let codeTail = '' // queue de code déjà émise, pour la détection de regex
  const emit = (ch, isCode) => {
    // Un retour à la ligne est de la STRUCTURE, pas du contenu : le masquer
    // par une espace décalerait tous les numéros de ligne suivants — c'est
    // exactement le défaut que ce masque remplace, et il s produit dès qu'un
    // commentaire de bloc ou une chaîne tient sur plusieurs lignes. On le
    // préserve donc toujours, quelle que soit la zone.
    out.push(ch === '\n' ? '\n' : (isCode ? ch : ' '))
    if (isCode && ch !== ' ' && ch !== '\n') codeTail += ch
  }
  while (i < n) {
    const ch = raw[i]
    const next = raw[i + 1]
    if (ch === '/' && next === '/') {
      while (i < n && raw[i] !== '\n') { emit(raw[i], false); ++i }
      continue
    }
    if (ch === '/' && next === '*') {
      emit('/', false); emit('*', false); i += 2
      while (i < n && !(raw[i] === '*' && raw[i + 1] === '/')) { emit(raw[i], false); ++i }
      if (i < n) { emit('*', false); emit('/', false); i += 2 }
      continue
    }
    if (ch === '"' || ch === "'" || ch === '`') {
      const quote = ch
      emit(quote, false); ++i
      while (i < n && raw[i] !== quote) {
        if (raw[i] === '\\') {
          emit(raw[i], false)
          emit(i + 1 < n ? raw[i + 1] : ' ', false)
          i += 2
          continue
        }
        emit(raw[i], false); ++i
      }
      if (i < n) { emit(quote, false); ++i }
      codeTail += '"'
      continue
    }
    if (ch === '/') {
      const isRegex = codeTail === ''
        || REGEX_PREV_CHARS.test(codeTail)
        || REGEX_PREV_KEYWORD.test(codeTail)
      if (isRegex) {
        emit('/', false); ++i
        let inClass = false
        while (i < n) {
          const c = raw[i]
          if (c === '\\') {
            emit(c, false)
            emit(i + 1 < n ? raw[i + 1] : ' ', false)
            i += 2
            continue
          }
          if (c === '[') inClass = true
          else if (c === ']') inClass = false
          else if (c === '\n') break
          else if (c === '/' && !inClass) { emit(c, false); ++i; break }
          emit(c, false); ++i
        }
        while (i < n && /[a-z]/.test(raw[i])) { emit(raw[i], false); ++i }
        codeTail += '/'
        continue
      }
    }
    emit(ch, true); ++i
  }
  return out.join('')
}

function lineOf(mask, index) {
  let line = 1
  for (let k = 0; k < index; ++k) if (mask.charCodeAt(k) === 10) ++line
  return line
}

// Deux passes par nom : d'abord les déclarations (positions retenues), puis
// les références — en excluant la position d'une déclaration déjà comptée, ce
// qui évite qu'un même `function xhrObj(` soit rapporté deux fois.
function findStaleRefs(text) {
  const mask = maskNonCode(text)
  const lines = text.split('\n')
  const decls = []
  const refs = []
  for (const [name] of KNOWN_STALE) {
    const at = new Set()
    const dRe = declRe(name)
    let m
    while ((m = dRe.exec(mask)) !== null) {
      // m.index pointe sur le DÉBUT de la ancre (« function », « property »…)
      // ; c'est la position du NOM qu'il faut mémoriser, sinon la passe des
      // références ne reconnaîtra pas la même occurrence et la comptera deux fois.
      at.add(m.index + m[0].length - name.length)
      decls.push({ name, index: m.index + m[0].length - name.length })
      if (m.index === dRe.lastIndex) dRe.lastIndex++
    }
    const rRe = refRe(name)
    while ((m = rRe.exec(mask)) !== null) {
      if (!at.has(m.index)) refs.push({ name, index: m.index })
      if (m.index === rRe.lastIndex) rRe.lastIndex++
    }
  }
  const locate = hit => {
    const line = lineOf(mask, hit.index)
    return { ...hit, line, src: (lines[line - 1] ?? '').trim() }
  }
  decls.sort((a, b) => a.index - b.index)
  refs.sort((a, b) => a.index - b.index)
  return { mask, decls: decls.map(locate), refs: refs.map(locate) }
}

// === Auto-tests du masque =================================================
//
// Sans eux, une régression du masque serait invisible : le scan ne
// rapporterait RIEN, donc la suite resterait verte — c'est-à-dire exactement
// le mode de panne « test qui ne peut pas échouer » que ce fichier corrige
// chez les autres. Ils sont écrits contre des fragments synthétiques, dont un
// qui reproduit le défaut T-18 (un commentaire avant la correspondance).

const STALE = 'xhrObj'

test('maskNonCode conserve la longueur et les retours à la ligne', () => {
  const src = 'function f() { // "xhrObj" xhrObj\n  return 1\n}\n'
  const mask = maskNonCode(src)
  assert.equal(mask.length, src.length)
  assert.equal((mask.match(/\n/g) || []).length, (src.match(/\n/g) || []).length)
  assert.ok(mask.includes('function f()'), 'le code reste visible')
})

test('maskNonCode écarte commentaires, chaînes et regex', () => {
  const src = [
    '// xhrObj dans un commentaire',
    'var a = "Rueil // Malmaison"; var b = "https://mawaqit.net/xhrObj"',
    'var re = /xhrObj/;',
    'var q = total / 2;',
  ].join('\n')
  const mask = maskNonCode(src)
  assert.ok(!mask.includes(STALE), 'aucun nom périmé ne doit rester dans le masque')
  // « Rueil // Malmaison » est un contenu de chaîne : il est masqué comme
  // une chaîne, mais la ligne NE DOIT PAS être tronquée — c'est ce que
  // faisait l'ancien stripper (`(^|[^:])\/\/[^\n]*`), qui coupait la ligne au
  // premier `//` hors URL et décalait tout ce qui suivait.
  assert.ok(!mask.includes('Rueil'), 'le contenu d’une chaîne n’est pas du code')
  assert.ok(mask.includes('var b = '),
    'le code situé APRÈS la chaîne doit rester visible et aligné')
  assert.equal(mask.length, src.length, 'la longueur doit être conservée malgré le //')
  assert.ok(mask.includes('var a = '), 'le début de déclaration reste du code')
  assert.ok(mask.includes('/ 2'), 'une division reste du code')
})

test('maskNonCode distingue une division d’un littéral de regex', () => {
  const div = maskNonCode('const ratio = count / days;')
  assert.ok(div.includes('/'), 'la division est du code')
  assert.ok(div.includes('const ratio'), '…et rien autour n’est masqué')
  const re = maskNonCode('const re = /a\\/b[/]c/;')
  assert.ok(!re.includes('a'), 'un littéral de regex est masqué')
  assert.ok(re.includes('const re = '), '…et le reste de la ligne est aligné')
  const afterKeyword = maskNonCode('return /xhrObj/;')
  assert.ok(!afterKeyword.includes(STALE), 'un regex après un mot-clé est masqué')
})

test('le numéro de ligne rapporté est exact (T-18)', () => {
  // La version précédente retirait les commentaires des lignes 1 et 2 : la
  // correspondance de la ligne 3 se trouvait alors rapportée ligne 1.
  const src = [
    '// un commentaire volontairement long pour décaler les décalages',
    '// ' + STALE + ' dans un commentaire : ignoré',
    'var x = ' + STALE + ';',
  ].join('\n')
  const found = findStaleRefs(src)
  assert.equal(found.refs.length, 1)
  assert.equal(found.refs[0].line, 3, 'le numéro de ligne doit viser la ligne réelle')
  assert.equal(found.refs[0].src, 'var x = xhrObj;')
})

test('un retour à la ligne dans un masque reste un retour à la ligne (T-18)', () => {
  // Régression du masque lui-même : un commentaire de bloc ou une chaîne
  // multiligne ne doit PAS voir ses \n remplacés par des espaces, sinon tous
  // les numéros de ligne SitUÉS APRÈS sont faux — c'est-à-dire le défaut que
  // le masque est censé corriger.
  const src = [
    '/* commentaire de bloc',
    '   sur deux lignes */',
    'var t = `ligne 1',
    'ligne 2`;',
    'var z = ' + STALE + ';',
  ].join('\n')
  const mask = maskNonCode(src)
  assert.equal((mask.match(/\n/g) || []).length, 4,
    'les 4 retours à la ligne du source doivent survivre au masquage')
  const found = findStaleRefs(src)
  assert.equal(found.refs.length, 1)
  assert.equal(found.refs[0].line, 5,
    'la référence est en ligne 5, après un bloc de commentaires et une chaîne multilignes')
})

test('une occurrence en position de déclaration est classée « déclaration »', () => {
  const declared = findStaleRefs('function ' + STALE + '(a) { return a }')
  assert.equal(declared.decls.length, 1)
  assert.equal(declared.refs.length, 0, 'une déclaration n’est pas aussi une référence')
  for (const qml of ['property var ' + STALE + ': null', 'property string ' + STALE + ': ""',
    'readonly property int ' + STALE + ': 0', 'default property alias ' + STALE + ': other.text',
    'property list<Item> ' + STALE + ': []', 'signal ' + STALE + '()']) {
    assert.equal(findStaleRefs(qml).decls.length, 1, 'ancre de declaration : ' + qml)
  }
  // Un type NE doit pas pouvoir se faire passer pour le nom : le motif est
  // ancré sur le nom, pas sur n'importe quel identifiant de la déclaration.
  assert.equal(findStaleRefs('property int ' + STALE + 'Count: 0').decls.length, 0)
  // Un simple appel n'est pas une déclaration.
  const call = findStaleRefs('this.' + STALE + '(1)')
  assert.equal(call.decls.length, 0)
  assert.equal(call.refs.length, 1)
})

test('la liste de refus reste utilisable (identifiants valides)', () => {
  // Un nom mal formé (espace, point, caractère spécial) produirait une regex
  // qui ne correspond à rien — ou une regex invalide qui ne lève jamais ici.
  // Le scan resterait vert sans rien regarder : on vérifie donc la forme.
  for (const [name] of KNOWN_STALE) {
    assert.match(name, /^[A-Za-z_][A-Za-z0-9_]*$/, 'nom invalide dans KNOWN_STALE : ' + name)
    const probe = refRe(name)
    assert.ok(probe.test('a ' + name + ' b'), 'le motif doit matcher le nom isolé : ' + name)
    assert.ok(!probe.test(name + 'Extra'), 'le motif doit respecter les frontières : ' + name)
  }
})

// === Scan réel ============================================================

const findings = []
function check(p) {
  const raw = readFileSync(p, 'utf8')
  const rel = relative(ROOT, p)
  // Un seul masquage du fichier : findStaleRefs est appelé une fois, sinon
  // le coût double sur les 16 fichiers de contents/ pour rien.
  const found = findStaleRefs(raw)
  for (const [kind, hits] of [['DÉCLARATION', found.decls], ['RÉFÉRENCE', found.refs]]) {
    for (const hit of hits) findings.push({ file: rel, kind, ...hit })
  }
}
function scan(dir) {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const p = join(dir, entry.name)
    if (entry.isDirectory()) scan(p)
    else if (SCAN_EXTS.has(extname(entry.name)) && p !== SELF) check(p)
  }
}

for (const d of SCAN_DIRS) scan(join(ROOT, d))

test('aucun symbole de KNOWN_STALE n’est redéclaré ni référencé', () => {
  if (findings.length === 0) return
  const report = findings
    .map(f => `  ${f.kind.padEnd(11)} ${f.file}:${f.line}  ${f.name}\n      ${f.src}`)
    .join('\n')
  assert.fail('Symboles supprimés, toujours présents dans le code :\n' + report
    + '\n\nRappel : ajouter une entrée dans KNOWN_STALE ne rend PAS ce test '
    + 'prospectif — un renommage oublié dans la liste passe inapercu.')
})
