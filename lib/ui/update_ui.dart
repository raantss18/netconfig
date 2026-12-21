import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/core/version.dart';
import 'package:netconfig/ui/device_sheet.dart';
import 'package:netconfig/update/updater.dart';

const _site = 'https://raantss18.github.io/netconfig/';

/// Shown above every page while an update is available or in progress.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<UpdateCubit, UpdateState>(
      builder: (context, s) {
        final cubit = context.read<UpdateCubit>();
        final p = s.published;
        switch (s.phase) {
          case UpdatePhase.available when p != null:
            final notes = p.notes['fr'] ?? p.notes['en'] ?? '';
            return MaterialBanner(
              leading: const Icon(Icons.system_update_alt),
              content: Text(
                [
                  'Nouvelle version ${p.version} disponible.',
                  if (s.message != null) s.message! else notes,
                ].join(' '),
              ),
              actions: [
                if (cubit.canSelfUpdate)
                  FilledButton(
                    onPressed: () => unawaited(cubit.install()),
                    child: const Text('Mettre à jour'),
                  )
                else
                  TextButton(
                    onPressed: () => openWeb(context, _site),
                    child: const Text('Télécharger'),
                  ),
              ],
            );
          case UpdatePhase.downloading:
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LinearProgressIndicator(value: s.progress),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    'Téléchargement de la mise à jour… '
                    '${(s.progress * 100).round()} %',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
              ],
            );
          case UpdatePhase.restartNeeded:
            return MaterialBanner(
              leading: const Icon(Icons.check_circle_outline),
              content: const Text(
                'Mise à jour installée. Redémarrez netconfig pour l’utiliser.',
              ),
              actions: [
                FilledButton(
                  onPressed: () => unawaited(cubit.restart()),
                  child: const Text('Redémarrer'),
                ),
              ],
            );
          case UpdatePhase.installing:
            return const MaterialBanner(
              leading: Icon(Icons.install_mobile),
              content: Text(
                'Confirmez l’installation dans la fenêtre d’Android.',
              ),
              actions: [SizedBox.shrink()],
            );
          case UpdatePhase.failed when s.published != null:
            return MaterialBanner(
              leading: const Icon(Icons.error_outline),
              content: Text(s.message ?? 'La mise à jour a échoué.'),
              actions: [
                TextButton(
                  onPressed: () => unawaited(cubit.install()),
                  child: const Text('Réessayer'),
                ),
              ],
            );
          case _:
            return const SizedBox.shrink();
        }
      },
    );
  }
}

/// Version, update preference and manual check.
class AboutSheet extends StatelessWidget {
  const AboutSheet({super.key});

  static Future<void> show(BuildContext context) => showDialog<void>(
    context: context,
    builder: (_) => BlocProvider.value(
      value: context.read<UpdateCubit>(),
      child: const AboutSheet(),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return BlocBuilder<UpdateCubit, UpdateState>(
      builder: (context, s) {
        final cubit = context.read<UpdateCubit>();
        final status = switch (s.phase) {
          UpdatePhase.checking => 'Recherche en cours…',
          UpdatePhase.upToDate => 'netconfig est à jour.',
          UpdatePhase.available =>
            'Version ${s.published?.version} disponible.',
          UpdatePhase.downloading => 'Téléchargement en cours…',
          UpdatePhase.installing => 'Installation en cours…',
          UpdatePhase.restartNeeded => 'Mise à jour installée : redémarrez.',
          UpdatePhase.failed => s.message ?? 'Échec.',
          UpdatePhase.idle => null,
        };
        return AlertDialog(
          title: const Text('netconfig'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Version $appVersion'),
                const SizedBox(height: 4),
                Text(
                  'Gestion locale du réseau. Vos données restent sur cet '
                  'appareil.',
                  style: t.textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Rechercher les mises à jour au démarrage'),
                  subtitle: const Text(
                    'Une fois par jour, netconfig lit la dernière version '
                    'publiée sur GitHub. Rien d’autre n’est envoyé.',
                  ),
                  value: s.auto,
                  onChanged: (v) => unawaited(cubit.setAuto(value: v)),
                ),
                if (status != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      status,
                      style: TextStyle(
                        color: s.phase == UpdatePhase.failed
                            ? t.colorScheme.error
                            : null,
                      ),
                    ),
                  ),
                if (!cubit.canSelfUpdate)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Cette installation n’est pas une AppImage : les '
                      'nouvelles versions se téléchargent depuis le site.',
                      style: t.textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => openWeb(context, _site),
              child: const Text('Site'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Fermer'),
            ),
            if (s.phase == UpdatePhase.available && cubit.canSelfUpdate)
              FilledButton(
                onPressed: () {
                  Navigator.pop(context);
                  unawaited(cubit.install());
                },
                child: const Text('Mettre à jour'),
              )
            else
              FilledButton.tonal(
                onPressed: s.phase == UpdatePhase.checking
                    ? null
                    : () => unawaited(cubit.check()),
                child: const Text('Rechercher maintenant'),
              ),
          ],
        );
      },
    );
  }
}
