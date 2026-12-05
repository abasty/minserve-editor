import 'dart:math';

import 'package:flutter/material.dart';
import 'package:minserve_core/minserve_core.dart'
    show FormInput, MacroDefinition, MessageInput, Service, ServiceException;

import '../split_handle.dart';
import 'graph_dialogs.dart';
import '../preview/page_preview.dart';
import '../preview/screen_pick.dart'
    show ScreenZone, isZoneItem, zoneIndex, zoneItem;
import '../preview/test_data.dart';
import '../assets.dart';
import 'assets_panel.dart';
import 'library.dart';
import 'macro_call.dart';
import 'minget_panel.dart';
import 'page_forms.dart';
import 'screen_form.dart';
import 'layout.dart';
import 'service_edit.dart';
import 'service_graph.dart';

/// Ce que le graphe peut demander au texte du service.
class GraphEditing {
  const GraphEditing({required this.text, required this.apply});

  /// Le texte actuel.
  final String Function() text;

  /// Remplace le texte par ce que [edit] en fait. Rend faux si la modification
  /// est refusée (la raison est alors déjà montrée à l'utilisateur).
  final bool Function(String Function(String text) edit) apply;
}

/// Le graphe des pages d'un service : une case par page, une flèche par
/// transition. Toucher une page la sélectionne et met ses flèches en avant.
/// Les limites du zoom de la vue graphe.
const _minZoom = 0.15;
const _maxZoom = 2.5;

enum _PageTab { overview, rules, input, access, screen, preview }

/// Ce que montre l'aperçu d'une page quand une instruction est choisie.
enum _Scope { page, upTo, only }

/// Les trois vues du volet, toujours accessibles par la barre du haut.
enum _View { graph, page, mingets, assets }

class GraphPanel extends StatefulWidget {
  const GraphPanel({
    super.key,
    required this.graph,
    required this.layout,
    this.onGoToPage,
    this.onGoToMacro,
    this.editing,
    this.service,
    this.stale,
    this.fitToken = 0,
  });

  final ServiceGraph graph;
  final GraphLayout layout;

  /// Demande d'aller à la déclaration de la page dans le texte.
  final void Function(String page, {String? section, int? rule})? onGoToPage;

  /// Demande d'aller à la définition d'une macro dans le texte.
  final void Function(String macro)? onGoToMacro;

  /// De quoi modifier le service depuis le graphe ; `null` : lecture seule.
  final GraphEditing? editing;

  /// Le service du texte actuel, pour l'aperçu des pages ; `null` si le texte
  /// n'est pas valide.
  final Service? service;

  /// Si le texte n'est plus valide : pourquoi ce graphe est celui d'avant.
  final String? stale;

  /// Quand il change (un autre fichier est chargé), le graphe se recadre sur la
  /// fenêtre, comme « Tout voir ».
  final int fitToken;

  @override
  State<GraphPanel> createState() => _GraphPanelState();
}

class _GraphPanelState extends State<GraphPanel> {
  final _view = TransformationController();
  final _search = TextEditingController();
  Size _viewport = Size.zero;
  bool _fitted = false;
  String? _selected;

  /// La page ouverte en grand (vue « Page » : son rendu en haut, ses propriétés
  /// en bas), ou `null`. Elle reste ouverte quand on regarde une autre vue.
  String? _open;

  /// La vue montrée : le graphe, la page ouverte ou les mingets.
  _View _mode = _View.graph;

  /// Aperçu en couleur ou en niveaux de gris (par défaut).
  bool _previewColor = false;

  /// Le panneau des données de test est ouvert ; leurs valeurs (variables).
  bool _dataOpen = false;

  /// L'instruction choisie dans l'onglet Écran, et ce que l'aperçu en montre :
  /// la page entière, l'écran jusqu'à elle, ou elle seule.
  int? _instr;
  _Scope _scope = _Scope.page;

  /// Une instruction qu'on ajoute et dont on attend la place, à désigner sur
  /// l'aperçu.
  _PendingAdd? _adding;

  /// La zone de saisie de la page est choisie sur l'aperçu (plutôt qu'une
  /// instruction).
  int? _zoneSel;
  final Map<String, String> _testVars = {};

  /// Le dernier clic sur un nœud, pour reconnaître le double clic sans
  /// retarder le clic simple.
  String? _lastTapped;
  DateTime _lastTapAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _hideBack = false;
  Set<String> _marked = {};
  String _markedBy = '';

  /// Page à sélectionner dès qu'elle apparaît dans le graphe (créée ou
  /// renommée depuis ici).
  String? _pending;

  /// L'onglet ouvert dans le panneau de la page sélectionnée.
  _PageTab _tab = _PageTab.overview;

  /// Hauteur du panneau de la page, une fois réglée en tirant sa poignée ;
  /// sinon il prend la hauteur de son contenu.
  double? _detailsHeight;
  double _heightAtDragStart = 0;
  final _detailsKey = GlobalKey();

  /// Les modèles de la bibliothèque, une fois lus.
  List<LibraryMinget> _library = const [];

