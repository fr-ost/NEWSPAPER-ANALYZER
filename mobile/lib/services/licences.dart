import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Adds what Flutter's own list leaves out: the fonts, and Android's
/// libraries, which Gradle brings. An app bundle names those in its
/// dependencies.pb, and the .pom of each one its licence.
void addLicences() => LicenseRegistry.addLicense(() async* {
  const files = {
    'OFL-AnekBangla': ['Anek Bangla'],
    'OFL-NotoSerifBengali': ['Noto Serif Bengali'],
    'Apache-2.0': ['AndroidX', 'Gson', 'Guava', 'Kotlin', 'kotlinx.coroutines', 'Material Icons', 'ReLinker'],
    'BSD-ProtocolBuffers': ['Protocol Buffers'],
    'GPL-2.0-Classpath': ['desugar_jdk_libs'],
  };
  for (final MapEntry(key: file, value: names) in files.entries) {
    yield LicenseEntryWithLineBreaks(names, await rootBundle.loadString('assets/licenses/$file.txt'));
  }
});
