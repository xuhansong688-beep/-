import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

class Memo {
  const Memo(
    this.id,
    this.version,
    this.title,
    this.dueAt,
    this.timeZone, {
    this.status = 'active',
    this.completedAt,
  });

  final String id;
  final int version;
  final String title;
  final DateTime? dueAt;
  final String timeZone;
  final String status;
  final DateTime? completedAt;

  bool get isCompleted => status == 'completed';

  factory Memo.fromRecord(Map<String, dynamic> record) {
    final payload = record['payload'] as Map<String, dynamic>;
    final dueAt = payload['due_at'] as String?;
    final completedAt = payload['completed_at'] as String?;
    return Memo(
      record['record_id'] as String,
      record['version'] as int,
      payload['title'] as String,
      dueAt == null ? null : DateTime.parse(dueAt),
      payload['time_zone'] as String,
      status: payload['status'] as String? ?? 'active',
      completedAt: completedAt == null ? null : DateTime.parse(completedAt),
    );
  }
}

class DaynoteException implements Exception {
  const DaynoteException(this.message, {this.status});

  final String message;
  final int? status;

  @override
  String toString() => message;
}

class DaynoteClient {
  DaynoteClient(this.endpoint, {http.Client? transport})
    : _transport = transport ?? http.Client() {
    final loopback = const {
      'localhost',
      '127.0.0.1',
      '::1',
    }.contains(endpoint.host);
    if (endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty ||
        (endpoint.scheme != 'https' &&
            !(endpoint.scheme == 'http' && loopback))) {
      throw const DaynoteException('请输入 HTTPS 服务地址。');
    }
  }

  final Uri endpoint;
  final http.Client _transport;
  final _memos = <String, Memo>{};
  final _memoChanges = StreamController<void>.broadcast();
  Stream<void> get memoChanges => _memoChanges.stream;
  final _seenVersions = <String, int>{};
  String? _token;
  int _cursor = 0;
  Map<String, Object?>? _pending;

  bool get hasPendingEdit => _pending != null;

  List<Memo> get memos {
    return _memos.values.toList()..sort((first, second) {
      final firstDue = first.dueAt;
      final secondDue = second.dueAt;
      if (firstDue != null && secondDue != null) {
        final byTime = firstDue.compareTo(secondDue);
        if (byTime != 0) return byTime;
      } else if (firstDue != null || secondDue != null) {
        return firstDue == null ? 1 : -1;
      }
      return first.title.compareTo(second.title);
    });
  }

  Future<void> signIn(String username, String password) async {
    final response = await _post('/v1/session', {
      'username': username,
      'password': password,
    });
    _token = response['token'] as String;
  }

  Future<void> refresh() => _sync();

  Future<Map<String, dynamic>> syncRecords(
    int cursor,
    List<Map<String, Object?>> mutations,
  ) => _post('/v1/sync', {'cursor': cursor, 'mutations': mutations});

  Future<Map<String, dynamic>> reviewSettings() =>
      _jsonRequest('GET', '/v1/review-settings');

  Future<Map<String, dynamic>> setReviewSettings(
    String provider,
    String tone, {
    required bool consent,
  }) => _jsonRequest(
    'PUT',
    '/v1/review-settings',
    body: {'provider': provider, 'consent': consent, 'tone': tone},
  );

  Future<Map<String, dynamic>> startReview(
    String journalId,
    String tone,
    String operationId,
  ) => _jsonRequest(
    'POST',
    '/v1/reviews',
    timeout: const Duration(seconds: 45),
    body: {'journal_id': journalId, 'tone': tone, 'operation_id': operationId},
  );

  Future<Map<String, dynamic>> sendReviewMessage(
    String reviewId,
    String text,
    String operationId,
  ) => _jsonRequest(
    'POST',
    '/v1/reviews/${Uri.encodeComponent(reviewId)}/messages',
    timeout: const Duration(seconds: 45),
    body: {'text': text, 'operation_id': operationId},
  );

  Future<Map<String, dynamic>> getPlan(String reviewId) =>
      _jsonRequest('GET', '/v1/reviews/${Uri.encodeComponent(reviewId)}/plan');

  Future<Map<String, dynamic>> generatePlan(
    String reviewId,
    DateTime targetDate,
  ) => _jsonRequest(
    'POST',
    '/v1/reviews/${Uri.encodeComponent(reviewId)}/plan',
    timeout: const Duration(seconds: 45),
    body: {
      'start': _localTimestamp(targetDate),
      'end': _localTimestamp(
        DateTime(targetDate.year, targetDate.month, targetDate.day + 1),
      ),
    },
  );

  Future<Map<String, dynamic>> editPlanItem(
    String planId,
    String itemId, {
    required int revision,
    required String title,
    required String? time,
  }) => _jsonRequest(
    'PUT',
    '/v1/plans/${Uri.encodeComponent(planId)}/items/${Uri.encodeComponent(itemId)}',
    body: {'revision': revision, 'title': title, 'time': time},
  );

  Future<Map<String, dynamic>> addPlanMemos(
    String planId,
    int revision,
    Map<String, DateTime> items,
  ) async {
    final response = await _post(
      '/v1/plans/${Uri.encodeComponent(planId)}/memos',
      {
        'revision': revision,
        'time_zone': const String.fromEnvironment(
          'DAYNOTE_TIME_ZONE',
          defaultValue: 'UTC',
        ),
        'items': items.map((id, dueAt) => MapEntry(id, _localTimestamp(dueAt))),
      },
    );
    for (final record
        in (response['memos'] as List).cast<Map<String, dynamic>>()) {
      _applyRecord(record);
    }
    return response['plan'] as Map<String, dynamic>;
  }

