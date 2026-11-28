import 'package:flutter/material.dart';
import 'package:minserve_core/minserve_core.dart';

import '../assets.dart';
import 'asset_view.dart';
import 'graph_dialogs.dart';

/// Où chaque fichier des assets est affiché : pour chaque chemin d'une
/// instruction `affiche` du [service] (macros et `si` développés), les pages qui
/// l'utilisent (`page a`) ou `init` pour l'écran d'initialisation.
Map<String, List<String>> assetUses(Service service) {
  final uses = <String, List<String>>{};
  void add(String where, Iterable<ScreenInstruction> screen) {
    for (final i in flattenScreen(screen)) {
      if (i is ShowFile) {
        final list = uses.putIfAbsent(i.path, () => []);
        if (!list.contains(where)) list.add(where);
      }
    }
  }

  add('init', service.initScreen);
  for (final e in service.pages.entries) {
    add('page ${e.key}', e.value.screen);
  }
  return uses;
}

/// Les assets du service : la liste des fichiers du dossier (avec ceux qu'aucune
/// page n'affiche), les fichiers qui manquent, et à droite l'écran du fichier
/// choisi, les pages qui l'affichent et de quoi le supprimer.
class AssetsPanel extends StatefulWidget {
  const AssetsPanel({
    super.key,
    required this.service,
    this.onOpenPage,
    this.color = false,
    this.onColorChanged,
  });

  /// Le service du texte actuel, pour savoir quelles pages affichent quoi ;
  /// `null` si le texte n'est pas valide.
  final Service? service;

  /// Ouvre une page (en grand) : elle affiche le fichier choisi.
  final void Function(String page)? onOpenPage;
  final bool color;
  final ValueChanged<bool>? onColorChanged;

  @override
  State<AssetsPanel> createState() => _AssetsPanelState();
}

class _AssetsPanelState extends State<AssetsPanel> {
  /// Le fichier choisi : un chemin du dossier, ou un chemin qui manque.
  String? _selected;

