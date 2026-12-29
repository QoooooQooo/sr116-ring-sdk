import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../services/app_controller.dart';
import '../../theme/app_theme.dart';

/// Tab 3: SR116 Smart Ring Control Center, BLE Scanner, Live/Offline Audio Sync,
/// Touch/HID Toggles, T3 Code Mobile Remote Bridge, and Raw Hex Debugger.
class RingTab extends StatefulWidget {
  const RingTab({super.key, required this.controller});

  final AppController controller;

  @override
  State<RingTab> createState() => _RingTabState();
}

class _RingTabState extends State<RingTab> {
  final TextEditingController _t3UrlCtrl =
      TextEditingController(text: 'http://192.168.1.100:3773');
  final TextEditingController _t3TokenCtrl = TextEditingController();
  final TextEditingController _t3PromptCtrl = TextEditingController();

  @override
  void dispose() {
    _t3UrlCtrl.dispose();
    _t3TokenCtrl.dispose();
    _t3PromptCtrl.dispose();
    super.dispose();
  }

  Future<void> _openBleScannerSheet() async {
    widget.controller.bleService.startScan();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => ListenableBuilder(
        listenable: widget.controller.bleService,
        builder: (ctx, _) {
          final ble = widget.controller.bleService;
          return SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.68,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 12, 10),
                  child: Row(
                    children: [
                      const Text(
                        '扫描附近 SR116 智能戒指',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                      ),
                      const Spacer(),
                      if (ble.isScanning)
                        const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      else
                        TextButton(
                          onPressed: ble.startScan,
                          child: const Text('重新扫描'),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Color(0xFFEEF2FF),
                    child: Icon(Icons.science_rounded, color: AppTheme.primaryIndigo),
                  ),
                  title: const Text('无真机？一键连接演示戒指 (Demo SR116)'),
                  subtitle: const Text('完整体验离线同步、日历归档、心率血氧与震动反馈'),
                  trailing: FilledButton(
                    onPressed: () {
                      ble.enableDemoRing();
                      Navigator.pop(ctx);
                    },
                    child: const Text('启用'),
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ble.discoveredRings.isEmpty
                      ? const Center(child: Text('正在搜索 BLE 广播 (优先高亮 0x594A / 56FF / 6800)...'))
                      : ListView.builder(
                          itemCount: ble.discoveredRings.length,
                          itemBuilder: (ctx, i) {
                            final d = ble.discoveredRings[i];
                            return ListTile(
                              leading: CircleAvatar(
                                backgroundColor: d.isCandidateRing
                                    ? AppTheme.emeraldHealth.withValues(alpha: 0.14)
                                    : AppTheme.surfaceCanvas,
                                child: Icon(
                                  Icons.bluetooth_rounded,
                                  color: d.isCandidateRing
                                      ? AppTheme.emeraldHealth
                                      : AppTheme.inkSecondary,
                                ),
                              ),
                              title: Text(d.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                              subtitle: Text('${d.protocolHint} · ${d.id} · ${d.rssi} dBm'),
                              trailing: FilledButton.tonal(
                                onPressed: () {
                                  Navigator.pop(ctx);
                                  ble.connectById(d.id, displayName: d.name);
                                },
                                child: const Text('连接'),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
    await widget.controller.bleService.stopScan();
  }

  @override
  Widget build(BuildContext context) {
    final ble = widget.controller.bleService;
    final state = ble.deviceState;
    final t3 = widget.controller.t3Client;

    return Scaffold(
      appBar: AppBar(
        title: const Text('我的戒指'),
        actions: [
          TextButton.icon(
            onPressed: _openBleScannerSheet,
            icon: const Icon(Icons.bluetooth_searching_rounded, size: 18),
            label: Text(state.connected ? '切换设备' : '扫描连接'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          // Hero Device Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceCanvas,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: AppTheme.borderSubtle),
                        ),
                        child: Icon(
                          Icons.radio_button_checked_rounded,
                          size: 34,
                          color: state.connected ? AppTheme.inkPrimary : Colors.grey,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(state.deviceName, style: Theme.of(context).textTheme.titleMedium),
                            const SizedBox(height: 4),
                            Text(
                              state.connected
                                  ? '● 已连接 · 电量 ${state.batteryPercent ?? "--"}%${state.isCharging ? " (充电中)" : ""} · 固件 v${state.firmwareVersion ?? "--"}'
                                  : '○ 未连接 · 点击右上角扫描或启用演示戒指',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: state.connected ? AppTheme.emeraldHealth : AppTheme.inkSecondary,
                              ),
                            ),
                            if (state.macAddress != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                'MAC ${state.macAddress} · Type ${state.protocolType} · MTU ${state.mtu}',
                                style: Theme.of(context).textTheme.labelMedium,
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (state.connected)
                        IconButton(
                          tooltip: '断开连接',
                          icon: const Icon(Icons.link_off_rounded),
                          onPressed: ble.disconnect,
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  LinearProgressIndicator(
                    value: state.isSyncingOffline ? state.syncProgress : (state.connected ? 1 : 0),
                    borderRadius: BorderRadius.circular(8),
                    minHeight: 7,
                    backgroundColor: AppTheme.surfaceCanvas,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          state.syncStatusText,
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ),
                      TextButton(
                        onPressed: state.connected
                            ? () {
                                if (state.isDemoMode) {
                                  widget.controller.runDemoOfflineSyncBatch();
                                } else {
                                  ble.startOfflineSync();
                                }
                              }
                            : _openBleScannerSheet,
                        child: Text(state.connected ? '立即同步离线录音' : '连接设备'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Live Recording Controls (P0)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('实时麦克风音频流 (16kHz Raw Opus)',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          icon: Icon(
                            state.isLiveRecording && state.liveAudioMode == 1
                                ? Icons.stop_rounded
                                : Icons.mic_rounded,
                          ),
                          label: Text(
                            state.isLiveRecording && state.liveAudioMode == 1
                                ? '停止录音 (${state.liveFramesReceived}帧)'
                                : '实时在线录音',
                          ),
                          onPressed: !state.connected
                              ? null
                              : () {
                                  if (state.isLiveRecording) {
                                    ble.stopLiveRecording();
                                  } else {
                                    ble.startLiveRecording(aiDialog: false);
                                  }
                                },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          icon: Icon(
                            state.isLiveRecording && state.liveAudioMode == 2
                                ? Icons.stop_rounded
                                : Icons.graphic_eq_rounded,
                          ),
                          label: Text(
                            state.isLiveRecording && state.liveAudioMode == 2
                                ? '停止推流'
                                : 'AI 对话推流',
                          ),
                          onPressed: !state.connected
                              ? null
                              : () {
                                  if (state.isLiveRecording) {
                                    ble.stopLiveRecording();
                                  } else {
                                    ble.startLiveRecording(aiDialog: true);
                                  }
                                },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Icon(Icons.touch_app_outlined, size: 16, color: AppTheme.inkSecondary),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'AM-DF6D 单点触摸监听 (0x0028)：${state.lastButtonEvent}',
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Touch & HID Controls (P1)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('交互与 HID 控制', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('短视频刷屏 HID 控制 (0x003B)'),
                    subtitle: const Text('关闭后可防止日常佩戴误触上下划屏'),
                    value: state.shortVideoHidEnabled ?? false,
                    onChanged: state.connected ? ble.setShortVideoHid : null,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('遥控自拍 HID 控制 (0x0046)'),
                    subtitle: const Text('控制三击是否触发系统拍照'),
                    value: state.cameraHidEnabled ?? false,
                    onChanged: state.connected ? ble.setCameraHid : null,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('长按戒指自动开启实时录音'),
                    subtitle: const Text('收到 0x0028 按下即录、抬手即停并入日历'),
                    value: ble.longPressAutoRecord,
                    onChanged: (v) {
                      ble.longPressAutoRecord = v;
                      setState(() {});
                    },
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.vibration_rounded, size: 18),
                          label: const Text('查找戒指 (震动/闪灯)'),
                          onPressed: state.connected ? () => ble.vibrateRing(times: 3) : null,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.access_time_rounded, size: 18),
                          label: const Text('同步戒指时间'),
                          onPressed: state.connected ? ble.syncRingTime : null,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // T3 Code Mobile Remote Control Card (Voice -> Computer Claude Code / Codex / Antigravity)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.terminal_rounded, color: AppTheme.primaryIndigo),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'T3 Code 电脑端语音遥控',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: t3.connected
                              ? AppTheme.emeraldHealth.withValues(alpha: 0.12)
                              : AppTheme.surfaceCanvas,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          t3.connected ? 'WS 已连' : '未连接',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: t3.connected ? AppTheme.emeraldHealth : AppTheme.inkSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(t3.statusMessage, style: Theme.of(context).textTheme.labelMedium),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _t3UrlCtrl,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'T3 Server 地址 (局域网 / Tailscale / Cloudflare Tunnel)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _t3TokenCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Bearer Token / 配对码（可选）',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonal(
                          onPressed: () => t3.connect(
                            baseUrl: _t3UrlCtrl.text,
                            tokenOrPairingCode: _t3TokenCtrl.text,
                            demoMode: false,
                          ),
                          child: const Text('连接真实 Server'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => t3.connect(
                            baseUrl: _t3UrlCtrl.text,
                            tokenOrPairingCode: '',
                            demoMode: true,
                          ),
                          child: const Text('演示模式连接'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: ['claude-code', 'codex', 'antigravity'].map((p) {
                      return ChoiceChip(
                        label: Text(p),
                        selected: t3.selectedProvider == p,
                        onSelected: (_) {
                          t3.selectedProvider = p;
                          setState(() {});
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _t3PromptCtrl,
                          decoration: const InputDecoration(
                            isDense: true,
                            hintText: '直接发任务，或对戒指说「指令，电脑：…」',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () {
                          final txt = _t3PromptCtrl.text.trim();
                          if (txt.isEmpty) return;
                          _t3PromptCtrl.clear();
                          t3.dispatchVoicePrompt(prompt: txt);
                        },
                        child: const Text('派发'),
                      ),
                    ],
                  ),
                  if (t3.threads.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    ...t3.threads.take(4).map((th) {
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceCanvas,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.borderSubtle),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  '[${th.provider}] ${th.title}',
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                ),
                                const Spacer(),
                                Text(th.status, style: Theme.of(context).textTheme.labelMedium),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(th.lastMessage, style: Theme.of(context).textTheme.bodyMedium),
                            if (th.pendingApprovalCommand != null) ...[
                              const SizedBox(height: 6),
                              Text(
                                '待审批命令：${th.pendingApprovalCommand}',
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                  color: AppTheme.flagOrange,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  FilledButton.tonal(
                                    onPressed: () => t3.respondApproval(th.id, approved: true),
                                    child: const Text('批准执行'),
                                  ),
                                  const SizedBox(width: 8),
                                  OutlinedButton(
                                    onPressed: () => t3.respondApproval(th.id, approved: false),
                                    child: const Text('拒绝'),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      );
                    }),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // BLE Raw Hex Debugger Drawer
          Card(
            child: ExpansionTile(
              title: Text('BLE 十六进制调试日志 (${ble.logs.length})',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('用于真机联调验证 56FF/33F3/33F4 明文数据包'),
              childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              children: ble.logs.take(25).map((log) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${DateFormat('HH:mm:ss').format(log.timestamp)} [${log.direction}] ',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          '${log.summary}${log.hex.isNotEmpty ? "\n${log.hex}" : ""}',
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}
