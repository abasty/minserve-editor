import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:minserve_core/minserve_core.dart';
import 'package:minterm_view/minterm_view.dart';

import '../assets.dart';
import '../graph/service_edit.dart' show SizeAxes;
import 'cell_origins.dart';
import 'screen_pick.dart';

/// Ce que le serveur enverrait au terminal pour afficher [page] : l'écran
/// d'initialisation du service, puis la page. Les fichiers `affiche` viennent
/// du dossier assets du service quand on l'a (le bureau) ; ceux qu'on n'a pas pu
/// lire sont listés dans [missing] (avec la raison dans [problems]).
class PagePreviewData {
  PagePreviewData(
    this.minitel,
    this.missing,
    this.error, [
    this.problems = const {},
  ]);

  /// Pourquoi chaque fichier de [missing] n'a pas pu être lu (vide si on n'a
  /// pas de dossier assets).
  final Map<String, String> problems;

  /// Le terminal Minitel, avec la page affichée.
  final TMinitel minitel;

  /// Les fichiers `affiche` que la page demande et que l'éditeur n'a pas.
  final List<String> missing;

  /// Pourquoi la page n'a pas pu être rendue, ou `null`.
  final String? error;
}

/// Le lecteur de fichiers `affiche` d'un aperçu : il lit dans [source] si on en a
/// une ; ce qu'il ne peut pas lire est ajouté à [missing] (avec la raison dans
/// [problems]) et vaut des octets vides, pour que le reste de l'aperçu se fasse.
AssetReader previewAssets(
  AssetSource? source,
  List<String> missing,
  Map<String, String> problems,
) {
  return (String path) {
    if (source != null) {
      try {
        return source.read(path);
      } on AssetException catch (e) {
        problems[path] = e.message;
      }
    }
    if (!missing.contains(path)) missing.add(path);
    return Uint8List(0);
  };
}

/// Le nombre d'octets que le serveur envoie au terminal pour afficher [page] :
/// son écran, la zone de saisie et le curseur (pas l'écran d'initialisation, envoyé
/// une fois à la connexion). `null` si la page ne se rend pas.
int? pageByteCount(
  Service service,
  ServicePage page, {
  Map<String, String> variables = const {},
  DateTime? now,
  AssetSource? source,
}) {
  try {
    return renderPage(
      page,
      assets: previewAssets(source, <String>[], <String, String>{}),
      now: now ?? DateTime.now(),
      variables: variables,
      init: service.initScreen,
    ).bytes.length;
  } on Object {
    return null;
  }
}

/// Rend [page] du [service] dans un nouveau terminal Minitel.
PagePreviewData renderPreview(
  Service service,
  ServicePage page, {
  Map<String, String> variables = const {},
  DateTime? now,
  bool inputZone = true,
  AssetSource? source,
}) {
  final missing = <String>[];
  final problems = <String, String>{};
  final assets = previewAssets(source, missing, problems);

  final minitel = TMinitel();
  String? error;
  try {
    final time = now ?? DateTime.now();
    final init = VideotexWriter();
    renderScreen(
      service.initScreen,
      init,
      assets: assets,
      now: time,
      variables: variables,
      init: service.initScreen,
    );
    minitel.emulate(init.takeBytes());
    if (inputZone) {
      final rendered = renderPage(
        page,
        assets: assets,
        now: time,
        variables: variables,
        init: service.initScreen,
      );
      minitel.emulate(rendered.bytes);
    } else {
      // Un morceau de l'écran : ni zone de saisie ni curseur, rien que les
      // instructions.
      final w = VideotexWriter();
      renderScreen(
        page.screen,
        w,
        assets: assets,
        now: time,
        variables: variables,
        init: service.initScreen,
      );
      minitel.emulate(w.takeBytes());
    }
  } on Object catch (e) {
    error = e is ServiceException ? e.message : '$e';
  }
  return PagePreviewData(minitel, missing, error, problems);
}

/// L'aperçu d'une page : son écran Minitel, tel que le serveur l'afficherait.
class PagePreview extends StatelessWidget {
  const PagePreview({
    super.key,
    required this.service,
    required this.page,
    this.width = 400,
    this.large = false,
    this.color = false,
    this.onColorChanged,
    this.variables = const {},
    this.caption,
    this.notice,
    this.inputZone = true,
    this.onPickItem,
    this.onPickNone,
    this.selectedItem,
    this.itemOffset = 0,
    this.canMove,
    this.onMove,
    this.resizeAxes,
    this.onResize,
    this.adding = false,
    this.addZone = false,
    this.onAdd,
    this.onDelete,
    this.zones = const [],
    this.hint,
  });

  final Service service;
  final String page;
  final double width;

  /// Remplit la place disponible : l'écran en grand, les notes dessous.
  final bool large;

  /// Couleur ou niveaux de gris (par défaut, gris).
  final bool color;
  final ValueChanged<bool>? onColorChanged;

  /// Les valeurs de test des variables `${nom}`.
  final Map<String, String> variables;

  /// Ce qu'on montre, quand ce n'est pas toute la page (« Instruction 3 seule »).
  final String? caption;

  /// Montrer la zone de saisie de la page (faux pour un morceau de l'écran).
  final bool inputZone;

