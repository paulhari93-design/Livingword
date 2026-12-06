import 'package:flutter/material.dart';

import '../data/library.dart';
import '../models/message.dart';
import 'reader_screen.dart';

/// One question of a Questions And Answers message (marked when publishing:
/// tools/qa_questions.py, heads level 4). Its answer: the paragraphs after it, up to the
/// next question.
class QaItem {
  final MessageInfo info;
  final Message message;
  final int paragraph; // where the question is in the message
  final int last; // its last paragraph (a question may go on in the next marked paragraphs)
  final String number; // "236"
  final String text; // the whole question without its number
  const QaItem(this.info, this.message, this.paragraph, this.number, this.text, {int? last})
      : last = last ?? paragraph;

  QaItem joined(String more, int to) => QaItem(info, message, paragraph, number, '$text $more', last: to);

  List<int> get answer {
    final out = <int>[];
    for (var i = last + 1; i < message.paragraphs.length; i++) {
      if (message.heads[i] == 4) break;
      out.add(i);
    }
    return out;
  }
}

final _numbered = RegExp(r'^(?:\d+(?:-\d+)?\s\s)?(\d{1,4})\.\s*');

/// "All Questions and Answers": every question of the series' messages, with its
/// Q.number; tap one to read Brother Branham's answer.
class QaQuestionsScreen extends StatefulWidget {
  const QaQuestionsScreen({super.key, required this.messages, required this.english});
  final List<MessageInfo> messages;
  final bool english;

  @override
  State<QaQuestionsScreen> createState() => _QaQuestionsScreenState();
}

class _QaQuestionsScreenState extends State<QaQuestionsScreen> {
  List<QaItem>? _items;
  String _query = '';
  final Set<String> _closed = {}; // messages whose questions are folded away (▸)

