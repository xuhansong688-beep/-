import 'dart:io';

import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

class JournalEntry {
  const JournalEntry(
    this.day,
    this.text,
    this.finished,
    this.version, {
    this.operationId,
    this.other,
  });

  final String day;
  final String text;
  final bool finished;
  final int version;
  final String? operationId;
  final JournalEntry? other;

  Map<String, Object?> get payload => {
    'date': day,
    'text': text,
    'status': finished ? 'finished' : 'draft',
  };

  factory JournalEntry.fromRecord(Map<String, Object?> record) {
    final payload = record['payload'] as Map<String, dynamic>;
    return JournalEntry(
      payload['date'] as String,
      payload['text'] as String,
      payload['status'] == 'finished',
      record['version'] as int,
    );
  }
}

class JournalStore {
  JournalStore(String filename) : this._(sqlite3.open(filename));
  JournalStore.memory() : this._(sqlite3.openInMemory());

  JournalStore._(this._db) {
    _db.execute('PRAGMA busy_timeout = 3000');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS entries (
        day TEXT PRIMARY KEY, text TEXT NOT NULL, finished INTEGER NOT NULL,
        version INTEGER NOT NULL, operation_id TEXT UNIQUE,
        other_text TEXT, other_finished INTEGER, other_version INTEGER
      );
      CREATE TABLE IF NOT EXISTS sync_state (id INTEGER PRIMARY KEY CHECK (id = 1), cursor INTEGER NOT NULL);
      INSERT OR IGNORE INTO sync_state (id, cursor) VALUES (1, 0);
    ''');
  }

  final Database _db;

  static String recordId(String day) =>
      const Uuid().v5(Namespace.url.value, 'daynote:journal:$day');

  static File fileFor(Uri endpoint, String username) {
    const configured = String.fromEnvironment('DAYNOTE_DATA_DIR');
    final separator = Platform.pathSeparator;
    final root = configured.isNotEmpty
        ? configured
        : Platform.isWindows
        ? '${Platform.environment['LOCALAPPDATA'] ?? Platform.environment['USERPROFILE'] ?? Directory.systemTemp.path}${separator}Daynote'
        : '${Directory.systemTemp.parent.path}${separator}Library${separator}Application Support${separator}Daynote';
    final profile = const Uuid().v5(
      Namespace.url.value,
      '${endpoint.origin}|$username',
    );
    return File('$root${separator}journal-$profile.sqlite');
  }

  int get cursor =>
      _db.select('SELECT cursor FROM sync_state WHERE id = 1').single['cursor']
          as int;

  JournalEntry? entry(String day) {
    final rows = _db.select('SELECT * FROM entries WHERE day = ?', [day]);
    return rows.isEmpty ? null : _fromRow(rows.single);
  }

  List<Map<String, Object?>> get pending => [
    for (final row in _db.select(
      '''SELECT * FROM entries
      WHERE operation_id IS NOT NULL AND other_version IS NULL ORDER BY day LIMIT 100''',
    ))
      {
        'operation_id': row['operation_id'],
        'record_id': recordId(row['day'] as String),
        'kind': 'journal',
        'base_version': row['version'],
        'payload': _fromRow(row).payload,
      },
  ];

  void save(String day, String text, {required bool finished}) {
    final previous = entry(day);
    if (previous?.other != null) {
      throw StateError('Choose one of the journal versions first');
    }
    if (previous != null &&
        previous.text == text &&
        previous.finished == finished) {
      return;
    }
    _put(
      JournalEntry(
        day,
        text,
        finished,
        previous?.version ?? 0,
        operationId: const Uuid().v4(),
      ),
    );
  }

  void resolve(String day, {required bool keepLocal}) {
    final local = entry(day);
    final other = local?.other;
    if (local == null || other == null) return;
    _put(
      keepLocal
          ? JournalEntry(
              day,
              local.text,
              local.finished,
              other.version,
              operationId: const Uuid().v4(),
            )
          : other,
    );
  }

  void applyPage({
    required int cursor,
    required List<Map<String, Object?>> changes,
    required List<Map<String, Object?>> results,
  }) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      for (final result in results) {
        final record = result['record'] as Map<String, Object?>?;
        if (record == null || record['kind'] != 'journal') continue;
        final remote = JournalEntry.fromRecord(record);
        final local = entry(remote.day);
        if (local?.operationId != result['operation_id']) continue;
        if (result['status'] == 'applied') {
          _put(remote);
        } else {
          _merge(remote);
        }
      }
      for (final record in changes) {
        if (record['kind'] == 'journal' && record['deleted'] != true) {
          _merge(JournalEntry.fromRecord(record));
        }
      }
      _db.execute(
        'UPDATE sync_state SET cursor = MAX(cursor, ?) WHERE id = 1',
        [cursor],
      );
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  void _merge(JournalEntry remote) {
    final local = entry(remote.day);
    if (local == null) {
      _put(remote);
      return;
    }
    if (remote.version <= (local.other?.version ?? local.version)) return;
    if (local.operationId == null && local.other == null ||
        (local.text == remote.text && local.finished == remote.finished)) {
      _put(remote);
    } else {
      _put(
        JournalEntry(
          local.day,
          local.text,
          local.finished,
          local.version,
          other: remote,
        ),
      );
    }
  }

  JournalEntry _fromRow(Row row) => JournalEntry(
    row['day'] as String,
    row['text'] as String,
    row['finished'] == 1,
    row['version'] as int,
    operationId: row['operation_id'] as String?,
    other: row['other_version'] == null
        ? null
        : JournalEntry(
            row['day'] as String,
            row['other_text'] as String,
            row['other_finished'] == 1,
            row['other_version'] as int,
          ),
  );

  void _put(JournalEntry entry) {
    final other = entry.other;
    _db.execute(
      '''INSERT OR REPLACE INTO entries
      (day, text, finished, version, operation_id, other_text, other_finished, other_version)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?)''',
      [
        entry.day,
        entry.text,
        entry.finished ? 1 : 0,
        entry.version,
        entry.operationId,
        other?.text,
        other == null ? null : (other.finished ? 1 : 0),
        other?.version,
      ],
    );
  }

  void close() => _db.close();
}
