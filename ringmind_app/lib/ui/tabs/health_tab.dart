import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/app_controller.dart';
import '../../theme/app_theme.dart';

/// Tab 4: Apple-Health minimalist 2x2 Bento Grid for SR116 biometric sensors
/// (HRS3918H 50Hz HR & SpO2, Temperature, SC7A20HTR steps & sleep, Multi-Sport)
/// plus Local Offline AI Engine & Retention overview.
class HealthTab extends StatelessWidget {
  const HealthTab({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final ble = controller.bleService;
    final connected = ble.deviceState.connected;
    final h = ble.healthState;
    final flaggedCount = controller.entries.where((e) => e.isFlagged).length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('健康与端侧中心'),
        actions: [
          TextButton.icon(
            onPressed: connected ? ble.refreshStepsAndHistory : ble.enableDemoRing,
            icon: const Icon(Icons.sync_rounded, size: 18),
            label: Text(connected ? '同步体征' : '加载演示'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          // 2x2 Apple-Health Bento Grid
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 0.92,
            children: [
              // Card 1: Heart Rate + Sparkline
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.favorite_rounded, color: AppTheme.roseHeart, size: 18),
                          SizedBox(width: 6),
                          Text('实时心率', style: TextStyle(fontWeight: FontWeight.w600)),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${h.latestHr ?? "--"} bpm',
                        style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 6),
                      Expanded(
                        child: h.hrHistory.length < 2
                            ? const Center(
                                child: Text('HRS3918H', style: TextStyle(fontSize: 11, color: AppTheme.inkSecondary)),
                              )
                            : LineChart(
                                LineChartData(
                                  gridData: const FlGridData(show: false),
                                  titlesData: const FlTitlesData(show: false),
                                  borderData: FlBorderData(show: false),
                                  lineBarsData: [
                                    LineChartBarData(
                                      isCurved: true,
                                      barWidth: 2.5,
                                      color: AppTheme.roseHeart,
                                      dotData: const FlDotData(show: false),
                                      belowBarData: BarAreaData(
                                        show: true,
                                        color: AppTheme.roseHeart.withValues(alpha: 0.12),
                                      ),
                                      spots: List.generate(
                                        h.hrHistory.length,
                                        (i) => FlSpot(i.toDouble(), h.hrHistory[i].value),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                      ),
                      const SizedBox(height: 6),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.tonal(
                          onPressed: connected ? ble.toggleHeartRateMeasurement : null,
                          child: Text(h.measuringHr ? '停止测心率' : '开始测量'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Card 2: Blood Oxygen SpO2
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.water_drop_rounded, color: AppTheme.skySpo2, size: 18),
                          SizedBox(width: 6),
                          Text('血氧饱和度', style: TextStyle(fontWeight: FontWeight.w600)),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${h.latestSpo2 ?? "--"}%',
                        style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        h.latestTempCelsius != null
                            ? '体表温度 ${h.latestTempCelsius!.toStringAsFixed(1)} ℃'
                            : '血氧与体温传感器就绪',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      const Spacer(),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.tonal(
                          onPressed: connected ? ble.toggleSpo2Measurement : null,
                          child: Text(h.measuringSpo2 ? '停止测血氧' : '测血氧'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Card 3: Today Steps
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.directions_walk_rounded, color: AppTheme.emeraldHealth, size: 18),
                          SizedBox(width: 6),
                          Text('今日步数', style: TextStyle(fontWeight: FontWeight.w600)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${h.todaySteps} 步',
                        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${h.todayCalories} 千卡 · ${(h.todayDistanceMeters / 1000).toStringAsFixed(1)} 公里',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      const Spacer(),
                      const Text(
                        'SC7A20HTR 固件计步',
                        style: TextStyle(fontSize: 11, color: AppTheme.inkSecondary),
                      ),
                    ],
                  ),
                ),
              ),

              // Card 4: Last Night Sleep
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.nightlight_round, color: Color(0xFF7C3AED), size: 18),
                          SizedBox(width: 6),
                          Text('昨晚睡眠', style: TextStyle(fontWeight: FontWeight.w600)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${h.sleepMinutes ~/ 60}小时 ${h.sleepMinutes % 60}分',
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Row(
                          children: [
                            Expanded(
                              flex: h.deepSleepMinutes.clamp(1, 500),
                              child: Container(height: 10, color: const Color(0xFF6D28D9)),
                            ),
                            Expanded(
                              flex: h.lightSleepMinutes.clamp(1, 500),
                              child: Container(height: 10, color: const Color(0xFF60A5FA)),
                            ),
                            Expanded(
                              flex: h.awakeMinutes.clamp(1, 500),
                              child: Container(height: 10, color: const Color(0xFFF59E0B)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '深睡 ${h.deepSleepMinutes}m · 浅睡 ${h.lightSleepMinutes}m',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Multi-Sport & Temperature Controls
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('多运动模式 (0x0026) 与体温测量 (0x0014)',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('空闲'),
                        selected: h.activeSportMode == 0,
                        onSelected: connected ? (_) => ble.setMultiSportMode(0) : null,
                      ),
                      ChoiceChip(
                        label: const Text('健走'),
                        selected: h.activeSportMode == 1,
                        onSelected: connected ? (_) => ble.setMultiSportMode(1) : null,
                      ),
                      ChoiceChip(
                        label: const Text('跑步'),
                        selected: h.activeSportMode == 2,
                        onSelected: connected ? (_) => ble.setMultiSportMode(2) : null,
                      ),
                      ChoiceChip(
                        label: const Text('骑行'),
                        selected: h.activeSportMode == 3,
                        onSelected: connected ? (_) => ble.setMultiSportMode(3) : null,
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.thermostat_rounded, size: 16),
                        label: Text(h.measuringTemp ? '停止测体温' : '测体表温度'),
                        onPressed: connected ? ble.toggleTempMeasurement : null,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Local Offline AI & Storage Summary Card (mirrors approved white-light mockup)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('纯离线 AI 引擎与音频留存', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 10),
                  _StatusRow(
                    label: '离线语音识别',
                    badge: controller.asrService.statusLabel,
                    active: controller.asrService.isModelReady,
                  ),
                  const SizedBox(height: 8),
                  _StatusRow(
                    label: '轻量归纳分类',
                    badge: controller.consolidator.activeModelLabel,
                    active: true,
                  ),
                  const SizedBox(height: 8),
                  _StatusRow(
                    label: '音频保留策略',
                    badge:
                        '${controller.audioRetentionDays == 0 ? "永久保留" : "${controller.audioRetentionDays}天自动清理"} · $flaggedCount 条 Flag 保护',
                    active: true,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({
    required this.label,
    required this.badge,
    required this.active,
  });

  final String label;
  final String badge;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(label, style: const TextStyle(fontSize: 13.5, color: AppTheme.inkSecondary)),
        const Spacer(),
        Flexible(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: active
                  ? AppTheme.emeraldHealth.withValues(alpha: 0.1)
                  : AppTheme.surfaceCanvas,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              badge,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: active ? AppTheme.emeraldHealth : AppTheme.inkSecondary,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
