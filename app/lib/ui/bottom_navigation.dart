import 'package:flutter/material.dart';

/// Floating navigation with each icon and label sharing a selected capsule.
class ConnectBottomNavigation extends StatelessWidget {
  const ConnectBottomNavigation({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
  }) : assert(selectedIndex >= 0 && selectedIndex < 4);

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  static const _items = [
    ('Keypad', Icons.dialpad_rounded, Icons.dialpad_rounded, 'keypad-tab'),
    ('Recents', Icons.call_outlined, Icons.call_rounded, 'recents-tab'),
    (
      'Contacts',
      Icons.person_outline_rounded,
      Icons.person_rounded,
      'contacts-tab',
    ),
    ('Settings', Icons.settings_outlined, Icons.settings_rounded, 'home-tab'),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Material(
              color: colors.surfaceContainerLow,
              shape: StadiumBorder(
                side: BorderSide(
                  color: colors.outlineVariant.withValues(alpha: .6),
                  width: .5,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: SizedBox(
                  height: 68,
                  child: Semantics(
                    container: true,
                    explicitChildNodes: true,
                    label: 'Main Navigation',
                    child: Row(
                      children: [
                        for (final (index, item) in _items.indexed)
                          Expanded(
                            child: _NavigationItem(
                              key: ValueKey(item.$4),
                              label: item.$1,
                              icon: item.$2,
                              selectedIcon: item.$3,
                              selected: index == selectedIndex,
                              onTap: () => onSelected(index),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavigationItem extends StatelessWidget {
  const _NavigationItem({
    super.key,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon, selectedIcon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final still = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: label,
      button: true,
      selected: selected,
      onTap: onTap,
      child: ExcludeSemantics(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: selected ? 1 : 0, end: selected ? 1 : 0),
          duration: still ? Duration.zero : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          builder: (context, progress, _) {
            final foreground = Color.lerp(
              colors.onSurfaceVariant,
              colors.primary,
              progress,
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                Transform.scale(
                  scale: .65 + .35 * progress,
                  child: Opacity(
                    opacity: progress,
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        color: colors.primaryContainer,
                        shape: const StadiumBorder(),
                      ),
                    ),
                  ),
                ),
                // The ink is above the selected background so taps stay visible.
                Material(
                  type: MaterialType.transparency,
                  shape: const StadiumBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    customBorder: const StadiumBorder(),
                    splashFactory: still
                        ? NoSplash.splashFactory
                        : InkRipple.splashFactory,
                    splashColor: colors.primary.withValues(alpha: .14),
                    highlightColor: Colors.transparent,
                    hoverColor: colors.primary.withValues(alpha: .04),
                    focusColor: colors.primary.withValues(alpha: .10),
                    onTap: onTap,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 8,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            selected ? selectedIcon : icon,
                            size: 24,
                            color: foreground,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: foreground,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
