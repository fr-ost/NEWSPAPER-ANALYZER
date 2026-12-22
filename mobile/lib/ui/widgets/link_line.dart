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

/// [text], in which an address or a package's name that is too long for any
/// line goes on in the next one after one of its signs, not at any letter.
String breakable(BuildContext context, String text) {
  // As wide as a letter is in the widest running text.
  final letter = MediaQuery.textScalerOf(context).scale(9.4);
  final line = MediaQuery.sizeOf(context).width - 2 * gutter - 30;
  return text.replaceAllMapped(_address, (word) => word[0]!.length * letter < line ? word[0]! : word[0]!.replaceAllMapped(_sign, (sign) => '${sign[0]}\u200B'));
}

final _address = RegExp('[A-Za-z0-9.@/_-]+');
final _sign = RegExp('[.@/_-]');
