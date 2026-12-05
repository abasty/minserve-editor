/// Les modifications du graphe, faites **dans le texte** du service : chacune
/// prend le texte YAML et rend le nouveau texte, en ne touchant que les lignes
/// concernées (commentaires et mise en forme du reste sont conservés).
///
/// Chaque fonction vérifie que le texte de départ est un service valide, et que
/// le résultat l'est aussi : sinon elle lance [EditException] et le texte n'est
/// pas modifié.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:minserve_core/minserve_core.dart';
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

import 'macro_call.dart' show macroCallText;

/// Une modification refusée, avec la raison en français.
class EditException implements Exception {
  EditException(this.message);

  final String message;

  @override
  String toString() => message;
}

final _nameRe = RegExp(r'^[A-Za-z0-9_-]+$');

/// Pourquoi [name] n'est pas un nom de page utilisable, ou `null` s'il l'est.
String? pageNameError(String name, Iterable<String> existing) {
  if (name.isEmpty) return 'Un nom est nécessaire.';
  if (!_nameRe.hasMatch(name)) {
    return 'Lettres, chiffres, « - » et « _ » seulement.';
  }
  if (existing.contains(name)) return 'Une page porte déjà ce nom.';
  return null;
}

/// Les touches qu'une règle peut utiliser.
const ruleKeys = [
  'envoi',
  'retour',
  'repetition',
  'annulation',
  'sommaire',
  'correction',
  'suite',
];

/// Un endroit du texte qui désigne une page.
class PageRef {
  PageRef(this.path, this.where, {this.removable = false});

  /// Chemin dans le YAML de la valeur qui contient le nom de la page.
  final List<Object> path;

  /// Où c'est, pour l'afficher (`page a, règle 3`, `debut`...).
  final String where;

  /// Vrai si c'est une règle (élément d'une liste) qu'on peut supprimer avec
  /// la page ; faux si c'est une valeur seule (`debut`, `exec.suivant`...) qu'il
  /// faut changer à la main.
  final bool removable;
}

// --- Lecture ---

YamlMap _rootOf(String text) {
  final doc = loadYaml(text);
  if (doc is! YamlMap) throw EditException('Le texte n\'est pas un service.');
  return doc;
}

YamlMap _pagesOf(YamlMap root) {
  final pages = root['pages'];
  if (pages is! YamlMap) throw EditException('Le service n\'a pas de pages.');
  return pages;
}

bool _names(Object? value, String page) =>
    value != null && (value is String || value is int) && '$value' == page;

/// Valide [text] avec le code du serveur.
void _requireValid(String text) {
  try {
    Service.parseString(text);
  } on Object catch (e) {
    throw EditException(
      'Corrigez d\'abord les erreurs du texte : ${_message(e)}',
    );
  }
}

String _message(Object e) => e is ServiceException ? e.message : '$e';

String _checked(String result) {
  try {
    Service.parseString(result);
  } on Object catch (e) {
    throw EditException('Le service ne serait plus valide : ${_message(e)}');
  }
  return result;
}

/// Tous les endroits de [text] qui désignent la page [page].
List<PageRef> pageReferences(String text, String page) {
  final root = _rootOf(text);
  final refs = <PageRef>[];

  void scalar(List<Object> path, String where) {
    Object? node = root;
    for (final key in path) {
      if (node is YamlMap) {
        node = node[key];
      } else if (node is YamlList && key is int && key < node.length) {
        node = node[key];
      } else {
        return;
      }
    }
    if (_names(node, page)) refs.add(PageRef(path, where));
  }

  void rules(List<Object> listPath, String where) {
    Object? list = root;
    for (final key in listPath) {
      list = list is YamlMap ? list[key] : null;
    }
    if (list is! YamlList) return;
    for (var i = 0; i < list.length; i++) {
      final rule = list[i];
      if (rule is YamlMap && _names(rule['suivant'], page)) {
        refs.add(
          PageRef(
            [...listPath, i, 'suivant'],
            '$where, règle ${i + 1}',
            removable: true,
          ),
        );
      }
    }
  }

  scalar(['debut'], 'debut');
  scalar(['guide'], 'guide');
  scalar(['mdp_obligatoire'], 'mdp_obligatoire');
  scalar(['acces', 'sinon'], 'acces (défaut), sinon');
  rules(['raccourcis'], 'raccourcis');
  for (final name in _pagesOf(root).keys) {
    scalar(['pages', name, 'acces', 'sinon'], 'page $name, acces.sinon');
    scalar(['pages', name, 'exec', 'suivant'], 'page $name, exec.suivant');
    rules(['pages', name, 'action', 'saisies'], 'page $name');
  }
  return refs;
}

// --- Aides d'édition ---

/// La dernière ligne (à partir de 0) de [node] : sa fin est parfois au début de
/// la ligne suivante, devant l'indentation.
int _lastLine(YamlNode node, List<String> lines, int start) {
  final end = node.span.end;
  var line = end.line;
  if (line > start &&
      line < lines.length &&
      lines[line]
          .substring(0, end.column.clamp(0, lines[line].length))
          .trim()
          .isEmpty) {
    line--;
  }
  return line;
}

/// Retire du texte l'élément en [path] : ses lignes entières, avec les
/// commentaires collés au-dessus si [comments]. C'est le texte qui est coupé,
/// pas yaml_edit qui retire : il emporterait aussi le commentaire qui suit.
///
/// Si l'élément (d'une liste) n'est pas seul sur ses lignes, comme dans
/// `[a, b]`, yaml_edit s'en charge.
String _cut(String text, List<Object> path, {required bool comments}) {
  final e = YamlEditor(text);
  final node = e.parseAt(path);
  final lines = text.split('\n');
  var start = node.span.start.line;
  final key = path.last;
  if (key is String) {
    final parent = e.parseAt(path.sublist(0, path.length - 1)) as YamlMap;
    for (final k in parent.nodes.keys) {
      if (k is YamlScalar && '${k.value}' == key) start = k.span.start.line;
    }
  }
  final end = _lastLine(node, lines, start);
  if (key is int) {
    final before = lines[node.span.start.line].substring(
      0,
      node.span.start.column,
    );
    final after = lines[end].substring(
      node.span.end.column.clamp(0, lines[end].length),
    );
    final alone =
        RegExp(r'^\s*-\s*$').hasMatch(before) &&
        (after.trim().isEmpty || after.trim().startsWith('#'));
    if (!alone) return (e..remove(path)).toString();
  }
  if (comments) {
    while (start > 0 && lines[start - 1].trimLeft().startsWith('#')) {
      start--;
    }
  }
  lines.removeRange(start, end + 1);
  return lines.join('\n');
}

// --- Modifications ---

/// Ajoute une page [name] sans saisie (une page d'affichage), à la fin de
/// `pages`.
String addPage(String text, String name) {
  final error = pageNameError(name, _pagesOf(_rootOf(text)).keys.cast());
  if (error != null) throw EditException('Nom « $name » : $error');
  _requireValid(text);
  final e = YamlEditor(text);
  e.update(
    ['pages', name],
    {
      'ecran': [
        'efface',
        {'ecrit': name},
      ],
    },
  );
  return _checked(e.toString());
}

/// Renomme la page [from] en [to], et toutes les références à elle.
String renamePage(String text, String from, String to) {
  final pages = _pagesOf(_rootOf(text));
  if (!pages.containsKey(from)) {
    throw EditException('Il n\'y a pas de page « $from ».');
  }
  final error = pageNameError(to, pages.keys.cast());
  if (error != null) throw EditException('Nom « $to » : $error');
  _requireValid(text);

  final e = YamlEditor(text);
  for (final ref in pageReferences(text, from)) {
    e.update(ref.path, to);
  }
  // Le nom de la page est une clé : yaml_edit ne sait pas la renommer, on
  // remplace son texte à la place.
  final result = e.toString();
  for (final key in _pagesOf(_rootOf(result)).nodes.keys) {
    if (key is YamlScalar && '${key.value}' == from) {
      final span = key.span;
      return _checked(
        result.replaceRange(span.start.offset, span.end.offset, to),
      );
    }
  }
  throw EditException('Il n\'y a pas de page « $from ».');
}

/// Supprime la page [name], avec les commentaires qui la précèdent, et les
/// règles qui y mènent. Refuse si une autre valeur y renvoie (page de départ,
/// `exec.suivant`...) : [pageReferences] dit lesquelles.
String removePage(String text, String name) {
  final pages = _pagesOf(_rootOf(text));
  if (!pages.containsKey(name)) {
    throw EditException('Il n\'y a pas de page « $name ».');
  }
  _requireValid(text);

  final refs = [
    for (final r in pageReferences(text, name))
      if (!(r.path.length > 1 && r.path[0] == 'pages' && r.path[1] == name)) r,
  ];
  final blocking = [
    for (final r in refs)
      if (!r.removable) r.where,
  ];
  if (blocking.isNotEmpty) {
    throw EditException(
      'La page « $name » est encore utilisée par : ${blocking.join(', ')}. '
      'Changez-le d\'abord dans le texte.',
    );
  }

  var current = text;
  // De la fin au début : les numéros des règles restent justes.
  final rules = [for (final r in refs) r.path.sublist(0, r.path.length - 1)]
    ..sort(_laterFirst);
  for (final path in rules) {
    current = _removeItem(current, path);
  }

  return _checked(_cut(current, ['pages', name], comments: true));
}

/// Ordre des chemins d'éléments de liste : les listes l'une après l'autre, et
/// dans chacune le dernier élément d'abord.
int _laterFirst(List<Object> a, List<Object> b) {
  final listA = a.sublist(0, a.length - 1).join('/');
  final listB = b.sublist(0, b.length - 1).join('/');
  if (listA != listB) return listA.compareTo(listB);
  return (b.last as int).compareTo(a.last as int);
}

