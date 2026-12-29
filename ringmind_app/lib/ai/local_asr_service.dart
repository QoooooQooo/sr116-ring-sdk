import 'dart:io';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

/// LAYER 2: Pure-Offline On-Device ASR Engine powered by `sherpa_onnx` + SenseVoice-Small (INT8).
///
/// Zero network calls. Automatically discovers local `model.int8.onnx` (or `model.onnx`)
/// and `tokens.txt` inside `<appDocs>/models/asr/` (which users can import via Files / Finder).
/// Loads on demand and frees native memory right after batch transcription to stay well
/// within iOS RAM limits.
class LocalAsrService {
  String? modelPath;
  String? tokensPath;
  bool _bindingsInitialized = false;

  bool get isModelReady => modelPath != null && tokensPath != null;

  String get statusLabel => isModelReady
      ? 'SenseVoice-Small (INT8) 本地就绪'
      : '待导入 SenseVoice ONNX 模型 (演示模式可用)';

  /// Scan `<asrDir>` for SenseVoice ONNX weights + tokens.txt.
  Future<void> scanLocalModelDirectory(Directory asrDir) async {
    if (!await asrDir.exists()) {
      modelPath = null;
      tokensPath = null;
      return;
    }
    File? foundModel;
    File? foundTokens;
    for (final entity in asrDir.listSync(recursive: true)) {
      if (entity is! File) continue;
      final lower = entity.path.toLowerCase();
      if (lower.endsWith('model.int8.onnx') || (foundModel == null && lower.endsWith('.onnx'))) {
        foundModel = entity;
      } else if (lower.endsWith('tokens.txt')) {
        foundTokens = entity;
      }
    }
    modelPath = foundModel?.path;
    tokensPath = foundTokens?.path;
  }

  /// Transcribe a local 16kHz 16-bit Mono WAV file completely offline.
  /// Returns null if model files have not been imported yet.
  Future<String?> transcribeWavFile(String wavPath) async {
    if (!isModelReady) return null;
    if (!await File(wavPath).exists()) return null;

    if (!_bindingsInitialized) {
      sherpa_onnx.initBindings();
      _bindingsInitialized = true;
    }

    final senseVoiceConfig = sherpa_onnx.OfflineSenseVoiceModelConfig(
      model: modelPath!,
      language: 'auto',
      useInverseTextNormalization: true,
    );
    final modelConfig = sherpa_onnx.OfflineModelConfig(
      senseVoice: senseVoiceConfig,
      tokens: tokensPath!,
      debug: false,
      numThreads: 2,
    );
    final recognizer = sherpa_onnx.OfflineRecognizer(
      sherpa_onnx.OfflineRecognizerConfig(model: modelConfig),
    );

    try {
      final waveData = sherpa_onnx.readWave(wavPath);
      final stream = recognizer.createStream();
      try {
        stream.acceptWaveform(
          samples: waveData.samples,
          sampleRate: waveData.sampleRate,
        );
        recognizer.decode(stream);
        final result = recognizer.getResult(stream);
        return result.text.trim();
      } finally {
        stream.free();
      }
    } finally {
      // Sequential memory hygiene: release ASR weights immediately before SLM loads.
      recognizer.free();
    }
  }
}
