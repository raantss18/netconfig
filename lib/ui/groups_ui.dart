import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/core/groups.dart';
import 'package:netconfig/core/messages.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/text.dart';
import 'package:netconfig/ui/common.dart';
import 'package:netconfig/ui/message_dialog.dart';

IconData groupIcon(GroupKind k) => switch (k) {
  GroupKind.family => Icons.family_restroom,
  GroupKind.service => Icons.work_outline,
  GroupKind.room => Icons.meeting_room_outlined,
  GroupKind.client => Icons.person_outline,
  GroupKind.other => Icons.label_outline,
};

/// Color of a group: the same palette as the subnets, 8 colors.
Color groupColor(DeviceGroup g) =>
    subnetColors[g.colorIndex.clamp(0, subnetColors.length - 1)];

/// List of the groups, to create, edit and delete them.
class GroupsDialog extends StatelessWidget {
  const GroupsDialog({super.key});

  static Future<void> show(BuildContext context) => showDialog<void>(
    context: context,
    builder: (_) => BlocProvider.value(
      value: context.read<NetCubit>(),
      child: const GroupsDialog(),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<NetCubit, NetState>(
      builder: (context, s) {
        final cubit = context.read<NetCubit>();
        final groups = sortedGroups(s.data.groups);
        return AlertDialog(
          title: const Text('Groupes'),
          content: SizedBox(
            width: 480,
            child: groups.isEmpty
                ? const Text(
                    'Aucun groupe. Un groupe sert à trier et filtrer les '
                    'appareils (famille, service, client…).',
                  )
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final g in groups)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            groupIcon(g.kind),
                            color: groupColor(g),
                          ),
                          title: Text(g.name),
                          subtitle: Text(
                            '${g.kind.label} · '
                            '${g.memberIds.length} appareil(s)',
                          ),
                          onTap: () => GroupDialog.show(context, group: g),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Message au groupe',
                                icon: const Icon(Icons.message_outlined),
                                onPressed: s.busy != null
                                    ? null
                                    : () => MessageDialog.show(
                                        context,
                                        MessageTarget.group(g),
                                      ),
                              ),
                              IconButton(
                                tooltip: 'Supprimer',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () async {
                                  final ok = await confirm(
                                    context,
                                    title: 'Supprimer ${g.name} ?',
                                    message:
                                        'Le groupe disparaît ; ses appareils '
                                        'restent dans le réseau.',
                                    action: 'Supprimer',
                                    danger: true,
                                  );
                                  if (ok) await cubit.deleteGroup(g.id);
                                },
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton.icon(
              onPressed: validateGroupCount(s.data.groups.length) != null
                  ? null
                  : () => GroupDialog.show(context),
              icon: const Icon(Icons.add),
              label: const Text('Nouveau groupe'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Fermer'),
            ),
          ],
        );
      },
    );
  }
}

/// Creates or edits a group. Returns the id of the saved group.
class GroupDialog extends StatefulWidget {
  const GroupDialog({this.group, this.members = const {}, super.key});
  final DeviceGroup? group;

  /// Members of a new group.
  final Set<String> members;

  static Future<String?> show(
    BuildContext context, {
    DeviceGroup? group,
    Set<String> members = const {},
  }) => showDialog<String>(
    context: context,
    builder: (_) => BlocProvider.value(
      value: context.read<NetCubit>(),
      child: GroupDialog(group: group, members: members),
    ),
  );

  @override
  State<GroupDialog> createState() => _GroupDialogState();
}

class _GroupDialogState extends State<GroupDialog> {
  late final _name = TextEditingController(text: widget.group?.name ?? '');
  late final _notes = TextEditingController(text: widget.group?.notes ?? '');
  late GroupKind _kind = widget.group?.kind ?? GroupKind.other;
  late int _color = widget.group?.colorIndex ?? 0;
  late final String _id = widget.group?.id ?? newId();
  String? _error;