/// Supprime l'élément de liste en [path] (dernier élément : son numéro).
/// Retirer la dernière règle d'une page lui retire aussi sa saisie : le service
/// n'accepte pas de saisie sans règle.
String _removeItem(String text, List<Object> path) {
  final listPath = path.sublist(0, path.length - 1);
  final index = path.last as int;
  final list = YamlEditor(text).parseAt(listPath) as YamlList;
  if (list.length == 1) {
    // Les raccourcis ne peuvent pas être une liste vide : on retire la clé.
    if (listPath.length == 1 && listPath[0] == 'raccourcis') {
      return _cut(text, listPath, comments: false);
    }
    if (listPath.length == 4 && listPath[0] == 'pages') {
      final page = listPath.sublist(0, 2);
      return _cut(_cut(text, [...page, 'action'], comments: false), [
        ...page,
        'entree',
      ], comments: false);
    }
  }
  // Les commentaires au-dessus du premier élément décrivent plutôt la liste.
  return _cut(text, path, comments: index > 0);
}

/// Les pages qui perdraient leur saisie si on supprimait la page [name] : celles
/// dont toutes les règles y mènent.
List<String> pagesLosingInput(String text, String name) {
  final pages = _pagesOf(_rootOf(text));
  final lost = <String>[];
  for (final entry in pages.entries) {
    if (entry.key == name) continue;
    final page = entry.value;
    final action = page is YamlMap ? page['action'] : null;
    final saisies = action is YamlMap ? action['saisies'] : null;
    if (saisies is! YamlList || saisies.isEmpty) continue;
    if (saisies.every((r) => r is YamlMap && _names(r['suivant'], name))) {
      lost.add('${entry.key}');
    }
  }
  return lost;
}

/// Vrai si la page [from] n'a qu'une règle de la page [from].
bool isOnlyRule(String text, String from) {
  final page = _pagesOf(_rootOf(text))[from];
  final action = page is YamlMap ? page['action'] : null;
  final saisies = action is YamlMap ? action['saisies'] : null;
  return saisies is YamlList && saisies.length == 1;
}

/// Le nom d'une page tel qu'on l'écrit dans une valeur : tel quel, sauf s'il se
/// lirait comme autre chose qu'une chaîne (`123`, `true`...).
String _pageScalar(String name) =>
    RegExp(r'^[A-Za-z_][A-Za-z0-9_-]*$').hasMatch(name) &&
        !const {
          'true',
          'false',
          'null',
          'yes',
          'no',
          'on',
          'off',
          'y',
          'n',
        }.contains(name.toLowerCase())
    ? name
    : yamlString(name);

/// Une règle, écrite comme dans les services : `{choix: "1", touche: envoi,
/// suivant: page}`.
String _ruleText(String? choice, String key, String to) =>
    '{${choice == null ? '' : 'choix: ${yamlString(choice)}, '}touche: $key, '
    'suivant: ${_pageScalar(to)}}';

/// Ajoute à la page [from] une règle : la touche [key] (et la saisie [choice]
/// si elle est donnée) mène à la page [to]. Une page sans saisie en reçoit une.
String addRule(
  String text,
  String from,
  String to, {
  String key = 'envoi',
  String? choice,
}) {
  final pages = _pagesOf(_rootOf(text));
  final page = pages[from];
  if (page is! YamlMap) throw EditException('Il n\'y a pas de page « $from ».');
  if (!pages.containsKey(to)) {
    throw EditException('Il n\'y a pas de page « $to ».');
  }
  if (!ruleKeys.contains(key)) throw EditException('Touche inconnue : $key.');
  if (page.containsKey('exec')) {
    throw EditException(
      'La page « $from » lance un programme : sa suite est le « suivant » de '
      'son exec (à changer dans le texte).',
    );
  }
  _requireValid(text);

  final c = (choice == null || choice.isEmpty) ? null : choice;
  final rule = loadYamlNode(_ruleText(c, key, to));
  final e = YamlEditor(text);
  final base = ['pages', from];
  if (!page.containsKey('action')) {
    // Une zone d'une ligne en bas de l'écran, juste assez large pour le choix,
    // écrite à la suite de la page : yaml_edit rangerait les clés par ordre
    // alphabétique.
    final pad = ' ' * page.span.start.column;
    final lines = text.split('\n');
    final last = _lastLine(page, lines, page.span.start.line);
    lines.insertAll(last + 1, [
      '${pad}entree:',
      '$pad  zonesaisie: {L: 24, C: 1, cols: ${c?.length ?? 1}, '
          'curseur: ${c != null ? 'visible' : 'invisible'}}',
      '$pad  validation: [$key]',
      '${pad}action:',
      '$pad  saisies:',
      '$pad    - ${_ruleText(c, key, to)}',
    ]);
    return _checked(lines.join('\n'));
  }

  final validation = (page['entree'] as YamlMap?)?['validation'];
  if (validation is YamlList && !validation.value.contains(key)) {
    e.appendToList([...base, 'entree', 'validation'], key);
  }
  final action = page['action'] as YamlMap;
  if (action['saisies'] is YamlList) {
    e.appendToList([...base, 'action', 'saisies'], rule);
  } else {
    e.update([...base, 'action', 'saisies'], [rule]);
  }
  return _checked(e.toString());
}

/// Supprime la règle [index] de la page [from] (avec les commentaires qui la
/// précèdent). [to] est la page qu'elle devait désigner : une garde contre un
/// texte qui aurait changé entre-temps.
String removeRule(String text, String from, int index, String to) {
  final pages = _pagesOf(_rootOf(text));
  final page = pages[from];
  final action = page is YamlMap ? page['action'] : null;
  final saisies = action is YamlMap ? action['saisies'] : null;
  if (saisies is! YamlList || index < 0 || index >= saisies.length) {
    throw EditException('La règle ${index + 1} de « $from » n\'existe plus.');
  }
  final rule = saisies[index];
  if (rule is! YamlMap || !_names(rule['suivant'], to)) {
    throw EditException('La règle ${index + 1} de « $from » a changé.');
  }
  _requireValid(text);
  return _checked(
    _removeItem(text, ['pages', from, 'action', 'saisies', index]),
  );
}

// --- Valeurs d'une page (formulaires) ---

/// La valeur en [path] dans [text], ou `null` si elle n'existe pas. Tables et
/// listes sont rendues telles que lues (`YamlMap`, `YamlList`).
Object? valueAt(String text, List<Object> path) {
  Object? node = loadYaml(text);
  for (final key in path) {
    if (node is YamlMap) {
      node = node[key];
    } else if (node is YamlList &&
        key is int &&
        key >= 0 &&
        key < node.length) {
      node = node[key];
    } else {
      return null;
    }
  }
  return node;
}

/// Écrit [value] en [path] (une clé d'une table), en créant les tables qui
/// manquent sur le chemin. Le reste du texte ne change pas.
String setValue(String text, List<Object> path, Object value) {
  _requireValid(text);
  final e = YamlEditor(text);
  // La première table du chemin qui n'existe pas : on y écrit tout le reste.
  for (var i = 1; i < path.length; i++) {
    if (valueAt(text, path.sublist(0, i + 1)) != null) continue;
    Object nested = value;
    for (var j = path.length - 1; j > i; j--) {
      nested = {path[j]: nested};
    }
    e.update(path.sublist(0, i + 1), nested);
    return _checked(e.toString());
  }
  e.update(path, value);
  return _checked(e.toString());
}

/// Retire la clé en [path], et les tables que ça laisse vides (jusqu'à la page
/// exclue). Sans effet si la clé n'existe pas.
String removeValue(String text, List<Object> path) {
  _requireValid(text);
  if (valueAt(text, path) == null) return text;
  var target = path;
  while (target.length > 3) {
    final parent = valueAt(text, target.sublist(0, target.length - 1));
    if (parent is YamlMap && parent.length == 1) {
      target = target.sublist(0, target.length - 1);
    } else {
      break;
    }
  }
  final parent = valueAt(text, target.sublist(0, target.length - 1));
  if (parent is YamlMap && parent.style == CollectionStyle.FLOW) {
    final out = (YamlEditor(text)..remove(target)).toString();
    return _checked(_tidyFlow(out, target.sublist(0, target.length - 1)));
  }
  return _checked(_cut(text, target, comments: false));
}

/// Retire l'espace que `yaml_edit` laisse après `{` quand on retire la
/// première clé d'une table en ligne.
String _tidyFlow(String text, List<Object> mapPath) {
  final node = YamlEditor(text).parseAt(mapPath);
  final span = node.span;
  if (span.text.startsWith('{ ')) {
    return text.replaceRange(span.start.offset + 1, span.start.offset + 2, '');
  }
  return text;
}

/// Déplace la règle [index] de la page [page] de [delta] places (-1 : plus
/// tôt, +1 : plus tard) : l'ordre des règles compte (la première qui convient
/// l'emporte).
String moveRule(String text, String page, int index, int delta) {
  final saisies = valueAt(text, ['pages', page, 'action', 'saisies']);
  final to = index + delta;
  if (saisies is! YamlList ||
      index < 0 ||
      index >= saisies.length ||
      to < 0 ||
      to >= saisies.length) {
    throw EditException('Cette règle ne peut pas bouger.');
  }
  _requireValid(text);
  return _checked(
    _swapItems(text, ['pages', page, 'action', 'saisies'], index, to, 'règle'),
  );
}

/// Échange deux éléments d'une liste écrits chacun sur une ligne : seul leur
/// texte change de place.
String _swapItems(
  String text,
  List<Object> listPath,
  int index,
  int to,
  String what,
) {
  final e = YamlEditor(text);
  final a = e.parseAt([...listPath, index]);
  final b = e.parseAt([...listPath, to]);
  final first = a.span.start.offset < b.span.start.offset ? a : b;
  final second = identical(first, a) ? b : a;
  final firstText = first.span.text;
  final secondText = second.span.text;
  if (firstText.contains('\n') || secondText.contains('\n')) {
    throw EditException(
      'Cette $what s\'écrit sur plusieurs lignes : déplacez-la dans le texte.',
    );
  }
  final out = text.replaceRange(
    second.span.start.offset,
    second.span.end.offset,
    firstText,
  );
  return out.replaceRange(
    first.span.start.offset,
    first.span.end.offset,
    secondText,
  );
}

/// Qui peut ouvrir une page.
enum AccessMode {
  /// La page n'écrit pas d'`acces` : elle suit le défaut du service.
  inherit,

  /// `acces: {connecte: false}` : ouverte à tous, même si le défaut ferme.
  open,

