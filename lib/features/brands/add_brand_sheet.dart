import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/utils/public_links.dart';
import '../../core/widgets/widgets.dart';
import '../business/business_options.dart';
import '../business/business_repository.dart';
import '../business/widgets/slug_field.dart';
import 'brand_logic.dart';
import 'brand_models.dart';
import 'brand_providers.dart';
import 'brand_repository.dart';

/// What the person typed in the add a brand sheet.
class NewBrandDraft {
  const NewBrandDraft({
    required this.name,
    required this.nameBn,
    required this.type,
    required this.slug,
    required this.groupId,
  });

  final String name;
  final String? nameBn;
  final String type;
  final String slug;

  /// The group to put the brand in, or null for none.
  final String? groupId;
}

/// Creates another business for the same owner and moves the dashboard to it, so its setup (logo,
/// branch, hours, first dish) continues exactly like the first one. [groupId] preselects a group.
Future<void> addBrand(BuildContext context, {String? groupId}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final mine = container.read(myBusinessesProvider).valueOrNull ?? MyBusinesses.empty;
  final repository = container.read(businessRepositoryProvider);
  final draft = await showAppSheet<NewBrandDraft>(
    context,
    title: 'Add a brand',
    builder: (sheetContext) => _AddBrandForm(
      groups: [for (final g in mine.groups) if (groupHasRoom(g)) g],
      initialGroupId: groupId,
      checkSlug: (slug) => repository.isSlugAvailable(slug),
    ),
  );
  if (draft == null || !context.mounted) return;

  String? newId;
  var groupFailed = false;
  final ok = await runWithToast(
    context,
    () async {
      // A new brand starts with the currency, time zone and language of the one it is added from.
      final current = container.read(currentBusinessProvider).valueOrNull;
      final created = await repository.create({
        'name_en': draft.name,
        if (draft.nameBn != null) 'name_bn': draft.nameBn,
        'business_type': draft.type,
        'slug': draft.slug,
        'onboarding_step': 0,
        if (current != null) ...{
          'currency': current.currency,
          'timezone': current.timezone,
          'default_language': current.defaultLanguage,
        },
      });
      newId = created.id;
      final group = draft.groupId;
      if (group != null) {
        try {
          await container.read(brandRepositoryProvider).addToGroup(group, created.id);
        } catch (_) {
          groupFailed = true;
        }
      }
      container.invalidate(businessesProvider);
      container.invalidate(branchesProvider);
      container.invalidate(myBusinessesProvider);
      await container.read(businessesProvider.future);
    },
    onError: friendlyError,
    successMessage: 'Brand created. Finish its setup now.',
  );
  final id = newId;
  if (!ok || id == null) return;
  if (groupFailed && context.mounted) {
    showToast(context, 'The brand was created, but it could not be added to the group. Add it from the brands screen.', isError: true);
  }
  await container.read(selectedBusinessIdProvider.notifier).select(id);
  if (context.mounted) context.go(AppRoutes.home);
}

class _AddBrandForm extends StatefulWidget {
  const _AddBrandForm({required this.groups, required this.initialGroupId, required this.checkSlug});

  final List<BrandGroup> groups;
  final String? initialGroupId;
  final Future<bool> Function(String slug) checkSlug;

  @override
  State<_AddBrandForm> createState() => _AddBrandFormState();
}

class _AddBrandFormState extends State<_AddBrandForm> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _nameBn = TextEditingController();
  final _slug = TextEditingController();
  String _type = 'restaurant';
  String _group = '';
  String _autoSlug = '';
  SlugStatus _slugStatus = SlugStatus.idle;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialGroupId;
    if (initial != null && widget.groups.any((g) => g.id == initial)) _group = initial;
    _name.addListener(_syncSlug);
  }

  @override
  void dispose() {
    _name.removeListener(_syncSlug);
    _name.dispose();
    _nameBn.dispose();
    _slug.dispose();
    super.dispose();
  }

  /// Fills the link name from the brand name until the person edits it.
  void _syncSlug() {
    final current = _slug.text.trim();
    if (current.isNotEmpty && current != _autoSlug) return;
    final next = suggestBrandSlug(_name.text);
    _autoSlug = next;
    if (_slug.text != next) _slug.text = next;
  }

  void _submit() {
    if (!(_form.currentState?.validate() ?? false)) return;
    if (_slugStatus != SlugStatus.available) {
      showToast(context, 'Choose a menu link that is available.', isError: true);
      return;
    }
    final bn = _nameBn.text.trim();
    Navigator.of(context).pop(
      NewBrandDraft(
        name: _name.text.trim(),
        nameBn: bn.isEmpty ? null : bn,
        type: _type,
        slug: _slug.text.trim(),
        groupId: _group.isEmpty ? null : _group,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.xl),
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Each brand has its own menu, branches, staff, offers and settings. Nothing is shared between brands '
              'unless you put them in a group to see their numbers side by side.',
              style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
            ),
            const SizedBox(height: Sp.lg),
            FormSection(
              children: [
                AppTextField(
                  label: 'Brand name',
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  maxLength: 120,
                  validator: brandNameError,
                ),
                AppTextField(
                  label: 'Name in Bangla',
                  controller: _nameBn,
                  optional: true,
                  maxLength: 120,
                ),
                SelectField<String>(
                  label: 'Business type',
                  options: businessTypeOptions,
                  value: _type,
                  onChanged: (v) => setState(() => _type = v ?? _type),
                ),
                SlugField(
                  controller: _slug,
                  label: 'Menu link',
                  linkPrefix: PublicLinks.businessMenu(''),
                  check: widget.checkSlug,
                  onStatusChanged: (status) => _slugStatus = status,
                ),
                if (widget.groups.isNotEmpty)
                  SelectField<String>(
                    label: 'Group',
                    optional: true,
                    options: [
                      const SelectOption(value: '', label: 'No group'),
                      for (final g in widget.groups) SelectOption(value: g.id, label: g.name),
                    ],
                    value: _group,
                    onChanged: (v) => setState(() => _group = v ?? ''),
                  ),
              ],
            ),
            const SizedBox(height: Sp.lg),
            AppButton(label: 'Create brand', icon: Icons.add_business_outlined, expand: true, onPressed: _submit),
          ],
        ),
      ),
    );
  }
}
