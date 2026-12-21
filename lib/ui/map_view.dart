import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netconfig/app/net_cubit.dart';
import 'package:netconfig/core/geo.dart';
import 'package:netconfig/core/groups.dart';
import 'package:netconfig/core/models.dart';
import 'package:netconfig/core/placement.dart';
import 'package:netconfig/core/topology.dart';
import 'package:netconfig/ui/common.dart';
import 'package:netconfig/ui/device_sheet.dart';

/// Size in pixels of one tile at zoom 0 (Web Mercator convention).
const _tile = 256.0;
const _minZoom = 1.0;
const _maxZoom = 20.0;

/// Pixels a finger covers on the schematic background: the accuracy of a
/// position placed by hand is this many pixels at the current zoom.
const sketchPickPx = 24.0;

/// Note shown on the link box: bearings are true, not magnetic.
const trueBearingNote =
    'Azimuts vrais ; déclinaison magnétique non appliquée, elle peut '
    'atteindre plusieurs degrés à Madagascar (valeur non vérifiée).';

/// The devices on a plain offline background (graticule and scale only):
/// typed positions, positions placed by hand, and estimated ones around
/// their placed ancestor. Nothing is fetched from the network.
class NetMapView extends StatefulWidget {
  const NetMapView({
    required this.filter,
    required this.groupFilter,
    super.key,
  });

  /// Lower-case search text; empty matches everything.
  final String filter;

  /// Group ids (and [noGroupKey]); empty matches everything.
  final Set<String> groupFilter;

  @override
  State<NetMapView> createState() => NetMapViewState();
}

/// Matches a device against the search text, as in the tree.
bool deviceMatchesText(Device d, String filter) {
  if (filter.isEmpty) return true;
  final text =
      '${d.label} ${d.ip} ${d.mac} ${d.vendor} ${d.kind.label} '
      '${d.extra['Système'] ?? ''}';
  return text.toLowerCase().contains(filter);
}

class NetMapViewState extends State<NetMapView> {
  /// Center of the view in Web Mercator units (0 to 1).
  double _cx = mercatorX(0);
  double _cy = mercatorY(0);
  double _zoom = 2;
  bool _fitted = false;
  bool _showUnplaced = false;
  Size _size = Size.zero;

  // Gesture start.
  double _startZoom = 2;
  Offset _startWorld = Offset.zero;

  /// Center of the view, in Web Mercator units.
  double get centerX => _cx;
  double get centerY => _cy;
  double get zoom => _zoom;

  double get _scale => _tile * math.pow(2, _zoom);

  Offset _toScreen(LatLon p) => Offset(
    (mercatorX(p.lon) - _cx) * _scale + _size.width / 2,
    (mercatorY(p.lat) - _cy) * _scale + _size.height / 2,
  );

  /// World (Mercator) coordinates under the screen point [local].
  Offset _toWorld(Offset local) => Offset(
    _cx + (local.dx - _size.width / 2) / _scale,
    _cy + (local.dy - _size.height / 2) / _scale,
  );

  /// The point under [local] (pixels from the top-left of the view).
  LatLon screenToLatLon(Offset local) {
    final w = _toWorld(local);
    return LatLon.tryCreate(
      latFromY(w.dy.clamp(0.0, 1.0)),
      lonFromX(w.dx.clamp(0.0, 1.0)),
    )!;
  }

  void _setCenter(double x, double y) {
    _cx = x.clamp(0.0, 1.0);
    _cy = y.clamp(0.0, 1.0);
  }

  void _zoomAt(Offset focal, double delta) {
    final before = _toWorld(focal);
    _zoom = (_zoom + delta).clamp(_minZoom, _maxZoom);
    _setCenter(
      before.dx - (focal.dx - _size.width / 2) / _scale,
      before.dy - (focal.dy - _size.height / 2) / _scale,
    );
  }

