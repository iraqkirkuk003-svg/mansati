import 'package:flutter/material.dart';

import '../sections.dart';

/// شاشة مؤقتة لكل قسم لحد ما ينبني.
class SectionScreen extends StatelessWidget {
  const SectionScreen({super.key, required this.section});
  final Section section;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(section.title)),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  color: section.color.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(section.icon, size: 56, color: section.color),
              ),
              const SizedBox(height: 20),
              Text(section.title,
                  style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(section.subtitle,
                  textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
              const SizedBox(height: 24),
              Chip(
                avatar: const Icon(Icons.construction_rounded, size: 18),
                label: const Text('قريباً - في التحديث القادم'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
