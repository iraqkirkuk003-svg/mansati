import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../../app_state.dart';
import '../../core/file_store.dart';
import '../reader/reader_screen.dart';
import '../../core/ar_text.dart';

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
      // الاسم مفكوك أصلاً من المسار (فك ثانٍ يفشل مع اسم فيه % مثل «نسبة 50%.pdf»)
      final name = f.uri.pathSegments.isEmpty ? 'ملف' : f.uri.pathSegments.last;
      try {
        added.add(await store.addAny(name, f));
      } catch (_) {
        // ملف واحد تعذّر نسخه لا يوقف الباقي
      }
    }
    if (added.isEmpty) return;
    // ننتظر لحد ما الواجهة تكون جاهزة (وبعد فتح القفل)
    for (var i = 0; i < 50 && navigatorKey.currentContext == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    var ctx = navigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    // الملف ما ينفتح فوق شاشة التفعيل أو القفل: ننتظر لحد ما ينفتح نيكسا
    for (var i = 0; i < 6000; i++) {
      final c = navigatorKey.currentContext;
      if (c == null || !c.mounted) return;
      final st = AppScope.read(c);
      if (st.ownerActivated && !(st.lockEnabled && st.locked)) break;
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    ctx = navigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    final st = AppScope.read(ctx);
    if (!st.ownerActivated || (st.lockEnabled && st.locked)) return;
    if (!st.shows('files')) {
      // قسم الملفات مغلق على هذا الجهاز: الملف محفوظ ويُختار من داخل الأقسام المفتوحة
      ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('وصل ${counted(added.length, 'ملف')}، وتجده عند اختيار ملف من داخل الأقسام')));
    } else if (added.length == 1) {
      await openStoredFile(ctx, added.first);
    } else {
      ScaffoldMessenger.of(ctx).showSnackBar(
        SnackBar(content: Text('وصلت ${counted(added.length, 'ملف')}، ستجدها في القارئ')),
      );
    }
  }

  void dispose() => _sub?.cancel();
}
