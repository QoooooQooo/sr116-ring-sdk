import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

class T3RemoteThread {
  const T3RemoteThread({
    required this.id,
    required this.title,
    required this.provider,
    required this.status,
    required this.lastMessage,
    required this.updatedAt,
    this.pendingApprovalCommand,
    this.worktreeBranch,
  });

  final String id;
  final String title;
  final String provider; // "claude-code", "codex", "antigravity"
  final String status; // "running", "waiting_approval", "done", "queued"
  final String lastMessage;
  final DateTime updatedAt;
  final String? pendingApprovalCommand;
  final String? worktreeBranch;

  T3RemoteThread copyWith({
    String? status,
    String? lastMessage,
    DateTime? updatedAt,
    String? pendingApprovalCommand,
    bool clearPendingApproval = false,
  }) {
    return T3RemoteThread(
      id: id,
      title: title,
      provider: provider,
      status: status ?? this.status,
      lastMessage: lastMessage ?? this.lastMessage,
      updatedAt: updatedAt ?? this.updatedAt,
      pendingApprovalCommand:
          clearPendingApproval ? null : (pendingApprovalCommand ?? this.pendingApprovalCommand),
      worktreeBranch: worktreeBranch,
    );
  }
}

/// Lightweight mobile remote control client modeled after `pingdotgg/t3code`.
///
/// Protocol alignment:
/// 1. Pairing exchange: `POST /oauth/token` with pairing code (`t3 auth pairing create`)
/// 2. Short-lived WS ticket: `POST /api/auth/websocket-ticket` with Bearer token
/// 3. Authenticated WS RPC upgrade: `GET /ws?ticket=<ticket>`
/// Supports LAN Wi-Fi, Tailscale private IP, Cloudflare Tunnel (`https://...`),
/// plus a built-in Local Demo Mode so the voice->T3 workflow can be verified immediately.
class T3CodeClient extends ChangeNotifier {
  String serverUrl = 'http://192.168.1.100:3773';
  String sessionToken = '';
  bool connected = false;
  bool simulatedDemo = false;
  String statusMessage = '未连接电脑端 T3 Code Server';
  String selectedProvider = 'claude-code'; // claude-code | codex | antigravity

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _wsSub;
  final List<T3RemoteThread> _threads = [];

  List<T3RemoteThread> get threads => List.unmodifiable(_threads);