  /// `acces: {connecte: true, ...}` : réservée aux utilisateurs connectés.
  members,
}

/// Réécrit l'`acces` de la page [page] d'après [mode] et, pour [AccessMode.members],
/// la page de renvoi [otherwise], le [message] et [provisional] (ouvert aux mots de
/// passe provisoires). Les autres clés de la page ne changent pas.
String setAccess(
  String text,
  String page, {
  required AccessMode mode,
  String? otherwise,
  String? message,
  bool provisional = false,
}) {
  final path = ['pages', page, 'acces'];
  if (mode == AccessMode.inherit) return removeValue(text, path);
  final value = {
    'connecte': mode == AccessMode.members,
    if (mode == AccessMode.members && otherwise != null) 'sinon': otherwise,
    if (mode == AccessMode.members && message != null && message.isNotEmpty)
      'message': message,
    if (mode == AccessMode.members && provisional) 'mdp_provisoire': true,
  };
  return setValue(
    text,
    path,
    wrapAsYamlNode(value, collectionStyle: CollectionStyle.FLOW),
  );
}

/// Le mode d'accès écrit dans la page [page], et ses réglages.
({AccessMode mode, String? otherwise, String? message, bool provisional})
accessOf(String text, String page) {
  final node = valueAt(text, ['pages', page, 'acces']);
  if (node == null) {
    return (
      mode: AccessMode.inherit,
      otherwise: null,
      message: null,
      provisional: false,
    );
  }
  if (node is YamlMap) {
    final members = node['connecte'] != false;
    return (
      mode: members ? AccessMode.members : AccessMode.open,
      otherwise: node['sinon'] == null ? null : '${node['sinon']}',
      message: node['message'] == null ? null : '${node['message']}',
      provisional: node['mdp_provisoire'] == true,
    );
  }
  // La forme courte `acces: connecte`.
  return (
    mode: AccessMode.members,
    otherwise: null,
    message: null,
    provisional: false,
  );
}

// --- L'écran d'une page ---

/// Une instruction de l'`ecran` d'une page, telle qu'elle est écrite dans le
/// texte : `efface`, `position: {L: 3, C: 5}`...
class ScreenItem {
  const ScreenItem(this.index, this.text, this.name, this.multiline);

  final int index;

  /// Son texte, sans le tiret de liste.
  final String text;

  /// Le nom de l'instruction (`position`, `ecrit`...).
  final String name;

  /// Vrai si elle s'écrit sur plusieurs lignes (`si`, `fois`...).
  final bool multiline;
}

/// Les instructions de l'`ecran` de la page [page] ; vide si elle n'en a pas ou
/// si le texte n'est pas lisible.
List<ScreenItem> screenItems(String text, String page) {
  try {
    final list = YamlEditor(text).parseAt(['pages', page, 'ecran']);
    if (list is! YamlList) return const [];
    final lines = text.split('\n');
    return [
      for (var i = 0; i < list.nodes.length; i++)
        _screenItem(i, list.nodes[i], lines),
    ];
  } on Object {
    return const [];
  }
}

ScreenItem _screenItem(int index, YamlNode node, List<String> lines) {
  final start = node.span.start.line;
  final end = _contentEnd(node, lines);
  final multiline = end > start;
  final text = multiline
      ? [
          lines[start].substring(node.span.start.column),
          ...lines.sublist(start + 1, end + 1),
        ].join('\n')
      : _oneLine(node);
  final value = node is YamlMap
      ? (node.keys.isEmpty ? '' : '${node.keys.first}')
      : '${node.value}';
  return ScreenItem(index, text, value, multiline);
}

/// La dernière ligne d'écriture de [node] : l'étendue d'une table peut englober
/// les lignes vides ou les commentaires qui la suivent.
int _contentEnd(YamlNode node, List<String> lines) {
  final start = node.span.start.line;
  var end = _lastLine(node, lines, start);
  while (end > start &&
      (lines[end].trim().isEmpty || lines[end].trimLeft().startsWith('#'))) {
    end--;
  }
  return end;
}

/// Le texte d'une instruction écrite sur une seule ligne : l'étendue d'une
/// table ne s'arrête pas toujours à sa dernière ligne, on la coupe.
String _oneLine(YamlNode node) => node.span.text.split('\n').first.trimRight();

/// Vérifie que [item] est une instruction écrite sur une ligne : un mot, ou
/// `mot: valeur`.
void _checkInstruction(String item) {
  final text = item.trim();
  if (text.isEmpty) {
    throw EditException('Une instruction ne peut pas être vide.');
  }
  if (text.contains('\n')) {
    throw EditException('Une instruction tient sur une ligne ici.');
  }
  Object? value;
  try {
    value = loadYaml(text);
  } on YamlException catch (e) {
    throw EditException('Instruction illisible : ${e.message}');
  }
  if (value is YamlMap) {
    if (value.length != 1) {
      throw EditException('Une instruction n\'a qu\'une clé : `nom: valeur`.');
    }
  } else if (value is! String) {
    throw EditException('Une instruction est un mot ou `nom: valeur`.');
  }
}

/// Le texte de la liste `ecran` de [page], ses éléments et les lignes du texte.
({YamlList list, List<String> lines}) _screenOf(String text, String page) {
  final list = YamlEditor(text).parseAt(['pages', page, 'ecran']);
  if (list is! YamlList) throw EditException('Cet écran n\'a pas de liste.');
  return (list: list, lines: text.split('\n'));
}

/// Le texte qui précède l'élément [node] sur sa ligne (`      - `), ou `null` si
/// la liste n'est pas écrite un élément par ligne.
String? _dash(YamlNode node, List<String> lines) {
  final before = lines[node.span.start.line].substring(
    0,
    node.span.start.column,
  );
  return RegExp(r'^\s*-\s+$').hasMatch(before) ? before : null;
}

/// La clé `ecran` d'une page.
YamlNode _screenKey(YamlMap page) =>
    page.nodes.keys.cast<YamlNode>().firstWhere((k) => k.value == 'ecran');

/// Ajoute l'instruction [item] à l'écran de [page], en position [index] (la
/// fin si [index] vaut le nombre d'instructions).
String insertScreenItem(String text, String page, int index, String item) {
  _requireValid(text);
  _checkInstruction(item);
  final line = item.trim();
  final node = YamlEditor(text).parseAt(['pages', page]);
  if (node is! YamlMap) throw EditException('Il n\'y a pas de page « $page ».');
  final lines = text.split('\n');
  final ecran = node.nodes['ecran'];
  if (ecran is! YamlList) throw EditException('L\'écran n\'est pas une liste.');
  if (index < 0 || index > ecran.length) {
    throw EditException('Cette place n\'existe pas.');
  }
  if (ecran.isEmpty) {
    // `ecran: []` : on le remplace par une liste, une instruction par ligne.
    final key = _screenKey(node);
    final pad = ' ' * key.span.start.column;
    lines.replaceRange(key.span.start.line, key.span.start.line + 1, [
      '${pad}ecran:',
      '$pad  - $line',
    ]);
    return _checked(lines.join('\n'));
  }
  final dash = _dash(ecran.nodes[0], lines);
  if (dash == null) {
    throw EditException(
      'Cet écran est écrit en ligne : ajoutez l\'instruction dans le texte.',
    );
  }
  final at = index < ecran.length
      ? ecran.nodes[index].span.start.line
      : _lastLine(ecran.nodes.last, lines, ecran.nodes.last.span.start.line) +
            1;
  lines.insert(at, '$dash$line');
  return _checked(lines.join('\n'));
}

/// Retire l'instruction [index] de l'écran de [page]. La dernière retirée,
/// l'écran reste, vide (`ecran: []`) : le service exige la clé.
String removeScreenItem(String text, String page, int index) {
  _requireValid(text);
  final s = _screenOf(text, page);
  if (index < 0 || index >= s.list.length) {
    throw EditException('Cette instruction n\'existe pas.');
  }
  final base = ['pages', page, 'ecran'];
  if (s.list.length == 1) {
    final node = YamlEditor(text).parseAt(['pages', page]) as YamlMap;
    final key = _screenKey(node);
    final first = key.span.start.line;
    final last = _lastLine(s.list, s.lines, first);
    s.lines.replaceRange(first, last + 1, [
      '${' ' * key.span.start.column}ecran: []',
    ]);
    return _checked(s.lines.join('\n'));
  }
  return _checked(_cut(text, [...base, index], comments: index > 0));
}

/// Remplace l'instruction [index] par [item] (une ligne).
String replaceScreenItem(String text, String page, int index, String item) {
  _requireValid(text);
  _checkInstruction(item);
  final s = _screenOf(text, page);
  if (index < 0 || index >= s.list.length) {
    throw EditException('Cette instruction n\'existe pas.');
  }
  final node = s.list.nodes[index];
  final start = node.span.start.line;
  if (_contentEnd(node, s.lines) > start) {
    throw EditException(
      'Cette instruction s\'écrit sur plusieurs lignes : modifiez-la dans le '
      'texte.',
    );
  }
  return _checked(
    text.replaceRange(
      node.span.start.offset,
      node.span.start.offset + _oneLine(node).length,
      item.trim(),
    ),
  );
}

/// Les lignes (à partir de 0) de l'instruction [i] : de sa ligne de tiret à sa
/// dernière ligne.
(int, int) _screenSpan(YamlList list, int i, List<String> lines) {
  final node = list.nodes[i];
  return (node.span.start.line, _contentEnd(node, lines));
}

/// Copie l'instruction [index] juste après elle.
String duplicateScreenItem(String text, String page, int index) {
  _requireValid(text);
  final s = _screenOf(text, page);
  if (index < 0 || index >= s.list.length) {
    throw EditException('Cette instruction n\'existe pas.');
  }
  if (_dash(s.list.nodes[index], s.lines) == null) {
    throw EditException('Cet écran est écrit en ligne : copiez dans le texte.');
  }
  final (start, end) = _screenSpan(s.list, index, s.lines);
  s.lines.insertAll(end + 1, s.lines.sublist(start, end + 1));
  return _checked(s.lines.join('\n'));
}

