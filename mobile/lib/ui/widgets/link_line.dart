import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../services/outside.dart';
import '../theme.dart';
import 'paper.dart';

/// A line with one link in it, which can be pressed anywhere. The sign at its
/// end tells a mail from a page.
class LinkLine extends StatelessWidget {
  const LinkLine(this.link, {required this.child, super.key});

  final Uri link;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mail = link.isScheme('mailto');
    return Semantics(
      container: true,
      link: true,
      child: Pressable(
        onTap: () => unawaited(openLink(context, link, ownApp: mail)),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: gutter),
          child: Row(
            children: [
              Expanded(child: child),
              const SizedBox(width: 12),
              Icon(mail ? Icons.mail_outline : Icons.open_in_new, size: 18, color: context.palette.green),
            ],
          ),
        ),
      ),
    );
  }
}

/// [text] in which a long address, or the name of a package, goes on in the
/// next line after one of its signs. Without this it breaks at any letter.
String breakable(String text) => text.replaceAllMapped(_long, (word) => word[0]!.replaceAllMapped(_sign, (sign) => '${sign[0]}\u200B'));
final _long = RegExp('[A-Za-z0-9.@/_-]{16,}');
final _sign = RegExp('[.@/_-]');
