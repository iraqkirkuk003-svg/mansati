import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/word/docx_model.dart';
import 'package:nexa/core/word/word_compose.dart';
import 'package:nexa/core/word/word_tools.dart' show docxParaTexts;
import 'package:nexa/features/word_editor/drawing_screen.dart';
import 'package:nexa/features/word_editor/rich_para_controller.dart';
import 'package:nexa/features/word_editor/word_editor_screen.dart';

void main() {
  Future<WordEditorScreenState> open(WidgetTester t) async {
    t.view.physicalSize = const Size(1100, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final bytes = buildComposedDocx(const WDocSpec(blocks: [WPara('السطر الأول'), WPara('السطر الثاني')]));
    await t.pumpWidget(MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: WordEditorScreen(bytes: bytes, name: 'تجربة.docx'))));
    await t.pump();
    return t.state<WordEditorScreenState>(find.byType(WordEditorScreen));
  }

  testWidgets('المحرر: كتابة، تنسيق التحديد، Enter يقسم الفقرة، تراجع', (t) async {
    final s = await open(t);
    expect(t.takeException(), isNull);
    final first = s.blocks.whereType<EPara>().firstWhere((p) => p.text == 'السطر الأول');
    final c = s.ctrl(first);
    await t.tap(find.byWidgetPredicate((w) => w is TextField && w.controller == c));
    await t.pump();
    // كتابة في آخر الفقرة
    c.value = TextEditingValue(text: '${c.text} الجديد', selection: TextSelection.collapsed(offset: c.text.length + 7));
    await t.pump();
    expect(first.text, 'السطر الأول الجديد');
    // تحديد «الأول» وعريض
    final i = first.text.indexOf('الأول');
    c.selectRange(i, i + 5);
    await t.pump();
    if (Scrollable.maybeOf(t.element(find.byKey(const Key('wed_bold')))) case final b?) await b.position.ensureVisible(t.renderObject(find.byKey(const Key('wed_bold'))), alignment: 0.5);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('wed_bold')));
    await t.pump();
    expect(first.segs.firstWhere((x) => x.text == 'الأول').style.bold, isTrue);
    // لون الكتابة
    c.selectRange(i, i + 5);
    if (Scrollable.maybeOf(t.element(find.byKey(const Key('wed_color')))) case final b?) await b.position.ensureVisible(t.renderObject(find.byKey(const Key('wed_color'))), alignment: 0.5);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('wed_color')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('color_C00000')));
    await t.pumpAndSettle();
    expect(first.segs.firstWhere((x) => x.text == 'الأول').style.color, 'C00000');
    // Enter بعد «السطر»
    final n = s.blocks.length;
    final at = first.text.indexOf(' ') + 1;
    c.value = TextEditingValue(text: '$sentinel${first.text.substring(0, at)}\n${first.text.substring(at)}', selection: TextSelection.collapsed(offset: at + 2));
    await t.pump();
    await t.pump();
    expect(s.blocks.length, n + 1);
    expect(first.text, 'السطر ');
    // تراجع
    s.undo();
    await t.pump();
    expect(s.blocks.length, n);
    expect(t.takeException(), isNull);
  });

  testWidgets('إدراج جدول ومربع نص وصفحة جديدة، وحدود الصفحة، والحفظ', (t) async {
    final s = await open(t);
    await t.tap(find.text('إدراج'));
    await t.pumpAndSettle();
    if (Scrollable.maybeOf(t.element(find.byKey(const Key('wed_ins_table')))) case final b?) await b.position.ensureVisible(t.renderObject(find.byKey(const Key('wed_ins_table'))), alignment: 0.5);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('wed_ins_table')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tbl_ok')));
    await t.pumpAndSettle();
    expect(s.blocks.whereType<ETable>().length, 1);
    expect(find.byKey(const Key('cell_1_0')), findsOneWidget);
    if (Scrollable.maybeOf(t.element(find.byKey(const Key('wed_ins_textbox')))) case final b?) await b.position.ensureVisible(t.renderObject(find.byKey(const Key('wed_ins_textbox'))), alignment: 0.5);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('wed_ins_textbox')));
    await t.pumpAndSettle();
    expect(s.blocks.whereType<ETextBox>().length, 1);
    if (Scrollable.maybeOf(t.element(find.byKey(const Key('wed_ins_break')))) case final b?) await b.position.ensureVisible(t.renderObject(find.byKey(const Key('wed_ins_break'))), alignment: 0.5);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('wed_ins_break')));
    await t.pumpAndSettle();
    expect(find.text('  صفحة جديدة  '), findsOneWidget);
    await t.ensureVisible(find.text('تصميم'));
    await t.pumpAndSettle();
    await t.tap(find.text('تصميم'));
    await t.pumpAndSettle();
    if (Scrollable.maybeOf(t.element(find.byKey(const Key('wed_borders')))) case final b?) await b.position.ensureVisible(t.renderObject(find.byKey(const Key('wed_borders'))), alignment: 0.5);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('wed_borders')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('border_on')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('border_double')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('border_ok')));
    await t.pumpAndSettle();
    final bytes = s.buildBytes();
    final again = WordDoc.parse(bytes);
    expect(again.pageBorder?.style, 'double');
    expect(again.blocks.whereType<ETable>().length, 1);
    expect(docxParaTexts(bytes), containsAll(['السطر الأول', 'السطر الثاني']));
    expect(t.takeException(), isNull);
  });

  testWidgets('البحث والاستبدال من الشريط', (t) async {
    final s = await open(t);
    if (Scrollable.maybeOf(t.element(find.byKey(const Key('wed_search')))) case final b?) await b.position.ensureVisible(t.renderObject(find.byKey(const Key('wed_search'))), alignment: 0.5);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('wed_search')));
    await t.pump();
    await t.enterText(find.byKey(const Key('find_field')), 'السطر');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    final count = t.widget<Text>(find.byKey(const Key('find_count'))).data!.replaceAll(RegExp(r'[^0-9٠-٩/]'), '');
    expect(['1/2', '١/٢'], contains(count));
    await t.enterText(find.byKey(const Key('repl_field')), 'البند');
    await t.tap(find.byKey(const Key('repl_all')));
    await t.pumpAndSettle();
    expect(s.blocks.whereType<EPara>().map((p) => p.text), containsAll(['البند الأول', 'البند الثاني']));
  });

  test('الممحاة تمسح الخط الذي تمر عليه فقط', () {
    final strokes = [
      InkStroke(Colors.black, 4, [const Offset(0, 0), const Offset(100, 0)]),
      InkStroke(Colors.red, 4, [const Offset(0, 50), const Offset(100, 50)]),
    ];
    expect(eraseAt(strokes, const Offset(50, 2), 3), 1);
    expect(strokes.single.color, Colors.red);
  });
}