/// Déplace l'instruction [index] de [delta] places. L'ordre compte : une
/// `position` ou une couleur n'agit que sur ce qui suit. Les commentaires
/// au-dessus d'une instruction la suivent.
String moveScreenItem(String text, String page, int index, int delta) {
  _requireValid(text);
  final s = _screenOf(text, page);
  final to = index + delta;
  if (index < 0 ||
      index >= s.list.length ||
      to < 0 ||
      to >= s.list.length ||
      delta == 0) {
    throw EditException('Cette instruction ne peut pas bouger.');
  }
  for (final i in [index, to]) {
    if (_dash(s.list.nodes[i], s.lines) == null) {
      throw EditException(
        'Cet écran est écrit en ligne : déplacez dans le texte.',
      );
    }
  }
  final a = index < to ? index : to;
  final (aStart, aEnd) = _screenSpan(s.list, a, s.lines);
  final (bStart, bEnd) = _screenSpan(s.list, a + 1, s.lines);
  final first = s.lines.sublist(aStart, aEnd + 1);
  final gap = s.lines.sublist(aEnd + 1, bStart);
  final second = s.lines.sublist(bStart, bEnd + 1);
  s.lines.replaceRange(aStart, bEnd + 1, [...gap, ...second, ...first]);
  return _checked(s.lines.join('\n'));
}

/// Écrit le paramètre [key] de l'instruction [index] de l'écran de [page], par
/// exemple `L` de `position: {L: 3, C: 5}` ([name] est `position`). [value] à
/// `null` retire le paramètre. Seules les tables écrites en ligne (`{...}`) se
/// modifient ainsi ; le reste du texte ne change pas.
String setScreenParam(
  String text,
  String page,
  int index,
  String name,
  String key,
  Object? value,
) {
  _requireValid(text);
  final path = ['pages', page, 'ecran', index, name];
  final map = valueAt(text, path);
  if (map is! YamlMap || map.style != CollectionStyle.FLOW) {
    throw EditException(
      'Cette instruction n\'est pas écrite en ligne : modifiez-la dans le texte.',
    );
  }
  final e = YamlEditor(text);
  if (value == null) {
    if (!map.containsKey(key)) return text;
    e.remove([...path, key]);
    return _checked(_tidyFlow(e.toString(), path));
  }
  if (!map.containsKey(key)) {
    // À la fin de la table : yaml_edit rangerait la clé par ordre alphabétique.
    final end = map.span.end.offset - 1;
    final out = text.replaceRange(end, end, ', $key: ${_flowScalar(value)}');
    return _checked(out);
  }
  e.update([...path, key], value);
  return _checked(e.toString());
}

/// Une valeur écrite dans une table en ligne : un nombre tel quel, un mot sans
/// guillemets s'il se lit comme une chaîne, sinon entre guillemets.
String _flowScalar(Object value) {
  if (value is num) return '$value';
  final text = '$value';
  return RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(text) &&
          !const {
            'true',
            'false',
            'null',
            'yes',
            'no',
            'on',
            'off',
            'y',
            'n',
          }.contains(text)
      ? text
      : yamlString(text);
}

/// Une valeur lue par `loadYaml`, en listes et tables ordinaires.
Object? _plain(Object? v) {
  if (v is YamlMap) {
    return {for (final e in v.entries) '${e.key}': _plain(e.value)};
  }
  if (v is YamlList) return [for (final e in v) _plain(e)];
  return v;
}

/// Le texte du service où l'écran de [page] ne garde que les instructions de
/// [from] à [to] (comprises), pour montrer un morceau de l'écran. Ce texte ne
/// sert qu'à l'aperçu : il n'est jamais écrit dans le service.
String screenSlice(String text, String page, int from, int to) {
  final list = valueAt(text, ['pages', page, 'ecran']);
  if (list is! YamlList) throw EditException('Cet écran n\'a pas de liste.');
  if (from < 0 || to >= list.length || from > to) {
    throw EditException('Ces instructions n\'existent pas.');
  }
  final e = YamlEditor(text)
    ..update(
      ['pages', page, 'ecran'],
      [for (var i = from; i <= to; i++) _plain(list[i])],
    );
  return e.toString();
}

/// Le nom de la page temporaire qui sert à montrer un minget.
const mingetPage = '__minget__';

/// Le texte du service avec, en plus, une page [mingetPage] qui efface l'écran
/// puis appelle la macro [name] avec [args] : de quoi la voir sans l'avoir mise
/// dans une vraie page. Ce texte ne sert qu'à l'aperçu ; il est écrit en JSON
/// (qui est du YAML) pour ne dépendre d'aucune mise en forme.
String mingetPreviewText(String text, String name, List<Object?> args) {
  final root = _plain(loadYaml(text));
  if (root is! Map || root['pages'] is! Map) {
    throw EditException('Le texte n\'est pas un service.');
  }
  (root['pages'] as Map)[mingetPage] = {
    'ecran': [
      'efface',
      {
        'macro': [name, ...args],
      },
    ],
  };
  return jsonEncode(root);
}

// --- Les macros (mingets) ---

/// Pourquoi [name] n'est pas un nom de macro utilisable, ou `null` s'il l'est.
String? macroNameError(String name, Iterable<String> existing) {
  if (name.isEmpty) return 'Un nom est nécessaire.';
  if (!_nameRe.hasMatch(name)) {
    return 'Lettres, chiffres, « - » et « _ » seulement.';
  }
  if (existing.contains(name)) return 'Une macro porte déjà ce nom.';
  return null;
}

/// Un appel `macro: [nom, ...]` : où il est (« page sommaire », « macro cadre »,
/// « init »...) et l'étendue du nom dans le texte.
class MacroUse {
  const MacroUse(this.where, this.start, this.end);

  final String where;
  final int start;
  final int end;
}

/// Les appels de la macro [name] dans [text] : dans les écrans des pages (blocs
/// `si` et `fois` compris), dans `init` et dans le corps des autres macros.
List<MacroUse> macroUses(String text, String name) {
  final uses = <MacroUse>[];
  void walk(YamlNode node, String where) {
    if (node is YamlMap) {
      for (final e in node.nodes.entries) {
        final key = e.key;
        final value = e.value;
        if (key is YamlScalar && key.value == 'macro' && value is YamlList) {
          final first = value.nodes.isEmpty ? null : value.nodes.first;
          if (first is YamlScalar && '${first.value}' == name) {
            uses.add(
              MacroUse(where, first.span.start.offset, first.span.end.offset),
            );
          }
        }
        walk(value, where);
      }
    } else if (node is YamlList) {
      for (final n in node.nodes) {
        walk(n, where);
      }
    }
  }

  final root = loadYamlNode(text);
  if (root is! YamlMap) return const [];
  for (final e in root.nodes.entries) {
    final key = '${(e.key as YamlNode).value}';
    final value = e.value;
    if ((key == 'pages' || key == 'macros') && value is YamlMap) {
      final label = key == 'pages' ? 'page' : 'macro';
      for (final inner in value.nodes.entries) {
        walk(inner.value, '$label ${(inner.key as YamlNode).value}');
      }
    } else {
      walk(value, key);
    }
  }
  return uses;
}

/// La clé de la macro [name] dans `macros:`.
YamlScalar _macroKey(String text, String name) {
  final macros = _rootOf(text)['macros'];
  if (macros is YamlMap) {
    for (final key in macros.nodes.keys) {
      if (key is YamlScalar && '${key.value}' == name) return key;
    }
  }
  throw EditException('Il n\'y a pas de macro « $name ».');
}

/// Renomme la macro [from] en [to], et tous ses appels.
String renameMacro(String text, String from, String to) {
  _requireValid(text);
  final key = _macroKey(text, from);
  final macros = _rootOf(text)['macros'] as YamlMap;
  final error = macroNameError(
    to,
    macros.keys.cast<Object?>().map((k) => '$k'),
  );
  if (error != null) throw EditException('Nom « $to » : $error');
  // Le nom est une clé : yaml_edit ne sait pas la renommer. On remplace le texte
  // de la clé et celui de chaque appel, de la fin vers le début pour que les
  // positions restent justes.
  final spans = [
    (key.span.start.offset, key.span.end.offset),
    for (final u in macroUses(text, from)) (u.start, u.end),
  ]..sort((a, b) => b.$1.compareTo(a.$1));
  var out = text;
  for (final (start, end) in spans) {
    out = out.replaceRange(start, end, _pageScalar(to));
  }
  return _checked(out);
}

/// Supprime la macro [name]. Refuse si elle est encore appelée : [macroUses] dit
/// où.
String removeMacro(String text, String name) {
  _requireValid(text);
  final key = _macroKey(text, name);
  final uses = macroUses(text, name);
  if (uses.isNotEmpty) {
    final where = {for (final u in uses) u.where}.join(', ');
    throw EditException('La macro « $name » est encore appelée : $where.');
  }
  final macros = _rootOf(text)['macros'] as YamlMap;
  if (macros.length == 1) {
    return _checked(_cut(text, ['macros'], comments: true));
  }
  return _checked(_cut(text, ['macros', '${key.value}'], comments: true));
}

/// Copie la macro [from] sous le nom [to], juste après elle.
String duplicateMacro(String text, String from, String to) {
  _requireValid(text);
  final key = _macroKey(text, from);
  final macros = _rootOf(text)['macros'] as YamlMap;
  final error = macroNameError(
    to,
    macros.keys.cast<Object?>().map((k) => '$k'),
  );
  if (error != null) throw EditException('Nom « $to » : $error');
  final lines = text.split('\n');
  final start = key.span.start.line;
  final value = macros.nodes[key]!;
  final end = _lastLine(value, lines, start);
  final block = lines.sublist(start, end + 1);
  final first = block.first;
  block[0] =
      first.substring(0, key.span.start.column) +
      _pageScalar(to) +
      first.substring(key.span.end.column);
  lines.insertAll(end + 1, block);
  return _checked(lines.join('\n'));
}

// --- Extraire des instructions en minget ---

/// Une valeur d'une instruction qu'on peut rendre variable en extrayant les
/// instructions dans une macro : le `12` de `position: {L: 12, C: 4}`, le
/// texte d'un `ecrit`...
class ExtractValue {
  const ExtractValue(this.item, this.path, this.value, this.type, this.name);

  /// Le numéro de l'instruction dans l'écran de la page.
  final int item;

