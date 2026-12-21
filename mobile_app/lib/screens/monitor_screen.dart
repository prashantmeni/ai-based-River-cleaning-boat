import 'package:flutter/material.dart';

import '../models/telemetry.dart';
import '../services/connection_service.dart';

class MonitorScreen extends StatelessWidget {
  const MonitorScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final svc = ConnectionService.instance;
    return ListenableBuilder(
      listenable: svc,
      builder: (context, _) {
        final t = svc.last;
        final scheme = Theme.of(context).colorScheme;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Connection Status Header Card
            _modernCard(
              context,
              title: 'SYSTEM LINK & REFRESH',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      _statusDot(svc, scheme),
                      const SizedBox(width: 8),
                      Text(
                        _statusText(svc),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: _statusColor(svc, scheme),
                        ),
                      ),
                      const Spacer(),
                      ElevatedButton.icon(
                        onPressed: () => svc.connect(),
                        icon: const Icon(Icons.refresh, size: 14),
                        label: const Text('Reconnect', style: TextStyle(fontSize: 11)),
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                          minimumSize: const Size(0, 30),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          svc.url,
                          style: TextStyle(
                            fontSize: 11,
                            color: scheme.onSurfaceVariant,
                            fontFamily: 'monospace',
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        svc.lastAt == null
                            ? 'no telemetry'
                            : svc.lastAge.inMilliseconds < 1000
                                ? '${svc.lastAge.inMilliseconds}ms ago'
                                : '${svc.lastAge.inSeconds}s ago',
                        style: TextStyle(fontSize: 11, color: scheme.primary),
                      ),
                    ],
                  ),
                  if (svc.lastError != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      svc.lastError!,
                      style: TextStyle(fontSize: 11, color: scheme.error),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),

            if (t == null)
              _modernCard(
                context,
                title: 'VESSEL TELEMETRY',
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: Text(
                      'Waiting for live telemetry stream…',
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ),
                ),
              )
            else ...[
              // Operational State Card
              _modernCard(
                context,
                title: 'OPERATIONAL STATE & MODE',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _stateChip(t.state, scheme),
                        const SizedBox(width: 8),
                        _pill(t.commsOk ? 'ESP-NOW LINK ACTIVE' : 'ESP-NOW LOST', t.commsOk ? Colors.green : Colors.red),
                        const SizedBox(width: 8),
                        if (t.estop) _pill('E-STOP', Colors.red),
                        if (t.autonomous) _pill('AUTO', Colors.blue),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _miniStat('Uptime', formatUptime(t.uptimeMs)),
                        _miniStat('Conveyor', t.conveyor),
                        _miniStat('Collections', '${t.collectionCount}'),
                        _miniStat('Msgs Rx', '${svc.telemetryCount}'),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Motor Output Bars
              _modernCard(
                context,
                title: 'PROPULSION MOTORS OUTPUT',
                child: Column(
                  children: [
                    _pwmBar(context, 'Left Motor', t.leftPwm, t.leftDir, scheme),
                    const SizedBox(height: 12),
                    _pwmBar(context, 'Right Motor', t.rightPwm, t.rightDir, scheme),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Water Quality & Sensors Card (TDS + ultrasonic bin level)
              _modernCard(
                context,
                title: 'WATER QUALITY (TDS)',
                child: Column(
                  children: [
                    Row(
                      children: [
                        // TDS Gauge
                        Expanded(
                          child: _gaugeWidget(
                            context: context,
                            title: 'TDS PURITY',
                            value: t.tdsPpm >= 0 ? t.tdsPpm.toDouble() : 0.0,
                            unit: 'ppm',
                            min: 0,
                            max: 500,
                            valueColor: t.tdsPpm >= 0 && t.tdsPpm < 500
                                ? Colors.cyanAccent
                                : Colors.amber,
                            subtitle: t.tdsPpm >= 0
                                ? '${t.tdsPpm} ppm · Raw: ${t.tdsMv} mV'
                                : 'Invalid · Raw: ${t.tdsMv} mV',
                          ),
                        ),
                        const SizedBox(width: 10),
                        // Faults Gauge
                        Expanded(
                          child: _gaugeWidget(
                            context: context,
                            title: 'ACTIVE FAULTS',
                            value: t.activeFaults.isEmpty ? 0 : 1,
                            unit: 'faults',
                            min: 0,
                            max: 1,
                            valueColor: t.activeFaults.isEmpty
                                ? Colors.greenAccent
                                : Colors.redAccent,
                            subtitle: t.activeFaults.isEmpty
                                ? 'None (Clear)'
                                : t.activeFaults.join(', '),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Collection Bin Level Card (Ultrasonic level + Buzzer alarm)
              _modernCard(
                context,
                title: 'COLLECTION BIN LEVEL',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Bin status top row
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: t.binFull
                                    ? Colors.redAccent.withValues(alpha: 0.2)
                                    : Colors.greenAccent.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                    color: t.binFull
                                        ? Colors.redAccent
                                        : Colors.greenAccent),
                              ),
                              child: Icon(
                                t.binFull
                                    ? Icons.warning_rounded
                                    : Icons.delete_outline,
                                color: t.binFull ? Colors.redAccent : Colors.greenAccent,
                                size: 24,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  t.binFull
                                      ? 'BIN FULL — BUZZER ACTIVE'
                                      : 'BIN CAPACITY NORMAL',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: t.binFull
                                        ? Colors.redAccent
                                        : Colors.greenAccent,
                                  ),
                                ),
                                Text(
                                  t.binDistanceCm > 0
                                      ? 'Debris distance: ${t.binDistanceCm.toStringAsFixed(1)} cm'
                                      : 'Bin sensor idle',
                                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                                ),
                              ],
                            ),
                          ],
                        ),
                        _pill(t.binFull ? 'FULL' : 'OK', t.binFull ? Colors.red : Colors.green),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // Bin level gauge
                    _gaugeWidget(
                      context: context,
                      title: 'BIN FILL LEVEL',
                      value: t.binDistanceCm > 0
                          ? ((1.0 - (t.binDistanceCm / 30.0)) * 100.0).clamp(0.0, 100.0)
                          : 0.0,
                      unit: '% full',
                      min: 0,
                      max: 100,
                      valueColor: t.binFull
                          ? Colors.redAccent
                          : Colors.cyanAccent,
                      subtitle: t.binDistanceCm > 0
                          ? '${t.binDistanceCm.toStringAsFixed(1)} cm debris distance'
                          : 'Bin sensor idle',
                    ),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Interactive GPS Satellite Navigation & Map Widget
              _modernCard(
                context,
                title: 'GPS SATELLITE NAVIGATION & LIVE RADAR MAP',
                child: Column(
                  children: [
                    // Radar Map Widget
                    Container(
                      height: 180,
                      decoration: BoxDecoration(
                        color: const Color(0xFF090D16),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
                      ),
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _GpsRadarPainter(
                                fix: t.gpsFix,
                                satellites: t.satellites,
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                _pill(t.gpsFix ? 'GPS LOCKED' : 'NO FIX', t.gpsFix ? Colors.greenAccent : Colors.orange),
                                Text(
                                  'Sats: ${t.satellites}  |  Age: ${t.gpsAgeMs}ms',
                                  style: const TextStyle(fontSize: 10, fontFamily: 'monospace', color: Colors.white70),
                                ),
                              ],
                            ),
                          ),
                          Positioned(
                            bottom: 10,
                            left: 12,
                            child: Text(
                              t.gpsFix
                                  ? 'Lat: ${t.latitude.toStringAsFixed(6)}° N\nLon: ${t.longitude.toStringAsFixed(6)}° E'
                              : 'Acquiring GPS satellite fix…',
                              style: const TextStyle(fontSize: 11, fontFamily: 'monospace', color: Colors.cyanAccent),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // ESP-NOW Link Diagnostics
              _modernCard(
                context,
                title: 'ESP-NOW WIRELESS LINK METRICS',
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _miniStat('RX Bytes', formatBytes(t.rxBytes)),
                    _miniStat('RX Errors', '${t.rxErrors}'),
                    _miniStat('Parse Err', '${svc.parseErrors}'),
                    _miniStat('Drops', '${t.drops}'),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _modernCard(BuildContext context, {required String title, required Widget child}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.2,
              color: scheme.primary,
            ),
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _miniStat(String label, String value) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: const TextStyle(fontSize: 10, color: Colors.grey)),
          const SizedBox(height: 2),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
        ],
      );

  Widget _pill(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: color.withValues(alpha: 0.6)),
        ),
        child: Text(
          text,
          style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.bold),
        ),
      );

  Widget _stateChip(String state, ColorScheme scheme) {
    final color = switch (state) {
      'FAULT' || 'EMERGENCY_STOP' => Colors.red,
      'OBSTACLE_AVOID' => Colors.orange,
      'COLLECT' || 'VERIFY_COLLECT' => Colors.green,
      'TARGET_DETECTED' || 'ALIGN' || 'APPROACH' => Colors.teal,
      'SEARCH' || 'TARGET_LOST' => Colors.amber,
      _ => Colors.blueGrey,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color),
      ),
      child: Text(
        state,
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: color),
      ),
    );
  }

  Widget _pwmBar(BuildContext context, String label, int pwm, int dir, ColorScheme scheme) {
    final pct = (pwm.clamp(0, 255) / 255.0);
    final dirStr = dir > 0 ? 'FORWARD' : dir < 0 ? 'REVERSE' : 'STOPPED';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
            Text('$pwm / 255 ($dirStr)', style: const TextStyle(fontSize: 11, fontFamily: 'monospace', color: Colors.grey)),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: pct,
            minHeight: 8,
            backgroundColor: scheme.surfaceContainerHighest,
            color: dir != 0 ? Colors.cyanAccent : Colors.grey,
          ),
        ),
      ],
    );
  }

  Widget _statusDot(ConnectionService svc, ColorScheme scheme) {
    final color = switch (svc.status) {
      LinkStatus.online when svc.freshness == Freshness.live => Colors.green,
      LinkStatus.online => Colors.orange,
      LinkStatus.connecting => Colors.blue,
      LinkStatus.offline => Colors.grey,
      LinkStatus.error => Colors.red,
      LinkStatus.idle => Colors.grey,
    };
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }

  String _statusText(ConnectionService svc) {
    if (svc.status == LinkStatus.online) {
      return switch (svc.freshness) {
        Freshness.live => 'CONNECTED (Live)',
        Freshness.stale => 'CONNECTED (Stale)',
        Freshness.waiting => 'CONNECTED (Waiting)',
      };
    }
    return switch (svc.status) {
      LinkStatus.online => '',
      LinkStatus.idle => 'DISCONNECTED',
      LinkStatus.connecting => 'CONNECTING…',
      LinkStatus.offline => 'RECONNECTING…',
      LinkStatus.error => 'CONNECTION ERROR',
    };
  }

  Color _statusColor(ConnectionService svc, ColorScheme scheme) {
    return switch (svc.status) {
      LinkStatus.online when svc.freshness == Freshness.live => Colors.green,
      LinkStatus.online => Colors.orange,
      LinkStatus.connecting => Colors.blue,
      LinkStatus.offline => Colors.grey,
      LinkStatus.error => scheme.error,
      LinkStatus.idle => Colors.grey,
    };
  }

  /* ---------- Gauge widget for TDS, bin level, faults ---------- */
  Widget _gaugeWidget({
    required BuildContext context,
    required String title,
    required double value,
    required String unit,
    required double min,
    required double max,
    required Color valueColor,
    required String subtitle,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final pct = ((value - min) / (max - min)).clamp(0.0, 1.0);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 10, color: Colors.grey, letterSpacing: 0.5),
          ),
          const SizedBox(height: 10),
          Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 92,
                height: 92,
                child: CircularProgressIndicator(
                  value: pct,
                  strokeWidth: 7,
                  backgroundColor: scheme.surfaceContainerHighest,
                  valueColor: AlwaysStoppedAnimation<Color>(valueColor),
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    value >= min && value <= max
                        ? value.toInt().toString()
                        : '--',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    unit,
                    style: const TextStyle(fontSize: 10, color: Colors.grey),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _GpsRadarPainter extends CustomPainter {
  final bool fix;
  final int satellites;

  _GpsRadarPainter({required this.fix, required this.satellites});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final paintRing = Paint()
      ..color = Colors.cyanAccent.withValues(alpha: 0.15)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    // Draw concentric radar circles
    canvas.drawCircle(center, 30, paintRing);
    canvas.drawCircle(center, 60, paintRing);
    canvas.drawCircle(center, 90, paintRing);

    // Crosshairs
    final paintCross = Paint()
      ..color = Colors.cyanAccent.withValues(alpha: 0.2)
      ..strokeWidth = 1.0;
    canvas.drawLine(Offset(0, center.dy), Offset(size.width, center.dy), paintCross);
    canvas.drawLine(Offset(center.dx, 0), Offset(center.dx, size.height), paintCross);

    // Draw vessel marker in center if fixed
    final paintVessel = Paint()
      ..color = fix ? Colors.greenAccent : Colors.orangeAccent
      ..style = PaintingStyle.fill;

    canvas.drawCircle(center, 6, paintVessel);

    // Pulse ring around vessel
    final paintPulse = Paint()
      ..color = (fix ? Colors.greenAccent : Colors.orangeAccent).withValues(alpha: 0.4)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawCircle(center, 14, paintPulse);
  }

  @override
  bool shouldRepaint(covariant _GpsRadarPainter oldDelegate) {
    return oldDelegate.fix != fix || oldDelegate.satellites != satellites;
  }
}
