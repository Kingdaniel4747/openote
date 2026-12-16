import 'package:flutter/material.dart';

import '../export/md_common.dart';
import '../l10n/app_strings.dart';
import '../markdown/md_syntax.dart';
import '../model/models.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';

class PageWordCount extends StatefulWidget {
  const PageWordCount({super.key, required this.app, this.compact = false});
  final AppState app;
  final bool compact;

  @override
  State<PageWordCount> createState() => _PageWordCountState();
}

class _PageWordCountState extends State<PageWordCount> {
  static final _word = RegExp(r"[\p{L}\p{N}]+(?:['’\-][\p{L}\p{N}]+)*",
      unicode: true);
  Map<String, (Object?, int, int)> _blocks = {};

  (int, int) _count() {
    final next = <String, (Object?, int, int)>{};
    var words = 0;
    var characters = 0;
    for (final block in widget.app.blocks) {
      final raw = switch (block.type) {
        BlockType.text => block.content['text'],
        BlockType.table => block.content['cells'],
        _ => null,
      };
      if (raw == null) continue;
      final old = _blocks[block.id];
      final count = raw is String && old != null && raw == old.$1
          ? old
          : _measure(raw);
      next[block.id] = count;
      words += count.$2;
      characters += count.$3;
    }
    _blocks = next;
    return (words, characters);
  }

  (Object, int, int) _measure(Object raw) {
    final lines = raw is String
        ? raw.split('\n')
        : [
            if (raw is List)
              for (final row in raw)
                if (row is List) ...row.whereType<String>(),
          ];
    final plain = lines.map(_visibleLine).where((line) => line.isNotEmpty).join(' ');
    return (raw, _word.allMatches(plain).length, plain.runes.length);
  }

  String _visibleLine(String line) {
    if (RegExp(r'^\s*(?:-{3,}|_{3,}|\*{3,})\s*$').hasMatch(line)) return '';
    return plainLine(line.replaceAllMapped(mdInlineRe, (match) {
      final inline = classifyInline(match as RegExpMatch);
      return inline.kind == MdInline.extLink || inline.kind == MdInline.wikiLink
          ? inline.inner
          : match[0]!;
    }));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.app,
    builder: (context, _) {
      final page = widget.app.pageId;
      if (page == null || widget.app.isLocked(page)) {
        _blocks = {};
        return const SizedBox.shrink();
      }
      final (words, characters) = _count();
      final label = tr(context, '{count} words').replaceFirst('{count}', '$words');
      return PopupMenuButton<void>(
        tooltip: tr(context, 'Word count'),
        position: PopupMenuPosition.under,
        itemBuilder: (context) => [
          for (final (label, value) in [
            ('Words', '$words'),
            ('Characters', '$characters'),
            ('Reading time', '${(words / 200).ceil()} min'),
          ])
            PopupMenuItem(enabled: false, child: Row(children: [
              Expanded(child: AppText(label)),
              Text(value),
            ])),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: OnoteSpace.x3),
          child: Text(widget.compact ? '$words' : label, style: OnoteType.small),
        ),
      );
    },
  );
}
