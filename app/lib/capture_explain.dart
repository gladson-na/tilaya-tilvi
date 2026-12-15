import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'l10n.dart';
import 'personal_style.dart';
import 'widgets.dart';

/// Windows screen capture: the raw pixels of the dragged box become a PNG (at most 1400 wide).
Future<Uint8List> pixelsToPng(Uint8List bgra, int w, int h) async {
  final buf = await ui.ImmutableBuffer.fromUint8List(bgra);
  final desc = ui.ImageDescriptor.raw(buf, width: w, height: h, pixelFormat: ui.PixelFormat.bgra8888);
  final codec = await desc.instantiateCodec(targetWidth: w > 1400 ? 1400 : null);
  final frame = await codec.getNextFrame();
  final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

/// Shows the box that was captured and, under it, what Tilaya says it is.
Future<void> showCaptureExplain(BuildContext context, PersonalStyle style, Uint8List png) {
  final mine = style.myLangs.where(kLangs.containsKey).toList();
  final lang = mine.isNotEmpty ? mine.first : 'en-IN';
  Future<String> ask() async {
    try {
      return (await Api.describeImage(base64Encode(png), lang))['text'] as String? ?? '';
    } catch (_) {
      await Api.wake(); // the free server sleeps when idle: wake it and try once more
      return (await Api.describeImage(base64Encode(png), lang))['text'] as String? ?? '';
    }
  }

  final answer = ask();
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('What is this?')),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.memory(png, fit: BoxFit.contain)),
            const SizedBox(height: 16),
            FutureBuilder<String>(
              future: answer,
              builder: (c, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return Row(children: [
                    SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    SizedBox(width: 12),
                    Text(tr('Looking…')),
                  ]);
                }
                if (snap.hasError || (snap.data ?? '').isEmpty) {
                  return Text(tr('I could not look at this just now. Please check the internet and try again.'));
                }
                return SelectableText(snap.data!, style: const TextStyle(color: kInk, fontSize: 16, height: 1.4));
              },
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            final t = await answer.catchError((_) => '');
            if (t.isNotEmpty) await Clipboard.setData(ClipboardData(text: t));
          },
          child: Text(tr('Copy')),
        ),
        FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close'))),
      ],
    ),
  );
}
