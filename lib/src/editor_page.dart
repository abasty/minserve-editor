import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:minserve_core/minserve_core.dart' show migrateKeyNames;

import 'asset_drop.dart';
import 'assets.dart';
import 'code_editor.dart';
import 'diagnostics.dart';
import 'export_dialog.dart';
import 'export_service.dart';
import 'file_access.dart';
import 'graph/graph_dialogs.dart' show confirmDialog;
import 'graph/graph_panel.dart';
import 'history.dart';
import 'settings.dart';
import 'split_handle.dart';
import 'web_files.dart' show FileErrors, RecentFolder, WebFileAccess;
import 'graph/layout.dart';
import 'graph/page_lines.dart';
import 'graph/service_edit.dart';
import 'graph/service_graph.dart';
import 'version.dart';

/// Texte d'un nouveau service.
const newServiceText = '''debut: accueil
pages:
  accueil:
    ecran:
      - efface
      - ecrit: "Bonjour !"
''';

/// Ce que l'écran montre : le texte, le graphe, ou les deux côte à côte (si la
/// place le permet).
enum ViewMode { text, graph, both }

/// Largeur à partir de laquelle texte et graphe tiennent côte à côte.
const _splitWidth = 900.0;

/// Délai entre la dernière frappe et la lecture du texte.
const _diagnoseDelay = Duration(milliseconds: 300);

/// L'écran de l'éditeur : le texte du service, et en dessous ce qu'en pense
/// le code du serveur.
class EditorPage extends StatefulWidget {
  const EditorPage({
    super.key,
    FileAccess? files,
    this.initialFile,
    this.startupMessage,
    this.guardClose = false,
    this.settings,
    this.initialMode = ViewMode.graph,
  }) : files = files ?? const BrowserFileAccess();

  final FileAccess files;

  /// Ce que l'éditeur retient d'une fois sur l'autre (fichiers récents, dossier
  /// assets de chaque service).
  final AppSettings? settings;

  /// La vue au départ : le graphe seul (le texte se montre à la demande).
  final ViewMode initialMode;

  /// Le fichier à montrer au départ (nommé sur la ligne de commande) ; sinon
  /// un nouveau service.
  final OpenedFile? initialFile;

  /// Un message à montrer au départ (le fichier de la ligne de commande n'a pas
  /// pu être lu, par exemple).
  final String? startupMessage;

  /// Vrai sur le bureau : la fermeture de la fenêtre demande confirmation
  /// s'il reste des modifications non enregistrées.
  final bool guardClose;

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> {
  late final _settings = widget.settings ?? AppSettings();
  late final _text = TextEditingController(text: _initialText);
  final _commands = CodeEditorController();
  Timer? _timer;
  late Diagnostics _diagnostics = diagnose(_initialText);
  late ViewMode _mode = widget.initialMode;

  /// Augmente à chaque ajout ou suppression d'un asset : la liste des assets se
  /// relit alors.
  int _assetsRevision = 0;

  /// Augmente à chaque fichier chargé : le graphe se recadre alors sur l'écran.
  int _loads = 0;

  /// Le graphe du dernier texte valide : il reste affiché tant que le texte
  /// est invalide.
  ServiceGraph? _graph;
  GraphLayout? _layout;
  late String _name = widget.initialFile?.name ?? 'service.yaml';

  /// Le chemin du fichier ouvert, sur le bureau : « Enregistrer » le réécrit.
  late String? _path = widget.initialFile?.path;
  late String _saved = _initialText;
  AppLifecycleListener? _exitListener;

  String get _initialText => widget.initialFile?.text ?? newServiceText;

  bool get _dirty => _text.text != _saved;

  @override
  void initState() {
    super.initState();
    _text.addListener(_edited);
    // Une écriture qui échoue après coup (un asset dans le dossier du navigateur).
    final files = widget.files;
    if (files is WebFileAccess) {
      files.chooser = _chooseYaml;
      unawaited(_refreshWebRecents());
    }
    if (files is FileErrors) {
      _errors = (files as FileErrors).errors.listen(_tell);
    }
    FocusManager.instance.addListener(_focusChanged);
    _useGraph(_diagnostics);
    _oldKeyNames = _countOldKeyNames(_initialText);
    if (widget.guardClose) {
      // Le moteur du bureau transmet la fermeture de la fenêtre au cadre
      // d'application, qui la demande ici.
      _exitListener = AppLifecycleListener(
        onExitRequested: () async => await _confirmDiscard()
            ? AppExitResponse.exit
            : AppExitResponse.cancel,
      );
    }
    final path = _path;
    if (path != null) _settings.addRecent(path);
    _watchPath();
    final message = widget.startupMessage;
    if (message != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _tell(message));
    }
  }

