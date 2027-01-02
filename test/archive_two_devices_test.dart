import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/page_upright.dart';
import 'package:nexa/core/archive/sync_pack.dart';
import 'package:nexa/core/cloud/google_account.dart';
import 'package:nexa/core/zip_stream.dart';
import 'package:nexa/features/archive/archive_auto_sync.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/doc_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/archive_ui.dart';
import 'helpers/fake_drive.dart';
import 'screens_test.dart' show loadFonts;

/// «نفس الحساب من جهازين أو أكثر، كل واحد بقسمه أو بنفس القسم» (عباس، 2 يناير 2027): هاتف وحاسبة وحاسبة ثانية تعمل
/// معاً، وDrive في الذاكرة. لا يضيع كتاب ولا صورة ولا تعديل، وكل الأجهزة تنتهي بالمحتوى نفسه. بيانات وهمية.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  late FakeDrive drive;
  late Directory tmp;
  final mem = <String, Map<String, Object>>{};
  String? now;
  late ArchiveCtx c;
  var sent = 0;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('two');
    docs = tmp;
    mockPaths();
    drive = FakeDrive();
    sent = 0;
    drive.before = (r) async => sent += r.method == 'PUT' ? r.bodyBytes.length : 0;
    GoogleAccount.debugDrive = () => drive.client;
    mem.clear();
    now = null;
  });
  tearDown(() {
    GoogleAccount.debugDrive = null;
    ArchiveCtx.mirrorBaseOverride = null;
    ArchiveAutoSync.instance.stop();
    ArchiveCtx.close();
  });

  Future<ArchiveCtx> on(String dev) async {
    if (now == dev) return c;
    final p = await SharedPreferences.getInstance();
    if (now != null) {
      ArchiveAutoSync.instance.stop();
      await c.mirror.stop();
      mem[now!] = {for (final x in p.getKeys()) x: p.get(x)!};
    }
    await p.clear();
    for (final e in (mem[dev] ?? {'google_email': 'test@example.com', 'nexa_device_id': 'dev$dev'}).entries) {
      final v = e.value;
      if (v is String) await p.setString(e.key, v);
      if (v is bool) await p.setBool(e.key, v);
      if (v is int) await p.setInt(e.key, v);
      if (v is List<String>) await p.setStringList(e.key, v);
    }
    now = dev;
    ArchiveCtx.mirrorBaseOverride = Directory('${tmp.path}${sep}support_$dev');
    return c = await ArchiveCtx.open('${tmp.path}$sep$dev${sep}الأرشفة والترحيل');
  }

  Future<SyncResult> sync() async {
    final r = await ArchiveAutoSync.instance.syncNow();
    expect(r.error, isNull);
    return r;
  }

  var seed = 0;
  File pic() {
    final i = img.Image(width: 120, height: 160), r = Random(++seed);
    for (final p in i) {
      p.setRgb(r.nextInt(255), r.nextInt(255), r.nextInt(255));
    }
    return File('${tmp.path}${sep}pic_$seed.jpg')..writeAsBytesSync(img.encodeJpg(i));
  }

  ArchiveFolder fol(String n) => c.store.folders.firstWhere((f) => numberKey(f.number) == n);
  ArchiveDoc? byDoc(String n) => c.store.docs.where((d) => d.number == n && !d.isDeleted).firstOrNull;
  Future<ArchiveDoc> add(String f, String n, {int pages = 1, String unit = 'اللواء الأول', String? subject, String date = '2027/01/02', DocKind kind = DocKind.incoming}) async {
    final d = await c.store.addDoc(fol(f), kind, [for (var i = 0; i < pages; i++) pic()], number: n, date: date, subject: subject ?? 'موضوع الكتاب رقم $n', unit: unit);
    c.store.approve(d);
    await c.commit(registers: [fol(f)]);
    return d;
  }

  /// مشروع بقسمين على «أ»، و«ب» و«ج» ربطوه.
  Future<void> team(List<String> devs) async {
    await on('a');
    final s = c.store..ownUnit = 'الفوج التجريبي';
    final y = s.addYear(2027), m = s.addSection(y.id, 'الإدارة'), x = s.addSection(y.id, 'الميرة');
    s.addFolder(m.id, 'التعاميم', '1/1');
    s.addFolder(m.id, 'الإجازات', '1/2');
    s.addFolder(x.id, 'الأرزاق', '4/1');
    await c.commit(registers: s.folders);
    await add('1/1', '1', pages: 2);
    await sync();
    for (final d in devs.skip(1)) {
      await on(d);
      expect((await ArchiveAutoSync.instance.link(c, (await ArchiveAutoSync.instance.peers(c)).firstWhere((p) => !p.me))).error, isNull);
      expect(await ArchiveAutoSync.enabled(), isTrue, reason: 'بعد الربط تعمل وحدها');
    }
  }

  /// المحتوى كما يراه المستخدم: كل كتاب بقسمه وإضبارته وحقوله وصوره بالترتيب.
  Future<List<String>> view() async => [
        for (final d in c.store.docs)
          // المحذوف نهائياً على جهاز يبقى في سلة غيره 30 يوماً، فالمقارنة بما هو في الأضابير
          if (!d.isDeleted) '${c.store.sectionOf(c.store.folderOf(d)).name}/${numberKey(c.store.folderOf(d).number)}/${c.store.folderOf(d).name}|${d.kind.name}|${d.number}|${d.date}|${d.subject}|${d.unit}|${d.status.name}|${d.isDeleted}|${[
            for (final p in d.pages) ArchiveStore.sumOf((await c.store.pageBytes(p, heal: false))!)
          ].join(',')}',
      ]..sort();

  Future<void> settleAll(List<String> devs) async {
    for (var round = 0; round < 6; round++) {
      var busy = false;
      for (final d in devs) {
        await on(d);
        final r = await sync();
        busy = busy || r.merged > 0 || r.uploaded > 0;
      }
      if (!busy) return;
    }
    fail('الأجهزة لا تستقر');
  }

  Future<void> same(List<String> devs, String why) async {
    await on(devs.first);
    final a = await view();
    for (final d in devs.skip(1)) {
      await on(d);
      expect(await view(), a, reason: '$why: $d');
    }
  }

  test('هاتف وحاسبة معاً: قسمان، ثم القسم والإضبارة نفسها، ثم الكتاب نفسه', () async {
    await team(['a', 'b']);
    // ١) كل واحد بقسمه، بلا علم بالآخر
    await add('4/1', '20');
    await on('a');
    await add('1/2', '10', pages: 3);
    // ٢) الإضبارة نفسها في الوقت نفسه
    await add('1/1', '11');
    await on('b');
    await add('1/1', '12', pages: 2);
    await settleAll(['a', 'b']);
    for (final d in ['a', 'b']) {
      await on(d);
      expect({for (final x in c.store.docs) x.number}, {'1', '10', '11', '12', '20'}, reason: d);
      expect([for (final n in ['1', '10', '11', '12', '20']) byDoc(n)!.pages.length], [2, 3, 1, 2, 1]);
      // سجل الترحيل وسجل الأرقام فيهما كتب الجهازين
      for (final n in ['1', '11', '12']) {
        expect(inRegister(c, fol('1/1'), 'موضوع الكتاب رقم $n'), isTrue, reason: '$d: $n');
      }
    }
    await same(['a', 'b'], 'بعد الإضافة');

    // ٣) الكتاب نفسه: الهاتف يضيف مرفقاً، والحاسبة تضيف مرفقاً آخر وتصحح الموضوع
    await on('a');
    await c.store.addAttachments(byDoc('11')!, [pic()]);
    await c.commit();
    await on('b');
    await c.store.addAttachments(byDoc('11')!, [pic()]);
    await c.store.updateDoc(byDoc('11')!, subject: 'الموضوع بعد التصحيح');
    await c.commit(registers: [fol('1/1')]);
    await settleAll(['a', 'b']);
    await on('a');
    expect((byDoc('11')!.pages.length, byDoc('11')!.subject), (3, 'الموضوع بعد التصحيح'), reason: 'المرفقان والتصحيح كلها');
    await same(['a', 'b'], 'المرفقات');

    // ٤) أحدهما يدوّر الصورة والآخر يعدّل الكتاب بعده: الصورة معدّلة والتعديل باقٍ، بلا نسخة مكررة
    final (turned, ext) = await turnBytes((await c.store.pageBytes(byDoc('10')!.pages[0]))!, 2);
    await c.store.replacePage(byDoc('10')!, 0, turned, ext);
    await c.commit();
    await on('b');
    await c.store.updateDoc(byDoc('10')!, subject: 'تعديل لاحق');
    await c.commit();
    await settleAll(['a', 'b']);
    for (final d in ['a', 'b']) {
      await on(d);
      expect((byDoc('10')!.pages.length, byDoc('10')!.subject), (3, 'تعديل لاحق'), reason: d);
      expect(await c.store.pageBytes(byDoc('10')!.pages[0]), turned, reason: '$d: الأولى هي المدوّرة');
    }
    // تراجع عن التدوير بعد وصوله: يصل التراجع أيضاً، ولا تظهر الصورتان معاً
    await on('a');
    final was = ArchiveStore.sumOf((await c.store.pageBytes(byDoc('12')!.pages[0]))!);
    final (t2, e2) = await turnBytes((await c.store.pageBytes(byDoc('12')!.pages[0]))!, 1);
    await c.store.replacePage(byDoc('12')!, 0, t2, e2);
    await c.commit();
    await settleAll(['a', 'b']);
    await on('b');
    expect(await c.store.pageBytes(byDoc('12')!.pages[0]), t2);
    await on('a');
    await c.undo.undo(c.undo.steps.last);
    await c.commit();
    expect(ArchiveStore.sumOf((await c.store.pageBytes(byDoc('12')!.pages[0]))!), was);
    await settleAll(['a', 'b']);
    await on('b');
    expect(byDoc('12')!.pages.length, 2);
    expect(ArchiveStore.sumOf((await c.store.pageBytes(byDoc('12')!.pages[0]))!), was);
    await same(['a', 'b'], 'التراجع');
  });

  test('رقم واحد ويوم واحد: كتابان من وحدتين يبقيان، والكتاب نفسه لا يتكرر، وحذفه النهائي لا يعود', () async {
    await team(['a', 'b']);
    await add('1/1', '5', unit: 'اللواء الثاني', subject: 'طلب تجهيزات');
    await add('1/2', '6', unit: 'مديرية الإدارة', subject: 'نقل منتسب إلى الفوج', pages: 2);
    await on('a');
    await add('1/1', '5', unit: 'قسم الحركات', subject: 'دعوة اجتماع');
    await add('1/2', '6', unit: 'مديرية الادارة', subject: 'نقل المنتسب الى الفوج', pages: 2);
    await settleAll(['a', 'b']);
    for (final d in ['a', 'b']) {
      await on(d);
      expect([for (final x in c.store.docs) if (x.number == '5') x.subject]..sort(), ['دعوة اجتماع', 'طلب تجهيزات'], reason: '$d: لا يضيع أحدهما');
      expect([for (final x in c.store.docs) if (x.number == '6') x].length, 1, reason: '$d: الكتاب نفسه');
    }
    final d = byDoc('6')!;
    c.store.trash(d);
    await c.store.purge(only: d);
    await c.commit();
    await settleAll(['a', 'b']);
    for (final x in ['a', 'b']) {
      await on(x);
      expect(byDoc('6'), isNull, reason: '$x: لا يعود');
    }
  });

  test('الرفع خفيف: الصورة مرة واحدة، وكتاب جديد لا يعيد رفع المشروع، والانقطاع يكمل', () async {
    await team(['a', 'b']);
    await on('a');
    for (var i = 30; i < 50; i++) {
      await add('1/2', '$i');
    }
    // انقطاع الإنترنت في منتصف الصور
    var puts = 0;
    final was = drive.before!;
    drive.before = (r) async {
      await was(r);
      if (r.method == 'PUT' && ++puts > 8) throw const SocketException('انقطع');
    };
    expect((await ArchiveAutoSync.instance.syncNow()).error, isNotNull);
    final got = drive.live.where((x) => !x.name.endsWith('.zip')).length;
    expect(got, inInclusiveRange(8, 12), reason: 'ما وصل قبل الانقطاع');
    drive.before = was;
    sent = 0;
    await sync();
    final pics = [for (final x in drive.live) if (!x.name.endsWith('.zip')) x];
    expect(pics.length, 22, reason: 'كل صورة مرة واحدة');
    expect({for (final x in pics) x.name}.length, 22);
    final one = pics.first.bytes!.length;
    expect(sent < (22 - got) * one * 1.3 + 200000, isTrue, reason: 'لم يُعد ما وصل');
    // كتاب واحد بعدها
    await add('1/2', '60');
    sent = 0;
    await sync();
    final state = drive.live.firstWhere((x) => x.name.startsWith('state-') && x.name.contains('deva'));
    expect(sent, lessThan(state.bytes!.length + one * 1.5), reason: 'صورته والبيانات فقط');
    final f = File('${tmp.path}${sep}s.zip')..writeAsBytesSync(state.bytes!), z = ZipFileReader.open(f);
    expect([for (final i in z.items) if (i.name.endsWith('.jpg')) i.name], isEmpty);
    expect(z.find(picsEntry), isNotNull);
    z.close();
    await settleAll(['a', 'b']);
    await same(['a', 'b'], 'بعد الانقطاع');
    await on('b');
    expect(c.store.docs.length, 22);
  });

  test('صورة حُذفت من Drive: الكتاب ينتظر ولا يُضاف بلا صورته، ثم تُرفع من جديد ويصل كاملاً', () async {
    await team(['a', 'b']);
    await on('a');
    await add('1/1', '70', pages: 2);
    await add('1/1', '71');
    await sync();
    final lost = picKey(ArchiveStore.sumOf((await c.store.pageBytes(byDoc('70')!.pages[1]))!));
    drive.items.removeWhere((x) => x.name.startsWith(lost));
    await on('b');
    final r = await sync();
    expect((byDoc('70'), byDoc('71') != null), (null, true));
    expect('$r', contains('بانتظار اكتمال'));
    // المراجعة اليومية على «أ» تكتشفها
    await on('a');
    for (final f in Directory(tmp.path).listSync(recursive: true).whereType<File>().where((f) => f.path.contains('sync_pics') && f.path.contains('deva'))) {
      f.writeAsStringSync(f.readAsStringSync().replaceFirst(RegExp(r'"at":"[^"]+"'), '"at":"2026-01-01T00:00:00"'));
    }
    await sync();
    expect(drive.live.any((x) => x.name.startsWith(lost)), isTrue);
    await on('b');
    await sync();
    expect(byDoc('70')!.pages.length, 2);
    await settleAll(['a', 'b']);
    await same(['a', 'b'], 'بعد عودتها');
  });

  test('جهاز على الإصدار السابق: حزمته الكاملة تُقرأ، وتُحذف بعد تحديثه', () async {
    await team(['a', 'b']);
    await on('a');
    await add('1/1', '80');
    // ما كان يرفعه 0.3.109
    final pack = await exportArchiveFile(c.store), dir = await drive.client.ensureFolder(syncDriveFolder);
    drive.items.removeWhere((x) => x.name.contains('-deva.zip'));
    await drive.client.uploadFile(dir, 'sync-${RegExp(r'^state-(.+)-devb\.zip$').firstMatch(drive.live.firstWhere((x) => x.name.contains('devb')).name)![1]}-deva.zip', pack);
    await on('b');
    await sync();
    expect(byDoc('80')!.pages.length, 1);
    await on('a');
    await sync();
    expect([for (final x in drive.live) if (x.name.contains('-deva.zip')) x.name.split('-').first], ['state']);
  });

  for (final sd in [1, 2, 3, 4, 5, 6, 7, 8]) {
    test('ثلاثة أجهزة وعمل عشوائي متداخل: لا يضيع كتاب ولا صورة، وكلها تنتهي بالمحتوى نفسه ($sd)', () async {
      const devs = ['a', 'b', 'd'];
      await team(devs);
      final r = Random(sd), made = <String>{'1'}, purged = <String>{}, said = <String, String>{};
      var n = 100;
      // إضبارة جديدة بالرقم نفسه قد تُنشأ في جهازين، واسم يتغير في أحدهما
      const refs = ['1/1', '1/2', '4/1'];
      for (var step = 0; step < 45; step++) {
        await on(devs[r.nextInt(3)]);
        final live = [for (final d in c.store.docs) if (!d.isDeleted) d], d = live.isEmpty ? null : live[r.nextInt(live.length)];
        switch (r.nextInt(14)) {
          case 0 || 1 || 2 || 3:
            final no = '${++n}';
            await add(refs[r.nextInt(3)], no, pages: r.nextInt(3) + 1, date: '2027/01/${10 + r.nextInt(15)}');
            made.add(no);
          case 4 when d != null:
            said[d.number] = 'تعديل $step';
            await c.store.updateDoc(d, subject: 'تعديل $step');
            await c.commit(registers: [c.store.folderOf(d)]);
          case 5 when d != null:
            await c.store.addAttachments(d, [pic()]);
            await c.commit();
          case 6 when d != null && d.pages.isNotEmpty:
            final i = r.nextInt(d.pages.length);
            final (b, e) = await turnBytes((await c.store.pageBytes(d.pages[i]))!, 1 + r.nextInt(3));
            await c.store.replacePage(d, i, b, e);
            await c.commit();
          case 7 when d != null:
            await c.store.updateDoc(d, folder: fol(refs[r.nextInt(3)]));
            await c.commit(registers: c.store.folders);
          case 8 when d != null && r.nextBool():
            c.store.trash(d);
            if (r.nextBool()) {
              await c.store.purge(only: d);
            }
            purged.add(d.number);
            await c.commit(registers: c.store.folders);
          case 9:
            final no = '1/${3 + r.nextInt(3)}';
            if (!c.store.folders.any((f) => numberKey(f.number) == no)) {
              c.store.addFolder(c.store.sections.firstWhere((x) => x.name == 'الإدارة').id, 'جديدة $no', no);
              await c.commit();
            }
            final x = '${++n}';
            await add(no, x, date: '2027/02/0${1 + r.nextInt(8)}');
            made.add(x);
          case 10:
            final f = fol(refs[r.nextInt(3)]);
            await c.store.renameFolder(f, 'اسم $step', f.number);
            await c.commit(registers: c.store.folders);
          default:
            await sync();
        }
      }
      await settleAll(devs);
      await same(devs, 'النهاية');
      final left = {for (final d in c.store.docs) d.number};
      expect(made.difference(left).difference(purged), isEmpty, reason: 'كتاب ضاع بلا حذف');
      for (final dev in devs) {
        await on(dev);
        for (final d in c.store.docs) {
          expect(d.pages.toSet().length, d.pages.length);
          for (final p in d.pages) {
            expect(c.store.pageOk(p, (await c.store.pageBytes(p, heal: false))!), isTrue, reason: '$dev $p');
          }
        }
        // فتح جديد من القرص: كما هو
        final again = await ArchiveStore.open(c.store.root);
        expect({for (final d in again.docs) d.id}, {for (final d in c.store.docs) d.id});
      }
    }, timeout: const Timeout(Duration(minutes: 5)));
  }

  testWidgets('وثيقة مفتوحة وعُدّلت من جهاز آخر: تتحدث وحدها، وما كتبته ولم تحفظه يبقى', (t) async {
    size(t, const Size(412, 915));
    await t.runAsync(() => team(['a', 'b']));
    await t.runAsync(() => c.mirror.stop());
    final d = byDoc('1')!;
    await t.pumpWidget(app(DocScreen(ctx: c, doc: d)));
    await until(t, () => find.text('موضوع الكتاب رقم 1').evaluate().isNotEmpty, 'الوثيقة');
    final boxes = find.byType(TextField);
    String all() => [for (final e in boxes.evaluate()) (e.widget as TextField).controller?.text ?? ''].join('|');
    d.subject = 'عُدّل من الحاسبة';
    ArchiveAutoSync.instance.arrived.value = (n: 1, text: 'وصل');
    await t.pump();
    expect(all(), contains('عُدّل من الحاسبة'));
    expect(find.text('تحدّثت هذه الوثيقة من جهاز آخر'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, 'عُدّل من الحاسبة'), 'أكتب الآن');
    d.subject = 'تعديل ثانٍ';
    ArchiveAutoSync.instance.arrived.value = (n: 2, text: 'وصل');
    await t.pump();
    expect(all(), contains('أكتب الآن'));
    expect(find.textContaining('ما كتبته هنا باقٍ'), findsOneWidget);
    await close(t);
  });
}