  bool get _en => widget.english;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = <QaItem>[];
    for (final info in widget.messages) {
      Message m;
      try {
        m = await Library.instance.message(info);
      } catch (_) {
        continue;
      }
      final keys = m.heads.keys.where((k) => m.heads[k] == 4).toList()..sort();
      QaItem? cur;
      for (final i in keys) {
        final p = m.paragraphs[i];
        final n = _numbered.firstMatch(p);
        // A question goes on until a normal paragraph (the answer) comes: a marked
        // paragraph right after it, without a number of its own, is still that question.
        if (cur != null && n == null && i == cur.last + 1) {
          cur = cur.joined(p.trim(), i);
          items[items.length - 1] = cur;
          continue;
        }
        cur = QaItem(info, m, i, n?.group(1) ?? '', n == null ? p : p.substring(n.end));
        items.add(cur);
      }
    }
    if (mounted) setState(() => _items = items);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = _items;
    final q = _query.trim().toLowerCase();
    final shown = items == null
        ? const <QaItem>[]
        : q.isEmpty
            ? items
            : items
                .where((it) => it.text.toLowerCase().contains(q) || it.number == q.replaceFirst(RegExp(r'^q\.?'), ''))
                .toList();
    final codes = {for (final it in items ?? const <QaItem>[]) it.info.code};
    final allClosed = codes.isNotEmpty && _closed.containsAll(codes);
    return Scaffold(
      appBar: AppBar(
        title: Text(_en ? 'All Questions and Answers' : 'அனைத்து கேள்வி பதில்கள்'),
        actions: [
          if (codes.isNotEmpty)
            IconButton(
              tooltip: allClosed ? (_en ? 'Open all' : 'அனைத்தையும் விரி') : (_en ? 'Close all' : 'அனைத்தையும் மடக்கு'),
              icon: Icon(allClosed ? Icons.unfold_more : Icons.unfold_less),
              onPressed: () => setState(() => allClosed ? _closed.clear() : _closed.addAll(codes)),
            ),
        ],
      ),
      body: items == null
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: TextField(
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: _en
                          ? 'Search ${items.length} questions (word or Q.number)'
                          : '${items.length} கேள்விகள் · சொல் அல்லது கேள்வி எண் தேடல்',
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (t) => setState(() => _query = t),
                  ),
                ),
                Expanded(
                  child: items.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            _en
                                ? 'The questions show here after the messages are updated.'
                                : 'செய்திகள் புதுப்பிக்கப்பட்ட பிறகு கேள்விகள் இங்கே தெரியும்.',
                            textAlign: TextAlign.center,
                          ),
                        )
                      : ListView.builder(
                          itemCount: shown.length,
                          itemBuilder: (_, k) {
                            final it = shown[k];
                            final first = k == 0 || shown[k - 1].info.code != it.info.code;
                            // While searching, every message is open.
                            final closed = q.isEmpty && _closed.contains(it.info.code);
                            if (closed && !first) return const SizedBox.shrink();
                            final count = first ? shown.where((x) => x.info.code == it.info.code).length : 0;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (first)
                                  Material(
                                    color: theme.colorScheme.surfaceContainerHighest,
                                    child: InkWell(
                                      onTap: () => setState(() =>
                                          _closed.contains(it.info.code) ? _closed.remove(it.info.code) : _closed.add(it.info.code)),
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text('${it.info.code}  ${it.info.title}  ($count)',
                                                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                                            ),
                                            // ▾ open (the questions are shown) / ▸ closed
                                            AnimatedRotation(
                                              turns: closed ? -0.25 : 0,
                                              duration: const Duration(milliseconds: 200),
                                              child: const Icon(Icons.keyboard_arrow_down),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                if (closed) const Divider(height: 1) else ...[
                                InkWell(
                                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                                    builder: (_) =>
                                        QaAnswerScreen(items: shown, index: k, english: _en),
                                  )),
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        SizedBox(
                                          width: 58,
                                          child: Text('Q.${it.number}',
                                              style: theme.textTheme.labelLarge?.copyWith(
                                                  color: theme.colorScheme.primary, fontWeight: FontWeight.w700)),
                                        ),
                                        Expanded(
                                          child: Text(it.text, style: theme.textTheme.bodyMedium),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const Divider(height: 1),
                                ],
                              ],
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }
}

/// One question and Brother Branham's answer (the paragraphs after the question, up to
/// the next one). ‹ › go to the question before / after; "Open in the message" reads it
/// where it was spoken.
class QaAnswerScreen extends StatefulWidget {
  const QaAnswerScreen({super.key, required this.items, required this.index, required this.english});
  final List<QaItem> items;
  final int index;
  final bool english;

  @override
  State<QaAnswerScreen> createState() => _QaAnswerScreenState();
}

class _QaAnswerScreenState extends State<QaAnswerScreen> {
  late int _i = widget.index;
  final _scroll = ScrollController();

  bool get _en => widget.english;

  void _go(int d) {
    final n = _i + d;
    if (n < 0 || n >= widget.items.length) return;
    setState(() => _i = n);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final it = widget.items[_i];
    final body = theme.textTheme.bodyLarge?.copyWith(height: 1.6);
    return Scaffold(
      appBar: AppBar(
        title: Text('Q.${it.number}'),
        actions: [
          IconButton(
            tooltip: _en ? 'Previous question' : 'முந்தைய கேள்வி',
            icon: const Icon(Icons.chevron_left),
            onPressed: _i > 0 ? () => _go(-1) : null,
          ),
          IconButton(
            tooltip: _en ? 'Next question' : 'அடுத்த கேள்வி',
            icon: const Icon(Icons.chevron_right),
            onPressed: _i < widget.items.length - 1 ? () => _go(1) : null,
          ),
        ],
      ),
      body: SelectionArea(
        child: ListView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
          children: [
            Text('${it.info.code}  ${it.info.title}',
                style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.primary)),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text('Q.${it.number}  ${it.text}',
                  style: body?.copyWith(fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 14),
            for (final p in it.answer)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(it.message.paragraphs[p], style: body, textAlign: TextAlign.justify),
              ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.menu_book),
              label: Text(_en ? 'Open in the message' : 'செய்தியில் திறக்கவும்'),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => ReaderScreen(message: it.message, initialParagraph: it.paragraph, flashParagraph: true),
              )),
            ),
          ],
        ),
      ),
    );
  }
}