  void _fit(Iterable<LatLon> points) {
    final b = boundsOf(points);
    if (b == null || _size.isEmpty) return;
    final (s, w, n, e) = b;
    final x0 = mercatorX(w);
    final x1 = mercatorX(e);
    final y0 = mercatorY(n);
    final y1 = mercatorY(s);
    _setCenter((x0 + x1) / 2, (y0 + y1) / 2);
    final dx = (x1 - x0).abs();
    final dy = (y1 - y0).abs();
    if (dx < 1e-9 && dy < 1e-9) {
      _zoom = 17;
    } else {
      final zx = dx < 1e-9
          ? _maxZoom
          : math.log(_size.width * 0.6 / (dx * _tile)) / math.ln2;
      final zy = dy < 1e-9
          ? _maxZoom
          : math.log(_size.height * 0.6 / (dy * _tile)) / math.ln2;
      _zoom = math.min(zx, zy).clamp(_minZoom, 18.0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<NetCubit>().state;
    final t = Theme.of(context);
    final devices = s.data.devices;
    final parents = effectiveParents(
      devices,
      gateway: s.gateway,
      subnets: s.data.subnets,
    );
    final placed = placeDevices(devices, parents: parents);
    final links = mapLinks(placed, parents);
    final unplaced = sortedByIp(devices)
        .where((d) => !placed.containsKey(d.id))
        .toList();
    bool matches(Device d) =>
        deviceMatchesText(d, widget.filter) &&
        matchesGroupFilter(d, widget.groupFilter, s.data.groups);

    return LayoutBuilder(
      builder: (context, box) {
        _size = Size(box.maxWidth, box.maxHeight);
        if (!_fitted && placed.isNotEmpty) {
          _fit(placed.values.map((p) => p.at));
          _fitted = true;
        }
        final mpp = metersPerPixel(latFromY(_cy), _zoom);
        final screen = {
          for (final p in placed.values) p.device.id: _toScreen(p.at),
        };
        final dimmed = {
          for (final p in placed.values)
            if (!matches(p.device)) p.device.id,
        };
        bool visible(Offset o) =>
            o.dx > -80 &&
            o.dy > -80 &&
            o.dx < _size.width + 80 &&
            o.dy < _size.height + 80;
        final labelled = links
            .where(
              (l) =>
                  l.pointToPoint &&
                  !placed[l.a]!.estimated &&
                  !placed[l.b]!.estimated,
            )
            .toList();

        return Listener(
          onPointerSignal: (e) {
            if (e is PointerScrollEvent) {
              setState(() => _zoomAt(e.localPosition, -e.scrollDelta.dy / 240));
            }
          },
          child: ClipRect(
            child: Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onScaleStart: (d) {
                      _startZoom = _zoom;
                      _startWorld = _toWorld(d.localFocalPoint);
                    },
                    onScaleUpdate: (d) => setState(() {
                      _zoom = (_startZoom + math.log(d.scale) / math.ln2).clamp(
                        _minZoom,
                        _maxZoom,
                      );
                      _setCenter(
                        _startWorld.dx -
                            (d.localFocalPoint.dx - _size.width / 2) / _scale,
                        _startWorld.dy -
                            (d.localFocalPoint.dy - _size.height / 2) / _scale,
                      );
                    }),
                    onLongPressStart: (d) =>
                        _placeHere(d.localPosition, mpp * sketchPickPx),
                    child: CustomPaint(
                      painter: _MapPainter(
                        cx: _cx,
                        cy: _cy,
                        zoom: _zoom,
                        placed: placed,
                        screen: screen,
                        links: links,
                        dimmed: dimmed,
                        scheme: t.colorScheme,
                        textStyle: t.textTheme.labelSmall ?? const TextStyle(),
                      ),
                    ),
                  ),
                ),
                for (final l in labelled)
                  if (visible((screen[l.a]! + screen[l.b]!) / 2))
                    _linkLabel(context, l, placed, screen),
                for (final p in placed.values)
                  if (visible(screen[p.device.id]!))
                    Positioned(
                      key: ValueKey('marker-${p.device.id}'),
                      left: screen[p.device.id]!.dx - 50,
                      top: screen[p.device.id]!.dy - 16,
                      width: 100,
                      child: Opacity(
                        opacity: dimmed.contains(p.device.id) ? 0.3 : 1,
                        child: _Marker(
                          placed: p,
                          showLabel: p.device.kind.isInfra || _zoom >= 17,
                          onTap: () => DeviceSheet.show(context, p.device),
                        ),
                      ),
                    ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: Column(
                    children: [
                      IconButton.filledTonal(
                        tooltip: 'Zoom avant',
                        icon: const Icon(Icons.add),
                        onPressed: () => setState(
                          () => _zoomAt(_size.center(Offset.zero), 1),
                        ),
                      ),
                      IconButton.filledTonal(
                        tooltip: 'Zoom arrière',
                        icon: const Icon(Icons.remove),
                        onPressed: () => setState(
                          () => _zoomAt(_size.center(Offset.zero), -1),
                        ),
                      ),
                      IconButton.filledTonal(
                        tooltip: 'Tout afficher',
                        icon: const Icon(Icons.fit_screen_outlined),
                        onPressed: placed.isEmpty
                            ? null
                            : () => setState(
                                () => _fit(placed.values.map((p) => p.at)),
                              ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  top: 8,
                  left: 8,
                  right: 64,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: _unplacedPanel(context, unplaced),
                  ),
                ),
                if (placed.isEmpty)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            'Aucun appareil placé. Saisissez les coordonnées '
                            'd’un appareil (sa fiche ou « Non placés »), ou '
                            'faites un appui long sur le fond pour en placer un '
                            'à la main.',
                            textAlign: TextAlign.center,
                            style: t.textTheme.bodyMedium,
                          ),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    color: t.colorScheme.surface.withValues(alpha: 0.85),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: Text(
                      'Fond schématique hors ligne — positions placées à la '
                      'main sur ce fond : approximatives',
                      style: t.textTheme.labelSmall?.copyWith(
                        color: t.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _linkLabel(
    BuildContext context,
    MapLink l,
    Map<String, PlacedDevice> placed,
    Map<String, Offset> screen,
  ) {
    final t = Theme.of(context);
    final mid = (screen[l.a]! + screen[l.b]!) / 2;
    final a = placed[l.a]!.device;
    final b = placed[l.b]!.device;
    final text = l.hasAiming
        ? formatDistance(l.distanceM)
        : '≈ ${formatDistance(l.distanceM)}';
    return Positioned(
      key: ValueKey('link-${l.a}-${l.b}'),
      left: mid.dx - 50,
      top: mid.dy - 14,
      width: 100,
      child: Center(
        child: Semantics(
          button: true,
          label: 'Liaison ${a.label} ↔ ${b.label}, $text',
          excludeSemantics: true,
          child: Material(
            color: t.colorScheme.tertiaryContainer,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _showLink(context, l, a, b),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(
                  text,
                  style: t.textTheme.labelSmall?.copyWith(
                    color: t.colorScheme.onTertiaryContainer,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showLink(BuildContext context, MapLink l, Device a, Device b) {
    String deg(double v) => '${v.toStringAsFixed(2).replaceAll('.', ',')}°';
    final rows = <(String, String)>[
      ('Distance', formatDistance(l.distanceM)),
      if (l.hasAiming) ...[
        ('Azimut ${a.label} → ${b.label}', formatBearing(l.bearingAB!)),
        ('Azimut ${b.label} → ${a.label}', formatBearing(l.bearingBA!)),
        if (l.elevationAB != null)
          ('Élévation ${a.label} → ${b.label}', deg(l.elevationAB!)),
        if (l.elevationBA != null)
          ('Élévation ${b.label} → ${a.label}', deg(l.elevationBA!)),
        if (l.fresnelM != null)
          ('Zone de Fresnel (rayon au milieu)', formatDistance(l.fresnelM!)),
      ],
    ];
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Liaison ${a.label} ↔ ${b.label}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (k, v) in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text('$k : $v'),
                ),
              const SizedBox(height: 10),
              Text(
                l.hasAiming
                    ? trueBearingNote
                    : 'Mesures de visée indisponibles : il faut deux '
                          'positions saisies ou GPS (pas placées sur le fond '
                          'schématique).',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Fermer'),
          ),
        ],
      ),
    );
  }

  Widget _unplacedPanel(BuildContext context, List<Device> unplaced) {
    if (unplaced.isEmpty) return const SizedBox.shrink();
    final t = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320, maxHeight: 260),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextButton.icon(
              onPressed: () => setState(() => _showUnplaced = !_showUnplaced),
              icon: Icon(_showUnplaced ? Icons.expand_less : Icons.expand_more),
              label: Text('Non placés (${unplaced.length})'),
            ),
            if (_showUnplaced)
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final d in unplaced)
                      ListTile(
                        key: ValueKey('unplaced-${d.id}'),
                        dense: true,
                        leading: Icon(kindIcon(d.kind), size: 20),
                        title: Text(
                          d.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(d.ip, style: t.textTheme.bodySmall),
                        trailing: IconButton(
                          tooltip: 'Saisir des coordonnées',
                          icon: const Icon(Icons.edit_location_alt_outlined),
                          onPressed: () => CoordinatesDialog.show(context, d),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _placeHere(Offset local, double accuracyM) async {
    final cubit = context.read<NetCubit>();
    final at = screenToLatLon(local);
    final all = sortedByIp(cubit.state.data.devices);
    // A sketch never replaces a typed or GPS position: those devices are
    // moved from their sheet (« Coordonnées »).
    final devices = [
      for (final d in all)
        if (d.position == null || d.position!.sketch) d,
    ];
    if (devices.isEmpty) {
      if (all.isNotEmpty) {
        toast(context, 'Tous les appareils ont une position saisie.');
      }
      return;
    }
    final hidden = all.length - devices.length;
    final chosen = await showModalBottomSheet<Device>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (ctx) => BlocProvider.value(
        value: cubit,
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          builder: (ctx, scroll) => ListView(
            controller: scroll,
            children: [
              ListTile(
                title: const Text('Placer un appareil ici'),
                subtitle: Text(
                  '$at · précision ± ${formatDistance(accuracyM)} '
                  '(fond schématique)'
                  '${hidden > 0 ? '\n$hidden appareil(s) à position saisie '
                            'non listé(s) : modifier depuis leur fiche.' : ''}',
                ),
              ),
              for (final d in devices)
                ListTile(
                  key: ValueKey('place-${d.id}'),
                  leading: Icon(kindIcon(d.kind)),
                  title: Text(d.label),
                  subtitle: Text(
                    d.position == null ? d.ip : '${d.ip} · déjà placé',
                  ),
                  onTap: () => Navigator.pop(ctx, d),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    final ok = await cubit.placeDevice(chosen, at, sketchAccuracyM: accuracyM);
    if (!ok && mounted) toast(context, 'Position invalide.');
  }
}

class _Marker extends StatelessWidget {
  const _Marker({
    required this.placed,
    required this.showLabel,
    required this.onTap,
  });

  final PlacedDevice placed;
  final bool showLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final d = placed.device;
    final color = d.kind.isInfra
        ? t.colorScheme.primary
        : t.colorScheme.secondary;
    final how = placed.estimated
        ? 'position estimée'
        : placed.sketch
        ? 'placé sur le fond schématique'
        : 'position saisie';
    return Semantics(
      button: true,
      label: '${d.label}, $how',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: placed.estimated
                    ? t.colorScheme.surface
                    : color.withValues(alpha: 0.9),
                border: Border.all(color: color, width: 2),
              ),
              child: Icon(
                kindIcon(d.kind),
                size: 18,
                color: placed.estimated ? color : t.colorScheme.onPrimary,
              ),
            ),
            if (showLabel)
              Container(
                margin: const EdgeInsets.only(top: 2),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: t.colorScheme.surface.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  d.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.textTheme.labelSmall,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MapPainter extends CustomPainter {
  _MapPainter({
    required this.cx,
    required this.cy,
    required this.zoom,
    required this.placed,
    required this.screen,
    required this.links,
    required this.dimmed,
    required this.scheme,
    required this.textStyle,
  });

  final double cx;
  final double cy;
  final double zoom;
  final Map<String, PlacedDevice> placed;
  final Map<String, Offset> screen;
  final List<MapLink> links;
  final Set<String> dimmed;
  final ColorScheme scheme;
  final TextStyle textStyle;

  static const _steps = [
    30.0,
    10.0,
    5.0,
    2.0,
    1.0,
    0.5,
    0.2,
    0.1,
    0.05,
    0.02,
    0.01,
    0.005,
    0.002,
    0.001,
    0.0005,
    0.0002,
    0.0001,
    0.00005,
    0.00002,
    0.00001,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final scale = _tile * math.pow(2, zoom);
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = scheme.surfaceContainerLow,
    );
    _graticule(canvas, size, scale);
    _circles(canvas, size, scale);
    _links(canvas);
    _scaleBar(canvas, size);
  }

  void _label(Canvas canvas, String text, Offset at) {
    TextPainter(
        text: TextSpan(
          text: text,
          style: textStyle.copyWith(color: scheme.outline),
        ),
        textDirection: TextDirection.ltr,
      )
      ..layout()
      ..paint(canvas, at);
  }

  String _deg(double v, double step, String pos, String neg) {
    final decimals = step >= 1
        ? 0
        : math.min(6, (-math.log(step) / math.ln10).ceil());
    final s = v.abs().toStringAsFixed(decimals).replaceAll('.', ',');
    return v == 0 ? '0°' : '$s° ${v < 0 ? neg : pos}';
  }

  void _graticule(Canvas canvas, Size size, double scale) {
    final pxPerDeg = scale / 360;
    final step = _steps.lastWhere(
      (s) => s * pxPerDeg >= 90,
      orElse: () => _steps.first,
    );
    final paint = Paint()
      ..color = scheme.outlineVariant
      ..strokeWidth = 1;
    double xOf(double lon) => (mercatorX(lon) - cx) * scale + size.width / 2;
    double yOf(double lat) => (mercatorY(lat) - cy) * scale + size.height / 2;
    final west = lonFromX((cx - size.width / 2 / scale).clamp(0.0, 1.0));
    final east = lonFromX((cx + size.width / 2 / scale).clamp(0.0, 1.0));
    final north = latFromY((cy - size.height / 2 / scale).clamp(0.0, 1.0));
    final south = latFromY((cy + size.height / 2 / scale).clamp(0.0, 1.0));
    var n = 0;
    for (
      var lon = (west / step).floor() * step;
      lon <= east && n < 200;
      lon += step, n++
    ) {
      final x = xOf(lon);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
      _label(canvas, _deg(lon, step, 'E', 'O'), Offset(x + 3, 4));
    }
    n = 0;
    for (
      var lat = (south / step).floor() * step;
      lat <= north && n < 200;
      lat += step, n++
    ) {
      final y = yOf(lat);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      _label(canvas, _deg(lat, step, 'N', 'S'), Offset(4, y + 2));
    }
  }

  void _circles(Canvas canvas, Size size, double scale) {
    final fill = Paint()..color = scheme.primary.withValues(alpha: 0.07);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = scheme.primary.withValues(alpha: 0.3);
    for (final p in placed.values) {
      if (p.accuracyM <= 0) continue;
      final mpp = metersPerPixel(p.at.lat, zoom);
      final r = p.accuracyM / mpp;
      if (r < 4 || r > 4 * size.longestSide) continue;
      final c = screen[p.device.id]!;
      canvas
        ..drawCircle(c, r, fill)
        ..drawCircle(c, r, stroke);
    }
  }

  void _links(Canvas canvas) {
    for (final l in links) {
      final a = screen[l.a]!;
      final b = screen[l.b]!;
      final faded = dimmed.contains(l.a) && dimmed.contains(l.b);
      final color = l.pointToPoint ? scheme.tertiary : scheme.primary;
      final paint = Paint()
        ..color = color.withValues(alpha: faded ? 0.2 : 0.8)
        ..strokeWidth = l.pointToPoint ? 3 : 1.6
        ..style = PaintingStyle.stroke;
      if (l.explicit) {
        canvas.drawLine(a, b, paint);
      } else {
        // Implied by the subnet router: dashed.
        final len = (b - a).distance;
        if (len < 1) continue;
        final dir = (b - a) / len;
        for (var s = 0.0; s < len; s += 10) {
          canvas.drawLine(a + dir * s, a + dir * math.min(s + 5, len), paint);
        }
      }
    }
  }

  void _scaleBar(Canvas canvas, Size size) {
    final mpp = metersPerPixel(latFromY(cy), zoom);
    if (!mpp.isFinite || mpp <= 0) return;
    final maxM = mpp * 120;
    final p10 = math.pow(10, (math.log(maxM) / math.ln10).floor()).toDouble();
    final nice = [5, 2, 1].map((k) => k * p10).firstWhere((v) => v <= maxM);
    final px = nice / mpp;
    final y = size.height - 34;
    const x = 12.0;
    final paint = Paint()
      ..color = scheme.onSurface
      ..strokeWidth = 2;
    canvas
      ..drawLine(Offset(x, y), Offset(x + px, y), paint)
      ..drawLine(Offset(x, y - 5), Offset(x, y + 1), paint)
      ..drawLine(Offset(x + px, y - 5), Offset(x + px, y + 1), paint);
    final tp = TextPainter(
      text: TextSpan(
        text: formatDistance(nice),
        style: textStyle.copyWith(color: scheme.onSurface),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(x, y - 6 - tp.height));
  }

  @override
  bool shouldRepaint(_MapPainter old) => true;
}

/// Typing the coordinates (and altitude) of a device.
class CoordinatesDialog extends StatefulWidget {
  const CoordinatesDialog({required this.device, super.key});
  final Device device;

  /// True once a position was saved.
  static Future<bool> show(BuildContext context, Device d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => BlocProvider.value(
        value: context.read<NetCubit>(),
        child: CoordinatesDialog(device: d),
      ),
    );
    return ok ?? false;
  }

  @override
  State<CoordinatesDialog> createState() => _CoordinatesDialogState();
}

class _CoordinatesDialogState extends State<CoordinatesDialog> {
  late final _initialCoordsText = _initialCoords(widget.device.position);
  late final _initialAltText = formatAltitudeInput(
    widget.device.position?.altM,
  );
  late final _coords = TextEditingController(text: _initialCoordsText);
  late final _alt = TextEditingController(text: _initialAltText);
  String? _coordsError;
  String? _altError;
  bool _saving = false;

  static String _initialCoords(GeoPos? p) => p == null || p.sketch
      ? ''
      : '${p.at.lat.toStringAsFixed(6)}, ${p.at.lon.toStringAsFixed(6)}';

  @override
  void dispose() {
    _coords.dispose();
    _alt.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final at = parseCoordinates(_coords.text);
    final altText = _alt.text.trim();
    final alt = altText.isEmpty ? null : parseAltitude(altText);
    setState(() {
      _coordsError = at == null ? 'Format non reconnu' : null;
      _altError = altText.isNotEmpty && alt == null
          ? 'Altitude invalide (de -500 à 9000 m)'
          : null;
    });
    if (at == null || _altError != null) return;
    final old = widget.device.position;
    final sameCoords =
        old != null &&
        !old.sketch &&
        _coords.text.trim() == _initialCoordsText.trim();
    final sameAlt = altText == _initialAltText.trim();
    // Unchanged coordinates keep their exact values, source and accuracy;
    // an unchanged altitude keeps its exact value too.
    final pos = sameCoords
        ? GeoPos.tryCreate(
            old.at.lat,
            old.at.lon,
            source: old.source,
            altM: sameAlt ? old.altM : alt,
            accuracyM: old.accuracyM,
            updated: sameAlt ? old.updated : DateTime.now(),
          )
        : GeoPos.tryCreate(
            at.lat,
            at.lon,
            altM: sameAlt && old != null ? old.altM : alt,
            updated: DateTime.now(),
          );
    if (pos == null) {
      setState(() => _coordsError = 'Format non reconnu');
      return;
    }
    setState(() => _saving = true);
    final ok = await context.read<NetCubit>().setPosition(widget.device, pos);
    if (!mounted) return;
    if (ok) {
      // Popped once only: _saving stays set while the dialog closes.
      Navigator.pop(context, true);
    } else {
      setState(() {
        _saving = false;
        _coordsError = 'Format non reconnu';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Coordonnées de ${widget.device.label}'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey('coords-field'),
              controller: _coords,
              autofocus: true,
              maxLength: maxCoordinatesLength,
              decoration: InputDecoration(
                labelText: 'Latitude, longitude',
                hintText: "-18.9137, 47.5361 ou 18°54'49\" S 47°32'10\" E",
                errorText: _coordsError,
                counterText: '',
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('alt-field'),
              controller: _alt,
              maxLength: 12,
              decoration: InputDecoration(
                labelText: 'Altitude (m, facultatif)',
                errorText: _altError,
                counterText: '',
              ),
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}
