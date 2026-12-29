import 'package:flutter/material.dart';

import '../app_state.dart';

/// شاشة الترحيب: تطلع أول مرة فقط، وتعرّف بأقسام نيكسا بأربع صفحات قصيرة.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});
  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _Page {
  const _Page(this.icon, this.title, this.lines);
  final IconData icon;
  final String title;
  final List<String> lines;
}

const _pages = [
  _Page(Icons.auto_awesome_rounded, 'أهلاً بك في نيكسا', [
    'برنامجك الشخصي لكل ما يخص الملفات، على الهاتف واللابتوب.',
    'كل شيء يُعالَج على جهازك، ولا يُرسل أي ملف إلا إذا استخدمتَ الذكاء الاصطناعي بنفسك.',
  ]),
  _Page(Icons.folder_copy_rounded, 'الملفات', [
    'ملفاتي: افتح وعدّل واطبع PDF ووورد وإكسل وبوربوينت والصور.',
    'التحويل: من أي صيغة إلى أي صيغة، مع الحفاظ على الاتجاه من اليمين إلى اليسار.',
    'الصور: امسح أي كتابة أو شيء من الصورة بالفرشاة، وصوّر الورق كأنه مسح ضوئي.',
  ]),
  _Page(Icons.fact_check_rounded, 'التدقيق والذكاء', [
    'المدقق الذكي: قارن ملفاتك بمرجع (ملف أو صور)، وصحّح الفروقات مع تظليلها، والتنسيق يبقى كما هو.',
    'سجل العمليات: كل تصحيح محفوظ، ويمكنك التراجع عنه.',
    'الترجمة واستخراج الجداول من الصور بالذكاء الاصطناعي.',
  ]),
  _Page(Icons.verified_user_rounded, 'المستمسكات والأمان', [
    'المستمسكات: امسح البطاقة واطبعها بقياسها الحقيقي.',
    'قفل البرنامج برمز أو بالبصمة من الإعدادات ← "القفل والأمان".',
    'من الإعدادات ← الحساب: النسخ إلى Google Drive، والنقل بين الهاتف واللابتوب بالواي فاي.',
  ]),
];

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _ctrl = PageController();
  int _i = 0;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _done() => AppScope.read(context).finishOnboarding();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final last = _i == _pages.length - 1;
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(key: const Key('onb_skip'), onPressed: _done, child: const Text('تخطٍّ')),
          ),
          Expanded(
            child: PageView.builder(
              controller: _ctrl,
              itemCount: _pages.length,
              onPageChanged: (i) => setState(() => _i = i),
              itemBuilder: (context, i) {
                final p = _pages[i];
                return Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Container(
                          padding: const EdgeInsets.all(26),
                          decoration: BoxDecoration(color: cs.primaryContainer, shape: BoxShape.circle),
                          child: Icon(p.icon, size: 56, color: cs.onPrimaryContainer),
                        ),
                        const SizedBox(height: 22),
                        Text(p.title,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 16),
                        for (final l in p.lines)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Text(l, textAlign: TextAlign.center, style: const TextStyle(height: 1.7, fontSize: 15.5)),
                          ),
                      ]),
                    ),
                  ),
                );
              },
            ),
          ),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var k = 0; k < _pages.length; k++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                margin: const EdgeInsets.all(4),
                width: k == _i ? 22 : 8,
                height: 8,
                decoration: BoxDecoration(
                  color: k == _i ? cs.primary : cs.outlineVariant,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('onb_next'),
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                onPressed: last
                    ? _done
                    : () => _ctrl.nextPage(duration: const Duration(milliseconds: 280), curve: Curves.easeOut),
                child: Text(last ? 'ابدأ' : 'التالي'),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text('تطوير Abbas', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          ),
        ]),
      ),
    );
  }
}
