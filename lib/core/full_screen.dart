import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

/// ملء الشاشة أثناء عرض الشرائح، والشاشة تبقى مضاءة. الخروج يعيد النافذة كما كانت بالضبط.
class FullScreen {
  static int _hwnd = 0, _style = 0;
  static Pointer<Uint8>? _place;

  static Future<void> enter() async {
    if (Platform.isAndroid) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
      await _keepOn(true);
    } else if (Platform.isWindows) {
      try {
        await _betweenFrames();
        _windows(true);
      } catch (_) {
        // بلا ملء الشاشة: العرض يملأ نافذة البرنامج
      }
    }
  }

  static Future<void> leave() async {
    if (Platform.isAndroid) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations(const []);
      await _keepOn(false);
    } else if (Platform.isWindows) {
      try {
        await _betweenFrames();
        _windows(false);
      } catch (_) {}
    }
  }

  /// تغيير حجم نافذة ويندوز يصل إلى الواجهة في اللحظة نفسها: لو حدث أثناء بناء الشاشة (فتح العرض أو إغلاقه) أوقفها بخطأ.
  static Future<void> _betweenFrames() => Future<void>.delayed(Duration.zero);

  static Future<void> _keepOn(bool on) async {
    try {
      await const MethodChannel('nexa/storage').invokeMethod<void>('keepOn', on);
    } catch (_) {}
  }

  static void _windows(bool on) {
    final u = DynamicLibrary.open('user32.dll'), k = DynamicLibrary.open('kernel32.dll');
    final awake = k.lookupFunction<Uint32 Function(Uint32), int Function(int)>('SetThreadExecutionState');
    final setPos = u.lookupFunction<Int32 Function(IntPtr, IntPtr, Int32, Int32, Int32, Int32, Uint32), int Function(int, int, int, int, int, int, int)>('SetWindowPos');
    final setLong = u.lookupFunction<IntPtr Function(IntPtr, Int32, IntPtr), int Function(int, int, int)>('SetWindowLongPtrW');
    const styleIndex = -16, frame = 0x00CF0000;
    if (!on) {
      awake(0x80000000);
      final p = _place;
      if (p == null || _hwnd == 0) return;
      setLong(_hwnd, styleIndex, _style);
      u.lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>), int Function(int, Pointer<Uint8>)>('SetWindowPlacement')(_hwnd, p);
      setPos(_hwnd, 0, 0, 0, 0, 0, 0x0227);
      calloc.free(p);
      _place = null;
      _hwnd = 0;
      return;
    }
    if (_place != null) return;
    // نافذة هذا البرنامج نفسه، لا أي نافذة أمامية
    final active = u.lookupFunction<IntPtr Function(), int Function()>('GetActiveWindow')(), front = u.lookupFunction<IntPtr Function(), int Function()>('GetForegroundWindow')();
    var h = active;
    if (h == 0 && front != 0) {
      final id = malloc<Uint32>();
      u.lookupFunction<Uint32 Function(IntPtr, Pointer<Uint32>), int Function(int, Pointer<Uint32>)>('GetWindowThreadProcessId')(front, id);
      if (id.value == pid) h = front;
      malloc.free(id);
    }
    if (h == 0) return;
    awake(0x80000000 | 1 | 2);
    // WINDOWPLACEMENT = 44 بايت، MONITORINFO = 40 بايت
    final place = calloc<Uint8>(44), info = calloc<Uint8>(40);
    place.cast<Uint32>().value = 44;
    info.cast<Uint32>().value = 40;
    u.lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>), int Function(int, Pointer<Uint8>)>('GetWindowPlacement')(h, place);
    final monitor = u.lookupFunction<IntPtr Function(IntPtr, Uint32), int Function(int, int)>('MonitorFromWindow')(h, 2);
    u.lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>), int Function(int, Pointer<Uint8>)>('GetMonitorInfoW')(monitor, info);
    final r = info.cast<Int32>();
    _hwnd = h;
    _place = place;
    _style = u.lookupFunction<IntPtr Function(IntPtr, Int32), int Function(int, int)>('GetWindowLongPtrW')(h, styleIndex);
    setLong(h, styleIndex, _style & ~frame);
    setPos(h, 0, r[1], r[2], r[3] - r[1], r[4] - r[2], 0x0220);
    calloc.free(info);
  }
}
