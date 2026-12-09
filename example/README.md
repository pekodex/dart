# Pekodex Dart Examples

Run the standalone offline example from the package root:

```bash
dart run example/pekodex_example.dart
```

## Loading a Manifest from Disk

```dart
import 'package:pekodex/pekodex.dart';

Future<void> main() async {
  final manifest = PekodexManifestLoader.loadFile(
    'sources/mangaball.json',
    presetsDirectory: 'presets',
  );
  final source = PekodexSource(
    manifest: manifest,
    defaultLanguage: 'pt-BR',
  );

  try {
    final popular = await source.popular(page: 1);
    for (final manga in popular.items) {
      print('${manga.title} (${manga.url})');
    }
  } finally {
    source.close();
  }
}
```