  static String _localTimestamp(DateTime value) {
    final local = value.toLocal();
    final minutes = local.timeZoneOffset.inMinutes;
    final sign = minutes < 0 ? '-' : '+';
    final hours = (minutes.abs() ~/ 60).toString().padLeft(2, '0');
    final remainder = (minutes.abs() % 60).toString().padLeft(2, '0');
    return '${local.toIso8601String()}$sign$hours:$remainder';
  }

  Future<void> saveMemo({
    required String title,
    required String timeZone,
    DateTime? dueAt,
    Memo? existing,
    String? status,
  }) {
    return _queue(existing, {
      'title': title.trim(),
      'due_at': dueAt?.toUtc().toIso8601String(),
      'time_zone': timeZone,
      'status': status ?? existing?.status ?? 'active',
    });
  }

  Future<void> deleteMemo(Memo memo) => _queue(memo, null);

  Future<void> setMemoCompleted(Memo memo, bool completed) => saveMemo(
    title: memo.title,
    timeZone: memo.timeZone,
    dueAt: memo.dueAt,
    existing: memo,
    status: completed ? 'completed' : 'active',
  );

  Future<void> retryEdit() => _sync();

  Future<void> registerDevice(
    String id,
    String token,
    String environment,
  ) async {
    await _request(
      'PUT',
      '/v1/devices/${Uri.encodeComponent(id)}',
      body: {'token': token, 'environment': environment},
      expectedStatus: 204,
    );
  }

  Future<void> unregisterDevice(String id) async {
    await _request(
      'DELETE',
      '/v1/devices/${Uri.encodeComponent(id)}',
      expectedStatus: 204,
    );
  }

  Future<void> _queue(Memo? existing, Map<String, Object?>? payload) {
    if (_pending != null) {
      throw const DaynoteException('请先重试上一条修改。');
    }
    _pending = {
      'operation_id': const Uuid().v4(),
      'record_id': existing?.id ?? const Uuid().v4(),
      'kind': 'memo',
      'base_version': existing?.version ?? 0,
      'payload': payload,
      'delete': payload == null,
    };
    return _sync();
  }

  Future<void> _sync() async {
    var hasMore = true;
    var conflict = false;
    while (hasMore) {
      final pending = _pending;
      final Map<String, dynamic> response;
      try {
        response = await syncRecords(_cursor, [?pending]);
      } on DaynoteException catch (error) {
        if (error.status == 422 || error.status == 409) _pending = null;
        rethrow;
      }
      for (final change
          in (response['changes'] as List).cast<Map<String, dynamic>>()) {
        _applyRecord(change);
      }
      if (pending != null) {
        final result =
            (response['results'] as List).single as Map<String, dynamic>;
        final record = result['record'] as Map<String, dynamic>?;
        if (record != null) _applyRecord(record);
        conflict = result['status'] == 'conflict';
        _pending = null;
      }
      _cursor = response['cursor'] as int;
      hasMore = response['has_more'] as bool;
    }
    if (conflict) {
      throw const DaynoteException('另一台设备已更新这项备忘。请查看最新内容后再修改。');
    }
  }

  void _applyRecord(Map<String, dynamic> record) {
    final id = record['record_id'] as String;
    final version = record['version'] as int;
    if (version <= (_seenVersions[id] ?? 0)) return;
    if (record['kind'] != 'memo') return;
    if (record['deleted'] as bool) {
      _memos.remove(id);
    } else {
      _memos[id] = Memo.fromRecord(record);
    }
    _seenVersions[id] = version;
    if (!_memoChanges.isClosed) _memoChanges.add(null);
  }

  Future<Map<String, dynamic>> _post(String path, Map<String, Object?> body) =>
      _jsonRequest('POST', path, body: body);

  Future<Map<String, dynamic>> _jsonRequest(
    String method,
    String path, {
    Map<String, Object?>? body,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final response = await _request(
      method,
      path,
      body: body,
      expectedStatus: 200,
      timeout: timeout,
    );
    try {
      return jsonDecode(utf8.decode(response.bodyBytes))
          as Map<String, dynamic>;
    } on FormatException {
      throw const DaynoteException('服务返回了无法读取的内容。');
    }
  }

  Future<http.Response> _request(
    String method,
    String path, {
    Map<String, Object?>? body,
    required int expectedStatus,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    try {
      final request = http.Request(method, endpoint.resolve(path))
        ..followRedirects = false;
      if (body != null) {
        request.body = jsonEncode(body);
        request.headers['content-type'] = 'application/json; charset=utf-8';
      }
      if (_token != null) request.headers['authorization'] = 'Bearer $_token';
      final response = await _send(request).timeout(timeout);
      if (response.statusCode == 401) {
        throw const DaynoteException('账户、密码或登录状态无效。');
      }
      if (response.statusCode != expectedStatus) {
        throw DaynoteException(
          '服务未接受请求（${response.statusCode}）。',
          status: response.statusCode,
        );
      }
      return response;
    } on TimeoutException {
      throw const DaynoteException('连接超时，请稍后重试。');
    } on http.ClientException {
      throw const DaynoteException('连接失败，请检查网络和服务地址。');
    }
  }

  Future<http.Response> _send(http.Request request) async {
    return http.Response.fromStream(await _transport.send(request));
  }

  void close() {
    _transport.close();
    unawaited(_memoChanges.close());
  }
}
