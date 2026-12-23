// Bundles the newest editions with the app, so that it has something to read
// on first start, also offline:
//
//   dart run tool/seed.dart ../feed/v1 [how many, 14 by default]
import 'dart:convert';
import 'dart:io';

void main(List<String> args) {
  final feed = Directory(args.isEmpty ? '../feed/v1' : args.first);
  final count = args.length > 1 ? int.parse(args[1]) : 14;
  final index = jsonDecode(File('${feed.path}/index.json').readAsStringSync()) as Map<String, Object?>;
  final entries = (index['editions']! as List).cast<Map<String, Object?>>().take(count).toList();
  final seed = {
    'index': {...index, 'editions': entries},
    // The files' own text: the hash in the list is of these bytes.
    'editions': [for (final e in entries) File('${feed.path}/editions/${e['key']}.json').readAsStringSync()],
  };
  final out = File('assets/seed/editions.json')..parent.createSync(recursive: true);
  out.writeAsStringSync(jsonEncode(seed));
  stdout.writeln('${entries.length} editions, ${entries.last['key']} to ${entries.first['key']}, ${out.lengthSync()} bytes');
}
