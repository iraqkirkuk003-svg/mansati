import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// أندرويد قد لا يُبلّغ بإغلاق لوحة المفاتيح إذا أُغلقت لحظة فتح الكاميرا أو تبديل البرنامج، فيبقى مكانها
/// فارغاً في كل الشاشات (صورة عباس 2 يناير 2027). فما دام المكان محجوزاً يُسأل النظام عن ارتفاعها الحقيقي،
/// وإذا كانت مغلقة يُلغى المكان، حتى يأتي تبليغ جديد.
class KeyboardGap extends StatefulWidget {
  const KeyboardGap({super.key, required this.child, this.ask, this.every = const Duration(milliseconds: 600)});
  final Widget child;

  /// ارتفاع لوحة المفاتيح من النظام (0 = مغلقة، سالب = غير معروف).
  final Future<int> Function()? ask;
  final Duration every;

  @override
  State<KeyboardGap> createState() => _KeyboardGapState();
}

class _KeyboardGapState extends State<KeyboardGap> {
  Timer? _timer;
  double _told = 0;
  bool _closed = false;
  int _zero = 0;

  late final Future<int> Function()? _ask = widget.ask ?? (Platform.isAndroid ? _system : null);

  static Future<int> _system() async => await const MethodChannel('nexa/storage').invokeMethod<int>('ime') ?? -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final now = MediaQuery.viewInsetsOf(context).bottom;
    if (now == _told) return;
    _told = now;
    _closed = false;
    _zero = 0;
    _timer?.cancel();
    if (now > 0 && _ask != null) _timer = Timer.periodic(widget.every, (_) => _check());
  }

  Future<void> _check() async {
    final was = _told;
    int h;
    try {
      h = await _ask!();
    } catch (_) {
      _timer?.cancel(); // لا جواب من النظام: السلوك المعتاد
      return;
    }
    if (!mounted || was != _told) return;
    // مرتان متتاليتان: لا يُحكم أثناء حركة الفتح والإغلاق
    _zero = h == 0 ? _zero + 1 : 0;
    final closed = _zero >= 2;
    if (closed != _closed && (closed || h > 0)) setState(() => _closed = closed);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return MediaQuery(
      data: _closed ? mq.copyWith(viewInsets: mq.viewInsets.copyWith(bottom: 0), padding: mq.padding.copyWith(bottom: mq.viewPadding.bottom)) : mq,
      child: widget.child,
    );
  }
}