  void _tell(String message) {
    if (!mounted) return;
    // Assez long pour être lu, et à fermer à la main.
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 12),
        showCloseIcon: true,
      ),
    );
  }

  /// Un champ qui se ferme (Entrée dans un formulaire, par exemple) laisse le
  /// focus à personne : sans lui, Ctrl+Z n'arrive plus à la page. On le rend à
  /// la page.
  void _focusChanged() {
    final focus = FocusManager.instance.primaryFocus;
    if (focus != null && focus is! FocusScopeNode) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final now = FocusManager.instance.primaryFocus;
      if (now == null || now is FocusScopeNode) _pageFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _typingTimer?.cancel();
    FocusManager.instance.removeListener(_focusChanged);
    _exitListener?.dispose();
    _watch?.cancel();
    _errors?.cancel();
    _pageFocus.dispose();
    _text.dispose();
    super.dispose();
  }

  late String _lastSeen = _initialText;
  TextSelection _lastSelection = const TextSelection.collapsed(offset: 0);

  final _history = EditHistory();

  /// Part de la largeur donnée au texte quand texte et graphe sont côte à côte
  /// (réglée en tirant la poignée entre les deux).
  double _textShare = 0.5;
  double _shareAtDragStart = 0.5;
  static const _minPane = 260.0;

  /// Reçoit les touches quand rien d'autre n'a le focus (graphe seul, par
  /// exemple), pour que Ctrl+Z et Ctrl+Y marchent partout.
  final _pageFocus = FocusNode(debugLabel: 'page');

  /// Vrai pendant une série de frappes : elle ne fait qu'une étape d'historique.
  bool _typing = false;
  Timer? _typingTimer;
  static const _typingPause = Duration(seconds: 1);

  Snapshot get _snapshot => Snapshot(_text.text, _text.selection);

  void _restore(Snapshot s) {
    _timer?.cancel();
    _typingTimer?.cancel();
    _typing = false;
    _lastSeen = s.text;
    final end = s.text.length;
    _text.value = TextEditingValue(
      text: s.text,
      selection: s.selection.isValid
          ? TextSelection(
              baseOffset: s.selection.baseOffset.clamp(0, end),
              extentOffset: s.selection.extentOffset.clamp(0, end),
            )
          : TextSelection.collapsed(offset: end),
    );
    setState(() => _setDiagnostics(s.text));
  }

  void _undoEdit() {
    final s = _history.undo(_snapshot);
    if (s != null) _restore(s);
  }

  void _redoEdit() {
    final s = _history.redo(_snapshot);
    if (s != null) _restore(s);
  }

  void _useGraph(Diagnostics d) {
    final service = d.service;
    if (service == null) return;
    final graph = ServiceGraph.of(service);
    _graph = graph;
    _layout = layoutGraph(graph);
  }

  void _setDiagnostics(String text) {
    _diagnostics = diagnose(text);
    _useGraph(_diagnostics);
    _oldKeyNames = _countOldKeyNames(text);
  }

  /// Le nombre de clés d'écran écrites à l'ancien nom (`ligne`, `col`...) dans le
  /// texte : le serveur ne les comprend plus, le texte est alors refusé ; 0 si
  /// le texte n'est pas du YAML.
  int _oldKeyNames = 0;

  static int _countOldKeyNames(String text) {
    try {
      return migrateKeyNames(text).renamed;
    } on FormatException {
      return 0;
    }
  }

  /// Passe toutes les clés d'écran aux nouveaux noms, en une seule étape
  /// d'historique. Seuls les mots des clés changent : le reste du texte est
  /// intact, et s'il reste des erreurs ailleurs, elles s'affichent comme
  /// d'habitude.
  void _migrateNames() {
    var renamed = 0;
    final done = _applyEdit((text) {
      final m = migrateKeyNames(text);
      renamed = m.renamed;
      return m.text;
    });
    if (done && renamed > 0) {
      _tell(
        '$renamed clé${renamed > 1 ? 's' : ''} '
        'renommée${renamed > 1 ? 's' : ''}.',
      );
    }
  }

  void _goToPage(String name, {String? section, int? rule}) {
    final line = pageSectionLine(
      _text.text,
      name,
      section: section,
      rule: rule,
    );
    if (line == null) return;
    // En vue « graphe » seule, il faut montrer le texte pour y aller.
    if (_mode == ViewMode.graph) setState(() => _mode = ViewMode.both);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _commands.goToLine(line),
    );
  }

  void _goToMacro(String name) {
    final line = macroLines(_text.text)[name];
    if (line == null) return;
    if (_mode == ViewMode.graph) setState(() => _mode = ViewMode.both);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _commands.goToLine(line),
    );
  }

  /// Modifie le texte à la demande du graphe. Rend faux, en disant pourquoi, si
  /// la modification est refusée : le texte n'a alors pas changé.
  bool _applyEdit(String Function(String text) edit) {
    final String result;
    try {
      result = edit(_text.text);
    } on EditException catch (e) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(e.message)));
      return false;
    }
    // Une modification qui ne change rien (un champ validé deux fois, par
    // Entrée puis en perdant le focus) n'est pas une étape d'historique.
    if (result == _text.text) return true;
    // Le graphe suit tout de suite, sans attendre la fin d'une frappe.
    _history.record(_snapshot);
    _typing = false;
    _timer?.cancel();
    _lastSeen = result;
    final cursor = _text.selection.baseOffset.clamp(0, result.length);
    _text.value = TextEditingValue(
      text: result,
      selection: TextSelection.collapsed(offset: cursor),
    );
    setState(() => _setDiagnostics(result));
    return true;
  }

  /// Largeur du texte dans [total] pixels : la part choisie, sans qu'aucun des
  /// deux volets ne devienne trop étroit.
  double _textWidthIn(double total) {
    final usable = total - SplitHandle.thickness;
    final width = (usable * _textShare).clamp(_minPane, usable - _minPane);
    return width.toDouble();
  }

  void _edited() {
    // Le contrôleur prévient aussi des déplacements du curseur.
    if (_text.text == _lastSeen) {
      _lastSelection = _text.selection;
      return;
    }
    // Une série de frappes ne fait qu'une étape ; un changement de nombre de
    // lignes (Entrée, collage) en commence une autre.
    final lines = '\n'.allMatches(_text.text).length;
    final before = '\n'.allMatches(_lastSeen).length;
    if (!_typing || lines != before) {
      _history.record(Snapshot(_lastSeen, _lastSelection));
      _typing = true;
    }
    _typingTimer?.cancel();
    _typingTimer = Timer(_typingPause, () => _typing = false);
    _lastSeen = _text.text;
    _lastSelection = _text.selection;
    _timer?.cancel();
    _timer = Timer(_diagnoseDelay, () {
      if (mounted) setState(() => _setDiagnostics(_text.text));
    });
    setState(() {});
  }

  Future<bool> _confirmDiscard() async {
    if (!_dirty) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Modifications non enregistrées'),
        content: const Text('Elles seront perdues. Continuer ?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continuer'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  void _load(String name, String text, {String? path}) {
    _timer?.cancel();
    _typingTimer?.cancel();
    _typing = false;
    _lastSeen = text;
    _text.text = text;
    _typingTimer?.cancel();
    _typing = false;
    _history.clear();
    setState(() {
      _loads++;
      _name = name;
      _path = path;
      _saved = text;
      _seenOnDisk = null;
      _setDiagnostics(text);
    });
    if (path != null) _settings.addRecent(path);
    _watchPath();
  }

  /// Le fichier ouvert est surveillé : quelqu'un d'autre (un autre éditeur, git)
  /// peut le changer.
  StreamSubscription<void>? _watch;
  StreamSubscription<String>? _errors;
  String? _watched;

  /// Le dernier texte vu sur le disque et laissé de côté (« garder ma version ») :
  /// on ne redemande pas pour le même.
  String? _seenOnDisk;
  bool _asking = false;

  void _watchPath() {
    if (_path == _watched) return;
    _watch?.cancel();
    _watch = null;
    _watched = _path;
    final path = _path;
    if (path != null) {
      _watch = widget.files.changes(path)?.listen((_) => _diskChanged(path));
    }
  }

  Future<void> _diskChanged(String path) async {
    if (_asking || !mounted || path != _path) return;
    final OpenedFile? disk;
    try {
      disk = await widget.files.openPath(path);
    } on FileAccessException {
      return;
    }
    if (disk == null || !mounted || path != _path) return;
    // Notre propre enregistrement, ou un texte déjà vu : rien à faire.
    if (disk.text == _saved || disk.text == _seenOnDisk) return;
    if (!_dirty) {
      _load(disk.name, disk.text, path: path);
      _tell('« ${disk.name} » a changé sur le disque : rechargé.');
      return;
    }
    _asking = true;
    final reload = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Le fichier a changé sur le disque'),
        content: Text(
          '« ${disk!.name} » a été modifié ailleurs, et vous avez des '
          'modifications non enregistrées. Recharger les perd.',
        ),
        actions: [
          TextButton(
            key: const Key('keep-mine'),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Garder ma version'),
          ),
          FilledButton(
            key: const Key('reload-disk'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Recharger'),
          ),
        ],
      ),
    );
    _asking = false;
    if (!mounted || path != _path) return;
    if (reload == true) {
      _load(disk.name, disk.text, path: path);
    } else {
      _seenOnDisk = disk.text;
    }
  }

  /// Des fichiers déposés sur la fenêtre : on les copie dans les assets du
  /// service (leur dossier, à côté du service ou celui qu'on a choisi). Un
  /// fichier qui existe déjà n'est remplacé qu'après confirmation.
  Future<void> _addAssets(List<DroppedFile> files) async {
    final source = _assetSource;
    if (source == null) {
      _tell(
        'Enregistrez d\'abord le service : ses assets sont dans un dossier '
        'à côté de lui.',
      );
      return;
    }
    final added = <String>[];
    final problems = <String>[];
    for (final file in files) {
      if (file.isDirectory) {
        problems.add('« ${file.name} » est un dossier');
        continue;
      }
      try {
        final bytes = await file.read();
        try {
          source.write(file.name, bytes);
        } on AssetExistsException {
          if (!mounted) return;
          final replace = await confirmDialog(
            context,
            title: 'Remplacer « ${file.name} » ?',
            body:
                'Ce fichier existe déjà dans les assets (${source.label}). '
                'Le remplacer change aussi les pages qui l\'affichent.',
            action: 'Remplacer',
          );
          if (!replace) continue;
          source.write(file.name, bytes, overwrite: true);
        }
        added.add(file.name);
      } on AssetException catch (e) {
        problems.add(e.message);
      } on Object catch (e) {
        problems.add('lecture impossible : ${file.name} ($e)');
      }
    }
    if (!mounted) return;
    // Les aperçus relisent les assets : un `affiche` qui manquait s'affiche.
    setState(() => _assetsRevision++);
    final parts = [
      if (added.isNotEmpty)
        added.length == 1
            ? '« ${added.single} » ajouté aux assets'
            : '${added.length} fichiers ajoutés aux assets',
      ...problems,
    ];
    if (parts.isNotEmpty) _tell(parts.join(' — '));
  }

  /// Les dossiers que le navigateur a gardés (liste « récents » du web).
  List<RecentFolder> _webRecents = const [];

  Future<void> _refreshWebRecents() async {
    final files = widget.files;
    if (files is! WebFileAccess) return;
    final recents = await files.recentFolders();
    if (mounted) setState(() => _webRecents = recents);
  }

  /// Rouvre un dossier gardé : le navigateur redemande l'accès (par ce clic).
  Future<void> _openWebRecent(RecentFolder recent) async {
    final files = widget.files;
    if (files is! WebFileAccess) return;
    if (!await _confirmDiscard()) return;
    try {
      final file = await files.reopen(recent);
      _load(file.name, file.text, path: file.path);
    } on FileAccessException catch (e) {
      _tell(e.message);
    }
    await _refreshWebRecents();
  }

  Future<void> _openRecent(String path) async {
    if (!await _confirmDiscard()) return;
    try {
      final file = await widget.files.openPath(path);
      if (file == null) {
        _settings.removeRecent(path);
        if (mounted) setState(() {});
        _tell('Fichier introuvable : $path');
        return;
      }
      _load(file.name, file.text, path: file.path);
    } on FileAccessException catch (e) {
      _tell(e.message);
    }
  }

  AssetSource? get _assetSource => widget.files.assetsFor(
    _path,
    folder: _path == null ? null : _settings.assetsFolders[_path],
  );

  AssetsSetup? get _assetsSetup => _path == null || !widget.files.savesInPlace
      ? null
      : AssetsSetup(
          custom: _settings.assetsFolders.containsKey(_path),
          choose: () async {
            final folder = await widget.files.chooseFolder(_assetSource?.label);
            if (folder == null || _path == null) return null;
            _settings.setAssetsFolder(_path!, folder);
            if (mounted) setState(() {});
            return _assetSource;
          },
          reset: () {
            if (_path != null) _settings.setAssetsFolder(_path!, null);
            if (mounted) setState(() {});
            return _assetSource;
          },
        );

  Future<void> _new() async {
    if (await _confirmDiscard()) _load('service.yaml', newServiceText);
  }

  /// Plusieurs fichiers YAML dans le dossier ouvert : on demande lequel.
  Future<String?> _chooseYaml(String folder, List<String> files) {
    return showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('Quel fichier ouvrir dans « $folder » ?'),
        children: [
          for (final f in files)
            SimpleDialogOption(
              key: Key('yaml-choice-$f'),
              onPressed: () => Navigator.pop(context, f),
              child: Text(f),
            ),
        ],
      ),
    );
  }

  Future<void> _open() async {
    if (!await _confirmDiscard()) return;
    try {
      final file = await widget.files.open();
      if (file != null) _load(file.name, file.text, path: file.path);
    } on FileAccessException catch (e) {
      _tell(e.message);
    }
    await _refreshWebRecents();
  }

  /// Enregistre le texte : en place si on connaît le fichier (bureau), sinon
  /// la personne choisit le nom. [saveAs] demande toujours le nom.
  Future<void> _save({bool saveAs = false}) async {
    final text = _text.text;
    try {
      final file = await widget.files.save(
        _name,
        text,
        path: _path,
        saveAs: saveAs,
      );
      if (file == null || !mounted) return;
      setState(() {
        _saved = text;
        _name = file.name;
        _path = file.path;
      });
      final saved = file.path;
      if (saved != null) _settings.addRecent(saved);
      _watchPath();
    } on FileAccessException catch (e) {
      _tell(e.message);
    }
    await _refreshWebRecents();
  }

  /// Exporte le service (le texte affiché, avec ses assets) en `.tgz`, le même
  /// format que `minpack pack`. Les raisons de refus sont dites toutes ensemble.
  Future<void> _export() async {
    final text = _text.text;
    final assets = _assetSource;
    final problems = exportProblems(text, assets);
    if (problems.isNotEmpty) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('export-problems'),
          title: const Text('Ce service ne peut pas être exporté'),
          content: SingleChildScrollView(
            child: Text(problems.map((p) => '• $p').join('\n')),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Fermer'),
            ),
          ],
        ),
      );
      return;
    }
    final info = await showDialog<ExportInfo>(
      context: context,
      builder: (context) => ExportDialog(name: suggestServiceName(_name)),
    );
    if (info == null || !mounted) return;
    try {
      final bytes = exportService(
        text: text,
        assets: assets,
        name: info.name,
        version: info.version,
        description: info.description,
      );
      final saved = await widget.files.saveBytes(
        '${info.name}-${info.version}.tgz',
        bytes,
      );
      if (saved != null) _tell('Exporté : $saved (${bytes.length} octets).');
    } on ExportException catch (e) {
      _tell(e.problems.join('\n'));
    } on FileAccessException catch (e) {
      _tell(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Title(
      // Le titre de la fenêtre (ou de l'onglet) : le fichier, et un point s'il
      // reste des modifications à enregistrer.
      title: '${_dirty ? '• ' : ''}$_name — Minserve Editor',
      color: scheme.primary,
      child: AssetsScope(
        source: _assetSource,
        setup: _assetsSetup,
        enabled: widget.files.savesInPlace,
        revision: _assetsRevision,
        onChanged: () => setState(() => _assetsRevision++),
        child: AssetDropZone(
          enabled: widget.files.savesInPlace,
          onFiles: _addAssets,
          child: CallbackShortcuts(
            // Notre historique remplace celui du champ de texte, qui ne voit pas les
            // modifications du graphe.
            bindings: {
              for (final m in [
                (control: true, meta: false),
                (control: false, meta: true),
              ]) ...{
                SingleActivator(
                  LogicalKeyboardKey.keyZ,
                  control: m.control,
                  meta: m.meta,
                ): _undoEdit,
                SingleActivator(
                  LogicalKeyboardKey.keyY,
                  control: m.control,
                  meta: m.meta,
                ): _redoEdit,
                SingleActivator(
                  LogicalKeyboardKey.keyZ,
                  control: m.control,
                  meta: m.meta,
                  shift: true,
                ): _redoEdit,
                SingleActivator(
                  LogicalKeyboardKey.keyS,
                  control: m.control,
                  meta: m.meta,
                ): _save,
                SingleActivator(
                  LogicalKeyboardKey.keyS,
                  control: m.control,
                  meta: m.meta,
                  shift: true,
                ): () =>
                    _save(saveAs: true),
              },
            },
            child: Focus(
              focusNode: _pageFocus,
              autofocus: true,
              // Un clic hors d'un champ de texte rend le focus à la page.
              child: Listener(
                onPointerDown: (_) =>
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      final focus = FocusManager.instance.primaryFocus;
                      if (mounted &&
                          (focus == null || focus is FocusScopeNode)) {
                        _pageFocus.requestFocus();
                      }
                    }),
                child: Scaffold(
                  appBar: AppBar(
                    title: Text('Minserve Editor  v$appVersion'),
                    actions: [
                      Center(
                        child: Text(
                          _dirty ? '$_name •' : _name,
                          key: const Key('file-name'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SegmentedButton<ViewMode>(
                        key: const Key('view-mode'),
                        showSelectedIcon: false,
                        style: const ButtonStyle(
                          visualDensity: VisualDensity.compact,
                        ),
                        segments: const [
                          ButtonSegment(
                            value: ViewMode.text,
                            icon: Icon(Icons.code),
                            tooltip: 'Texte',
                          ),
                          ButtonSegment(
                            value: ViewMode.both,
                            icon: Icon(Icons.vertical_split),
                            tooltip: 'Texte et graphe',
                          ),
                          ButtonSegment(
                            value: ViewMode.graph,
                            icon: Icon(Icons.account_tree_outlined),
                            tooltip: 'Graphe',
                          ),
                        ],
                        selected: {_mode},
                        onSelectionChanged: (m) =>
                            setState(() => _mode = m.single),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        key: const Key('undo'),
                        tooltip: 'Défaire (Ctrl+Z)',
                        icon: const Icon(Icons.undo),
                        onPressed: _history.canUndo ? _undoEdit : null,
                      ),
                      IconButton(
                        key: const Key('redo'),
                        tooltip: 'Refaire (Ctrl+Y)',
                        icon: const Icon(Icons.redo),
                        onPressed: _history.canRedo ? _redoEdit : null,
                      ),
                      const SizedBox(width: 8),
                      if (_oldKeyNames > 0)
                        IconButton(
                          key: const Key('migrate-names'),
                          tooltip:
                              'Passer aux nouveaux noms des clés d\'écran '
                              '(L, C, cols, ligs, encre, fond) : '
                              '$_oldKeyNames clé${_oldKeyNames > 1 ? 's' : ''} '
                              'à renommer',
                          icon: const Icon(Icons.auto_fix_high),
                          onPressed: _migrateNames,
                        ),
                      IconButton(
                        tooltip: 'Nouveau',
                        icon: const Icon(Icons.note_add_outlined),
                        onPressed: _new,
                      ),
                      IconButton(
                        tooltip: widget.files is WebFileAccess
                            ? 'Ouvrir un dossier de service'
                            : 'Ouvrir',
                        icon: const Icon(Icons.folder_open),
                        onPressed: _open,
                      ),
                      if (_webRecents.isNotEmpty)
                        PopupMenuButton<Object>(
                          key: const Key('recent-folders'),
                          tooltip: 'Dossiers récents (rouvrir)',
                          icon: const Icon(Icons.history),
                          onSelected: (recent) {
                            if (recent is! RecentFolder) {
                              (widget.files as WebFileAccess)
                                  .clearRecentFolders()
                                  .then((_) => _refreshWebRecents());
                            } else {
                              _openWebRecent(recent);
                            }
                          },
                          itemBuilder: (context) => [
                            for (final r in _webRecents)
                              PopupMenuItem(
                                key: Key('recent-folder-${r.folder}/${r.file}'),
                                value: r,
                                child: Text(
                                  '${r.folder}/${r.file}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            const PopupMenuDivider(),
                            const PopupMenuItem(
                              key: Key('recent-folders-clear'),
                              value: 'clear',
                              child: Text('Vider la liste'),
                            ),
                          ],
                        ),
                      if (widget.files is! WebFileAccess &&
                          widget.files.savesInPlace &&
                          _settings.recent.isNotEmpty)
                        PopupMenuButton<String>(
                          key: const Key('recent'),
                          tooltip: 'Fichiers récents',
                          icon: const Icon(Icons.history),
                          onSelected: (path) => path.isEmpty
                              ? setState(_settings.clearRecent)
                              : _openRecent(path),
                          itemBuilder: (context) => [
                            for (final path in _settings.recent)
                              PopupMenuItem(
                                key: Key('recent-$path'),
                                value: path,
                                child: Text(
                                  path,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            const PopupMenuDivider(),
                            const PopupMenuItem(
                              key: Key('recent-clear'),
                              value: '',
                              child: Text('Vider la liste'),
                            ),
                          ],
                        ),
                      IconButton(
                        key: const Key('export'),
                        tooltip: 'Exporter en .tgz (le service et les assets qu\'il affiche)',
                        icon: const Icon(Icons.inventory_2_outlined),
                        onPressed: _export,
                      ),
                      IconButton(
                        tooltip: 'Enregistrer',
                        icon: const Icon(Icons.save_alt),
                        onPressed: _save,
                      ),
                      if (widget.files.savesInPlace)
                        IconButton(
                          key: const Key('save-as'),
                          tooltip: 'Enregistrer sous…',
                          icon: const Icon(Icons.save_as),
                          onPressed: () => _save(saveAs: true),
                        ),
                      const SizedBox(width: 8),
                    ],
                  ),
                  body: LayoutBuilder(
                    builder: (context, box) {
                      final wide = box.maxWidth >= _splitWidth;
                      final shown = _mode == ViewMode.both && !wide
                          ? ViewMode.text
                          : _mode;
                      final graph = _graph;
                      // Les deux volets restent dans l'arbre (le texte garde son défilement,
                      // le graphe sa sélection) : celui qu'on ne montre pas a une largeur
                      // nulle.
                      final textWidth = switch (shown) {
                        ViewMode.text => box.maxWidth,
                        ViewMode.graph => 0.0,
                        ViewMode.both => _textWidthIn(box.maxWidth),
                      };
                      final graphWidth = switch (shown) {
                        ViewMode.text => 0.0,
                        ViewMode.graph => box.maxWidth,
                        ViewMode.both =>
                          box.maxWidth -
                              _textWidthIn(box.maxWidth) -
                              SplitHandle.thickness,
                      };
                      return Stack(
                        children: [
                          Positioned(
                            key: const ValueKey('pane-text'),
                            left: 0,
                            top: 0,
                            bottom: 0,
                            width: textWidth,
                            child: Offstage(
                              offstage: textWidth == 0,
                              child: _textPane(scheme),
                            ),
                          ),
                          if (shown == ViewMode.both)
                            Positioned(
                              left: textWidth,
                              top: 0,
                              bottom: 0,
                              width: SplitHandle.thickness,
                              child: SplitHandle(
                                key: const Key('split-text-graph'),
                                axis: Axis.horizontal,
                                onStart: () => _shareAtDragStart = _textShare,
                                onDrag: (dx) => setState(
                                  () => _textShare =
                                      _shareAtDragStart + dx / box.maxWidth,
                                ),
                              ),
                            ),
                          // Des clés : la poignée n'existe que dans un des modes, et sans
                          // elles le graphe serait reconstruit (et sa page ouverte
                          // perdue) à chaque changement de mode.
                          Positioned(
                            key: const ValueKey('pane-graph'),
                            right: 0,
                            top: 0,
                            bottom: 0,
                            width: graphWidth,
                            child: Offstage(
                              offstage: graphWidth == 0,
                              child: graph == null
                                  ? const Center(
                                      child: Text(
                                        "Aucun graphe : le texte n'est pas encore valide.",
                                      ),
                                    )
                                  : GraphPanel(
                                      graph: graph,
                                      layout: _layout!,
                                      service: _diagnostics.service,
                                      onGoToPage: _goToPage,
                                      onGoToMacro: _goToMacro,
                                      editing: _diagnostics.isValid
                                          ? GraphEditing(
                                              text: () => _text.text,
                                              apply: _applyEdit,
                                            )
                                          : null,
                                      stale: _diagnostics.isValid
                                          ? null
                                          : _statusText(),
                                      fitToken: _loads,
                                    ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _textPane(ColorScheme scheme) {
    return Column(
      children: [
        Expanded(
          child: CodeEditor(
            controller: _text,
            commands: _commands,
            highlightLine: _diagnostics.line,
          ),
        ),
        Material(
          color: _diagnostics.isValid
              ? scheme.secondaryContainer
              : scheme.errorContainer,
          child: InkWell(
            key: const Key('status'),
            onTap: _diagnostics.line == null
                ? null
                : () => _commands.goToLine(_diagnostics.line!),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    _diagnostics.isValid
                        ? Icons.check_circle_outline
                        : Icons.error_outline,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_statusText())),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  String _statusText() {
    final service = _diagnostics.service;
    if (service != null) {
      final n = service.pages.length;
      return 'Service valide : $n page${n > 1 ? 's' : ''}, '
          'départ : ${service.start}';
    }
    final line = _diagnostics.line;
    final message = line == null
        ? _diagnostics.message!
        : 'ligne $line : ${_diagnostics.message}';
    // Des clés à l'ancien nom : le bouton de la barre du haut les réécrit.
    return _oldKeyNames > 0
        ? '$message — le bouton « nouveaux noms » (baguette) réécrit les clés'
        : message;
  }
}
