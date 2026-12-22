import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import '../core/strings.dart';
import 'pages/archive_page.dart';
import 'pages/me_page.dart';
import 'pages/practice_page.dart';
import 'pages/today_page.dart';
import 'theme.dart';
import 'widgets/awake.dart';
import 'widgets/paper.dart';

/// The four pages behind the bar at the bottom.
enum ShellTab {
  today(S.tabToday, Icons.newspaper_outlined, Icons.newspaper),
  practice(S.tabPractice, Icons.fact_check_outlined, Icons.fact_check),
  archive(S.tabArchive, Icons.calendar_month_outlined, Icons.calendar_month),
  me(S.tabMe, Icons.person_outline, Icons.person);

  const ShellTab(this.label, this.icon, this.selected);

  final String label;
  final IconData icon;
  final IconData selected;
}

/// Each tab's page scrolls with the PrimaryScrollController, so that a second
/// tap on its tab brings it back to the top.
class Shell extends StatefulWidget {
  const Shell({super.key});

  /// For a page inside a tab: `Shell.of(context)?.show(ShellTab.practice)`.
  static ShellState? of(BuildContext context) => context.findAncestorStateOfType<ShellState>();

  @override
  State<Shell> createState() => ShellState();
}

class ShellState extends State<Shell> with RestorationMixin {
  final _index = RestorableInt(ShellTab.today.index);

  /// The tabs opened so far; the others are not built yet.
  final _opened = <ShellTab>{};
  final _scrolls = {for (final t in ShellTab.values) t: ScrollController()};

  /// What going back does first in a tab, such as leaving a search. It says
  /// whether there was something to leave.
  final leaves = <ShellTab, bool Function()>{};

  ShellTab get tab => ShellTab.values[_index.value];

  @override
  String get restorationId => 'shell';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_index, 'tab');
    _opened.add(tab);
  }

  /// Turns to [tab]. A tab that is open already goes to its top; with [top]
  /// any does.
  void show(ShellTab tab, {bool top = false}) {
    final open = tab == this.tab;
    if (!open) {
      setState(() {
        _index.value = tab.index;
        _opened.add(tab);
      });
    }
    if (open || top) _toTop(tab, animate: open);
  }

  void _toTop(ShellTab tab, {required bool animate}) {
    final scroll = _scrolls[tab]!;
    if (!scroll.hasClients || scroll.offset <= 0) return;
    if (animate && !MediaQuery.disableAnimationsOf(context)) {
      scroll.animateTo(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
    } else {
      scroll.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _index.dispose();
    for (final s in _scrolls.values) {
      s.dispose();
    }
    super.dispose();
  }

  static Widget _page(ShellTab tab) => switch (tab) {
    ShellTab.today => const TodayPage(),
    ShellTab.practice => const PracticePage(),
    ShellTab.archive => const ArchivePage(),
    ShellTab.me => const MePage(),
  };

  @override
  Widget build(BuildContext context) => PopScope(
    // Back leaves the app from the first tab, and leads there from the others.
    canPop: tab == ShellTab.today,
    onPopInvokedWithResult: (popped, _) {
      if (!popped && !(leaves[tab]?.call() ?? false)) show(ShellTab.today);
    },
    child: Scaffold(
      body: PageKeys(
        scroll: _scrolls[tab]!,
        child: IndexedStack(
          index: tab.index,
          children: [
            for (final t in ShellTab.values)
              if (_opened.contains(t))
                PrimaryScrollController(
                  controller: _scrolls[t]!,
                  child: TickerMode(
                    enabled: t == tab,
                    child: Awake(child: _page(t)),
                  ),
                )
              else
                const SizedBox.shrink(),
          ],
        ),
      ),
      bottomNavigationBar: _Bar(selected: tab, onTap: show),
    ),
  );
}

class _Bar extends StatelessWidget {
  const _Bar({required this.selected, required this.onTap});

  final ShellTab selected;
  final ValueChanged<ShellTab> onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // The words stay readable without pushing the page away.
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 16 / 13);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: context.phoneBars(foot: p.sheet),
      child: Material(
        color: p.sheet,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: p.rule)),
          ),
          child: SafeArea(
            top: false,
            child: SizedBox(
              height: 64,
              child: Row(
                children: [
                  for (final t in ShellTab.values)
                    Expanded(
                      child: Semantics(
                        selected: t == selected,
                        button: true,
                        label: S.a11yTab(t.label),
                        onTap: () => onTap(t),
                        child: ExcludeSemantics(
                          child: InkResponse(
                            onTap: () => onTap(t),
                            radius: 44,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(t == selected ? t.selected : t.icon, size: 24, color: t == selected ? p.green : p.ink3),
                                const SizedBox(height: 3),
                                Text(
                                  t.label,
                                  maxLines: 1,
                                  textScaler: scaler,
                                  style: Type.metaStrong.copyWith(height: 1.35, color: t == selected ? p.green : p.ink3),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
