import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/app_controller.dart';
import '../../theme/app_theme.dart';

/// Tab 5: Care/Accessibility Mode, Pure-Offline AI Model Manager (SenseVoice ONNX & Qwen GGUF),
/// Audio Retention Policy (30 days vs Permanent + Flag Protection), and Ring Safety Settings.
class SettingsTab extends StatelessWidget {
  const SettingsTab({super.key, required this.controller});

  final AppController controller;

  Future<void> _pickAndImportModel(BuildContext context, {required bool isAsr}) async {
    final files = await FilePicker.pickFiles(type: FileType.any);
    final path = files.isNotEmpty ? files.first.path : null;
    if (path == null) return;
    await controller.importOfflineModelFile(path, isAsr: isAsr);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(controller.lastBannerMessage ?? '模型已导入')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final storageKb = (controller.totalAudioBytes / 1024).toStringAsFixed(1);
    final flaggedCount = controller.entries.where((e) => e.isFlagged).length;

    return Scaffold(
      appBar: AppBar(title: const Text('设置与离线内核')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: [
          // Module E: Care & Accessibility Mode (Elderly / Children / Visually Impaired)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.accessibility_new_rounded, color: AppTheme.primaryIndigo),
                      const SizedBox(width: 8),
                      Text('关怀与无障碍模式', style: Theme.of(context).textTheme.titleMedium),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '面向中老年人、儿童及视障人士：大字高对比白底、极简 3 页导航、VoiceOver 语义朗读与离线语音播报。',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('开启大字关怀极简模式'),
                    value: controller.careModeEnabled,
                    onChanged: controller.setCareMode,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('语音自动播报结果与漏药提醒 (纯离线 TTS)'),
                    value: controller.ttsAutoReadEnabled,
                    onChanged: controller.setTtsAutoRead,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Module B.3: Audio Retention & Flag Protection Policy
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('离线音频留存与 Flag 保护策略', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(
                    '转写完成后不会立即删音频；超过周期仅清理未标 Flag 的音频文件，日历摘要和完整文字永久保留。',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 30, label: Text('保留 30 天')),
                      ButtonSegment(value: 90, label: Text('保留 90 天')),
                      ButtonSegment(value: 0, label: Text('永久保留')),
                    ],
                    selected: {controller.audioRetentionDays},
                    onSelectionChanged: (s) => controller.setAudioRetentionDays(s.first),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '已存音频：$storageKb KB · 永久保护 Flag：$flaggedCount 条',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ),
                      TextButton(
                        onPressed: () async {
                          await controller.runManualAudioRetentionSweep();
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(controller.lastBannerMessage ?? '检查完成')),
                            );
                          }
                        },
                        child: const Text('立即检查清理'),
                      ),
                    ],
                  ),
                  const Divider(height: 20),
                  Text('连续录音自动合并时间窗', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 15, label: Text('15 分钟')),
                      ButtonSegment(value: 30, label: Text('30 分钟')),
                      ButtonSegment(value: 60, label: Text('60 分钟')),
                    ],
                    selected: {controller.mergeWindowMinutes},
                    onSelectionChanged: (s) => controller.setMergeWindowMinutes(s.first),
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('同步并校验后自动清空戒指 Flash (0x0036)'),
                    subtitle: const Text('安全默认关闭，仅在确认手机端已妥善保存后再开启'),
                    value: controller.bleService.autoClearRingFlashAfterSync,
                    onChanged: controller.setAutoClearRingFlash,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Local Offline AI Models Center
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.memory_rounded, color: AppTheme.emeraldHealth),
                      const SizedBox(width: 8),
                      Text('纯离线端侧模型管理 (零联网)', style: Theme.of(context).textTheme.titleMedium),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '支持通过 iOS「文件」App 或 Mac Finder 文件共享直接拷贝权重到手机本地目录，全程无需联网。',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('离线 ASR：SenseVoice-Small (INT8 ONNX)'),
                    subtitle: Text(controller.asrService.statusLabel),
                    trailing: OutlinedButton(
                      onPressed: () => _pickAndImportModel(context, isAsr: true),
                      child: const Text('导入文件'),
                    ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('离线归纳 SLM：Qwen2.5-0.5B / 1.5B (GGUF)'),
                    subtitle: Text(controller.consolidator.activeModelLabel),
                    trailing: OutlinedButton(
                      onPressed: () => _pickAndImportModel(context, isAsr: false),
                      child: const Text('导入 GGUF'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Safety Notice Card
          Card(
            color: const Color(0xFFF8FAFC),
            child: const Padding(
              padding: EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.shield_outlined, color: AppTheme.emeraldHealth),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '硬件安全红线已启用：本 App 永久禁止调用 Dialog SUOTA 固件刷写、0x0027 重启/恢复出厂及 0x0043 强制解绑指令，确保 SR116 戒指安全不变砖。',
                      style: TextStyle(fontSize: 12.5, color: AppTheme.inkSecondary),
                    ),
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
