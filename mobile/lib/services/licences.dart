import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Adds the fonts' licences to those of the packages.
void addLicences() => LicenseRegistry.addLicense(() async* {
  for (final (font, file) in const [('Anek Bangla', 'OFL-AnekBangla'), ('Noto Serif Bengali', 'OFL-NotoSerifBengali')]) {
    yield LicenseEntryWithLineBreaks([font], await rootBundle.loadString('assets/licenses/$file.txt'));
  }
});
