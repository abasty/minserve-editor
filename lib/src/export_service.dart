import 'dart:convert';
import 'dart:typed_data';

import 'package:minserve_core/minserve_core.dart';

import 'assets.dart';
import 'diagnostics.dart';

/// Un service qu'on ne peut pas exporter, avec toutes les raisons.
class ExportException implements Exception {
  const ExportException(this.problems);

  final List<String> problems;

  @override
  String toString() => problems.join('\n');
}

/// Un nom de service proposé d'après le nom du fichier : `mon-service.yaml`
/// donne `mon-service`, `Mon Service.yaml` donne `mon-service`. Vide si rien
/// d'utilisable n'en sort.
String suggestServiceName(String fileName) {
  var base = fileName;
  final dot = base.lastIndexOf('.');
  if (dot > 0) base = base.substring(0, dot);
  base = base
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9_-]+'), '-')
      .replaceAll(RegExp(r'^[-_]+|-+$'), '');
  if (base.length > 32) base = base.substring(0, 32);
  return serviceNamePattern.hasMatch(base) ? base : '';
}

/// Ce qui empêche d'exporter le service [text] avec les assets [assets] (`null` :
/// on n'en a pas), ou une liste vide. L'éditeur ne gère que le YAML et les
/// assets : une page `exec` qui veut un programme du service (`programs/`,
/// `games/`) ne peut pas être empaquetée ici — c'est le travail de `minpack`
/// sur un dossier.
List<String> exportProblems(String text, AssetSource? assets) {
  final d = diagnose(text);
  final service = d.service;
  if (service == null) {
    return [
      'le service est invalide : ${d.message}'
          '${d.line == null ? '' : ' (ligne ${d.line})'}',
    ];
  }
  final problems = <String>[];
  for (final page in service.pages.values) {
    final spec = page.exec;
    if (spec == null) continue;
    if (!systemPrograms.contains(spec.prog) || spec.dir != null) {
      problems.add(
        'page ${page.name} : le programme "${spec.prog}"'
        '${spec.dir == null ? '' : ' (dossier "${spec.dir}")'} serait à mettre '
        'dans programs/ ou games/ : l\'éditeur ne les empaquette pas '
        '(utiliser minpack sur le dossier du service)',
      );
    }
  }
  final refs = service.assetReferences;
  if (refs.isNotEmpty && assets == null) {
    problems.add(
      'le service affiche ${service.assetPaths.length} fichier(s) d\'assets, '
      'mais l\'éditeur n\'a pas leur dossier (ouvrir le service depuis son '
      'dossier)',
    );
  } else if (assets != null) {
    final have = assets.list().toSet();
    for (final ref in refs) {
      var path = ref.path;
      while (path.startsWith('./')) {
        path = path.substring(2);
      }
      if (!have.contains(path)) {
        problems.add('${ref.where} : fichier introuvable : assets/$path');
      }
    }
  }
  return problems.toSet().toList();
}

/// Les fichiers de `assets/` que [service] affiche (sans `./`, sans doublon).
List<String> _usedAssets(Service service) => {
  for (final path in service.assetPaths)
    path.startsWith('./') ? path.substring(2) : path,
}.toList();

/// L'archive `.tgz` du service [text] : le même format que `minpack pack`, avec
/// seulement les fichiers de `assets/` que le service affiche. Lance
/// [ExportException] si le service n'est pas exportable (voir [exportProblems])
/// ou si [name] ou [version] ne conviennent pas.
Uint8List exportService({
  required String text,
  required AssetSource? assets,
  required String name,
  required String version,
  String? description,
}) {
  final problems = exportProblems(text, assets);
  if (problems.isNotEmpty) throw ExportException(problems);
  final files = <String, Uint8List>{};
  try {
    if (assets != null) {
      for (final path in _usedAssets(diagnose(text).service!)) {
        files['assets/$path'] = assets.read(path);
      }
    }
    final built = buildServiceArchive(
      name: name,
      version: version,
      description: description == null || description.trim().isEmpty
          ? null
          : description.trim(),
      service: Uint8List.fromList(utf8.encode(text)),
      files: files,
    );
    return built.bytes;
  } on AssetException catch (e) {
    throw ExportException([e.message]);
  } on ManifestException catch (e) {
    throw ExportException([e.message]);
  } on ArchiveException catch (e) {
    throw ExportException([e.message]);
  }
}