  @override
  void initState() {
    super.initState();
    libraryMingets().then((lib) {
      if (mounted) setState(() => _library = lib);
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _view.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(GraphPanel old) {
    super.didUpdateWidget(old);
    // Un autre fichier : on recadre dès que le graphe a une taille à l'écran (tout
    // de suite, ou quand on le montre si le texte seul est affiché).
    if (old.fitToken != widget.fitToken) _fitted = false;
    final pending = _pending;
    if (pending != null && widget.graph.nodes.containsKey(pending)) {
      _pending = null;
      _selected = pending;
      if (_open != null) _open = pending;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _center(pending);
      });
    }
    if (!widget.graph.nodes.containsKey(_selected)) _selected = null;
    if (!widget.graph.nodes.containsKey(_open)) {
      _open = null;
      if (_mode == _View.page) _mode = _View.graph;
    }
    if (widget.service == null && _mode == _View.mingets) _mode = _View.graph;
    _marked = _marked.intersection(widget.graph.nodes.keys.toSet());
  }

  void _fit() {
    final size = widget.layout.size;
    if (_viewport.isEmpty || size.isEmpty) return;
    final scale = min(
      1.0,
      min(_viewport.width / size.width, _viewport.height / size.height),
    );
    _view.value = Matrix4.identity()
      ..translateByDouble(
        (_viewport.width - size.width * scale) / 2,
        (_viewport.height - size.height * scale) / 2,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, 1, 1);
  }

  /// Zoome de [factor] autour du centre de la vue (limites de l'`InteractiveViewer`).
  void _zoomBy(double factor) {
    if (_viewport.isEmpty) return;
    final scale = _view.value.getMaxScaleOnAxis();
    final target = (scale * factor).clamp(_minZoom, _maxZoom);
    final f = target / scale;
    final c = _viewport.center(Offset.zero);
    _view.value =
        (Matrix4.identity()
          ..translateByDouble(c.dx, c.dy, 0, 1)
          ..scaleByDouble(f, f, 1, 1)
          ..translateByDouble(-c.dx, -c.dy, 0, 1)) *
        _view.value;
  }

  /// Zoome sur la page sélectionnée : elle est centrée et occupe environ le tiers
  /// de la vue.
  void _zoomToSelection() {
    final name = _selected;
    final rect = name == null ? null : widget.layout.rects[name];
    if (rect == null || _viewport.isEmpty) return;
    final scale = min(
      _viewport.width / (rect.width * 3),
      _viewport.height / (rect.height * 3),
    ).clamp(_minZoom, _maxZoom);
    _view.value = Matrix4.identity()
      ..translateByDouble(
        _viewport.width / 2 - rect.center.dx * scale,
        _viewport.height / 2 - rect.center.dy * scale,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, 1, 1);
  }

  void _center(String name) {
    final rect = widget.layout.rects[name];
    if (rect == null || _viewport.isEmpty) return;
    final scale = _view.value.getMaxScaleOnAxis();
    _view.value = Matrix4.identity()
      ..translateByDouble(
        _viewport.width / 2 - rect.center.dx * scale,
        _viewport.height / 2 - rect.center.dy * scale,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, 1, 1);
  }

  void _select(String? name, {bool center = false}) {
    setState(() {
      _selected = name;
      if (_mode == _View.page && name != null && name != _open) {
        _open = name;
        _instr = null;
        _adding = null;
        _zoneSel = null;
      }
    });
    if (center && name != null && _mode != _View.page) _center(name);
  }

  void _openPage(String name) => setState(() {
    _selected = name;
    _open = name;
    _mode = _View.page;
    _instr = null;
    _adding = null;
    _zoneSel = null;
  });

  /// Montre le graphe, centré sur la page qu'on quitte s'il y en avait une.
  void _showGraph() {
    final name = _mode == _View.page ? _open : null;
    setState(() => _mode = _View.graph);
    if (name != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _center(name);
      });
    }
  }

  /// Ferme la page ouverte (l'onglet « Page ») et revient au graphe.
  void _closePage() {
    final name = _open;
    setState(() {
      _open = null;
      _mode = _View.graph;
    });
    if (name != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _center(name);
      });
    }
  }

  /// La barre qui ne bouge pas : le graphe, la page ouverte, les mingets.
  Widget _viewBar() {
    final macros = widget.service?.macros.length ?? 0;
    final open = _open;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
      child: Row(
        children: [
          Flexible(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<_View>(
                key: const Key('view-tabs'),
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: [
                  const ButtonSegment(
                    value: _View.graph,
                    icon: Icon(Icons.account_tree_outlined, size: 18),
                    label: Text('Graphe'),
                  ),
                  if (open != null)
                    ButtonSegment(
                      value: _View.page,
                      icon: const Icon(Icons.description_outlined, size: 18),
                      label: Text('Page « $open »'),
                    ),
                  ButtonSegment(
                    value: _View.mingets,
                    icon: const Icon(Icons.widgets_outlined, size: 18),
                    label: Text('Mingets ($macros)'),
                    enabled: widget.service != null,
                  ),
                  if (AssetsScope.enabledOf(context))
                    const ButtonSegment(
                      value: _View.assets,
                      icon: Icon(Icons.folder_outlined, size: 18),
                      label: Text('Assets'),
                    ),
                ],
                selected: {_mode},
                onSelectionChanged: (v) {
                  final view = v.single;
                  if (view == _View.graph) {
                    _showGraph();
                  } else {
                    setState(() => _mode = view);
                  }
                },
              ),
            ),
          ),
          if (open != null)
            IconButton(
              key: const Key('close-page'),
              tooltip: 'Fermer la page « $open »',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.close, size: 18),
              onPressed: _closePage,
            ),
        ],
      ),
    );
  }

  void _tapNode(String name) {
    final now = DateTime.now();
    final again =
        _lastTapped == name &&
        now.difference(_lastTapAt) < const Duration(milliseconds: 400);
    _lastTapped = again ? null : name;
    _lastTapAt = now;
    if (again) {
      _openPage(name);
    } else {
      _select(name);
    }
  }

  // --- Modifications ---

  Future<void> _addPage() async {
    final editing = widget.editing!;
    final name = await askPageName(
      context,
      title: 'Nouvelle page',
      action: 'Créer',
      existing: widget.graph.nodes.keys,
    );
    if (name == null) return;
    if (editing.apply((t) => addPage(t, name))) _pending = name;
  }

  Future<void> _renamePage(String from) async {
    final editing = widget.editing!;
    final to = await askPageName(
      context,
      title: 'Renommer « $from »',
      action: 'Renommer',
      existing: widget.graph.nodes.keys,
      initial: from,
    );
    if (to == null) return;
    if (editing.apply((t) => renamePage(t, from, to))) _pending = to;
  }

  Future<void> _removePage(String name) async {
    final editing = widget.editing!;
    List<PageRef> refs;
    try {
      refs = pageReferences(
        editing.text(),
        name,
      ).where((r) => !(r.path.length > 1 && r.path[1] == name)).toList();
    } on EditException {
      refs = const [];
    }
    final blocked = refs.any((r) => !r.removable);
    // Si une valeur y renvoie, la modification dira laquelle, sans confirmer.
    if (!blocked) {
      final rules = refs.length;
      List<String> lose;
      try {
        lose = pagesLosingInput(editing.text(), name);
      } on EditException {
        lose = const [];
      }
      final ok = await confirmDialog(
        context,
        title: 'Supprimer « $name » ?',
        body: rules == 0
            ? 'La page sera retirée du texte.'
            : 'La page sera retirée du texte, ainsi que '
                  '${rules == 1 ? 'la règle qui y mène' : '$rules règles qui y mènent'}'
                  ' (${{for (final r in refs) r.where}.join(' ; ')}).'
                  '${lose.isEmpty ? '' : ' Sans règle, ${lose.length == 1 ? 'la page ${lose.first} perd' : 'les pages ${lose.join(', ')} perdent'} sa saisie.'}',
        action: 'Supprimer',
      );
      if (!ok || !mounted) return;
    }
    editing.apply((t) => removePage(t, name));
  }

  Future<void> _addRule(String from) async {
    final editing = widget.editing!;
    final spec = await askRule(
      context,
      from: from,
      pages: widget.graph.nodes.keys.toList(),
    );
    if (spec == null) return;
    editing.apply(
      (t) => addRule(t, from, spec.to, key: spec.key, choice: spec.choice),
    );
  }

  Future<void> _removeRuleAt(String from, int index, String to) async {
    final editing = widget.editing!;
    var only = false;
    try {
      only = isOnlyRule(editing.text(), from);
    } on EditException {
      only = false;
    }
    if (only) {
      final ok = await confirmDialog(
        context,
        title: 'Supprimer la dernière règle de « $from » ?',
        body:
            'Une saisie ne peut pas rester sans règle : la page perd aussi sa '
            'zone de saisie (entree et action).',
        action: 'Supprimer',
      );
      if (!ok || !mounted) return;
    }
    editing.apply((t) => removeRule(t, from, index, to));
  }

  void _mark(String by, List<String> names) {
    setState(() {
      if (_markedBy == by) {
        _marked = {};
        _markedBy = '';
      } else {
        _marked = names.toSet();
        _markedBy = by;
      }
    });
    if (_marked.isNotEmpty) _center(_marked.first);
  }

  void _find(String text) {
    final q = text.trim().toLowerCase();
    if (q.isEmpty) return;
    final hits = [
      for (final n in widget.graph.nodes.keys)
        if (n.toLowerCase().contains(q)) n,
    ];
    if (hits.isNotEmpty) _select(hits.first, center: true);
  }

  Set<String> get _matches {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return const {};
    return {
      for (final n in widget.graph.nodes.keys)
        if (n.toLowerCase().contains(q)) n,
    };
  }

  @override
  Widget build(BuildContext context) {
    final graph = widget.graph;
    final deadEnds = graph.deadEnds;
    final unreachable = graph.unreachable;
    final matches = _matches;
    final service = widget.service;
    final open = _mode == _View.page ? _open : null;
    // Le panneau des assets n'existe que tant qu'on le regarde : il relit alors le
    // dossier (voir `AssetsPanel`).
    final assets = _mode == _View.assets
        ? AssetsPanel(
            service: service,
            onOpenPage: (page) => setState(() {
              _mode = _View.page;
              _selected = page;
              _open = page;
              _instr = null;
              _adding = null;
              _zoneSel = null;
              _tab = _PageTab.screen;
            }),
            color: _previewColor,
            onColorChanged: (v) => setState(() => _previewColor = v),
          )
        : const SizedBox.shrink();
    final mingets = service == null
        ? const SizedBox.shrink()
        : MingetPanel(
            service: service,
            text: widget.editing?.text(),
            onGoToMacro: widget.onGoToMacro,
            onOpenPage: (page) => setState(() {
              _mode = _View.page;
              _selected = page;
              _open = page;
              _instr = null;
              _adding = null;
              _zoneSel = null;
              _tab = _PageTab.screen;
            }),
            editing: widget.editing,
            color: _previewColor,
            onColorChanged: (v) => setState(() => _previewColor = v),
            variables: _testVars,
          );
    final body = Column(
      children: [
        if (open != null && widget.service != null) ...[
          _pageBar(open),
          Expanded(
            child: Row(
              children: [
                Expanded(child: _preview(open)),
                if (_dataOpen) _testPanel(open),
              ],
            ),
          ),
          SplitHandle(
            key: const Key('split-page-details'),
            axis: Axis.vertical,
            onStart: () => _heightAtDragStart =
                _detailsKey.currentContext?.size?.height ?? 300,
            onDrag: (dy) => setState(
              () => _detailsHeight = (_heightAtDragStart - dy).clamp(
                80.0,
                MediaQuery.sizeOf(context).height * 0.75,
              ),
            ),
          ),
          _details(open, pageMode: true),
        ] else ...[
          _toolbar(deadEnds, unreachable),
          if (graph.globals.isNotEmpty) _globals(),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                _viewport = box.biggest;
                if (!_fitted && !_viewport.isEmpty) {
                  _fitted = true;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _fit();
                  });
                }
                return ClipRect(
                  key: const Key('graph-area'),
                  child: InteractiveViewer(
                    transformationController: _view,
                    constrained: false,
                    minScale: _minZoom,
                    maxScale: _maxZoom,
                    boundaryMargin: const EdgeInsets.all(600),
                    child: SizedBox.fromSize(
                      size: widget.layout.size,
                      child: _canvas(matches),
                    ),
                  ),
                );
              },
            ),
          ),
          if (_selected != null) ...[
            SplitHandle(
              key: const Key('split-graph-details'),
              axis: Axis.vertical,
              onStart: () => _heightAtDragStart =
                  _detailsKey.currentContext?.size?.height ?? 200,
              // Tirer vers le haut agrandit le panneau.
              onDrag: (dy) => setState(
                () => _detailsHeight = (_heightAtDragStart - dy).clamp(
                  80.0,
                  MediaQuery.sizeOf(context).height * 0.75,
                ),
              ),
            ),
            _details(_selected!),
          ],
        ],
      ],
    );
    return Column(
      children: [
        if (widget.stale != null)
          Material(
            color: Theme.of(context).colorScheme.tertiaryContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  const Icon(Icons.history, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Texte invalide : graphe du dernier texte valide '
                      '(${widget.stale})',
                      key: const Key('stale'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (service != null) _viewBar(),
        Expanded(
          child: IndexedStack(
            sizing: StackFit.expand,
            index: switch (_mode) {
              _View.mingets => 1,
              _View.assets => 2,
              _ => 0,
            },
            children: [body, mingets, assets],
          ),
        ),
      ],
    );
  }

  /// L'aperçu de la page [name], ou d'un morceau de son écran si une instruction
  /// est choisie dans l'onglet Écran.
  Widget _preview(String name) {
    final service = widget.service!;
    final text = widget.editing?.text();
    final at = _instrIn(name);
    final movable = text == null
        ? const <bool>[]
        : [for (final i in screenItems(text, name)) _itemPlaceable(i)];
    final sizes = text == null
        ? const <SizeAxes?>[]
        : [
            for (final i in screenItems(text, name))
              screenItemSizeAxes(
                i,
                service.macros[macroCallName(i.text) ?? ''],
              ),
          ];
    // Les zones de saisie se désignent quand elles se voient : page entière et
    // zone dessinée (le curseur n'y change rien).
    final input = service.pages[name]?.input;
    final zones = <ScreenZone>[];
    if (input != null && widget.editing != null && _scope == _Scope.page) {
      final free =
          input is FormInput; // une zone de `zones` va dans tous les sens
      for (final z in input.zones) {
        if (!z.drawFill) {
          zones.add((
            top: -1,
            left: 0,
            bottom: -1,
            right: 0,
            sideways: false,
            axes: (ligs: false, cols: false),
          ));
          continue;
        }
        zones.add((
          top: z.row,
          left: z.col,
          bottom: min(24, z.row + z.lines - 1),
          right: min(40, z.col + z.cols - 1),
          // `zonemessage` fait toute la largeur : seulement haut et bas.
          sideways: free || input is! MessageInput,
          axes: free
              ? (ligs: true, cols: true)
              : (input is MessageInput
                    ? (ligs: true, cols: false)
                    : (ligs: false, cols: true)),
        ));
      }
    }
    var shown = service;
    String? caption;
    String? notice;
    final partial =
        _tab == _PageTab.screen &&
        _scope != _Scope.page &&
        at != null &&
        text != null;
    if (partial) {
      final from = _scope == _Scope.only ? at : 0;
      try {
        shown = Service.parseString(screenSlice(text, name, from, at));
        caption = _scope == _Scope.only
            ? 'Instruction ${at + 1} seule'
            : 'Instructions 1 à ${at + 1}';
      } on Object catch (e) {
        notice =
            'Aperçu de ce morceau impossible : '
            '${e is ServiceException ? e.message : e}';
      }
    }
    return PagePreview(
      service: shown,
      page: name,
      large: true,
      color: _previewColor,
      variables: _testVars,
      caption: caption,
      notice: notice,
      inputZone: caption == null,
      // Toucher l'écran choisit l'élément qui a écrit la case, dans l'onglet
      // Écran (les éléments d'un morceau sont renumérotés à partir de `from`).
      onPickItem: widget.editing == null ? null : _pickFromPreview,
      onPickNone:
          widget.editing == null ||
              (_tab != _PageTab.screen && _zoneSel == null)
          ? null
          : () => setState(() {
              _instr = null;
              _zoneSel = null;
            }),
      // Glisser un texte, une position, un rectangle, un appel de macro à
      // paramètres L et C... le déplace.
      zones: zones,
      canMove: (item) =>
          isZoneItem(item) ||
          (item >= 0 && item < movable.length && movable[item]),
      onMove: (item, dRow, dCol, anchor) => isZoneItem(item)
          ? _moveZone(name, zoneIndex(item), dRow, dCol)
          : _moveItem(name, item, dRow, dCol, anchor),
      // La poignée de l'instruction choisie règle ses lignes et colonnes.
      resizeAxes: (item) => isZoneItem(item)
          ? (zoneIndex(item) < zones.length
                ? zones[zoneIndex(item)].axes
                : null)
          : (item >= 0 && item < sizes.length ? sizes[item] : null),
      onResize: (item, dLigs, dCols) => isZoneItem(item)
          ? _resizeZone(name, zoneIndex(item), dLigs, dCols)
          : _resizeItem(name, item, dLigs, dCols),
      onDelete: widget.editing == null || (at == null && _zoneSel == null)
          ? null
          : () => _deleteSelected(name),
      adding: _adding != null && (_adding!.zone || _tab == _PageTab.screen),
      addZone: _adding?.sized ?? false,
      onAdd: (r1, c1, r2, c2) => _addOnPreview(name, r1, c1, r2, c2),
      hint: _adding != null && (_adding!.zone || _tab == _PageTab.screen)
          ? (_adding!.zone
                ? 'Glissez sur l\'écran pour tracer la zone de saisie (un clic '
                      'en pose une de 10 colonnes).'
                : _adding!.sized
                ? 'Glissez sur l\'écran pour désigner la zone de '
                      '« ${_adding!.label} » (un simple clic garde sa taille).'
                : 'Cliquez sur l\'écran pour placer « ${_adding!.label} ».')
          : null,
      selectedItem: _zoneSel != null
          ? zoneItem(_zoneSel!)
          : (_tab == _PageTab.screen ? at : null),
      itemOffset: partial && notice == null && _scope == _Scope.only ? at : 0,
    );
  }

  /// L'instruction [item] se glisse-t-elle sur l'écran ? Une instruction d'écran
  /// qui a une place (`position`, texte...) ou un appel de macro dont la macro a un
  /// paramètre `L`.
  bool _itemPlaceable(ScreenItem item) => item.name == 'macro'
      ? canPlaceMacroCall(
          widget.service?.macros[macroCallName(item.text) ?? ''],
        )
      : canPlaceScreenItem(item.name);

  /// « Ajouter une instruction » : on choisit l'instruction dans la liste, puis,
  /// si elle se place sur l'écran, on désigne sa place (et sa taille) sur
  /// l'aperçu. Une instruction sans place s'ajoute tout de suite.
  Future<void> _addInstruction(String page) async {
    final service = widget.service;
    if (widget.editing == null || service == null) return;
    final picked = await askInstruction(
      context,
      macros: service.macros,
      library: _library,
    );
    if (picked == null || !mounted) return;
    var item = picked.text;
    final macro = picked.macro;
    if (macro != null) {
      // Un minget qui se place s'ajoute avec ses valeurs par défaut : sa place et
      // sa taille se désignent sur l'aperçu, le reste se règle après dans le
      // formulaire. Les autres demandent leurs arguments.
      final args = macro.arity == 0 || canPlaceMacroCall(macro)
          ? defaultMingetArgs(macro)
          : await askMacroCall(context, macro);
      if (args == null || !mounted) return;
      item = macroCallText(macro, args);
    }
    if (item == null) return;
    final kind = item.split(':').first.trim();
    final placeable = macro != null
        ? canPlaceMacroCall(macro)
        : canPlaceScreenItem(kind);
    final sized = macro != null
        ? macroSizeAxes(macro) != null
        : (kind == 'rectangle' || kind == 'paragraphe');
    final pending = _PendingAdd(
      text: item,
      label: macro?.name ?? kind,
      macro: macro,
      library: picked.library,
      sized: sized,
    );
    if (!placeable) {
      _commitAdd(page, pending);
      return;
    }
    // L'instruction est choisie : on lui désigne une place sur l'aperçu.
    setState(() {
      _tab = _PageTab.screen;
      _adding = pending;
    });
  }

  /// La place désignée sur l'aperçu pour l'instruction en attente.
  void _addOnPreview(String page, int r1, int c1, int r2, int c2) {
    final pending = _adding;
    if (pending == null) return;
    final top = min(r1, r2).clamp(1, 24);
    final bottom = max(r1, r2).clamp(1, 24);
    final dragged = r1 != r2 || c1 != c2;
    if (pending.zone) {
      final left = min(c1, c2);
      _commitZone(
        page,
        row: top,
        col: left,
        cols: dragged ? (c1 - c2).abs() + 1 : min(10, 41 - left),
        ligs: dragged ? bottom - top + 1 : 1,
      );
      return;
    }
    _commitAdd(
      page,
      pending,
      top: top,
      left: min(c1, c2),
      height: bottom - top + 1,
      width: (c1 - c2).abs() + 1,
      sized: dragged,
    );
  }

  /// Écrit l'instruction [pending] dans l'écran de [page], après l'instruction
  /// choisie (à la fin sinon) ; posée en ([top], [left]) si elle a une place, et
  /// à la taille de la zone si [sized].
  void _commitAdd(
    String page,
    _PendingAdd pending, {
    int? top,
    int? left,
    int height = 1,
    int width = 1,
    bool sized = false,
  }) {
    final editing = widget.editing;
    if (editing == null) return;
    var index = 0;
    final done = editing.apply((t) {
      final chosen = _instrIn(page);
      final at = chosen == null ? screenItems(t, page).length : chosen + 1;
      final lib = pending.library;
      var out = lib == null ? t : addLibraryMacro(t, lib.name, lib.block);
      if (top == null || left == null) {
        index = at;
        return insertScreenItem(out, page, at, pending.text);
      }
      final r = addScreenItemAt(
        out,
        page,
        at,
        pending.text,
        top: top,
        left: left,
        height: height,
        width: width,
        sized: sized,
        macro: pending.macro,
      );
      index = r.index;
      return r.text;
    });
    if (done) {
      setState(() {
        _instr = index;
        _adding = null;
        _tab = _PageTab.screen;
      });
    }
  }

  /// Écrit la zone de saisie tracée sur l'aperçu, et la choisit.
  void _commitZone(
    String page, {
    required int row,
    required int col,
    required int cols,
    required int ligs,
  }) {
    final editing = widget.editing;
    if (editing == null) return;
    var index = 0;
    final done = editing.apply((t) {
      final out = addInputZone(
        t,
        page,
        row: row,
        col: col,
        cols: cols.clamp(1, 41 - col),
        ligs: ligs.clamp(1, 25 - row),
      );
      index = inputZoneCount(out, page) - 1;
      return out;
    });
    if (done) {
      setState(() {
        _adding = null;
        _instr = null;
        _zoneSel = index;
        _tab = _PageTab.input;
      });
    }
  }

  /// Supprime l'instruction ou la zone de saisie choisie de [page] : plus rien
  /// n'est choisi. Retirer la dernière zone retire la saisie de la page, après
  /// confirmation.
  Future<void> _deleteSelected(String page) async {
    final zone = _zoneSel;
    if (zone != null) {
      final text = widget.editing?.text();
      if (text != null && inputZoneCount(text, page) == 1) {
        final rules = _ruleCount(text, page);
        final ok = await confirmDialog(
          context,
          title: 'Retirer la saisie de « $page » ?',
          body:
              'C\'est la dernière zone de saisie : la retirer retire aussi la '
              'saisie de la page, avec ses $rules règle${rules > 1 ? 's' : ''} '
              '(entree et action).',
          action: 'Retirer',
        );
        if (!ok || !mounted) return;
      }
      final done = widget.editing?.apply((t) => removeInputZone(t, page, zone));
      if (done == true) setState(() => _zoneSel = null);
      return;
    }
    final at = _instrIn(page);
    if (at == null) return;
    final done = widget.editing?.apply((t) => removeScreenItem(t, page, at));
    if (done == true) setState(() => _instr = null);
  }

  /// Le nombre de règles de [page].
  int _ruleCount(String text, String page) {
    final saisies = valueAt(text, ['pages', page, 'action', 'saisies']);
    return saisies is List ? saisies.length : 0;
  }

  /// La zone de saisie [zone] de [page] a été glissée.
  void _moveZone(String page, int zone, int dRow, int dCol) {
    widget.editing?.apply(
      (t) => moveInputZone(t, page, dRow, dCol, zone: zone),
    );
  }

  /// La poignée de la zone de saisie [zone] de [page] a été glissée.
  void _resizeZone(String page, int zone, int dLigs, int dCols) {
    widget.editing?.apply(
      (t) => resizeInputZone(t, page, dLigs, dCols, zone: zone),
    );
  }

  /// La poignée de l'élément [item] a été glissée : [dLigs] lignes et [dCols]
  /// colonnes de plus.
  void _resizeItem(String page, int item, int dLigs, int dCols) {
    widget.editing?.apply((t) => resizeScreenItem(t, page, item, dLigs, dCols));
  }

  /// L'élément [item] a été glissé de [dRow] lignes et [dCol] colonnes.
  void _moveItem(
    String page,
    int item,
    int dRow,
    int dCol,
    (int, int)? anchor,
  ) {
    final editing = widget.editing;
    if (editing == null) return;
    var index = item;
    final done = editing.apply((t) {
      final r = shiftScreenItem(t, page, item, dRow, dCol, fallback: anchor);
      index = r.index;
      return r.text;
    });
    if (done) setState(() => _instr = index);
  }

  /// Un élément de l'écran a été touché sur l'aperçu : on l'ouvre dans l'onglet
  /// Écran.
  void _pickFromPreview(int item) {
    if (isZoneItem(item)) {
      // Une zone de saisie : on ouvre l'onglet Saisie.
      setState(() {
        _tab = _PageTab.input;
        _instr = null;
        _zoneSel = zoneIndex(item);
      });
      return;
    }
    setState(() {
      _tab = _PageTab.screen;
      _zoneSel = null;
      _instr = item;
    });
  }

  /// L'instruction choisie, si elle existe encore dans la page [name].
  int? _instrIn(String name) {
    final at = _instr;
    final text = widget.editing?.text();
    final count = text == null ? 0 : screenItems(text, name).length;
    return at != null && at < count ? at : null;
  }

  void _selectInstruction(int i) {
    if (i != _instr) {
      setState(() {
        _instr = i;
        _zoneSel = null;
      });
    }
  }

  Widget _testPanel(String page) {
    final text = widget.editing?.text();
    final names = text == null
        ? (here: const <String>[], elsewhere: const <String>[])
        : variablesFor(text, page);
    return SizedBox(
      width: 280,
      child: TestDataPanel(
        here: names.here,
        elsewhere: names.elsewhere,
        values: _testVars,
        onChanged: (name, value) => setState(() {
          if (value == null) {
            _testVars.remove(name);
          } else {
            _testVars[name] = value;
          }
        }),
      ),
    );
  }

  Widget _pageBar(String name) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 12, 0),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (_tab == _PageTab.screen && _instrIn(name) != null)
                  SegmentedButton<_Scope>(
                    key: const Key('preview-scope'),
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                    ),
                    segments: [
                      const ButtonSegment(
                        value: _Scope.page,
                        label: Text('Page'),
                      ),
                      ButtonSegment(
                        value: _Scope.upTo,
                        label: Text('Jusqu\'à ${_instr! + 1}'),
                      ),
                      ButtonSegment(
                        value: _Scope.only,
                        label: Text('${_instr! + 1} seule'),
                      ),
                    ],
                    selected: {_scope},
                    onSelectionChanged: (v) =>
                        setState(() => _scope = v.single),
                  ),
              ],
            ),
          ),
          IconButton(
            key: const Key('add-instruction'),
            tooltip: _adding != null
                ? 'Annuler l\'ajout'
                : 'Ajouter une instruction : on la choisit, puis on désigne '
                      'sa place sur l\'écran',
            isSelected: _adding != null,
            icon: const Icon(Icons.add_box_outlined),
            selectedIcon: const Icon(Icons.add_box),
            onPressed: widget.editing == null
                ? null
                : (_adding != null
                      ? () => setState(() => _adding = null)
                      : () => _addInstruction(name)),
          ),
          IconButton(
            key: const Key('delete-instruction'),
            tooltip:
                'Supprimer l\'instruction ou la zone de saisie choisie (Suppr '
                'sur l\'écran)',
            icon: const Icon(Icons.delete_outline),
            onPressed:
                widget.editing != null &&
                    ((_tab == _PageTab.screen && _instrIn(name) != null) ||
                        _zoneSel != null)
                ? () => _deleteSelected(name)
                : null,
          ),
          IconButton(
            key: const Key('add-zone'),
            tooltip: _adding?.zone ?? false
                ? 'Annuler l\'ajout'
                : 'Ajouter une zone de saisie : on la trace sur l\'écran',
            isSelected: _adding?.zone ?? false,
            icon: const Icon(Icons.input),
            selectedIcon: const Icon(Icons.input, fill: 1),
            onPressed: widget.editing == null
                ? null
                : ((_adding?.zone ?? false)
                      ? () => setState(() => _adding = null)
                      : () =>
                            setState(() => _adding = const _PendingAdd.zone())),
          ),
          IconButton(
            key: const Key('test-data-toggle'),
            tooltip: 'Données de test (variables)',
            isSelected: _dataOpen,
            icon: const Icon(Icons.tune),
            selectedIcon: const Icon(Icons.tune, fill: 1),
            onPressed: () => setState(() => _dataOpen = !_dataOpen),
          ),
          IconButton(
            key: const Key('preview-colors'),
            tooltip: _previewColor
                ? 'Couleur (passer en niveaux de gris)'
                : 'Niveaux de gris (passer en couleur)',
            isSelected: _previewColor,
            icon: const Icon(Icons.palette_outlined),
            selectedIcon: const Icon(Icons.palette),
            onPressed: () => setState(() => _previewColor = !_previewColor),
          ),
        ],
      ),
    );
  }

  Widget _toolbar(List<String> deadEnds, List<String> unreachable) {
    final graph = widget.graph;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '${graph.nodes.length} page${graph.nodes.length > 1 ? 's' : ''}, '
            '${graph.edges.length} transition${graph.edges.length > 1 ? 's' : ''}',
            key: const Key('summary'),
          ),
          if (deadEnds.isNotEmpty)
            FilterChip(
              key: const Key('dead-ends'),
              avatar: const Icon(Icons.block, size: 16),
              label: Text('Impasses (${deadEnds.length})'),
              selected: _markedBy == 'dead',
              onSelected: (_) => _mark('dead', deadEnds),
            ),
          if (unreachable.isNotEmpty)
            FilterChip(
              key: const Key('unreachable'),
              avatar: const Icon(Icons.link_off, size: 16),
              label: Text('Inaccessibles (${unreachable.length})'),
              selected: _markedBy == 'unreachable',
              onSelected: (_) => _mark('unreachable', unreachable),
            ),
          FilterChip(
            key: const Key('hide-back'),
            label: const Text('Masquer les retours'),
            selected: _hideBack,
            onSelected: (v) => setState(() => _hideBack = v),
          ),
          SizedBox(
            width: 170,
            height: 36,
            child: TextField(
              key: const Key('search'),
              controller: _search,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                hintText: 'Chercher une page',
                prefixIcon: Icon(Icons.search, size: 18),
                isDense: true,
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: _find,
            ),
          ),
          if (widget.editing != null)
            IconButton(
              key: const Key('add-page'),
              tooltip: 'Nouvelle page',
              icon: const Icon(Icons.add_box_outlined),
              onPressed: _addPage,
            ),
          IconButton(
            key: const Key('zoom-out'),
            tooltip: 'Dézoomer',
            icon: const Icon(Icons.zoom_out),
            onPressed: () => _zoomBy(1 / 1.25),
          ),
          IconButton(
            key: const Key('zoom-in'),
            tooltip: 'Zoomer',
            icon: const Icon(Icons.zoom_in),
            onPressed: () => _zoomBy(1.25),
          ),
          IconButton(
            key: const Key('zoom-selection'),
            tooltip: 'Zoomer sur la page sélectionnée',
            icon: const Icon(Icons.center_focus_strong_outlined),
            onPressed: _selected == null ? null : _zoomToSelection,
          ),
          IconButton(
            key: const Key('fit-all'),
            tooltip: 'Tout voir',
            icon: const Icon(Icons.fit_screen),
            onPressed: _fit,
          ),
        ],
      ),
    );
  }

  Widget _globals() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: Wrap(
        spacing: 6,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            'Depuis toute page :',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          for (final g in widget.graph.globals)
            ActionChip(
              visualDensity: VisualDensity.compact,
              avatar: Icon(switch (g.kind) {
                GlobalKind.shortcut => Icons.keyboard,
                GlobalKind.guide => Icons.help_outline,
                GlobalKind.passwordChange => Icons.password,
              }, size: 14),
              label: Text('${g.label} → ${g.to}'),
              onPressed: () => _select(g.to, center: true),
            ),
        ],
      ),
    );
  }

  Widget _canvas(Set<String> matches) {
    final graph = widget.graph;
    final layout = widget.layout;
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _select(null),
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _EdgesPainter(
                graph: graph,
                layout: layout,
                selected: _selected,
                hideBack: _hideBack,
                scheme: scheme,
              ),
            ),
          ),
          for (final node in graph.nodes.values)
            Positioned.fromRect(
              rect: layout.rects[node.name]!,
              child: _NodeBox(
                node: node,
                selected: node.name == _selected,
                marked: _marked.contains(node.name),
                matched: matches.contains(node.name),
                dimmed:
                    _selected != null &&
                    node.name != _selected &&
                    !graph.edges.any(
                      (e) =>
                          (e.from == _selected && e.to == node.name) ||
                          (e.to == _selected && e.from == node.name),
                    ),
                onTap: () => _tapNode(node.name),
              ),
            ),
        ],
      ),
    );
  }

  /// Le nombre d'octets envoyés au terminal pour afficher la page [name].
  Widget _byteCount(Service service, String name) {
    final n = pageByteCount(
      service,
      service.pages[name]!,
      variables: _testVars,
      source: AssetsScope.of(context),
    );
    if (n == null) return const SizedBox.shrink();
    final digits = '$n';
    final grouped = digits.replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+$)'),
      (_) => '\u202f',
    );
    return Tooltip(
      message:
          'Octets envoyés au terminal pour afficher la page (écran et zone de '
          'saisie)',
      child: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Text(
          '$grouped octets',
          key: const Key('page-bytes'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    );
  }

  Widget _details(String name, {bool pageMode = false}) {
    final graph = widget.graph;
    final node = graph.nodes[name]!;
    final out = graph.outgoing(name).toList();
    final inn = graph.incoming(name).where((e) => !e.isLoop).toList();
    final theme = Theme.of(context);
    final editing = widget.editing;
    // En mode page, le rendu est déjà en haut : pas d'onglet « Rendu ».
    final tab = editing == null || (pageMode && _tab == _PageTab.preview)
        ? _PageTab.overview
        : _tab;
    final fixed = pageMode ? (_detailsHeight ?? 300) : _detailsHeight;
    return Material(
      key: _detailsKey,
      color: theme.colorScheme.surfaceContainer,
      child: ConstrainedBox(
        constraints: fixed != null
            ? BoxConstraints.tightFor(height: fixed)
            : BoxConstraints(
                maxHeight: editing == null
                    ? 190
                    : (tab == _PageTab.overview
                          ? 250
                          : (tab == _PageTab.preview ? 380 : 300)),
              ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: Column(
            key: const Key('details'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  spacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(name, style: theme.textTheme.titleMedium),
                    ),
                    if (pageMode && widget.service?.pages[name] != null)
                      _byteCount(widget.service!, name),
                    if (widget.onGoToPage != null)
                      TextButton.icon(
                        onPressed: () => widget.onGoToPage!(
                          name,
                          section: switch (_tab) {
                            _PageTab.overview => null,
                            _PageTab.rules => 'action',
                            _PageTab.input => 'entree',
                            _PageTab.access => 'acces',
                            _PageTab.screen => 'ecran',
                            _PageTab.preview => 'ecran',
                          },
                        ),
                        icon: const Icon(Icons.code, size: 18),
                        label: const Text('Aller au texte'),
                      ),
                    if (!pageMode && widget.service != null)
                      TextButton.icon(
                        key: const Key('open-page'),
                        onPressed: () => _openPage(name),
                        icon: const Icon(Icons.open_in_full, size: 18),
                        label: const Text('Ouvrir la page'),
                      ),
                    if (widget.editing != null) ...[
                      IconButton(
                        key: const Key('rename-page'),
                        tooltip: 'Renommer la page',
                        icon: const Icon(Icons.drive_file_rename_outline),
                        onPressed: () => _renamePage(name),
                      ),
                      IconButton(
                        key: const Key('delete-page'),
                        tooltip: 'Supprimer la page',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _removePage(name),
                      ),
                    ],
                  ],
                ),
              ),
              Wrap(
                spacing: 6,
                children: [
                  if (node.isStart) const Chip(label: Text('page de départ')),
                  if (node.requiresLogin)
                    Chip(
                      label: Text(
                        node.implicitLogin
                            ? 'réservée aux connectés (programme)'
                            : 'réservée aux connectés',
                      ),
                    ),
                  if (node.isProgram)
                    Chip(label: Text('programme ${node.program}')),
                  if (!node.hasInput && !node.isProgram)
                    const Chip(label: Text('impasse : aucune saisie')),
                  if (node.isProgram &&
                      out.every((e) => e.kind != EdgeKind.exec))
                    const Chip(label: Text('la voie se ferme à la fin')),
                  if (node.unreachable) const Chip(label: Text('inaccessible')),
                ],
              ),
              if (editing != null) ...[
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SegmentedButton<_PageTab>(
                    key: const Key('page-tabs'),
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                    ),
                    segments: [
                      const ButtonSegment(
                        value: _PageTab.overview,
                        label: Text('Résumé'),
                      ),
                      const ButtonSegment(
                        value: _PageTab.rules,
                        label: Text('Règles'),
                      ),
                      const ButtonSegment(
                        value: _PageTab.input,
                        label: Text('Saisie'),
                      ),
                      const ButtonSegment(
                        value: _PageTab.access,
                        label: Text('Accès'),
                      ),
                      const ButtonSegment(
                        value: _PageTab.screen,
                        label: Text('Écran'),
                      ),
                      if (!pageMode)
                        ButtonSegment(
                          value: _PageTab.preview,
                          label: Text('Rendu'),
                        ),
                    ],
                    selected: {tab},
                    onSelectionChanged: (v) => setState(() {
                      _tab = v.single;
                      if (_tab != _PageTab.screen) _adding = null;
                      if (_tab != _PageTab.input) _zoneSel = null;
                    }),
                  ),
                ),
              ],
              const SizedBox(height: 6),
              if (editing != null && tab == _PageTab.rules)
                RulesForm(
                  page: name,
                  text: editing.text(),
                  pages: graph.nodes.keys.toList(),
                  apply: editing.apply,
                  onRemove: (i, to) => _removeRuleAt(name, i, to),
                  onAdd: node.isProgram ? null : () => _addRule(name),
                  onGoToPage: widget.onGoToPage,
                )
              else if (editing != null && tab == _PageTab.input)
                InputForm(
                  page: name,
                  text: editing.text(),
                  apply: editing.apply,
                  onGoToPage: widget.onGoToPage,
                  selectedZone: _zoneSel,
                  onSelectZone: (i) => setState(() {
                    _zoneSel = i;
                    _instr = null;
                  }),
                  onAddZone: () =>
                      setState(() => _adding = const _PendingAdd.zone()),
                  onDeleteZone: (i) {
                    _zoneSel = i;
                    _deleteSelected(name);
                  },
                )
              else if (editing != null && tab == _PageTab.screen)
                ScreenForm(
                  page: name,
                  text: editing.text(),
                  apply: editing.apply,
                  onGoToPage: widget.onGoToPage,
                  selected: pageMode ? _instr : null,
                  onSelect: pageMode ? _selectInstruction : null,
                  macros: widget.service?.macros ?? const {},
                  library: _library,
                )
              else if (tab == _PageTab.preview && widget.service != null)
                PagePreview(
                  service: widget.service!,
                  page: name,
                  color: _previewColor,
                  onColorChanged: (v) => setState(() => _previewColor = v),
                  variables: _testVars,
                )
              else if (editing != null && tab == _PageTab.access)
                AccessForm(
                  page: name,
                  text: editing.text(),
                  pages: graph.nodes.keys.toList(),
                  apply: editing.apply,
                )
              else ...[
                if (out.isEmpty)
                  const Text('Aucune transition sortante.')
                else
                  for (final e in out)
                    _edgeRow(
                      e.isLoop ? '↻ reste sur la page' : '→ ${e.to}',
                      e,
                      e.isLoop ? null : e.to,
                    ),
                if (inn.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text('Depuis :', style: theme.textTheme.labelMedium),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final from in {for (final e in inn) e.from})
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(from),
                          onPressed: () => _select(from, center: true),
                        ),
                    ],
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _edgeRow(String target, GraphEdge e, String? goTo) {
    final what = e.labels.join(', ');
    return InkWell(
      onTap: goTo == null ? null : () => _select(goTo, center: true),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Text(
          '$target   $what${e.conditional ? '  (sous condition)' : ''}',
        ),
      ),
    );
  }
}

