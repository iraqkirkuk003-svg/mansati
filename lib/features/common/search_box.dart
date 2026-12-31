import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show TextInputFormatter;

import '../../surfaces.dart';

/// خانة البحث في كل البرنامج بشكل واحد بارز: صف بيضوي بحافة ملوّنة (ذهبية بالشكل الفحمي)، عدسة داخل دائرة،
/// تلميح بسطر واحد لا ينزل ولا ينقطع، وزر مسح يظهر عند الكتابة.
class SearchBox extends StatefulWidget {
  const SearchBox({
    super.key,
    required this.hint,
    this.fieldKey,
    this.controller,
    this.onChanged,
    this.onSubmitted,
    this.onGo,
    this.goKey,
    this.autofocus = false,
    this.count,
    this.compact = false,
    this.keyboardType,
    this.formatters,
  });

  final String hint;

  /// مفتاح خانة الكتابة نفسها.
  final Key? fieldKey, goKey;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged, onSubmitted;

  /// زر «ابحث» (للبحث الذي لا يبدأ وحده أثناء الكتابة).
  final VoidCallback? onGo;
  final bool autofocus;

  /// عدد النتائج، يظهر في نهاية الخانة أثناء البحث.
  final String? count;
  final bool compact;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? formatters;

  @override
  State<SearchBox> createState() => _SearchBoxState();
}

class _SearchBoxState extends State<SearchBox> {
  TextEditingController? _own;
  final _focus = FocusNode();
  TextEditingController get _c => widget.controller ?? (_own ??= TextEditingController());

  @override
  void initState() {
    super.initState();
    _focus.addListener(_tick);
    _c.addListener(_tick);
  }

  @override
  void didUpdateWidget(SearchBox old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      (old.controller ?? _own)?.removeListener(_tick);
      _c.addListener(_tick);
    }
  }

  @override
  void dispose() {
    _c.removeListener(_tick);
    _own?.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool _was = false;
  void _tick() {
    final now = _c.text.isNotEmpty;
    if (mounted && (now != _was || !_focus.hasFocus || _focus.hasFocus != _lit)) {
      setState(() {
        _was = now;
        _lit = _focus.hasFocus;
      });
    }
  }

  bool _lit = false;

  void _clear() {
    _c.clear();
    widget.onChanged?.call('');
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final sf = Surfaces.of(context);
    final cs = Theme.of(context).colorScheme;
    final accent = sf.gold ? goldLine : cs.primary;
    final h = widget.compact ? 44.0 : 54.0;
    final dot = widget.compact ? 30.0 : 38.0;
    final base = sf.rowBox(h / 2);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      constraints: BoxConstraints(minHeight: h),
      padding: const EdgeInsetsDirectional.fromSTEB(8, 0, 4, 0),
      decoration: base.copyWith(
        border: Border.all(color: accent.withValues(alpha: _lit ? 1 : 0.75), width: _lit ? 2.2 : 1.6),
        boxShadow: [
          BoxShadow(color: accent.withValues(alpha: _lit ? 0.38 : 0.20), blurRadius: _lit ? 14 : 8, offset: const Offset(0, 2)),
        ],
      ),
      child: Row(children: [
        Container(
          width: dot,
          height: dot,
          decoration: sf.gold
              ? BoxDecoration(shape: BoxShape.circle, gradient: Surfaces.vertical(const [Color(0xFFFFDC8B), Color(0xFFE2A93B)]))
              : BoxDecoration(shape: BoxShape.circle, color: cs.primary),
          child: Icon(Icons.search_rounded, size: dot * 0.62, color: sf.gold ? const Color(0xFF17130A) : cs.onPrimary),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Stack(alignment: AlignmentDirectional.centerStart, children: [
            // التلميح نفسه يصغر قليلاً إذا ضاقت الشاشة، ولا ينقطع ولا ينزل على سطرين
            if (_c.text.isEmpty)
              IgnorePointer(
                child: ExcludeSemantics(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(widget.hint, maxLines: 1, style: TextStyle(color: sf.onRowSoft, fontSize: 15)),
                  ),
                ),
              ),
            Semantics(
              label: widget.hint,
              child: TextField(
                key: widget.fieldKey,
                controller: _c,
                focusNode: _focus,
                autofocus: widget.autofocus,
                keyboardType: widget.keyboardType,
                inputFormatters: widget.formatters,
                textInputAction: TextInputAction.search,
                style: TextStyle(color: sf.onRow, fontWeight: FontWeight.w600, fontSize: 15.5),
                cursorColor: accent,
                decoration: const InputDecoration(
                  filled: false,
                  isDense: true,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(vertical: 10),
                ),
                onChanged: widget.onChanged,
                onSubmitted: widget.onSubmitted,
              ),
            ),
          ]),
        ),
        if (widget.count != null && _c.text.isNotEmpty)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 6),
            child: Text(widget.count!, style: TextStyle(color: sf.onRowSoft, fontSize: 12.5, fontWeight: FontWeight.w700)),
          ),
        if (_c.text.isNotEmpty)
          IconButton(tooltip: 'مسح البحث', visualDensity: VisualDensity.compact, icon: Icon(Icons.close_rounded, size: 20, color: sf.onRowSoft), onPressed: _clear)
        else
          const SizedBox(width: 10),
        if (widget.onGo != null)
          IconButton(key: widget.goKey, tooltip: 'ابحث', icon: Icon(Icons.arrow_forward_rounded, color: cs.primary), onPressed: widget.onGo),
      ]),
    );
  }
}