  /// Connect either via real T3 Code HTTP ticket + WebSocket handshake or Demo simulation.
  Future<bool> connect({
    required String baseUrl,
    required String tokenOrPairingCode,
    bool demoMode = false,
  }) async {
    await disconnect();
    serverUrl = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    sessionToken = tokenOrPairingCode.trim();

    if (demoMode) {
      simulatedDemo = true;
      connected = true;
      statusMessage = '已连接演示 T3 Code Server (LAN/Tailscale 模拟)';
      if (_threads.isEmpty) {
        _threads.add(
          T3RemoteThread(
            id: 'demo-t3-1',
            title: 'SR116 BLE 协议单元测试巡检',
            provider: 'codex',
            status: 'waiting_approval',
            lastMessage: 'Codex 已在独立 worktree 修复 1 处边界检查，等待你手机端一键审批提交。',
            updatedAt: DateTime.now().subtract(const Duration(minutes: 6)),
            pendingApprovalCommand: 'git commit -m "fix: guard opus frame remainder"',
            worktreeBranch: 't3/codex-opus-guard',
          ),
        );
      }
      notifyListeners();
      return true;
    }

    try {
      statusMessage = '正在向 $serverUrl 请求 WebSocket 一次性票据...';
      notifyListeners();

      final ticketUri = Uri.parse('$serverUrl/api/auth/websocket-ticket');
      final headers = <String, String>{
        'Content-Type': 'application/json',
        if (sessionToken.isNotEmpty) 'Authorization': 'Bearer $sessionToken',
      };
      final resp = await http
          .post(ticketUri, headers: headers, body: jsonEncode(const {}))
          .timeout(const Duration(seconds: 6));

      String? ticket;
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final data = jsonDecode(resp.body);
        if (data is Map && data['ticket'] is String) {
          ticket = data['ticket'] as String;
        }
      }

      final wsScheme = serverUrl.startsWith('https://') ? 'wss://' : 'ws://';
      final hostPath = serverUrl.replaceFirst(RegExp(r'^https?://'), '');
      final wsUri = Uri.parse(
        ticket != null ? '$wsScheme$hostPath/ws?ticket=$ticket' : '$wsScheme$hostPath/ws',
      );

      _channel = WebSocketChannel.connect(wsUri);
      await _channel!.ready.timeout(const Duration(seconds: 6));
      connected = true;
      simulatedDemo = false;
      statusMessage = '已通过 WebSocket RPC 连接到 $serverUrl';

      _wsSub = _channel!.stream.listen(
        _handleServerEvent,
        onError: (Object err) {
          connected = false;
          statusMessage = '连接中断：$err';
          notifyListeners();
        },
        onDone: () {
          connected = false;
          statusMessage = 'T3 Code 连接已关闭';
          notifyListeners();
        },
      );
      notifyListeners();
      return true;
    } catch (e) {
      connected = false;
      statusMessage = '连接失败（可切换演示模式测试）：$e';
      notifyListeners();
      return false;
    }
  }

  /// Dispatch a voice-transcribed or typed prompt to T3 Code Server.
  Future<T3RemoteThread> dispatchVoicePrompt({
    required String prompt,
    String? provider,
  }) async {
    final targetProvider = provider ?? selectedProvider;
    final id = 'thread-${DateTime.now().millisecondsSinceEpoch}';
    final thread = T3RemoteThread(
      id: id,
      title: prompt.length <= 22 ? prompt : '${prompt.substring(0, 22)}…',
      provider: targetProvider,
      status: connected ? 'running' : 'queued',
      lastMessage: connected
          ? '已派发给电脑端 $targetProvider（独立 Git worktree 执行中）'
          : '未连接电脑端，已加入待发送队列：$prompt',
      updatedAt: DateTime.now(),
      worktreeBranch: 't3/$targetProvider-${id.substring(id.length - 4)}',
    );
    _threads.insert(0, thread);

    if (connected && !simulatedDemo && _channel != null) {
      final rpcEnvelope = {
        'jsonrpc': '2.0',
        'id': id,
        'method': 'orchestration.thread.createAndRun',
        'params': {
          'provider': targetProvider,
          'prompt': prompt,
          'source': 'sr116-ring-voice',
          'isolateWorktree': true,
        },
      };
      _channel!.sink.add(jsonEncode(rpcEnvelope));
    } else if (connected && simulatedDemo) {
      Future<void>.delayed(const Duration(seconds: 2), () {
        final idx = _threads.indexWhere((t) => t.id == id);
        if (idx >= 0) {
          _threads[idx] = _threads[idx].copyWith(
            status: 'waiting_approval',
            lastMessage: '$targetProvider 已完成分析与代码改动，等待你在手机端确认执行。',
            pendingApprovalCommand: 'flutter test && git status',
            updatedAt: DateTime.now(),
          );
          notifyListeners();
        }
      });
    }

    notifyListeners();
    return thread;
  }

  /// Approve or reject a pending command from the phone UI (just like T3 Code mobile).
  Future<void> respondApproval(String threadId, {required bool approved}) async {
    final idx = _threads.indexWhere((t) => t.id == threadId);
    if (idx < 0) return;

    if (connected && !simulatedDemo && _channel != null) {
      _channel!.sink.add(jsonEncode({
        'jsonrpc': '2.0',
        'id': 'approve-$threadId',
        'method': 'orchestration.approval.respond',
        'params': {'threadId': threadId, 'approved': approved},
      }));
    }

    _threads[idx] = _threads[idx].copyWith(
      status: approved ? 'done' : 'rejected',
      lastMessage: approved ? '已在手机端批准执行，任务完成。' : '已在手机端拒绝本次操作。',
      updatedAt: DateTime.now(),
      clearPendingApproval: true,
    );
    notifyListeners();
  }

  void _handleServerEvent(dynamic raw) {
    try {
      final decoded = jsonDecode(raw.toString());
      if (decoded is! Map<String, dynamic>) return;
      final method = decoded['method']?.toString() ?? '';
      final params = decoded['params'];
      if (method.contains('thread') && params is Map<String, dynamic>) {
        final tid = params['threadId']?.toString() ?? 'srv-${DateTime.now().millisecondsSinceEpoch}';
        final msg = params['message']?.toString() ?? raw.toString();
        final idx = _threads.indexWhere((t) => t.id == tid);
        if (idx >= 0) {
          _threads[idx] = _threads[idx].copyWith(
            status: params['status']?.toString() ?? _threads[idx].status,
            lastMessage: msg,
            pendingApprovalCommand: params['approvalCommand']?.toString(),
            updatedAt: DateTime.now(),
          );
        } else {
          _threads.insert(
            0,
            T3RemoteThread(
              id: tid,
              title: params['title']?.toString() ?? '电脑端线程',
              provider: params['provider']?.toString() ?? selectedProvider,
              status: params['status']?.toString() ?? 'running',
              lastMessage: msg,
              updatedAt: DateTime.now(),
              pendingApprovalCommand: params['approvalCommand']?.toString(),
            ),
          );
        }
        notifyListeners();
      }
    } catch (_) {
      // Ignore malformed non-JSON heartbeat frames
    }
  }

  Future<void> disconnect({bool notify = true}) async {
    await _wsSub?.cancel();
    _wsSub = null;
    await _channel?.sink.close();
    _channel = null;
    connected = false;
    simulatedDemo = false;
    if (notify) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    disconnect(notify: false);
    super.dispose();
  }
}
