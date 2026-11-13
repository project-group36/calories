import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'theme.dart';

/// OpenStreetMap 地圖（免費、免 API Key），畫跑步路線與起終點。
class RouteMap extends StatelessWidget {
  const RouteMap({
    super.key,
    required this.segments,
    this.current,
    this.center,
    this.fit = true,
    this.interactive = true,
    this.showEnds = true,
    this.controller,
    this.fitPadding = 28,
  });

  /// 自動縮放到整條路線時，四周留白（縮圖要用很小的值，否則比圖還大會縮放失敗）
  final double fitPadding;

  final List<List<LatLng>> segments;
  final LatLng? current;
  final LatLng? center;
  final bool fit, interactive, showEnds;
  final MapController? controller;

  static const nthu = LatLng(24.7961, 120.9967);

  @override
  Widget build(BuildContext context) {
    final all = segments.expand((s) => s).toList();
    final canFit = fit && all.length >= 2;
    return FlutterMap(
      mapController: controller,
      options: MapOptions(
        initialCenter: center ?? (all.isNotEmpty ? all.last : nthu),
        initialZoom: 16,
        initialCameraFit: canFit
            ? CameraFit.bounds(bounds: LatLngBounds.fromPoints(all), padding: EdgeInsets.all(fitPadding))
            : null,
        interactionOptions: InteractionOptions(flags: interactive ? InteractiveFlag.all & ~InteractiveFlag.rotate : InteractiveFlag.none),
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'tw.group36.calorie_app',
        ),
        PolylineLayer(polylines: [
          for (final s in segments)
            if (s.length >= 2) Polyline(points: s, strokeWidth: 5, color: AppColors.ink),
        ]),
        MarkerLayer(markers: [
          if (showEnds && all.isNotEmpty) _dot(all.first, AppColors.lime),
          if (showEnds && all.length >= 2 && current == null) _dot(all.last, AppColors.red),
          if (current != null) _dot(current!, const Color(0xFF3FA9D9), size: 20),
        ]),
        if (interactive)
          const RichAttributionWidget(attributions: [TextSourceAttribution('© OpenStreetMap contributors')]),
      ],
    );
  }

  Marker _dot(LatLng p, Color c, {double size = 16}) => Marker(
        point: p,
        width: size,
        height: size,
        child: Container(
          decoration: BoxDecoration(color: c, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3)),
        ),
      );
}

List<List<LatLng>> toLatLng(List<List<List<double>>> route) =>
    route.map((seg) => seg.map((p) => LatLng(p[0], p[1])).toList()).toList();
