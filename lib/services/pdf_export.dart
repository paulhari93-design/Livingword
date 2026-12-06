import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:share_plus/share_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../l10n.dart';
import '../widgets/book_justify.dart';

/// One block of the PDF: a title, an info line, a paragraph or a verse.
class PdfBlock {
  final InlineSpan span;
  final TextAlign align;
  final double spaceAfter; // points
  final bool lineBelow; // thin line under the block (after the heading)

  const PdfBlock(this.span, {this.align = TextAlign.left, this.spaceAfter = 10, this.lineBelow = false});
}

/// Makes a PDF that looks exactly like the app (Tamil letters, highlights, bold,
/// underline), by drawing each page with the app's own text engine, then lets the
/// user choose where to save it.
class PdfExport {
  // A4 in points, margins, and how sharp the pages are.
  static const double _w = 595, _h = 842, _margin = 48, _scale = 2.0;

  /// [progress]: how far it is (0..1), for the bar while it is being saved.
  static Future<bool> save(
      {required String fileName,
      required List<PdfBlock> blocks,
      ValueNotifier<double>? progress,
      VoidCallback? beforeSaving,
      bool share = false}) async {
    final pages = await _drawPages(blocks, progress);
    // Putting the pages into the PDF file is heavy work: done in the background, so the
    // app does not freeze while a long message is saved.
    final bytes = await compute(_makePdf, pages);
    progress?.value = 1;
    beforeSaving?.call();
    if (share) {
      // Share: the PDF goes to WhatsApp, Gmail, Drive… (the phone's share list).
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}$fileName');
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'application/pdf')]));
      return false; // (no "saved" message)
    }
    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      // On a computer: saved in the Downloads folder, and the folder opens with it selected.
      final dir = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}$fileName');
      await file.writeAsBytes(bytes, flush: true);
      if (Platform.isWindows) {
        try {
          await Process.run('explorer', ['/select,', file.path]);
        } catch (_) {}
      }
      return true;
    }
    final path = await FlutterFileDialog.saveFile(
      params: SaveFileDialogParams(data: bytes, fileName: fileName, mimeTypesFilter: ['application/pdf']),
    );
    return path != null;
  }

  /// Runs [save] with a progress bar ("the book is being saved") and a "saved" message.
  static Future<void> saveWithMessages(BuildContext context,
      {required String fileName, required List<PdfBlock> blocks, bool share = false}) async {
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context, rootNavigator: true);
    final progress = ValueNotifier<double>(0);
    var open = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: share
              ? const Tr('PDF தயாராகிறது / Making the PDF')
              : const Tr('PDF ஆக சேமிக்கப்படுகிறது / Saving as PDF'),
          content: ValueListenableBuilder<double>(
            valueListenable: progress,
            builder: (_, v, __) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                share
                    ? const Tr('பகிர்வதற்கு PDF தயாராகிறது… / Getting the PDF ready to share…')
                    : const Tr('புத்தகம் இப்போது சேமிக்கப்படுகிறது… / The book is now being saved…'),
                const SizedBox(height: 16),
                LinearProgressIndicator(value: v, minHeight: 6, borderRadius: BorderRadius.circular(3)),
                const SizedBox(height: 8),
                Text('${(v * 100).round()}%', textAlign: TextAlign.right),
              ],
            ),
          ),
        ),
      ),
    ).whenComplete(() => open = false);
    void close() {
      if (open) nav.pop();
      open = false;
    }
    try {
      // (The pages are drawn first; the system's "save as" comes after the bar is gone.)
      final ok =
          await save(fileName: fileName, blocks: blocks, progress: progress, beforeSaving: close, share: share);
      close();
      if (ok) {
        messenger.showSnackBar(const SnackBar(content: Tr('PDF சேமிக்கப்பட்டது / PDF saved')));
      }
    } catch (e) {
      close();
      messenger.showSnackBar(SnackBar(content: Text('PDF could not be made: $e')));
    } finally {
      Future<void>.delayed(const Duration(seconds: 1), progress.dispose);
    }
  }

  /// A safe file name: "53-0216 My Angel Shall Go Before Thee.pdf".
  static String fileName(String name) =>
      '${name.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim()}.pdf';

  /// Lays the blocks out on A4 pages (never cutting a line in half) and returns PNG pages.
  static Future<List<Uint8List>> _drawPages(List<PdfBlock> blocks, [ValueNotifier<double>? progress]) async {
    const contentWidth = _w - 2 * _margin;
    const bottomLimit = _h - _margin;

    final pages = <List<_Piece>>[[]];
    var y = _margin;

    var done = 0;
    for (final b in blocks) {
      // Now and then let the screen draw (a long message has hundreds of paragraphs).
      if (++done % 15 == 0) {
        progress?.value = 0.4 * done / blocks.length;
        await Future<void>.delayed(Duration.zero);
      }
      // Justified like book mode: lines evenly full, like a printed book.
      var span = b.span;
      var align = b.align;
      if (align == TextAlign.justify) {
        final book = bookJustify(span, contentWidth, TextScaler.noScaling);
        if (book != null) {
          span = book;
          align = TextAlign.start;
        }
      }
      final tp = TextPainter(text: span, textAlign: align, textDirection: TextDirection.ltr);
      final gaps = bookGapSizes(span);
      if (gaps != null) tp.setPlaceholderDimensions(gaps);
      tp.layout(maxWidth: contentWidth);
      final lines = tp.computeLineMetrics();
      if (lines.isEmpty) continue;

      var from = 0; // first line not yet placed
      while (from < lines.length) {
        final top = lines[from].baseline - lines[from].ascent;
        // How many lines fit on this page?
        var to = from;
        while (to < lines.length) {
          final bottom = lines[to].baseline + lines[to].descent;
          if (y + (bottom - top) > bottomLimit) break;
          to++;
        }
        if (to == from) {
          if (y > _margin) {
            // Nothing fits: next page.
            pages.add([]);
            y = _margin;
            continue;
          }
          to = from + 1; // a single line taller than a page (should not happen)
        }
        final bottom = lines[to - 1].baseline + lines[to - 1].descent;
        pages.last.add(_Piece(tp, y, top, bottom));
        y += bottom - top;
        from = to;
        if (from < lines.length) {
          pages.add([]);
          y = _margin;
        }
      }
      if (b.lineBelow) {
        y += 8;
        pages.last.add(_Piece.line(y));
        y += 10;
      }
      y += b.spaceAfter;
    }

    final out = <Uint8List>[];
    for (var i = 0; i < pages.length; i++) {
      progress?.value = 0.4 + 0.5 * i / pages.length;
      if (pages[i].isEmpty) continue;
      await Future<void>.delayed(Duration.zero);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.scale(_scale);
      canvas.drawRect(const Rect.fromLTWH(0, 0, _w, _h), Paint()..color = Colors.white);
      for (final p in pages[i]) {
        if (p.painter == null) {
          canvas.drawLine(Offset(_margin + 60, p.y), Offset(_w - _margin - 60, p.y),
              Paint()
                ..color = const Color(0xFFBBBBBB)
                ..strokeWidth = 0.8);
          continue;
        }
        canvas.save();
        canvas.clipRect(Rect.fromLTWH(_margin - 4, p.y, contentWidth + 8, p.bottom - p.top));
        p.painter!.paint(canvas, Offset(_margin, p.y - p.top));
        canvas.restore();
      }
      // Page number
      final num = TextPainter(
        text: TextSpan(
            text: 'LivingWord · ${out.length + 1}',
            style: const TextStyle(fontSize: 8, color: Color(0xFF999999))),
        textDirection: TextDirection.ltr,
      )..layout();
      num.paint(canvas, Offset((_w - num.width) / 2, _h - _margin / 2 - num.height));

      final picture = recorder.endRecording();
      final image = await picture.toImage((_w * _scale).round(), (_h * _scale).round());
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      if (data != null) out.add(data.buffer.asUint8List());
    }
    return out;
  }

  /// Text styles for the PDF (black text on white paper).
  static const TextStyle body = TextStyle(fontSize: 14, height: 1.6, color: Colors.black);
  static const TextStyle title =
      TextStyle(fontSize: 19, height: 1.4, fontWeight: FontWeight.w700, color: Colors.black);
  static const TextStyle info = TextStyle(fontSize: 11, height: 1.5, color: Color(0xFF444444));

}

class _Piece {
  final TextPainter? painter;
  final double y, top, bottom;
  _Piece(this.painter, this.y, this.top, this.bottom);
  _Piece.line(this.y)
      : painter = null,
        top = 0,
        bottom = 0;
}

/// The PDF file from the page pictures (runs in a background isolate).
Future<Uint8List> _makePdf(List<Uint8List> pages) async {
  final doc = pw.Document();
  for (final png in pages) {
    final image = pw.MemoryImage(png);
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.Image(image, fit: pw.BoxFit.fill),
    ));
  }
  return doc.save();
}