  AssetSource? _source;
  int _revision = -1;
  List<String> _files = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final source = AssetsScope.of(context);
    final revision = AssetsScope.revisionOf(context);
    // La liste se relit quand le dossier change ou quand un fichier est ajouté
    // ou supprimé, pas à chaque image.
    if (source != _source || revision != _revision) {
      _source = source;
      _revision = revision;
      _files = source?.list() ?? const [];
    }
  }

  /// Le fichier est-il lisible ? Un fichier caché qu'une page affiche n'est pas
  /// listé, mais il n'est pas pour autant manquant.
  bool _present(AssetSource source, String path) {
    if (_files.contains(path)) return true;
    try {
      source.read(path);
      return true;
    } on AssetException {
      return false;
    }
  }

  void _reload() {
    setState(() => _files = _source?.list() ?? const []);
  }

  void _say(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _delete(String path, List<String> uses) async {
    final source = _source;
    if (source == null) return;
    final ok = await confirmDialog(
      context,
      title: 'Supprimer « $path » ?',
      body: uses.isEmpty
          ? 'Le fichier sera supprimé du dossier assets (${source.label}). '
                'Aucune page ne l\'affiche. Cette action est définitive : '
                '« défaire » ne le rend pas.'
          : 'Le fichier sera supprimé du dossier assets (${source.label}). '
                'Il est affiché par ${uses.join(', ')} : ces pages '
                'n\'afficheront plus rien à sa place. Cette action est '
                'définitive : « défaire » ne le rend pas.',
      action: 'Supprimer',
    );
    if (!ok || !mounted) return;
    try {
      source.delete(path);
    } on AssetException catch (e) {
      _say(e.message);
      return;
    }
    AssetsScope.changedOf(context)?.call();
    setState(() {
      _selected = null;
      _files = source.list();
    });
    _say('« $path » supprimé des assets.');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final source = _source;
    if (source == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Ce service n\'a pas encore de dossier d\'assets : enregistrez-le '
            'd\'abord. Les assets sont les fichiers Videotex que ses pages '
            'affichent (`affiche`).',
            key: Key('assets-unavailable'),
          ),
        ),
      );
    }
    final uses = widget.service == null
        ? <String, List<String>>{}
        : assetUses(widget.service!);
    final missing = [
      for (final p in uses.keys)
        if (!_present(source, p)) p,
    ]..sort();
    final setup = AssetsScope.setupOf(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  source.label,
                  key: const Key('assets-folder-label'),
                  style: theme.textTheme.bodySmall,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                key: const Key('assets-reload'),
                tooltip: 'Relire le dossier',
                icon: const Icon(Icons.refresh, size: 18),
                onPressed: _reload,
              ),
              if (setup != null) ...[
                TextButton(
                  key: const Key('assets-folder'),
                  onPressed: () async {
                    await setup.choose();
                    if (mounted) setState(() => _selected = null);
                  },
                  child: const Text('Dossier…'),
                ),
                if (setup.custom)
                  TextButton(
                    key: const Key('assets-folder-reset'),
                    onPressed: () {
                      setup.reset();
                      setState(() => _selected = null);
                    },
                    child: const Text('Par défaut'),
                  ),
              ],
              if (widget.onColorChanged != null)
                IconButton(
                  key: const Key('assets-colors'),
                  tooltip: widget.color
                      ? 'Couleur (passer en niveaux de gris)'
                      : 'Niveaux de gris (passer en couleur)',
                  isSelected: widget.color,
                  icon: const Icon(Icons.palette_outlined),
                  selectedIcon: const Icon(Icons.palette),
                  onPressed: () => widget.onColorChanged!(!widget.color),
                ),
            ],
          ),
        ),
        Expanded(
          child: Row(
            children: [
              SizedBox(width: 240, child: _list(uses, missing, theme)),
              const VerticalDivider(width: 1),
              Expanded(child: _detail(source, uses, theme)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _title(String text, Key key, ThemeData theme, {Color? color}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
        child: Text(
          text,
          key: key,
          style: theme.textTheme.labelLarge?.copyWith(
            color: color ?? theme.colorScheme.primary,
          ),
        ),
      );

  Widget _list(
    Map<String, List<String>> uses,
    List<String> missing,
    ThemeData theme,
  ) {
    return ListView(
      children: [
        _title(
          'Dans le dossier (${_files.length})',
          const Key('assets-section-files'),
          theme,
        ),
        if (_files.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Text(
              'Aucun fichier. Déposez des fichiers sur la fenêtre pour les '
              'ajouter.',
              key: Key('assets-empty'),
            ),
          ),
        for (final p in _files)
          ListTile(
            key: Key('asset-file-$p'),
            dense: true,
            selected: p == _selected,
            title: Text(p),
            subtitle: Text(
              (uses[p] ?? const []).isEmpty
                  ? 'aucune page ne l\'affiche'
                  : 'affiché par ${uses[p]!.length} '
                        '${uses[p]!.length > 1 ? 'endroits' : 'endroit'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => setState(() => _selected = p),
          ),
        if (missing.isNotEmpty) ...[
          const Divider(),
          _title(
            'Manquants (${missing.length})',
            const Key('assets-section-missing'),
            theme,
            color: theme.colorScheme.error,
          ),
          for (final p in missing)
            ListTile(
              key: Key('asset-missing-$p'),
              dense: true,
              selected: p == _selected,
              title: Text(p),
              subtitle: Text(
                'demandé par ${uses[p]!.join(', ')}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => setState(() => _selected = p),
            ),
        ],
      ],
    );
  }

  Widget _detail(
    AssetSource source,
    Map<String, List<String>> uses,
    ThemeData theme,
  ) {
    final path = _selected;
    if (path == null) {
      return const Center(child: Text('Choisissez un fichier.'));
    }
    final places = uses[path] ?? const <String>[];
    final exists = _present(source, path);
    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: exists
                ? AssetView(
                    fill: true,
                    source: source,
                    path: path,
                    color: widget.color,
                    onColorChanged: (v) => widget.onColorChanged?.call(v),
                  )
                : Text(
                    'Ce fichier est demandé par ${places.join(', ')} mais il '
                    'n\'est pas dans le dossier. Déposez-le sur la fenêtre '
                    '(avec ce nom) pour qu\'il s\'affiche.',
                    key: const Key('asset-missing-note'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
          ),
        ),
        const Divider(height: 1),
        Material(
          color: theme.colorScheme.surfaceContainer,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              key: const Key('asset-details'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(path, style: theme.textTheme.titleMedium),
                    if (exists)
                      TextButton.icon(
                        key: const Key('asset-delete'),
                        onPressed: () => _delete(path, places),
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: const Text('Supprimer'),
                      ),
                  ],
                ),
                Wrap(
                  key: const Key('asset-used-by'),
                  spacing: 6,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('Affiché par :', style: theme.textTheme.labelMedium),
                    if (places.isEmpty)
                      Text('personne', style: theme.textTheme.bodySmall),
                    for (final where in places)
                      ActionChip(
                        key: Key('asset-used-$where'),
                        visualDensity: VisualDensity.compact,
                        label: Text(where),
                        onPressed: switch (where.split(' ')) {
                          ['page', final page] when widget.onOpenPage != null =>
                            () => widget.onOpenPage!(page),
                          _ => null,
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
