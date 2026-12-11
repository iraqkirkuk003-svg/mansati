import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../../core/file_store.dart';
import '../reader/reader_screen.dart';

/// "مشاركة ← نيكسا" من أي تطبيق (واتساب، ماسنجر، إنستا، تلغرام، المعرض...) - بالأندرويد.
class IncomingFiles {
  IncomingFiles(this.navigatorKey);
  final GlobalKey<NavigatorState> navigatorKey;
  StreamSubscription<List<SharedMediaFile>>? _sub;

  Future<void> start() async {
    if (!Platform.isAndroid) return;
    try {
      _sub = ReceiveSharingIntent.instance.getMediaStream().listen(_handle);
      final initial = await ReceiveSharingIntent.instance.getInitialMedia();
      if (initial.isNotEmpty) await _handle(initial);
      await ReceiveSharingIntent.instance.reset();
    } catch (_) {
      // إذا ماكو شي مشارك
    }
  }

  Future<void> _handle(List<SharedMediaFile> files) async {
    final store = await FileStore.instance();
    final added = <StoredFile>[];
    for (final m in files) {
      final f = File(m.path.startsWith('file:') ? Uri.parse(m.path).toFilePath() : m.path);
      if (!await f.exists()) continue;
      final name = f.uri.pathSegments.isEmpty ? 'ملف' : f.uri.pathSegments.last;
      added.add(await store.add(Uri.decodeComponent(name), await f.readAsBytes()));
    }
    if (added.isEmpty) return;
    // ننتظر لحد ما الواجهة تكون جاهزة (وبعد فتح القفل)
    for (var i = 0; i < 50 && navigatorKey.currentContext == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final ctx = navigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    if (added.length == 1) {
      await openStoredFile(ctx, added.first);
    } else {
      ScaffoldMessenger.of(ctx).showSnackBar(
        SnackBar(content: Text('وصلت ${added.length} ملفات، ستجدها في القارئ')),
      );
    }
  }

  void dispose() => _sub?.cancel();
}
