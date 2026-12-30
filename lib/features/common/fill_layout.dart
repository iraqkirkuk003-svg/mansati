import 'dart:math' as math;

import 'package:flutter/material.dart';

/// تخطيط «بلا فراغات»: كل سطر ممتلئ بعرضه كله، وإذا كان المحتوى أقصر من الشاشة تكبر الأسطر حتى تملأها.
/// يعمل مع أي عدد من البطاقات، فإضافة أداة أو قسم جديد لا تترك مكاناً فارغاً.

/// يوزّع [n] بطاقة على أسطر متقاربة العدد بحد أقصى [cols] في السطر: 7 على 4 = [4, 3]، و9 على 2 = [2, 2, 2, 2, 1].
List<int> balancedRows(int n, int cols) {
  if (n <= 0) return const [];
  final c = math.max(1, cols), rows = (n / c).ceil(), base = n ~/ rows, extra = n % rows;
  return [for (var r = 0; r < rows; r++) base + (r < extra ? 1 : 0)];
}

/// كم عموداً يتسع في [width] إذا كان أقل عرض للبطاقة [minWidth].
int columnsFor(double width, double minWidth, {double gap = 12, int max = 6, int min = 1}) => ((width + gap) / (minWidth + gap)).floor().clamp(min, max);

/// أسطر ممتلئة من البطاقات. [builder] يستلم رقم البطاقة وعدد بطاقات سطرها (بطاقة وحيدة في السطر تأخذ شكلاً عريضاً).
/// توضع [rows] داخل عمود، وكل سطر يتمدد عمودياً إذا بقيت مساحة (داخل [FillPage]).
List<Widget> fillRows({required int count, required int cols, double gap = 12, required Widget Function(int index, int inRow) builder}) {
  final out = <Widget>[];
  var i = 0;
  final rows = balancedRows(count, cols);
  for (var r = 0; r < rows.length; r++) {
    final n = rows[r];
    if (r > 0) out.add(SizedBox(height: gap));
    out.add(Expanded(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var k = 0; k < n; k++) ...[
          if (k > 0) SizedBox(width: gap),
          Expanded(child: builder(i + k, n)),
        ],
      ]),
    ));
    i += n;
  }
  return out;
}

/// صفحة ارتفاعها الشاشة كاملة على الأقل: العناصر المرنة ([Expanded]) تملأ الباقي، وإذا زاد المحتوى صار تمريراً عادياً.
class FillPage extends StatelessWidget {
  const FillPage({super.key, required this.children, this.padding = const EdgeInsets.all(16), this.scrollKey});
  final List<Widget> children;
  final EdgeInsets padding;
  final Key? scrollKey;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          key: scrollKey,
          padding: padding,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.hasBoundedHeight ? math.max(0, box.maxHeight - padding.vertical) : 0),
            child: IntrinsicHeight(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
          ),
        ),
      );
}

/// لون القسم للكتابة والأيقونات: يفتح قليلاً في الوضع الداكن ويغمق في الفاتح حتى يبقى واضحاً.
Color accentOn(BuildContext context, Color c) => Theme.of(context).brightness == Brightness.dark ? Color.lerp(c, Colors.white, 0.38)! : Color.lerp(c, Colors.black, 0.18)!;

/// أيقونة داخل مربع بلون القسم الخفيف.
class AccentIcon extends StatelessWidget {
  const AccentIcon(this.icon, this.color, {super.key, this.size = 22, this.solid = false});
  final IconData icon;
  final Color color;
  final double size;

  /// معبّأ باللون (للأقسام) بدل الخلفية الخفيفة (للأدوات).
  final bool solid;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: EdgeInsets.all(size * 0.45),
      decoration: BoxDecoration(
        color: solid ? null : color.withValues(alpha: dark ? 0.20 : 0.12),
        gradient: solid ? LinearGradient(colors: [color, Color.lerp(color, Colors.black, 0.2)!], begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd) : null,
        borderRadius: BorderRadius.circular(size * 0.6),
        boxShadow: solid ? [BoxShadow(color: color.withValues(alpha: 0.30), blurRadius: 10, offset: const Offset(0, 4))] : null,
      ),
      child: Icon(icon, size: size, color: solid ? Colors.white : accentOn(context, color)),
    );
  }
}