  /// True while [_submit] awaits the save: a second tap must not pop the
  /// route underneath this dialog.
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    setState(() => _saving = true);
    final cubit = context.read<NetCubit>();
    final error = await cubit.saveGroup(
      DeviceGroup(
        id: _id,
        name: _name.text,
        kind: _kind,
        colorIndex: _color,
        notes: _notes.text,
        memberIds: {...?widget.group?.memberIds, ...widget.members},
      ),
    );
    if (!mounted) return;
    if (error != null) {
      setState(() {
        _error = error;
        _saving = false;
      });
      return;
    }
    Navigator.pop(context, _id);
  }

  @override
  Widget build(BuildContext context) {
    final groups = context.read<NetCubit>().state.data.groups;
    final nameError = validateGroupName(_name.text, groups, selfId: _id);
    final countError = widget.group == null
        ? validateGroupCount(groups.length)
        : null;
    final length = runeLength(cleanGroupName(_name.text));
    final t = Theme.of(context);
    return AlertDialog(
      title: Text(
        widget.group == null ? 'Nouveau groupe' : 'Modifier le groupe',
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('group-name'),
                controller: _name,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'Nom',
                  counterText: '$length/$maxGroupNameLength',
                  errorText: _name.text.isEmpty
                      ? null
                      : (nameError ?? countError ?? _error),
                ),
                onChanged: (_) => setState(() => _error = null),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<GroupKind>(
                initialValue: _kind,
                decoration: const InputDecoration(labelText: 'Type'),
                items: [
                  for (final k in GroupKind.values)
                    DropdownMenuItem(
                      value: k,
                      child: Row(
                        children: [
                          Icon(groupIcon(k), size: 18),
                          const SizedBox(width: 8),
                          Text(k.label),
                        ],
                      ),
                    ),
                ],
                onChanged: (k) => setState(() => _kind = k ?? _kind),
              ),
              const SizedBox(height: 12),
              Text('Couleur', style: t.textTheme.labelMedium),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < groupColorCount; i++)
                    Semantics(
                      button: true,
                      selected: i == _color,
                      label: 'Couleur ${i + 1}',
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => setState(() => _color = i),
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: subnetColors[i],
                            shape: BoxShape.circle,
                            border: i == _color
                                ? Border.all(
                                    color: t.colorScheme.onSurface,
                                    width: 3,
                                  )
                                : null,
                          ),
                          child: i == _color
                              ? const Icon(
                                  Icons.check,
                                  size: 18,
                                  color: Colors.white,
                                )
                              : null,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _notes,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Notes'),
              ),
              const SizedBox(height: 10),
              Text(
                'Un groupe sert à trier et filtrer : il ne change ni la '
                'configuration ni l’adresse IP des appareils.',
                style: t.textTheme.bodySmall?.copyWith(
                  color: t.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: nameError != null || countError != null || _saving
              ? null
              : _submit,
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}

/// Picks one group, or creates one with « Nouveau groupe… » (members
/// none). Returns the group id; [only] limits the choice.
class GroupPickerDialog extends StatelessWidget {
  const GroupPickerDialog({
    required this.title,
    this.only,
    this.allowNew = true,
    super.key,
  });
  final String title;
  final Set<String>? only;
  final bool allowNew;

  static Future<String?> show(
    BuildContext context, {
    required String title,
    Set<String>? only,
    bool allowNew = true,
  }) => showDialog<String>(
    context: context,
    builder: (_) => BlocProvider.value(
      value: context.read<NetCubit>(),
      child: GroupPickerDialog(title: title, only: only, allowNew: allowNew),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = context.read<NetCubit>().state;
    final groups = sortedGroups(
      s.data.groups.where((g) => only?.contains(g.id) ?? true).toList(),
    );
    return SimpleDialog(
      title: Text(title),
      children: [
        for (final g in groups)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, g.id),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(groupIcon(g.kind), color: groupColor(g)),
              title: Text(g.name),
            ),
          ),
        if (allowNew && validateGroupCount(s.data.groups.length) == null)
          SimpleDialogOption(
            onPressed: () async {
              final id = await GroupDialog.show(context);
              if (id != null && context.mounted) Navigator.pop(context, id);
            },
            child: const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.add),
              title: Text('Nouveau groupe…'),
            ),
          ),
      ],
    );
  }
}

/// Row of group filters under the header of the network page.
class GroupFilterBar extends StatelessWidget {
  const GroupFilterBar({
    required this.filter,
    required this.onChanged,
    this.onSelect,
    super.key,
  });

  /// Selected group ids, and [noGroupKey] for « Sans groupe ».
  final Set<String> filter;
  final ValueChanged<Set<String>> onChanged;

  /// Enters the selection mode; null hides the button (map view).
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<NetCubit>().state;
    final groups = sortedGroups(s.data.groups);
    if (groups.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
        child: Align(
          alignment: Alignment.centerLeft,
          child: ActionChip(
            avatar: const Icon(Icons.add, size: 18),
            label: const Text('Créer un groupe'),
            onPressed: () => GroupDialog.show(context),
          ),
        ),
      );
    }
    void toggle(String key, {required bool on}) =>
        onChanged(on ? {...filter, key} : ({...filter}..remove(key)));
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 8, 6),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  ChoiceChip(
                    label: const Text('Tous'),
                    selected: filter.isEmpty,
                    onSelected: (_) => onChanged({}),
                  ),
                  for (final g in groups) ...[
                    const SizedBox(width: 6),
                    FilterChip(
                      key: ValueKey('group-chip-${g.id}'),
                      avatar: Icon(
                        groupIcon(g.kind),
                        size: 18,
                        color: groupColor(g),
                      ),
                      label: Text('${g.name} (${g.memberIds.length})'),
                      selected: filter.contains(g.id),
                      onSelected: (on) => toggle(g.id, on: on),
                    ),
                  ],
                  const SizedBox(width: 6),
                  FilterChip(
                    key: const ValueKey('group-chip-$noGroupKey'),
                    label: const Text('Sans groupe'),
                    selected: filter.contains(noGroupKey),
                    onSelected: (on) => toggle(noGroupKey, on: on),
                  ),
                ],
              ),
            ),
          ),
          if (onSelect != null)
            IconButton(
              tooltip: 'Sélectionner',
              icon: const Icon(Icons.checklist),
              onPressed: onSelect,
            ),
          IconButton(
            tooltip: 'Gérer les groupes',
            icon: const Icon(Icons.edit_note),
            onPressed: () => GroupsDialog.show(context),
          ),
        ],
      ),
    );
  }
}

/// Colored dots of the groups of a device (3 at most, then « +n »).
class GroupDots extends StatelessWidget {
  const GroupDots({required this.groups, super.key});
  final List<DeviceGroup> groups;

  @override
  Widget build(BuildContext context) {
    if (groups.isEmpty) return const SizedBox.shrink();
    final t = Theme.of(context);
    return Tooltip(
      message: 'Groupes : ${groups.map((g) => g.name).join(', ')}',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final g in groups.take(3))
            Container(
              width: 8,
              height: 8,
              margin: const EdgeInsets.only(right: 3),
              decoration: BoxDecoration(
                color: groupColor(g),
                shape: BoxShape.circle,
              ),
            ),
          if (groups.length > 3)
            Text(
              '+${groups.length - 3}',
              style: t.textTheme.labelSmall?.copyWith(
                color: t.colorScheme.onSurfaceVariant,
              ),
            ),
          const SizedBox(width: 6),
        ],
      ),
    );
  }
}