  /// Où est la valeur dans l'instruction : `[position, ligne]` ou `[ecrit]`.
  final List<String> path;
  final Object value;
  final MacroType type;

  /// Le nom proposé pour le paramètre.
  final String name;
}

/// Un paramètre choisi pour la macro à créer.
class ExtractParam {
  const ExtractParam(this.value, this.name);

  final ExtractValue value;
  final String name;
}

/// Les valeurs des instructions [from] à [to] de la page [page] qu'on peut
/// rendre variables : les entiers et les textes des instructions à paramètres en
/// ligne, et le texte d'un `ecrit`. Les blocs sur plusieurs lignes (`si`,
/// `fois`) sont déplacés tels quels : leurs valeurs ne sont pas proposées.
List<ExtractValue> extractableValues(
  String text,
  String page,
  int from,
  int to,
) {
  final list = YamlEditor(text).parseAt(['pages', page, 'ecran']);
  if (list is! YamlList || from < 0 || to >= list.length || from > to) {
    return const [];
  }
  final lines = text.split('\n');
  final found = <(int, List<String>, Object, MacroType, String)>[];
  for (var i = from; i <= to; i++) {
    final node = list.nodes[i];
    if (_contentEnd(node, lines) > node.span.start.line) continue;
    if (node is! YamlMap || node.length != 1) continue;
    final key = '${node.keys.first}';
    final value = node.nodes.values.first;
    if (value is YamlMap) {
      for (final e in value.nodes.entries) {
        final scalar = e.value;
        if (scalar is! YamlScalar) continue;
        final v = scalar.value;
        final k = '${(e.key as YamlNode).value}';
        if (v is int) {
          found.add((i, [key, k], v, MacroType.entier, k));
        } else if (v is String && !v.contains(r'$')) {
          found.add((i, [key, k], v, MacroType.texte, k));
        }
      }
    } else if (value is YamlScalar &&
        key == 'ecrit' &&
        value.value is String &&
        !(value.value as String).contains(r'$')) {
      found.add((i, [key], value.value as String, MacroType.texte, 'texte'));
    }
  }
  // Des noms distincts : L, L2...
  final used = <String, int>{};
  return [
    for (final (i, path, v, type, base) in found)
      ExtractValue(i, path, v, type, () {
        final n = (used[base] ?? 0) + 1;
        used[base] = n;
        return n == 1 ? base : '$base$n';
      }()),
  ];
}

/// Les octets que le serveur enverrait pour la page [page] de [text] : de quoi
/// vérifier qu'une réécriture ne change pas ce qu'on voit.
List<int> _pageBytes(String text, String page) {
  final service = Service.parseString(text);
  final w = VideotexWriter();
  renderScreen(
    service.pages[page]!.screen,
    w,
    assets: (_) => Uint8List(0),
    now: DateTime(2026, 1, 1, 12),
    init: service.initScreen,
  );
  return w.takeBytes();
}

/// Extrait les instructions [from] à [to] (comprises) de la page [page] dans une
/// nouvelle macro [name] : la macro est écrite en forme étendue avec les
/// [params] choisis (leur valeur actuelle devient leur `defaut`), et les
/// instructions sont remplacées par son appel. Refuse si l'affichage de la page
/// changeait.
String extractMinget(
  String text,
  String page,
  int from,
  int to, {
  required String name,
  String? description,
  List<ExtractParam> params = const [],
}) {
  _requireValid(text);
  final list = YamlEditor(text).parseAt(['pages', page, 'ecran']);
  if (list is! YamlList || from < 0 || to >= list.length || from > to) {
    throw EditException('Ces instructions n\'existent pas.');
  }
  final existing = _rootOf(text)['macros'];
  final names = existing is YamlMap
      ? existing.keys.map((k) => '$k').toList()
      : <String>[];
  final error = macroNameError(name, names);
  if (error != null) throw EditException('Nom « $name » : $error');
  final seen = <String>{};
  for (final p in params) {
    if (!isValidVariableName(p.name)) {
      throw EditException(
        'Paramètre « ${p.name} » : lettres, chiffres et _ seulement, sans '
        'commencer par un chiffre.',
      );
    }
    if (!seen.add(p.name)) {
      throw EditException('Le paramètre « ${p.name} » est en double.');
    }
  }

  final lines = text.split('\n');
  final offsets = <int>[];
  var at = 0;
  for (final l in lines) {
    offsets.add(at);
    at += l.length + 1;
  }
  for (var i = from; i <= to; i++) {
    if (_dash(list.nodes[i], lines) == null) {
      throw EditException(
        'Cet écran est écrit en ligne : extrayez depuis le texte.',
      );
    }
  }

  // Le corps : les lignes d'origine, où chaque valeur choisie devient `$n`.
  final first = list.nodes[from];
  final dashPrefix = _dash(first, lines)!;
  final keyIndent = existing is YamlMap && existing.nodes.isNotEmpty
      ? (existing.nodes.keys.first as YamlNode).span.start.column
      : 2;
  final newDash = keyIndent + 4;
  final shift = newDash - dashPrefix.indexOf('-');
  final body = <String>[];
  for (var i = from; i <= to; i++) {
    final node = list.nodes[i];
    final start = node.span.start.line;
    final end = _contentEnd(node, lines);
    // Les remplacements de cette instruction, de la fin vers le début.
    final cuts = <(int, int, String)>[];
    for (var n = 0; n < params.length; n++) {
      final p = params[n].value;
      if (p.item != i) continue;
      YamlNode? target = node;
      for (final k in p.path) {
        target = target is YamlMap ? target.nodes[k] : null;
      }
      if (target is! YamlScalar) continue;
      final ref =
          r'$'
          '${n + 1}';
      cuts.add((
        target.span.start.offset,
        target.span.end.offset,
        p.type == MacroType.texte ? '"$ref"' : ref,
      ));
    }
    cuts.sort((a, b) => b.$1.compareTo(a.$1));
    var chunk = text.substring(
      offsets[start],
      offsets[end] + lines[end].length,
    );
    for (final (s, e, replacement) in cuts) {
      chunk = chunk.replaceRange(
        s - offsets[start],
        e - offsets[start],
        replacement,
      );
    }
    final chunkLines = chunk.split('\n');
    for (var k = 0; k < chunkLines.length; k++) {
      var line = chunkLines[k];
      if (k == 0) {
        line = line.substring(dashPrefix.length);
        body.add('${' ' * newDash}- $line');
      } else if (shift >= 0) {
        body.add(line.isEmpty ? line : '${' ' * shift}$line');
      } else {
        final strip = -shift;
        final lead = line.length - line.trimLeft().length;
        body.add(line.substring(lead < strip ? lead : strip));
      }
    }
  }

  // La définition de la macro.
  final pad = ' ' * keyIndent;
  final def = <String>[
    '$pad${_pageScalar(name)}:',
    if (description != null && description.trim().isNotEmpty)
      '$pad  description: ${yamlString(description.trim())}',
    if (params.isNotEmpty) '$pad  parametres:',
    for (final p in params)
      '$pad    - {nom: ${p.name}, type: ${p.value.type.label}, defaut: '
          '${p.value.value is String ? yamlString(p.value.value as String) : p.value.value}}',
    '$pad  ecran:',
    ...body,
  ];

  // L'appel remplace les instructions : valeurs par défaut = valeurs actuelles,
  // donc aucun argument.
  final startLine = first.span.start.line;
  final endLine = _contentEnd(list.nodes[to], lines);
  lines.replaceRange(startLine, endLine + 1, [
    '$dashPrefix${_pageScalar('macro')}: [${_pageScalar(name)}]',
  ]);
  var result = lines.join('\n');

  // La macro va à la suite des autres, ou avant `pages:` s'il n'y en a pas.
  result = _checked(_placeMacro(result, def));

  // L'extraction ne doit rien changer à ce que la page affiche.
  final before = _pageBytes(text, page);
  final after = _pageBytes(result, page);
  var same = before.length == after.length;
  for (var i = 0; same && i < before.length; i++) {
    same = before[i] == after[i];
  }
  if (!same) {
    throw EditException(
      'L\'extraction aurait changé l\'affichage de la page : le texte n\'a pas '
      'été modifié (si cela se reproduit, c\'est une erreur de l\'éditeur).',
    );
  }
  return result;
}

// --- La bibliothèque de mingets ---

/// Les définitions des macros de la bibliothèque [library] (un texte avec une
/// section `macros:`), chacune avec les lignes qui la décrivent : les
/// commentaires juste au-dessus, puis la définition elle-même.
Map<String, List<String>> libraryBlocks(String library) {
  final macros = loadYamlNode(library);
  if (macros is! YamlMap || macros.nodes['macros'] is! YamlMap) {
    throw EditException('La bibliothèque n\'a pas de section macros.');
  }
  final map = macros.nodes['macros'] as YamlMap;
  final lines = library.split('\n');
  final blocks = <String, List<String>>{};
  for (final entry in map.nodes.entries) {
    final key = entry.key as YamlScalar;
    var start = key.span.start.line;
    final end = _lastLine(entry.value, lines, start);
    while (start > 0 && lines[start - 1].trimLeft().startsWith('#')) {
      start--;
    }
    final block = lines.sublist(start, end + 1);
    while (block.last.trim().isEmpty) {
      block.removeLast();
    }
    blocks['${key.value}'] = block;
  }
  return blocks;
}

/// Le texte d'une macro de bibliothèque sans ses commentaires, en objet YAML
/// (pour la comparer à celle d'un service).
Object? _blockMacro(List<String> block, String name) {
  final root = loadYaml(block.join('\n'));
  return root is Map ? _plain(root[name]) : null;
}

/// Où en est la macro [name] décrite par [block] dans le service [text] :
/// absente, présente à l'identique, ou présente mais différente.
enum LibraryState { absent, same, different }

LibraryState libraryState(String text, String name, List<String> block) {
  final macros = _rootOf(text)['macros'];
  if (macros is! YamlMap || !macros.containsKey(name)) {
    return LibraryState.absent;
  }
  return jsonEncode(_plain(macros[name])) ==
          jsonEncode(_blockMacro(block, name))
      ? LibraryState.same
      : LibraryState.different;
}