  /// Pourquoi l'aperçu demandé n'a pas pu être fait.
  final String? notice;

  /// Avec [large] : toucher l'écran désigne l'élément de la liste `ecran` qui a
  /// écrit la case touchée, et le survol le colore. `null` : l'écran n'est pas
  /// sensible au pointeur.
  final ValueChanged<int>? onPickItem;

  /// Toucher une case vide, ou le fond autour de l'écran : on ne choisit plus rien.
  final VoidCallback? onPickNone;

  /// L'élément à garder coloré (numéro dans la liste `ecran` de la page).
  final int? selectedItem;

  /// Glisser un élément le déplace, glisser la poignée de l'élément choisi le
  /// redimensionne (voir `ScreenPick`).
  final bool Function(int item)? canMove;
  final void Function(int item, int dRow, int dCol, (int, int)? anchor)? onMove;
  final SizeAxes? Function(int item)? resizeAxes;
  final void Function(int item, int dLigs, int dCols)? onResize;

  /// Désigner une place pour une instruction à ajouter (voir `ScreenPick`).
  final bool adding;
  final bool addZone;
  final void Function(int row1, int col1, int row2, int col2)? onAdd;

  /// Suppr sur l'écran : supprimer l'élément choisi.
  final VoidCallback? onDelete;

  /// Les zones de saisie, désignables sur l'écran (voir `ScreenPick`).
  final List<ScreenZone> zones;

  /// Une phrase sous l'écran (ce que fait le prochain clic).
  final String? hint;

  /// À ajouter aux numéros d'éléments de l'écran montré : quand il ne montre
  /// qu'un morceau de la page, ses éléments sont renumérotés.
  final int itemOffset;

  @override
  Widget build(BuildContext context) {
    final servicePage = service.pages[page];
    if (servicePage == null) return const SizedBox.shrink();
    final source = AssetsScope.of(context);
    final data = renderPreview(
      service,
      servicePage,
      variables: variables,
      inputZone: inputZone,
      source: source,
    );
    final theme = Theme.of(context);
    final palette = color ? MinColors : MinGrey;
    final toggle = onColorChanged == null
        ? const SizedBox.shrink()
        : IconButton(
            key: const Key('preview-colors'),
            tooltip: color
                ? 'Couleur (passer en niveaux de gris)'
                : 'Niveaux de gris (passer en couleur)',
            isSelected: color,
            icon: const Icon(Icons.palette_outlined),
            selectedIcon: const Icon(Icons.palette),
            onPressed: () => onColorChanged!(!color),
          );
    final notes = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (caption != null)
          Text(
            caption!,
            key: const Key('preview-caption'),
            style: theme.textTheme.labelLarge,
          ),
        if (hint != null)
          Text(
            hint!,
            key: const Key('preview-hint'),
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        if (notice != null)
          Text(
            notice!,
            key: const Key('preview-notice'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (data.error != null)
          Text(
            'Page non rendue : ${data.error}',
            key: const Key('preview-error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (data.missing.isNotEmpty)
          Text(
            source == null
                ? 'Fichiers « affiche » non montrés (l\'éditeur n\'a pas les '
                      'fichiers du service) : ${data.missing.join(', ')}.'
                : 'Fichiers « affiche » non montrés (dossier ${source.label}) : '
                      '${[for (final p in data.missing) data.problems[p] ?? p].join(' ; ')}.',
            key: const Key('preview-missing'),
            style: source == null
                ? null
                : TextStyle(color: theme.colorScheme.error),
          ),
        Text(
          'Les données de la page (messages, compteurs…) ne sont pas '
          'chargées. Les variables prennent les valeurs des données de test.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
    if (large) {
      final screen = MinitelView(minitel: data.minitel, colors: palette);
      CellOrigins? origins;
      if (onPickItem != null && data.error == null) {
        try {
          origins = cellOrigins(
            service,
            servicePage,
            variables: variables,
            source: source,
          );
        } on Object {
          origins = null;
        }
      }
      return Column(
        children: [
          Expanded(
            // Toucher le fond autour de l'écran : on ne choisit plus rien.
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: adding ? null : onPickNone,
              child: Container(
                key: const Key('preview-screen'),
                color: Colors.black,
                alignment: Alignment.center,
                child: origins == null
                    ? screen
                    // Un toucher sur l'écran ne remonte pas au fond.
                    : GestureDetector(
                        onTap: () {},
                        child: ScreenPick(
                          origins: origins,
                          selected: selectedItem,
                          itemOffset: itemOffset,
                          onPick: onPickItem,
                          onPickNone: onPickNone,
                          canMove: canMove,
                          onMove: onMove,
                          resizeAxes: resizeAxes,
                          onResize: onResize,
                          adding: adding,
                          addZone: addZone,
                          onAdd: onAdd,
                          onDelete: onDelete,
                          zones: zones,
                          child: screen,
                        ),
                      ),
              ),
            ),
          ),
          Padding(padding: const EdgeInsets.all(8), child: notes),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          key: const Key('preview-screen'),
          width: width,
          color: Colors.black,
          child: MinitelView(minitel: data.minitel, colors: palette),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [toggle, notes],
          ),
        ),
      ],
    );
  }
}
