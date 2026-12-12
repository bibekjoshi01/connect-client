import 'package:flutter/material.dart';

import 'app_theme.dart';

/// Shared presentation only: no network, device credential or audio behavior.
class PageContent extends StatelessWidget {
  const PageContent({
    super.key,
    required this.children,
    this.padding = const EdgeInsets.fromLTRB(16, 16, 16, 32),
  });
  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: SingleChildScrollView(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}

class SupportingText extends StatelessWidget {
  const SupportingText(this.text, {super.key, this.center = false});
  final String text;
  final bool center;

  @override
  Widget build(BuildContext context) => Text(
    text,
    textAlign: center ? TextAlign.center : TextAlign.start,
    style: Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
  );
}

InputDecoration textFieldDecoration(
  BuildContext context, {
  required String label,
  String? hint,
  String? helper,
  String? prefix,
}) {
  final colors = Theme.of(context).colorScheme;
  return InputDecoration(
    floatingLabelBehavior: FloatingLabelBehavior.always,
    labelStyle: Theme.of(context).textTheme.titleSmall
        ?.copyWith(color: colors.onSurfaceVariant),
    labelText: label,
    hintText: hint,
    helperText: helper,
    helperMaxLines: 4,
    errorMaxLines: 4,
    prefixText: prefix,
    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
  );
}

/// Shared surface for grouped settings, forms and account details.
class SurfaceCard extends StatelessWidget {
  const SurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: padding, child: child),
  );
}

String initialsFor(String name) {
  final words = name
      .replaceAll('@', '')
      .trim()
      .split(RegExp(r'[\s_.-]+'))
      .where((word) => word.isNotEmpty)
      .toList();
  if (words.isEmpty) return '?';
  final first = words.first.characters.first.toUpperCase();
  return words.length == 1
      ? first
      : '$first${words.last.characters.first.toUpperCase()}';
}

/// Stable tint so a person keeps the same avatar color everywhere.
int avatarTint(String seed) =>
    seed.codeUnits.fold<int>(0, (sum, unit) => (sum * 31 + unit) & 0x7fffffff);

class PersonAvatar extends StatelessWidget {
  const PersonAvatar(this.name, {super.key, this.radius = 22, this.tint});
  final String name;
  final double radius;
  final int? tint;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = AppTheme.avatarColors(
      context,
      tint ?? avatarTint(name),
    );
    return ExcludeSemantics(
      child: CircleAvatar(
        radius: radius,
        backgroundColor: background,
        foregroundColor: foreground,
        child: Text(
          initialsFor(name),
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: radius * .78,
            fontWeight: FontWeight.w600,
            letterSpacing: -.3,
          ),
        ),
      ),
    );
  }
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelSmall
          ?.copyWith(color: Theme.of(context).colorScheme.primary),
    ),
  );
}

void showFeedback(BuildContext context, String text) {
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
  );
}

/// Shared spacing keeps titles aligned across pages.
class PageHeading extends StatelessWidget {
  const PageHeading(this.title, {super.key, this.subtitle});
  final String title;
  final String? subtitle;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.headlineMedium),
        if (subtitle != null) ...[
          const SizedBox(height: 8),
          Text(
            subtitle!,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    ),
  );
}

/// Uses the launcher artwork so the in-app and Android logos match.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 100});
  final double size;
  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * .24),
        boxShadow: [
          BoxShadow(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: .35),
            blurRadius: 40,
            spreadRadius: -8,
            offset: const Offset(0, 18),
          ),
        ],
      ),
      child: Image.asset(
        'assets/images/connect_logo.png',
        width: size,
        height: size,
        excludeFromSemantics: true,
      ),
    );
  }
}

Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const ValueKey('confirm-action'),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(dialogContext).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Search pill with a distinct surface and the account avatar.
class AppSearchBar extends StatelessWidget {
  const AppSearchBar({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    this.avatarName,
    this.onAvatar,
    this.fieldKey,
  });
  final TextEditingController controller;
  final String hint;
  final String? avatarName;
  final ValueChanged<String> onChanged;
  final VoidCallback? onAvatar;
  final Key? fieldKey;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final pill = OutlineInputBorder(
      borderRadius: BorderRadius.circular(28),
      borderSide: colors.brightness == Brightness.light
          ? BorderSide(color: colors.outlineVariant)
          : BorderSide.none,
    );
    return TextField(
      key: fieldKey,
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: hint,
        filled: true,
        fillColor: colors.brightness == Brightness.light
            ? colors.surfaceContainerLow
            : colors.surfaceContainerHigh,
        contentPadding: const EdgeInsets.symmetric(vertical: 17),
        border: pill,
        enabledBorder: pill,
        focusedBorder: pill.copyWith(
          borderSide: BorderSide(color: colors.primary, width: 1.5),
        ),
        prefixIcon: const Padding(
          padding: EdgeInsets.only(left: 18, right: 12),
          child: Icon(Icons.search_rounded, size: 22),
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 52),
        suffixIcon: controller.text.isEmpty && avatarName == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(right: 10),
                child: controller.text.isNotEmpty
                    ? IconButton(
                        tooltip: 'Clear search',
                        onPressed: () {
                          controller.clear();
                          onChanged('');
                        },
                        icon: const Icon(Icons.close_rounded),
                      )
                    : Semantics(
                        button: onAvatar != null,
                        label: 'Account',
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: onAvatar,
                          child: PersonAvatar(avatarName!, radius: 18),
                        ),
                      ),
              ),
        suffixIconConstraints: const BoxConstraints(minHeight: 36),
      ),
    );
  }
}

/// Rounded group card with inset dividers, as used throughout the Figma screens.
class GroupCard extends StatelessWidget {
  const GroupCard({super.key, required this.children, this.indent = 56});
  final List<Widget> children;
  final double indent;
  @override
  Widget build(BuildContext context) => SurfaceCard(
    padding: EdgeInsets.zero,
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) Divider(indent: indent, height: 1),
          children[i],
        ],
      ],
    ),
  );
}

String formatCallTime(DateTime at, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final today = DateTime(current.year, current.month, current.day);
  final day = DateTime(at.year, at.month, at.day);
  final hour = at.hour % 12 == 0 ? 12 : at.hour % 12;
  final time =
      '$hour:${at.minute.toString().padLeft(2, '0')} ${at.hour < 12 ? 'AM' : 'PM'}';
  final diff = today.difference(day).inDays;
  if (diff == 0) return time;
  if (diff == 1) return 'Yesterday';
  if (diff < 7) {
    return const [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ][at.weekday - 1];
  }
  return '${at.day}/${at.month}/${at.year}';
}

String formatTalkTime(int seconds) {
  if (seconds < 60) return '$seconds sec';
  final minutes = seconds ~/ 60;
  if (minutes < 60) return '$minutes min';
  return '${minutes ~/ 60} h ${minutes % 60} min';
}
