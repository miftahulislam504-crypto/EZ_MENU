import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import '../../core/widgets/widgets.dart';
import 'add_brand_sheet.dart';
import 'brand_actions.dart';
import 'brand_logic.dart';
import 'brand_models.dart';
import 'brand_providers.dart';
import 'brand_widgets.dart';
import 'brands_screen.dart';

/// The sheet that lists every business of the person, grouped, with a way to open the brands screen.
Future<void> showBrandSwitcher(BuildContext context) {
  return showAppSheet<void>(
    context,
    title: 'Switch brand',
    builder: (sheetContext) => _SwitcherBody(parentContext: context),
  );
}

class _SwitcherBody extends ConsumerWidget {
  const _SwitcherBody({required this.parentContext});

  /// The screen that opened the sheet. It is used after the sheet closes.
  final BuildContext parentContext;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(myBusinessesProvider);
    final currentId = ref.watch(currentBusinessIdProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.xl),
      child: AsyncValueView<MyBusinesses>(
        value: async,
        onRetry: () => ref.invalidate(myBusinessesProvider),
        loading: const Padding(padding: EdgeInsets.all(Sp.lg), child: SkeletonBox(height: 120, radius: 16)),
        data: (data) {
          final sections = brandSections(data);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final section in sections) ...[
                ListGroup(
                  title: section.title,
                  children: [
                    for (final b in section.brands)
                      ListRow(
                        title: b.name,
                        subtitle: _line(b),
                        leading: BrandAvatar(name: b.name, logoUrl: b.logoUrl, colorHex: b.brandColor),
                        trailing: b.id == currentId
                            ? const StatusPill('Current', tone: PillTone.success)
                            : const Icon(Icons.chevron_right_rounded),
                        onTap: () async {
                          Navigator.of(context).pop();
                          if (parentContext.mounted) await switchToBrand(parentContext, b.id);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: Sp.md),
              ],
              AppButton(
                label: 'Manage brands',
                kind: AppButtonKind.text,
                icon: Icons.tune_rounded,
                onPressed: () {
                  Navigator.of(context).pop();
                  if (parentContext.mounted) {
                    Navigator.of(parentContext).push<void>(MaterialPageRoute<void>(builder: (_) => const BrandsScreen()));
                  }
                },
              ),
              if (ownedBrands(data).isNotEmpty)
                AppButton(
                  label: 'Add a brand',
                  kind: AppButtonKind.text,
                  icon: Icons.add_business_outlined,
                  onPressed: () {
                    Navigator.of(context).pop();
                    if (parentContext.mounted) addBrand(parentContext);
                  },
                ),
            ],
          );
        },
      ),
    );
  }

  String _line(MyBusiness b) {
    final today = todayLine(b);
    final base = brandSubtitle(b);
    return today.isEmpty ? base : '$base\n$today';
  }
}

/// Shows which business the dashboard works on and lets the person switch. It only appears for a
/// person who belongs to more than one business, so nothing changes for everyone else.
class BrandSwitcherChip extends ConsumerWidget {
  const BrandSwitcherChip({super.key, this.expand = false});

  /// Fills the available width, for a navigation rail.
  final bool expand;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final business = ref.watch(currentBusinessProvider).valueOrNull;
    final mine = ref.watch(myBusinessesProvider).valueOrNull;
    if (business == null || mine == null || mine.businesses.length < 2) return const SizedBox.shrink();
    final palette = context.palette;
    final chip = Container(
      constraints: const BoxConstraints(maxWidth: 260),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.control),
        border: Border.all(color: palette.line),
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: [
          BrandAvatar(name: business.name, logoUrl: business.logoUrl, colorHex: business.brandColor, size: 22),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              business.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.textStyles.labelLarge,
            ),
          ),
          const SizedBox(width: 4),
          Icon(Icons.unfold_more_rounded, size: 18, color: palette.muted),
        ],
      ),
    );
    return Semantics(
      button: true,
      label: 'Switch brand, current ${business.name}',
      child: InkWell(
        borderRadius: BorderRadius.circular(Rad.control),
        onTap: () => showBrandSwitcher(context),
        child: chip,
      ),
    );
  }
}

/// A text button for screens where the person is stuck with one business, such as the setup of a
/// brand that was just added: it leads back to another brand. Hidden with a single business.
class SwitchBrandButton extends ConsumerWidget {
  const SwitchBrandButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mine = ref.watch(myBusinessesProvider).valueOrNull;
    if (mine == null || mine.businesses.length < 2) return const SizedBox.shrink();
    return TextButton(
      onPressed: () => showBrandSwitcher(context),
      child: const Text('Switch brand'),
    );
  }
}