/// Le nom sous lequel un modèle de la bibliothèque est essayé dans un service :
/// un nom à part, pour ne pas remplacer (et casser les appels de) un minget du
/// service qui porte le même nom.
const libraryPreviewMacro = '__bibliotheque__';

/// Le texte du service avec, en plus, la macro décrite par [block] (la
/// définition de [name] dans la bibliothèque), sous le nom [as] (par défaut
/// [name], dont la macro du service est alors remplacée). Il ne sert qu'à
/// l'aperçu (voir [mingetPreviewText]).
String withLibraryMacro(
  String text,
  String name,
  List<String> block, {
  String? as,
}) {
  final root = _plain(loadYaml(text));
  if (root is! Map) throw EditException('Le texte n\'est pas un service.');
  final macros = root['macros'] is Map ? root['macros'] as Map : {};
  macros[as ?? name] = _blockMacro(block, name);
  root['macros'] = macros;
  return jsonEncode(root);
}

/// Écrit [def] (les lignes d'une macro, avec leur indentation) à la suite des
/// macros de [text], ou dans une section `macros:` avant `pages:` s'il n'y en a
/// pas. [spaced] : une ligne vide sépare la nouvelle macro de ce qui précède.
String _placeMacro(String text, List<String> def, {bool spaced = false}) {
  final root = _rootOf(text);
  final macros = root['macros'];
  final out = text.split('\n');
  if (macros is YamlMap && macros.nodes.isNotEmpty) {
    final last = macros.nodes.values.last;
    out.insertAll(_lastLine(last, out, last.span.start.line) + 1, [
      if (spaced) '',
      ...def,
    ]);
  } else if (macros == null && !root.containsKey('macros')) {
    final key = root.nodes.keys.cast<YamlNode>().firstWhere(
      (k) => k.value == 'pages',
    );
    out.insertAll(key.span.start.line, ['macros:', ...def, if (spaced) '']);
  } else {
    throw EditException(
      'Les macros sont écrites en ligne : ajoutez celle-ci dans le texte.',
    );
  }
  return out.join('\n');
}

/// Copie dans le service [text] la macro [name] décrite par [block] (une
/// définition de la bibliothèque), sous le nom [as] s'il est donné. Les
/// commentaires de la définition viennent avec elle.
String addLibraryMacro(
  String text,
  String name,
  List<String> block, {
  String? as,
}) {
  _requireValid(text);
  final target = as ?? name;
  final macros = _rootOf(text)['macros'];
  final existing = macros is YamlMap
      ? macros.keys.cast<Object?>().map((k) => '$k').toList()
      : const <String>[];
  final error = macroNameError(target, existing);
  if (error != null) throw EditException('Nom « $target » : $error');

  // Les lignes à l'indentation des macros du service (celles de la
  // bibliothèque sont à 2 espaces).
  final indent = macros is YamlMap && macros.nodes.isNotEmpty
      ? (macros.nodes.keys.first as YamlNode).span.start.column
      : 2;
  final shift = indent - 2;
  final def = <String>[];
  var renamed = false;
  for (final line in block) {
    var l = line;
    if (!renamed &&
        !line.trimLeft().startsWith('#') &&
        line.trim().isNotEmpty) {
      // La ligne de la clé : le nouveau nom prend la place de l'ancien.
      l = '  ${_pageScalar(target)}:';
      renamed = true;
    }
    if (l.isEmpty) {
      def.add(l);
    } else if (shift >= 0) {
      def.add('${' ' * shift}$l');
    } else {
      final lead = l.length - l.trimLeft().length;
      def.add(l.substring(lead < -shift ? lead : -shift));
    }
  }
  return _checked(_placeMacro(text, def, spaced: true));
}

// --- Placer une instruction à l'écran ---

/// Les instructions qu'on peut placer sur une case de l'écran : celles qui ont
/// leur propre place (`position`, `rectangle`, `paragraphe`) et celles qui
/// s'écrivent là où est le curseur.
const _placeable = {
  'position',
  'rectangle',
  'paragraphe',
  'ecrit',
  'repete',
  'affiche',
  'date',
  'heure',
};

/// Les instructions qui ne changent que l'apparence de ce qui suit : on peut les
/// laisser entre une `position` et ce qu'elle place.
const _attributeOnly = {
  'couleur',
  'souligne',
  'inversion',
  'clignote',
  'doublehauteur',
  'doublelargeur',
  'doubletaille',
  'taillenormale',
  'graphique',
  'texte',
  'curseur',
};

/// Vrai si l'instruction [name] se place sur une case de l'écran.
bool canPlaceScreenItem(String name) => _placeable.contains(name);

/// Les numéros des paramètres `L` (ligne) et `C` (colonne) d'une macro écrite en
/// forme étendue, quand ce sont des entiers : par convention (voir les macros de
/// la bibliothèque), ce sont eux qui placent ce qu'elle dessine. `null` pour
/// celui qu'elle n'a pas.
({int? row, int? col}) macroPlaceParams(MacroDefinition? macro) {
  if (macro == null || !macro.extended) return (row: null, col: null);
  int? find(String name) {
    for (var i = 0; i < macro.parameters.length; i++) {
      final p = macro.parameters[i];
      if (p.name == name && p.type == MacroType.entier) return i;
    }
    return null;
  }

  return (row: find('L'), col: find('C'));
}

/// Vrai si l'appel de [macro] se place sur l'écran : elle a un paramètre `L`
/// (entier). Elle n'a pas forcément de `C` (un titre centré ne se déplace que
/// verticalement).
bool canPlaceMacroCall(MacroDefinition? macro) =>
    macroPlaceParams(macro).row != null;

/// Le nom de la macro appelée par l'instruction écrite [itemText]
/// (`macro: [nom, ...]`), ou `null` si ce n'en est pas un appel.
String? macroCallName(String itemText) => _macroCallOf(itemText)?.name;

({String name, List<Object?> args})? _macroCallOf(String itemText) {
  try {
    final value = loadYaml(itemText);
    if (value is! YamlMap || value.length != 1) return null;
    final call = value['macro'];
    if (call is! YamlList || call.isEmpty || call.first is! String) return null;
    return (
      name: call.first as String,
      args: [for (final a in call.skip(1)) _plain(a)],
    );
  } on YamlException {
    return null;
  }
}

/// Les arguments de l'appel [call] de [macro] : ceux de l'appel, complétés par
/// les valeurs par défaut.
List<Object?> _callArgs(
  MacroDefinition macro,
  ({String name, List<Object?> args}) call,
) => [
  for (var i = 0; i < macro.parameters.length; i++)
    i < call.args.length ? call.args[i] : macro.parameters[i].defaultValue,
];

/// Met le paramètre entier [at] de [args] à [absolute], ou à sa valeur plus
/// [delta], dans les bornes `min`/`max` du paramètre. Sans effet si [at] est
/// `null` ; refusé si la valeur de l'appel n'est pas un nombre (une expression).
void _putInt(
  MacroDefinition macro,
  List<Object?> args,
  int? at,
  int? absolute,
  int delta,
) {
  if (at == null) return;
  final p = macro.parameters[at];
  final current = args[at];
  if (absolute == null && current is! int) {
    throw EditException(
      '« ${p.name} » n\'est pas écrit en nombre dans cet appel : modifiez-le '
      'dans le texte.',
    );
  }
  args[at] = (absolute ?? (current as int) + delta).clamp(
    p.min ?? 0,
    p.max ?? 1000000,
  );
}

/// Réécrit l'appel de macro [index] avec le paramètre `L` à [row] et, s'il en a
/// un, le paramètre `C` à [col] ; [row] et [col] sont ramenés dans les bornes des
/// paramètres. `null` pour laisser un des deux tel quel.
String _setMacroPlace(
  String text,
  String page,
  int index, {
  int? row,
  int? col,
  int dRow = 0,
  int dCol = 0,
}) {
  final item = screenItems(text, page)[index];
  final call = _macroCallOf(item.text);
  if (call == null) throw EditException('Ce n\'est pas un appel de macro.');
  final macro = Service.parseString(text).macros[call.name];
  final place = macroPlaceParams(macro);
  if (macro == null || place.row == null) {
    throw EditException(
      'La macro « ${call.name} » ne se place pas : elle n\'a pas de paramètre L '
      '(entier).',
    );
  }
  final args = _callArgs(macro, call);
  void put(int? at, int? absolute, int delta) =>
      _putInt(macro, args, at, absolute, delta);

  put(place.row, row, dRow);
  put(place.col, col, dCol);
  return replaceScreenItem(text, page, index, macroCallText(macro, args));
}

/// Où est la `position` qui place l'instruction [index] : `(début, position)`.
/// [début] est la place du début de la suite d'attributs qui la précède (où
/// ajouter une `position` s'il n'y en a pas) ; [position] est le numéro de la
/// `position` qui la gouverne (seuls des attributs sont entre elle et
/// l'instruction), ou `null`.
(int, int?) _governingPosition(List<ScreenItem> items, int index) {
  var start = index;
  while (start > 0 && _attributeOnly.contains(items[start - 1].name)) {
    start--;
  }
  final before = start > 0 && items[start - 1].name == 'position'
      ? start - 1
      : null;
  return (start, before);
}

/// La place écrite dans le service de l'instruction [index] de [page] :
/// `(ligne, colonne)` de sa propre table (`position`, `rectangle`,
/// `paragraphe`) ou de la `position` qui la gouverne. `null` si elle n'est pas
/// connue (pas de `position`) ou si ce ne sont pas des entiers (une expression).
(int, int)? screenItemPlace(String text, String page, int index) {
  final items = screenItems(text, page);
  if (index < 0 || index >= items.length) return null;
  var at = index;
  var name = items[index].name;
  if (name != 'position' && name != 'rectangle' && name != 'paragraphe') {
    final governing = _governingPosition(items, index).$2;
    if (governing == null) return null;
    at = governing;
    name = 'position';
  }
  final table = valueAt(text, ['pages', page, 'ecran', at, name]);
  if (table is! YamlMap) return null;
  final row = table['L'];
  final col = table['C'];
  return row is int && col is int ? (row, col) : null;
}

