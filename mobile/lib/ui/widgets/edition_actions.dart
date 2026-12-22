/// What can be done with a whole edition: its PDF, and a line about it for
/// others.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/models.dart';
import '../../data/sync.dart';
import '../../services/outside.dart';
import '../../services/pdf.dart';
import '../../services/share.dart';
import '../theme.dart';
import 'paper.dart';
import 'story.dart';

/// Side by side, or under each other where the text is too large for that.
class EditionActions extends StatefulWidget {
  const EditionActions(this.edition, {super.key});

  final Edition edition;

  @override
  State<EditionActions> createState() => _EditionActionsState();
}

class _EditionActionsState extends State<EditionActions> {
  bool _sharing = false;

  Future<void> _share() async {
    // The phone takes its time: a second tap would open a second list.
    if (_sharing) return;
    _sharing = true;
    try {
      await shareEdition(widget.edition, context.read<Sync>().info);
    } on Exception {
      if (mounted) say(context, S.errShare);
    } finally {
      _sharing = false;
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: gutter - 12),
    child: Wrap(
      children: [
        QuietButton(S.todayPdf, icon: Icons.picture_as_pdf_outlined, onPressed: () => unawaited(showPdf(context, widget.edition))),
        QuietButton(S.btnShare, icon: Icons.share_outlined, onPressed: () => unawaited(_share())),
      ],
    ),
  );
}

/// Makes the PDF of [edition] in a sheet, which then offers what to do with
/// it. The reader may leave the sheet at any time.
Future<void> showPdf(BuildContext context, Edition edition) async {
  final done = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    barrierLabel: S.btnClose,
    builder: (_) => SafeArea(
      child: SingleChildScrollView(padding: const EdgeInsets.only(bottom: 12), child: _PdfSheet(edition)),
    ),
  );
  if (done != null && context.mounted) say(context, done);
}

class _PdfSheet extends StatefulWidget {
  const _PdfSheet(this.edition);

  final Edition edition;

  @override
  State<_PdfSheet> createState() => _PdfSheetState();
}

class _PdfSheetState extends State<_PdfSheet> {
  static const _pdf = PdfService();

  PdfFile? _file;
  bool _failed = false;

  /// What went wrong with the finished file; the sheet stays for another way.
  String _trouble = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_make());
  }

  Future<void> _make() async {
    PdfFile? file;
    try {
      file = await _pdf.make(widget.edition);
    } on Exception {
      // Said below.
    }
    if (!mounted) return;
    setState(() {
      _file = file;
      _failed = file == null;
    });
  }

  /// Does one thing with the file at a time. [step] is false when it couldn't
  /// be done, which [trouble] says.
  Future<void> _do(Future<bool> Function(PdfFile file) step, {required String trouble}) async {
    final file = _file;
    if (file == null || _busy) return;
    _busy = true;
    var done = false;
    try {
      done = await step(file);
    } on Exception {
      // Said by [trouble].
    }
    _busy = false;
    if (mounted) setState(() => _trouble = done ? '' : trouble);
  }

  Future<bool> _save(PdfFile file) async {
    // The sheet has done its work; it may just be going by itself.
    if (await _pdf.save(file) && mounted && (ModalRoute.of(context)?.isCurrent ?? false)) Navigator.pop(context, S.pdfSaved);
    return true;
  }

  static Future<bool> _share(PdfFile file) async {
    await shareFile(file.path, type: 'application/pdf');
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final file = _file;
    final line = _failed
        ? S.errPdf
        : file == null
        ? S.pdfMaking
        : _trouble.isEmpty
        ? S.pdfPages(file.pages)
        : _trouble;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        BlockHead(S.todayPdf, note: bnDate(widget.edition.date), padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 0)),
        Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 10),
          child: Semantics(
            liveRegion: true,
            child: Text(line, style: Type.meta.copyWith(color: p.ink2)),
          ),
        ),
        SizedBox(
          height: 3,
          child: file == null && !_failed
              ? const LinearProgressIndicator(minHeight: 3)
              : Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(height: 1, color: p.rule),
                ),
        ),
        if (_failed)
          Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 16, gutter, 8),
            child: OutlinedButton(
              onPressed: () {
                setState(() => _failed = false);
                unawaited(_make());
              },
              child: const Text(S.btnRetry),
            ),
          )
        else ...[
          _PdfRow(
            S.pdfOpen,
            icon: Icons.open_in_new,
            onTap: file == null ? null : () => unawaited(_do(_pdf.open, trouble: S.errPdfOpen)),
          ),
          _PdfRow(
            S.pdfSave,
            icon: Icons.save_alt,
            onTap: file == null ? null : () => unawaited(_do(_save, trouble: S.errPdfSave)),
          ),
          _PdfRow(
            S.btnShare,
            icon: Icons.share_outlined,
            onTap: file == null ? null : () => unawaited(_do(_share, trouble: S.errShare)),
            rule: false,
          ),
        ],
      ],
    );
  }
}

/// One thing to do with the file, pale until there is one: the sheet keeps
/// its height, and nothing moves under the finger.
class _PdfRow extends StatelessWidget {
  const _PdfRow(this.title, {required this.icon, required this.onTap, this.rule = true});

  final String title;
  final IconData icon;
  final VoidCallback? onTap;
  final bool rule;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      container: true,
      button: true,
      enabled: onTap != null,
      child: Pressable(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          decoration: BoxDecoration(
            border: rule ? Border(bottom: BorderSide(color: p.rule)) : null,
          ),
          padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 8),
          child: Row(
            children: [
              Icon(icon, size: 22, color: onTap == null ? p.ink3 : p.green),
              const SizedBox(width: 16),
              Expanded(
                child: Text(title, style: Type.ui.copyWith(color: onTap == null ? p.ink3 : p.ink)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
