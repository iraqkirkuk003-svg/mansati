import 'package:flutter/material.dart';

/// سطر أحمر يوضح ليش الزر مطفي (null = ما يطلع شي).
class BlockedReason extends StatelessWidget {
  const BlockedReason(this.reason, {super.key});
  final String? reason;

  @override
  Widget build(BuildContext context) {
    if (reason == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Text(
        reason!,
        textAlign: TextAlign.center,
        style: TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.w700, height: 1.5),
      ),
    );
  }
}