/// Place l'instruction [index] de l'écran de [page] sur la case ([row], [col]).
///
/// - `position` change sa ligne et sa colonne ; `rectangle` et `paragraphe`
///   changent les leurs (leur coin en haut à gauche).
/// - `ecrit`, `repete`, `affiche`, `date` et `heure` s'écrivent là où est le
///   curseur : on règle la `position` qui les précède, si elle les place
///   toujours (seuls des attributs — couleur, taille... — sont entre elle et
///   l'instruction) ; sinon on en ajoute une juste avant ces attributs. Une
///   `position` annule les attributs : en insérer une après eux les perdrait.
///
/// Rend le nouveau texte et la place de l'instruction après la modification (elle
/// avance d'un cran quand une `position` a été ajoutée avant elle).
({String text, int index}) placeScreenItem(
  String text,
  String page,
  int index,
  int row,
  int col,
) {
  _requireValid(text);
  final items = screenItems(text, page);
  if (index < 0 || index >= items.length) {
    throw EditException('Cette instruction n\'existe pas.');
  }
  final name = items[index].name;
  if (name == 'macro') {
    return (
      text: _setMacroPlace(text, page, index, row: row, col: col),
      index: index,
    );
  }
  if (!_placeable.contains(name)) {
    throw EditException(
      'L\'instruction « $name » ne se place pas sur l\'écran : choisissez un '
      'texte, une position, un rectangle...',
    );
  }
  String set(String t, int at, String kind) {
    var out = setScreenParam(t, page, at, kind, 'L', row);
    out = setScreenParam(out, page, at, kind, 'C', col);
    return out;
  }

  if (name == 'position' || name == 'rectangle' || name == 'paragraphe') {
    return (text: set(text, index, name), index: index);
  }

  final (start, governing) = _governingPosition(items, index);
  if (governing != null) {
    return (text: set(text, governing, 'position'), index: index);
  }
  final out = insertScreenItem(
    text,
    page,
    start,
    'position: {L: $row, C: $col}',
  );
  return (text: out, index: index + 1);
}

/// Déplace l'instruction [index] de [dRow] lignes et [dCol] colonnes : sa place
/// actuelle ([screenItemPlace], ou [fallback] si le service ne la dit pas) plus
/// l'écart, ramenée dans l'écran (lignes 0 à 24, colonnes 1 à 40).
({String text, int index}) shiftScreenItem(
  String text,
  String page,
  int index,
  int dRow,
  int dCol, {
  (int, int)? fallback,
}) {
  _requireValid(text);
  final items = screenItems(text, page);
  if (index >= 0 && index < items.length && items[index].name == 'macro') {
    return (
      text: _setMacroPlace(text, page, index, dRow: dRow, dCol: dCol),
      index: index,
    );
  }
  final current = screenItemPlace(text, page, index) ?? fallback;
  if (current == null) {
    throw EditException(
      'La place de cette instruction n\'est pas écrite en nombres : '
      'modifiez-la dans le texte.',
    );
  }
  return placeScreenItem(
    text,
    page,
    index,
    (current.$1 + dRow).clamp(0, 24),
    (current.$2 + dCol).clamp(1, 40),
  );
}

/// Les côtés dont la taille se règle : [ligs] (le nombre de lignes) et [cols]
/// (le nombre de colonnes).
typedef SizeAxes = ({bool ligs, bool cols});

/// Les paramètres entiers `ligs` et `cols` d'une macro en forme étendue.
({int? ligs, int? cols}) _macroSizeParams(MacroDefinition? macro) {
  int? find(String name) {
    if (macro == null || !macro.extended) return null;
    for (var i = 0; i < macro.parameters.length; i++) {
      final p = macro.parameters[i];
      if (p.name == name && p.type == MacroType.entier) return i;
    }
    return null;
  }

  return (ligs: find('ligs'), cols: find('cols'));
}

/// Les côtés qu'on peut régler pour l'instruction [item] : `rectangle` et
/// `paragraphe` ont `ligs` et `cols` ; un appel de [macro] a ceux de ses
/// paramètres entiers nommés ainsi. `null` si rien ne se règle.
SizeAxes? screenItemSizeAxes(ScreenItem item, MacroDefinition? macro) {
  if (item.name == 'rectangle' || item.name == 'paragraphe') {
    return (ligs: true, cols: true);
  }
  return item.name == 'macro' ? macroSizeAxes(macro) : null;
}

/// Les côtés qu'on peut régler pour un appel de [macro] : ceux de ses paramètres
/// entiers `ligs` et `cols`, ou `null` si elle n'en a aucun.
SizeAxes? macroSizeAxes(MacroDefinition? macro) {
  final p = _macroSizeParams(macro);
  return p.ligs == null && p.cols == null
      ? null
      : (ligs: p.ligs != null, cols: p.cols != null);
}

/// Change la taille de l'instruction [index] de l'écran de [page] de [dLigs]
/// lignes et [dCols] colonnes (`rectangle`, `paragraphe`, ou appel de macro à
/// paramètres `ligs` et `cols`). La taille reste dans l'écran (au moins 1) et dans
/// les bornes des paramètres de la macro ; un côté qu'elle n'a pas est laissé.
/// [ligs] et [cols], s'ils sont donnés, fixent la taille au lieu de l'écart.
String resizeScreenItem(
  String text,
  String page,
  int index,
  int dLigs,
  int dCols, {
  int? ligs,
  int? cols,
}) {
  _requireValid(text);
  final items = screenItems(text, page);
  if (index < 0 || index >= items.length) {
    throw EditException('Cette instruction n\'existe pas.');
  }
  final name = items[index].name;
  if (name == 'macro') {
    final call = _macroCallOf(items[index].text);
    if (call == null) throw EditException('Ce n\'est pas un appel de macro.');
    final macro = Service.parseString(text).macros[call.name];
    final size = _macroSizeParams(macro);
    if (macro == null || (size.ligs == null && size.cols == null)) {
      throw EditException(
        'La macro « ${call.name} » n\'a pas de taille réglable : il lui faut un '
        'paramètre ligs ou cols (entier).',
      );
    }
    final args = _callArgs(macro, call);
    _putInt(macro, args, size.ligs, ligs, dLigs);
    _putInt(macro, args, size.cols, cols, dCols);
    return replaceScreenItem(text, page, index, macroCallText(macro, args));
  }
  if (name != 'rectangle' && name != 'paragraphe') {
    throw EditException(
      'L\'instruction « $name » n\'a pas de taille à régler.',
    );
  }
  final table = valueAt(text, ['pages', page, 'ecran', index, name]);
  if (table is! YamlMap) {
    throw EditException('Cette instruction n\'est pas une table.');
  }
  int number(String key) {
    final v = table[key];
    if (v is! int) {
      throw EditException(
        '« $key » n\'est pas écrit en nombre : modifiez-le dans le texte.',
      );
    }
    return v;
  }

  final row = table['L'], col = table['C'];
  final newLigs = (ligs ?? number('ligs') + dLigs).clamp(
    1,
    row is int ? 24 - row + 1 : 24,
  );
  final newCols = (cols ?? number('cols') + dCols).clamp(
    1,
    col is int ? 40 - col + 1 : 40,
  );
  var out = setScreenParam(text, page, index, name, 'ligs', newLigs);
  out = setScreenParam(out, page, index, name, 'cols', newCols);
  return out;
}

/// Ajoute l'instruction écrite [item] à la place [at] de l'écran de [page], posée
/// sur la zone de l'écran qu'on a désignée : son coin en haut à gauche est en
/// ([top], [left]) et, si [sized] et qu'elle a une taille (`rectangle`,
/// `paragraphe`, appel de [macro] à paramètres `ligs` ou `cols`), elle prend celle
/// de la zone, de [height] lignes sur [width] colonnes. Sinon elle garde sa taille
/// par défaut.
///
/// Rend le nouveau texte et la place de l'instruction (une `position` ajoutée
/// avant un texte la décale d'un cran).
({String text, int index}) addScreenItemAt(
  String text,
  String page,
  int at,
  String item, {
  required int top,
  required int left,
  int height = 1,
  int width = 1,
  bool sized = false,
  MacroDefinition? macro,
}) {
  var out = insertScreenItem(text, page, at, item);
  if (sized) {
    final inserted = screenItems(out, page)[at];
    final axes = screenItemSizeAxes(inserted, macro);
    if (axes != null) {
      // La taille d'abord : à la place d'origine, elle tient toujours dans l'écran.
      out = resizeScreenItem(
        out,
        page,
        at,
        0,
        0,
        ligs: axes.ligs ? height : null,
        cols: axes.cols ? width : null,
      );
    }
  }
  return placeScreenItem(out, page, at, top, left);
}

/// La zone de saisie [zone] (à partir de 0) de [page] : `zonesaisie` (une ligne :
/// `L`, `C`, `cols`), `zonemessage` (des lignes entières : `L`, `ligs`) ou la zone
/// numéro [zone] de `zones`.
({String kind, YamlMap table, List<Object> path})? _inputZone(
  String text,
  String page,
  int zone,
) {
  final base = ['pages', page, 'entree'];
  final entree = valueAt(text, base);
  if (entree is! YamlMap) return null;
  for (final kind in ['zonesaisie', 'zonemessage']) {
    final t = entree[kind];
    if (t is YamlMap && zone == 0) {
      return (kind: kind, table: t, path: [...base, kind]);
    }
  }
  final zones = entree['zones'];
  if (zones is YamlList && zone >= 0 && zone < zones.length) {
    final t = zones[zone];
    if (t is YamlMap) {
      return (kind: 'zones', table: t, path: [...base, 'zones', zone]);
    }
  }
  return null;
}

int _zoneInt(YamlMap table, String key) {
  final v = table[key];
  if (v is! int) {
    throw EditException(
      '« $key » n\'est pas écrit en nombre : modifiez-le dans le texte.',
    );
  }
  return v;
}

