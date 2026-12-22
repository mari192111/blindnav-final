import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import '../models/detection_log.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;

  DatabaseHelper._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('cane_hazards.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, filePath);

    return await openDatabase(
      path,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE hazard_logs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            obstacleClass TEXT NOT NULL,
            distanceCm INTEGER NOT NULL,
            timestamp TEXT NOT NULL
          )
        ''');
      },
    );
  }

  Future<int> insertLog(DetectionLog log) async {
    final db = await database;
    return await db.insert('hazard_logs', log.toMap());
  }

  Future<List<DetectionLog>> getRecentLogs({int limit = 5}) async {
    final db = await database;
    final result = await db.query(
      'hazard_logs',
      orderBy: 'id DESC',
      limit: limit,
    );
    return result.map((json) => DetectionLog.fromMap(json)).toList();
  }

  Future<void> close() async {
    final db = _database;
    if (db != null) {
      await db.close();
    }
  }
}