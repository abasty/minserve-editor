import 'file_access.dart';
import 'fsa_web.dart';
import 'settings.dart';
import 'web_files.dart';

/// Le navigateur : si on peut y choisir un dossier et y écrire (Chrome, Edge...),
/// le service est ouvert et enregistré en place avec ses assets ; sinon, le
/// fichier se choisit et s'enregistre par téléchargement.
FileAccess platformFileAccess() => directoryPickerSupported
    ? WebFileAccess(pickBrowserDirectory, store: IdbFolderStore())
    : const BrowserFileAccess();

/// Le fichier nommé sur la ligne de commande : jamais dans le navigateur.
Future<OpenedFile?> readStartupFile(List<String> args) async => null;

/// Vrai pour une application de bureau (qui peut refuser de se fermer).
const bool isDesktopApp = false;

/// Pas de réglages gardés dans le navigateur.
SettingsStorage? platformSettingsStorage() => null;