class _NodeBox extends StatelessWidget {
  const _NodeBox({
    required this.node,
    required this.selected,
    required this.marked,
    required this.matched,
    required this.dimmed,
    required this.onTap,
  });

  final GraphNode node;
  final bool selected;
  final bool marked;
  final bool matched;
  final bool dimmed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fill = node.isStart
        ? scheme.primaryContainer
        : node.isProgram
        ? scheme.tertiaryContainer
        : scheme.surfaceContainerHighest;
    final border = selected
        ? scheme.primary
        : marked
        ? scheme.error
        : matched
        ? scheme.tertiary
        : node.unreachable
        ? scheme.error.withValues(alpha: 0.6)
        : scheme.outline;
    return Opacity(
      opacity: dimmed ? 0.35 : 1,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          key: Key('node-${node.name}'),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: border,
              width: selected || marked || matched ? 3 : 1.2,
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  node.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: node.isStart ? FontWeight.bold : null,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              if (node.isStart) _badge(Icons.play_arrow, 'départ'),
              if (node.requiresLogin && !node.implicitLogin)
                _badge(Icons.lock_outline, 'réservée aux connectés'),
              if (node.isProgram) _badge(Icons.terminal, 'programme'),
              if (!node.hasInput && !node.isProgram)
                _badge(Icons.block, 'impasse'),
              if (node.unreachable) _badge(Icons.link_off, 'inaccessible'),
            ],
          ),
        ),
      ),
    );
  }

  Widget _badge(IconData icon, String tip) => Padding(
    padding: const EdgeInsets.only(left: 3),
    child: Tooltip(message: tip, child: Icon(icon, size: 15)),
  );
}