/// Déplace la zone de saisie [zone] de [page] de [dRow] lignes et [dCol]
/// colonnes. Une `zonemessage` n'a que sa ligne (elle fait toute la largeur) :
/// [dCol] est sans effet. La zone reste dans l'écran.
String moveInputZone(
  String text,
  String page,
  int dRow,
  int dCol, {
  int zone = 0,
}) {
  _requireValid(text);
  final found = _inputZone(text, page, zone);
  if (found == null) {
    throw EditException('Cette page n\'a pas cette zone de saisie.');
  }
  final path = found.path;
  final row = _zoneInt(found.table, 'L');
  if (found.kind == 'zonemessage') {
    final ligs = _zoneInt(found.table, 'ligs');
    return setValue(text, [...path, 'L'], (row + dRow).clamp(1, 24 - ligs + 1));
  }
  final col = _zoneInt(found.table, 'C');
  final cols = _zoneInt(found.table, 'cols');
  final lines = found.kind == 'zones' && found.table['ligs'] is int
      ? found.table['ligs'] as int
      : 1;
  var out = setValue(text, [
    ...path,
    'L',
  ], (row + dRow).clamp(lines > 1 ? 1 : 0, 24 - lines + 1));
  out = setValue(out, [...path, 'C'], (col + dCol).clamp(1, 40 - cols + 1));
  return out;
}

/// Change la taille de la zone de saisie [zone] de [page] : `cols` d'une
/// `zonesaisie` de [dCols], `ligs` d'une `zonemessage` de [dLigs], les deux pour
/// une zone de `zones`. Au moins 1, dans l'écran ; `max` d'une zone de `zones`
/// est ramené à la surface si elle devient plus petite.
String resizeInputZone(
  String text,
  String page,
  int dLigs,
  int dCols, {
  int zone = 0,
}) {
  _requireValid(text);
  final found = _inputZone(text, page, zone);
  if (found == null) {
    throw EditException('Cette page n\'a pas cette zone de saisie.');
  }
  final path = found.path;
  final row = _zoneInt(found.table, 'L');
  if (found.kind == 'zonemessage') {
    final ligs = _zoneInt(found.table, 'ligs');
    return setValue(text, [
      ...path,
      'ligs',
    ], (ligs + dLigs).clamp(1, 24 - row + 1));
  }
  final col = _zoneInt(found.table, 'C');
  final cols = _zoneInt(found.table, 'cols');
  final newCols = (cols + dCols).clamp(1, 40 - col + 1);
  if (found.kind == 'zonesaisie') {
    return setValue(text, [...path, 'cols'], newCols);
  }
  // Une zone de `zones` : colonnes et lignes (la clé `ligs` est facultative).
  final oldLigs = found.table['ligs'] is int ? found.table['ligs'] as int : 1;
  final newLigs = (oldLigs + dLigs).clamp(1, row == 0 ? 1 : 24 - row + 1);
  // `max` ne doit jamais dépasser la surface, même entre deux écritures (chaque
  // état intermédiaire doit rester un service valide) : on le baisse d'abord au
  // plus petit, puis on le remet à ce que la nouvelle surface permet.
  var out = text;
  final max = found.table['max'];
  var low = max is int ? max : 0;
  if (max is int) {
    low = [
      max,
      newCols * oldLigs,
      newCols * newLigs,
    ].reduce((a, b) => a < b ? a : b);
    if (low < max) out = setValue(out, [...path, 'max'], low);
  }
  out = setValue(out, [...path, 'cols'], newCols);
  if (found.table.containsKey('ligs') || newLigs != 1) {
    out = setValue(out, [...path, 'ligs'], newLigs);
  }
  if (max is int) {
    final target = max < newCols * newLigs ? max : newCols * newLigs;
    if (target != low) out = setValue(out, [...path, 'max'], target);
  }
  return out;
}

// --- Les zones de saisie d'une page ---

/// Le nombre de zones de saisie de [page] (0 sans saisie).
int inputZoneCount(String text, String page) {
  final entree = valueAt(text, ['pages', page, 'entree']);
  if (entree is! YamlMap) return 0;
  final zones = entree['zones'];
  if (zones is YamlList) return zones.length;
  return entree['zonesaisie'] is YamlMap || entree['zonemessage'] is YamlMap
      ? 1
      : 0;
}

/// Une table en ligne : `{L: 5, C: 10, cols: 6}`.
String _flowMap(Map<String, Object?> map) =>
    '{${[for (final e in map.entries) '${e.key}: ${_flowScalar(e.value!)}'].join(', ')}}';

/// La zone `zonesaisie` ou `zonemessage` de [entree] écrite comme une zone de
/// `zones` (`zonemessage` : toute la largeur).
Map<String, Object?> _asListZone(String kind, YamlMap table) {
  final plain = _plain(table) as Map<String, Object?>;
  if (kind == 'zonesaisie') return plain;
  return {
    'L': plain['L'],
    'C': 1,
    'cols': 40,
    'ligs': plain['ligs'],
    for (final e in plain.entries)
      if (!const {'L', 'ligs'}.contains(e.key)) e.key: e.value,
  };
}

/// Un nom de zone libre : `zone1`, `zone2`...
String _freeZoneName(String text, String page) {
  final used = <String>{};
  final entree = valueAt(text, ['pages', page, 'entree']);
  if (entree is YamlMap && entree['zones'] is YamlList) {
    for (final z in entree['zones'] as YamlList) {
      if (z is YamlMap && z['nom'] != null) used.add('${z['nom']}');
    }
  }
  var n = inputZoneCount(text, page) + 1;
  while (used.contains('zone$n')) {
    n++;
  }
  return 'zone$n';
}

/// Ajoute une zone de saisie à [page], dont le coin en haut à gauche est en
/// ([row], [col]) : [cols] colonnes sur [ligs] lignes.
///
/// - Une page sans saisie en reçoit une (avec une règle ENVOI qui mène à [next],
///   la page elle-même par défaut).
/// - Une page qui a une `zonesaisie` ou une `zonemessage` passe à `zones` : la
///   zone existante devient la première, la nouvelle la suivante. Cela peut être
///   refusé (SUITE ou RETOUR sont dans la `validation` : ils changent de zone).
/// - Une page qui a déjà `zones` en reçoit une de plus à la fin.
String addInputZone(
  String text,
  String page, {
  required int row,
  required int col,
  int cols = 10,
  int ligs = 1,
  String? next,
}) {
  _requireValid(text);
  final pages = _pagesOf(_rootOf(text));
  final node = pages[page];
  if (node is! YamlMap) throw EditException('Il n\'y a pas de page « $page ».');
  final name = _freeZoneName(text, page);
  final zone = _flowMap({
    'nom': name,
    'L': row,
    'C': col,
    'cols': cols,
    if (ligs > 1) 'ligs': ligs,
  });
  final base = ['pages', page, 'entree'];
  final entree = node['entree'];
  final pad = ' ' * node.span.start.column;
  if (entree is! YamlMap) {
    if (node.containsKey('exec')) {
      throw EditException(
        'La page « $page » lance un programme : elle n\'a pas de saisie.',
      );
    }
    final lines = text.split('\n');
    final last = _lastLine(node, lines, node.span.start.line);
    lines.insertAll(last + 1, [
      '${pad}entree:',
      '$pad  zones:',
      '$pad    - $zone',
      '$pad  validation: [envoi]',
      '${pad}action:',
      '$pad  saisies:',
      '$pad    - ${_ruleText(null, 'envoi', next ?? page)}',
    ]);
    return _checked(lines.join('\n'));
  }
  if (entree['zones'] is YamlList) {
    final e = YamlEditor(text)
      ..appendToList([...base, 'zones'], loadYamlNode(zone));
    return _checked(e.toString());
  }
  // Une zone unique : on la range dans une liste, à sa place dans le texte.
  for (final kind in const ['zonesaisie', 'zonemessage']) {
    final table = entree[kind];
    if (table is! YamlMap) continue;
    final lines = text.split('\n');
    YamlNode? keyNode;
    for (final k in entree.nodes.keys) {
      if (k is YamlScalar && k.value == kind) keyNode = k;
    }
    final start = keyNode!.span.start.line;
    final end = _lastLine(table, lines, start);
    final indent = ' ' * keyNode.span.start.column;
    lines.replaceRange(start, end + 1, [
      '${indent}zones:',
      '$indent  - ${_flowMap(_asListZone(kind, table))}',
      '$indent  - $zone',
    ]);
    return _checked(lines.join('\n'));
  }
  throw EditException('Cette page n\'a pas de zone de saisie lisible.');
}

/// Retire la zone [index] de [page]. La dernière zone retirée retire aussi la
/// saisie de la page (`entree` et `action`) : une saisie n'existe pas sans zone,
/// ni sans règle.
String removeInputZone(String text, String page, int index) {
  _requireValid(text);
  final entree = valueAt(text, ['pages', page, 'entree']);
  if (entree is! YamlMap || index < 0 || index >= inputZoneCount(text, page)) {
    throw EditException('Cette zone de saisie n\'existe pas.');
  }
  if (entree['zones'] is YamlList) {
    return _checked(
      _removeItem(text, ['pages', page, 'entree', 'zones', index]),
    );
  }
  final base = ['pages', page];
  return _checked(
    _cut(_cut(text, [...base, 'action'], comments: false), [
      ...base,
      'entree',
    ], comments: false),
  );
}

/// Change la place de la zone [index] de [page] dans l'ordre du curseur (SUITE) :
/// [delta] -1 la remonte, +1 la descend. Seules les zones de `zones` ont un ordre.
String moveInputZoneOrder(String text, String page, int index, int delta) {
  _requireValid(text);
  final zones = valueAt(text, ['pages', page, 'entree', 'zones']);
  final to = index + delta;
  if (zones is! YamlList ||
      index < 0 ||
      index >= zones.length ||
      to < 0 ||
      to >= zones.length ||
      delta == 0) {
    throw EditException('Cette zone ne peut pas bouger.');
  }
  return _checked(
    _swapItems(text, ['pages', page, 'entree', 'zones'], index, to, 'zone'),
  );
}

/// Écrit la clé [key] de la zone [index] de [page] (`nom`, `max`, `encre`...) ;
/// [value] à `null` retire la clé.
String setInputZoneParam(
  String text,
  String page,
  int index,
  String key,
  Object? value,
) {
  _requireValid(text);
  final found = _inputZone(text, page, index);
  if (found == null) {
    throw EditException('Cette page n\'a pas cette zone de saisie.');
  }
  final path = [...found.path, key];
  return value == null ? removeValue(text, path) : setValue(text, path, value);
}
