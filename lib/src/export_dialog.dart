import 'package:flutter/material.dart';
import 'package:minserve_core/minserve_core.dart';

/// Ce que la personne a demandé pour l'archive : le nom, la version et la
/// description du manifeste.
class ExportInfo {
  const ExportInfo(this.name, this.version, this.description);

  final String name;
  final String version;
  final String? description;
}

/// La boîte « Exporter le service » : nom, version et description de l'archive.
class ExportDialog extends StatefulWidget {
  const ExportDialog({super.key, required this.name});

  /// Le nom proposé (vide si rien d'utilisable n'est connu).
  final String name;

  @override
  State<ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<ExportDialog> {
  late final _name = TextEditingController(text: widget.name);
  final _version = TextEditingController(text: '1');
  final _description = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _version.dispose();
    _description.dispose();
    super.dispose();
  }

  String? get _nameError => serviceNamePattern.hasMatch(_name.text)
      ? null
      : '1 à 32 caractères : minuscules, chiffres, - et _';

  String? get _versionError =>
      ServiceManifest.checkVersion(_version.text) == null
      ? null
      : '1 à 32 caractères : lettres, chiffres, . - _ + ~';

  void _ok() {
    if (_nameError != null || _versionError != null) return;
    final description = _description.text.trim();
    Navigator.pop(
      context,
      ExportInfo(
        _name.text,
        _version.text,
        description.isEmpty ? null : description,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Exporter le service en .tgz'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('export-name'),
              controller: _name,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Nom du service',
                errorText: _nameError,
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _ok(),
            ),
            TextField(
              key: const Key('export-version'),
              controller: _version,
              decoration: InputDecoration(
                labelText: 'Version',
                errorText: _versionError,
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _ok(),
            ),
            TextField(
              key: const Key('export-description'),
              controller: _description,
              decoration: const InputDecoration(
                labelText: 'Description (facultative)',
              ),
              onSubmitted: (_) => _ok(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          key: const Key('export-ok'),
          onPressed: _nameError == null && _versionError == null ? _ok : null,
          child: const Text('Exporter'),
        ),
      ],
    );
  }
}