class _EdgesPainter extends CustomPainter {
  _EdgesPainter({
    required this.graph,
    required this.layout,
    required this.selected,
    required this.hideBack,
    required this.scheme,
  });

  final ServiceGraph graph;
  final GraphLayout layout;
  final String? selected;
  final bool hideBack;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final labels = <(Offset, String, Color)>[];
    // Les arêtes de la sélection en dernier : elles passent par-dessus.
    final ordered = [
      ...graph.edges.where((e) => !_active(e)),
      ...graph.edges.where(_active),
    ];
    for (final e in ordered) {
      if (e.isLoop) continue;
      final from = layout.rects[e.from];
      final to = layout.rects[e.to];
      if (from == null || to == null) continue;
      final back = layout.isBack(e);
      if (back && hideBack && !_active(e)) continue;
      final active = _active(e);
      final dim = selected != null && !active;
      final color = active
          ? scheme.primary
          : scheme.outline.withValues(alpha: dim ? 0.12 : (back ? 0.35 : 0.6));
      final paint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = active ? 2.4 : 1.2;

      final Offset p0, p1, c0, c1;
      if (back) {
        final lift =
            50.0 + 9 * (layout.layers[e.from]! - layout.layers[e.to]!).abs();
        p0 = from.topCenter;
        p1 = to.topCenter;
        c0 = p0 + Offset(0, -lift);
        c1 = p1 + Offset(0, -lift);
      } else {
        p0 = from.centerRight;
        p1 = to.centerLeft;
        final dx = max(40.0, (p1.dx - p0.dx) / 2);
        c0 = p0 + Offset(dx, 0);
        c1 = p1 - Offset(dx, 0);
      }
      final path = Path()
        ..moveTo(p0.dx, p0.dy)
        ..cubicTo(c0.dx, c0.dy, c1.dx, c1.dy, p1.dx, p1.dy);
      if (e.conditional || e.kind != EdgeKind.rule) {
        _dashed(canvas, path, paint);
      } else {
        canvas.drawPath(path, paint);
      }
      _arrow(canvas, p1, c1, color, active ? 9 : 6);
      if (active) {
        final mid = _cubic(p0, c0, c1, p1, 0.5);
        labels.add((mid, _short(e.labels.join(', ')), color));
      }
    }
    for (final (at, text, color) in labels) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(fontSize: 11, color: scheme.onSurface),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final box = Rect.fromCenter(
        center: at,
        width: tp.width + 8,
        height: tp.height + 4,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, const Radius.circular(4)),
        Paint()..color = scheme.surface,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, const Radius.circular(4)),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke,
      );
      tp.paint(canvas, box.topLeft + const Offset(4, 2));
      tp.dispose();
    }
  }

  bool _active(GraphEdge e) =>
      selected != null && (e.from == selected || e.to == selected);

  String _short(String s) => s.length > 34 ? '${s.substring(0, 33)}…' : s;

  Offset _cubic(Offset a, Offset b, Offset c, Offset d, double t) {
    final u = 1 - t;
    return a * (u * u * u) +
        b * (3 * u * u * t) +
        c * (3 * u * t * t) +
        d * (t * t * t);
  }

  void _arrow(
    Canvas canvas,
    Offset tip,
    Offset from,
    Color color,
    double size,
  ) {
    final d = tip - from;
    if (d.distance == 0) return;
    final u = d / d.distance;
    final n = Offset(-u.dy, u.dx);
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(
        (tip - u * size + n * size / 2).dx,
        (tip - u * size + n * size / 2).dy,
      )
      ..lineTo(
        (tip - u * size - n * size / 2).dx,
        (tip - u * size - n * size / 2).dy,
      )
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  void _dashed(Canvas canvas, Path path, Paint paint) {
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 12) {
        canvas.drawPath(
          metric.extractPath(d, min(d + 7, metric.length)),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_EdgesPainter old) =>
      old.graph != graph ||
      old.layout != layout ||
      old.selected != selected ||
      old.hideBack != hideBack ||
      old.scheme != scheme;
}

/// Une instruction à ajouter, en attente de sa place sur l'aperçu.
class _PendingAdd {
  const _PendingAdd({
    required this.text,
    required this.label,
    required this.sized,
    this.macro,
    this.library,
  }) : zone = false;

  /// Une zone de saisie à tracer (et non une instruction de l'écran).
  const _PendingAdd.zone()
    : text = '',
      label = 'zone de saisie',
      sized = true,
      macro = null,
      library = null,
      zone = true;

  /// Vrai pour une zone de saisie.
  final bool zone;

  /// L'instruction écrite (avec ses valeurs par défaut).
  final String text;

  /// Son nom, pour le dire à l'utilisateur.
  final String label;

  /// Elle a une taille qu'on peut désigner en glissant.
  final bool sized;
  final MacroDefinition? macro;

  /// Le modèle de la bibliothèque à copier dans le service avec l'appel.
  final LibraryMinget? library;
}
