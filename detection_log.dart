class DetectionLog {
  final int? id;
  final String obstacleClass;
  final int distanceCm;
  final String timestamp;

  DetectionLog({
    this.id,
    required this.obstacleClass,
    required this.distanceCm,
    required this.timestamp,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'obstacleClass': obstacleClass,
      'distanceCm': distanceCm,
      'timestamp': timestamp,
    };
  }

  factory DetectionLog.fromMap(Map<String, dynamic> map) {
    return DetectionLog(
      id: map['id'] as int?,
      obstacleClass: map['obstacleClass'] as String,
      distanceCm: map['distanceCm'] as int,
      timestamp: map['timestamp'] as String,
    );
  }
}