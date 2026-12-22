/// The privacy policy and the contact page, kept in the app word for word as
/// they are published.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../services/outside.dart';
import '../theme.dart';
import 'choice.dart';
import 'link_line.dart';
import 'loaded.dart';
import 'paper.dart';

/// Some words of a text, perhaps strong or a link.
typedef LegalSpan = ({String words, bool strong, Uri? link});

/// `h1`, `h2`, `p`, or `li` for an entry of a list.
typedef LegalBlock = ({String kind, List<LegalSpan> spans});

/// One text in both languages, from assets/legal.json.
class LegalText {
  const LegalText._({required this.bengali, required this.english, required this.version, required this.date});

  final List<LegalBlock> bengali;
  final List<LegalBlock> english;

  /// Of the privacy policy: "1.0", and since when.
  final String version;
  final DateTime? date;

  /// The texts by their names, once they have been read.
  static Map<String, LegalText> _all = const {};

  static LegalText? ready(String name) => _all[name];

  static Future<LegalText?> read(String name) async {
    if (_all.isEmpty) {
      final texts = jsonDecode(await rootBundle.loadString('assets/legal.json', cache: false)) as Map<String, Object?>;
      _all = texts.map((name, text) => MapEntry(name, _text(text! as Map<String, Object?>)));
    }
    return _all[name];
  }

  static LegalText _text(Map<String, Object?> j) => LegalText._(bengali: _blocks(j['bn']), english: _blocks(j['en']), version: j['version'] as String? ?? '', date: parseDay(j['date']));

  static List<LegalBlock> _blocks(Object? list) => [
    for (final block in (list! as List).cast<Map<String, Object?>>())
      (
        kind: block['t']! as String,
        spans: [
          for (final span in (block['s']! as List).cast<Map<String, Object?>>())
            (words: span['x']! as String, strong: span['b'] == true, link: span['u'] == null ? null : Uri.parse(span['u']! as String)),
        ],
      ),
  ];
}

/// The page of the text [name], with the two languages in its bar.
class LegalPage extends StatefulWidget {
  const LegalPage(this.name, {super.key});

  /// `privacy` or `contact`.
  final String name;

  @override
  State<LegalPage> createState() => _LegalPageState();
}

class _LegalPageState extends State<LegalPage> with RestorationMixin {
  final _english = RestorableBool(false);

  @override
  String get restorationId => 'legal';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) => registerForRestoration(_english, 'english');

  @override
  void dispose() {
    _english.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final english = _english.value;
    return Scaffold(
      appBar: TopBar(
        middle: ChoiceRow(options: const [(false, S.legalBengali), (true, S.legalEnglish)], selected: english, onSelect: (v) => setState(() => _english.value = v)),
      ),
      body: Loaded<LegalText>(
        peek: (_) => LegalText.ready(widget.name),
        load: (_, _) => LegalText.read(widget.name),
        version: Loaded.once,
        missing: (_) => S.errPart,
        frame: (_, body) => body,
        builder: (context, text) {
          final blocks = english ? text.english : text.bengali;
          final day = text.date;
          final version = day == null
              ? ''
              : english
              ? S.legalVersionEnglish(text.version, '${day.day} ${const DefaultMaterialLocalizations().formatMonthYear(day)}')
              : S.legalVersion(text.version, day);
          final list = ListView.builder(
            // Another one for each language, so that it begins at its top.
            key: ValueKey(english),
            restorationId: english ? 'english' : 'bengali',
            padding: EdgeInsets.only(bottom: pageEnd(context)),
            itemCount: blocks.length,
            itemBuilder: (_, i) => _Block(blocks[i], after: i == 0 ? '' : blocks[i - 1].kind, before: i + 1 == blocks.length ? '' : blocks[i + 1].kind, version: version),
          );
          // TalkBack changes its voice too.
          return english ? Semantics(container: true, localeForSubtree: const Locale('en'), child: list) : list;
        },
      ),
    );
  }
}

class _Block extends StatelessWidget {
  const _Block(this.block, {required this.after, required this.before, required this.version});

  final LegalBlock block;

  /// The kinds of its neighbours.
  final String after;
  final String before;

  /// Stands under the title.
  final String version;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget words(TextStyle style, {bool pressed = false}) => _Words(block.spans, style: style, pressed: pressed);
    switch (block.kind) {
      case 'h1':
        return Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(header: true, child: words(Type.title)),
              if (version.isNotEmpty) Text(version, style: Type.meta.copyWith(color: p.ink3)),
            ],
          ),
        );
      case 'h2':
        return Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 24, gutter, 6),
          child: Semantics(header: true, child: words(Type.headline)),
        );
      case 'li':
        final links = [for (final s in block.spans) ?s.link];
        final ruled = before == 'li' || before == 'p';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Its one link can be pressed on the whole line.
            if (links.length == 1)
              LinkLine(
                links.first,
                child: Padding(padding: const EdgeInsets.symmetric(vertical: 9), child: words(Type.body, pressed: true)),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 9),
                child: words(Type.body),
              ),
            if (ruled)
              Container(
                height: 1,
                margin: const EdgeInsets.symmetric(horizontal: gutter),
                color: p.rule,
              ),
          ],
        );
      default:
        return Padding(padding: EdgeInsets.fromLTRB(gutter, after == 'li' ? 16 : 0, gutter, 12), child: words(Type.body));
    }
  }
}

/// Running text whose links can be pressed, unless the line around it is
/// [pressed] as a whole.
class _Words extends StatefulWidget {
  const _Words(this.spans, {required this.style, required this.pressed});

  final List<LegalSpan> spans;
  final TextStyle style;
  final bool pressed;

  @override
  State<_Words> createState() => _WordsState();
}

class _WordsState extends State<_Words> {
  late final _presses = [
    for (final s in widget.spans)
      if (s.link case final uri? when !widget.pressed) TapGestureRecognizer()..onTap = () => unawaited(openLink(context, uri, ownApp: uri.isScheme('mailto'))) else null,
  ];

  @override
  void dispose() {
    for (final press in _presses) {
      press?.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // Where the phone sets all text in bold, a weight of its own would make a
    // strong word the lightest.
    final strong = MediaQuery.boldTextOf(context) ? null : TextStyle(fontWeight: Type.bodyStrong.fontWeight);
    final link = TextStyle(color: p.green, decoration: widget.pressed ? null : TextDecoration.underline, decorationColor: p.green);
    return Text.rich(
      TextSpan(
        children: [
          for (final (i, s) in widget.spans.indexed)
            TextSpan(
              text: breakable(context, s.words),
              recognizer: _presses[i],
              style: s.link != null
                  ? link
                  : s.strong
                  ? strong
                  : null,
            ),
        ],
      ),
      style: widget.style.copyWith(color: p.ink),
    );
  }
}
