import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

class VisionResult {
  final String? label;
  final double score;
  final String direction;
  final double meanLuma;
  final String debugSummary;

  const VisionResult(
    this.label,
    this.score,
    this.debugSummary, {
    this.direction = 'directly ahead',
    this.meanLuma = 128.0,
  });
}

class _WorkerInit {
  final SendPort replyPort;
  final Uint8List modelBytes;
  final List<String> labels;
  _WorkerInit(this.replyPort, this.modelBytes, this.labels);
}

class _JpegPacket {
  final SendPort replyPort;
  final Uint8List jpegBytes;
  _JpegPacket({required this.replyPort, required this.jpegBytes});
}

class _BoxCandidate {
  final String label;
  final double conf;
  final double cx;
  final double x1, y1, x2, y2;
  final double priority;
  const _BoxCandidate({
    required this.label,
    required this.conf,
    required this.cx,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
    required this.priority,
  });
}

const double _defaultThreshold = 0.25;
const double _iouThreshold = 0.45;
const Set<String> _ignoredLabels = {'0', 'object'};

String _formatSpokenLabel(String raw) {
  switch (raw.trim().toLowerCase()) {
    case 'chair':
      return 'chair';
    case 'door':
      return 'door';
    case 'motorcycle':
      return 'motorcycle';
    case 'people':
      return 'person';
    case 'table':
      return 'table';
    case 'vehicle':
      return 'vehicle';
    default:
      return raw.toLowerCase();
  }
}

String _directionFromCenterX(double cx) {
  if (cx < 0.35) return 'on your left';
  if (cx > 0.65) return 'on your right';
  return 'directly ahead';
}

double _thresholdForLabel(String spoken) {
  switch (spoken) {
    case 'table':
    case 'chair':
      return 0.001;
    case 'door':
    case 'person':
      return 0.25;
    case 'vehicle':
    case 'motorcycle':
      return 0.35;
    default:
      return _defaultThreshold;
  }
}

double _classPriorityMultiplier(String spoken) {
  return 1.0;
}

double _computeIoU(_BoxCandidate a, _BoxCandidate b) {
  final double ix1 = math.max(a.x1, b.x1);
  final double iy1 = math.max(a.y1, b.y1);
  final double ix2 = math.min(a.x2, b.x2);
  final double iy2 = math.min(a.y2, b.y2);
  final double iw = math.max(0.0, ix2 - ix1);
  final double ih = math.max(0.0, iy2 - iy1);
  final double inter = iw * ih;
  if (inter <= 0) return 0.0;
  final double areaA = (a.x2 - a.x1) * (a.y2 - a.y1);
  final double areaB = (b.x2 - b.x1) * (b.y2 - b.y1);
  return inter / (areaA + areaB - inter);
}

void _visionWorkerEntry(_WorkerInit init) {
  final ReceivePort commandPort = ReceivePort();
  final options = InterpreterOptions()..threads = 2;
  final interpreter = Interpreter.fromBuffer(init.modelBytes, options: options);
  interpreter.allocateTensors();

  final inT = interpreter.getInputTensor(0);
  final outT = interpreter.getOutputTensor(0);
  final inShape = inT.shape;
  final outShape = outT.shape;

  final bool channelsFirst = inShape[1] == 3;
  final int inputSize = channelsFirst ? inShape[2] : inShape[1];
  final int pixelCount = inputSize * inputSize;

  final Float32List fIn = Float32List(3 * pixelCount);
  final Float32List fOut = Float32List(outShape[1] * outShape[2]);
  final Float32List normLut = Float32List(256);
  for (int i = 0; i < 256; i++) {
    normLut[i] = i / 255.0;
  }

  final int d1 = outShape[1];
  final int d2 = outShape[2];
  final bool chFirst = d1 < d2;
  final int channels = chFirst ? d1 : d2;
  final int anchors = chFirst ? d2 : d1;

  init.replyPort.send({
    'port': commandPort.sendPort,
    'info': 'in=$inShape out=$outShape chFirst=$chFirst',
  });

  commandPort.listen((dynamic message) {
    if (message is _JpegPacket) {
      try {
        final decoded = img.decodeJpg(message.jpegBytes);
        if (decoded == null) {
          message.replyPort
              .send(const VisionResult(null, 0, "JPEG decode null"));
          return;
        }
        final upright = img.bakeOrientation(decoded);
        final int srcW = upright.width;
        final int srcH = upright.height;
        final Uint8List rgbBytes = upright.getBytes(order: img.ChannelOrder.rgb);

        final double scale = math.min(inputSize / srcW, inputSize / srcH);
        final int newW = (srcW * scale).round();
        final int newH = (srcH * scale).round();
        final int padX = (inputSize - newW) >> 1;
        final int padY = (inputSize - newH) >> 1;
        final int endX = padX + newW;
        final int endY = padY + newH;

        final double padF = normLut[114];
        double lumaSum = 0.0;
        int activePixels = 0;

        for (int dy = 0; dy < inputSize; dy++) {
          final int rowOffset = dy * inputSize;
          final bool inY = dy >= padY && dy < endY;
          final int oy = inY ? ((dy - padY) * srcH) ~/ newH : 0;
          final int srcRowOffset = oy * srcW * 3;

          for (int dx = 0; dx < inputSize; dx++) {
            final int p = rowOffset + dx;
            final bool inX = dx >= padX && dx < endX;

            if (!inY || !inX) {
              if (channelsFirst) {
                fIn[p] = padF;
                fIn[pixelCount + p] = padF;
                fIn[2 * pixelCount + p] = padF;
              } else {
                final int base = p * 3;
                fIn[base] = padF;
                fIn[base + 1] = padF;
                fIn[base + 2] = padF;
              }
              continue;
            }

            final int ox = ((dx - padX) * srcW) ~/ newW;
            final int rgbIdx = srcRowOffset + ox * 3;
            final int r = rgbBytes[rgbIdx];
            final int g = rgbBytes[rgbIdx + 1];
            final int b = rgbBytes[rgbIdx + 2];

            lumaSum += 0.299 * r + 0.587 * g + 0.114 * b;
            activePixels++;

            if (channelsFirst) {
              fIn[p] = normLut[r];
              fIn[pixelCount + p] = normLut[g];
              fIn[2 * pixelCount + p] = normLut[b];
            } else {
              final int base = p * 3;
              fIn[base] = normLut[r];
              fIn[base + 1] = normLut[g];
              fIn[base + 2] = normLut[b];
            }
          }
        }

        final double meanLuma =
            activePixels > 0 ? lumaSum / activePixels : 128.0;

        interpreter.runForMultipleInputs([fIn.buffer], {0: fOut.buffer});

        double readVal(int c, int a) {
          final int idx = chFirst ? c * anchors + a : a * channels + c;
          return fOut[idx];
        }

        final List<_BoxCandidate> candidates = [];
        final Map<String, double> rawMaxPerClass = {};

        for (int a = 0; a < anchors; a++) {
          double conf = 0.0;
          int bestC = -1;
          for (int c = 4; c < channels; c++) {
            double sc = readVal(c, a);
            if (sc > 1.0) sc = 1.0;
            if (sc < 0.0) sc = 0.0;
            if (sc > conf) {
              conf = sc;
              bestC = c - 4;
            }
          }

          if (bestC < 0 || bestC >= init.labels.length) continue;

          final String rawLabel = init.labels[bestC];
          if (_ignoredLabels.contains(rawLabel)) continue;

          final String spoken = _formatSpokenLabel(rawLabel);
          if ((rawMaxPerClass[spoken] ?? 0.0) < conf) {
            rawMaxPerClass[spoken] = conf;
          }

          if (conf < _thresholdForLabel(spoken)) continue;

          double cx = readVal(0, a);
          double cy = readVal(1, a);
          double bw = readVal(2, a);
          double bh = readVal(3, a);
          if (cx > 1.5) cx /= inputSize;
          if (cy > 1.5) cy /= inputSize;
          if (bw > 1.5) bw /= inputSize;
          if (bh > 1.5) bh /= inputSize;

          final double area = bw * bh;
          if (area < 0.002 || area > 0.99) continue;

          final double distFromCenter = (cx - 0.5).abs();
          final double centerWeight =
              (1.0 - (distFromCenter * 0.5)).clamp(0.75, 1.0);
          final double areaBonus = (1.0 + area).clamp(1.0, 1.35);

          candidates.add(
            _BoxCandidate(
              label: spoken,
              conf: conf,
              cx: cx,
              x1: cx - bw / 2,
              y1: cy - bh / 2,
              x2: cx + bw / 2,
              y2: cy + bh / 2,
              priority: conf *
                  centerWeight *
                  areaBonus *
                  _classPriorityMultiplier(spoken),
            ),
          );
        }

        candidates.sort((a, b) => b.conf.compareTo(a.conf));
        final List<_BoxCandidate> kept = [];
        for (final cand in candidates) {
          bool suppressed = false;
          for (final existing in kept) {
            if (_computeIoU(cand, existing) > _iouThreshold) {
              suppressed = true;
              break;
            }
          }
          if (!suppressed) kept.add(cand);
        }

        final Map<String, double> classScores = {};
        final Map<String, _BoxCandidate> bestBoxByClass = {};
        for (final box in kept) {
          classScores[box.label] =
              (classScores[box.label] ?? 0.0) + box.priority;
          final prev = bestBoxByClass[box.label];
          if (prev == null || box.conf > prev.conf) {
            bestBoxByClass[box.label] = box;
          }
        }

        String? winningLabel;
        double winningScore = 0.0;
        classScores.forEach((label, score) {
          if (score > winningScore) {
            winningScore = score;
            winningLabel = label;
          }
        });

        final _BoxCandidate? winBox =
            winningLabel != null ? bestBoxByClass[winningLabel] : null;
        final String direction = winBox != null
            ? _directionFromCenterX(winBox.cx)
            : 'directly ahead';

        final sortedRaw = rawMaxPerClass.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        final String summary = sortedRaw.isEmpty
            ? "none"
            : sortedRaw
                .take(6)
                .map((e) => "${e.key} ${(e.value * 100).toStringAsFixed(0)}%")
                .join(", ");

        message.replyPort.send(
          VisionResult(
            winningLabel,
            winBox?.conf ?? 0.0,
            "${srcW}x$srcH JPEG luma=${meanLuma.toStringAsFixed(0)} dir=$direction | $summary",
            direction: direction,
            meanLuma: meanLuma,
          ),
        );
      } catch (e) {
        message.replyPort.send(VisionResult(null, 0, "ERR: $e"));
      }
    } else if (message == "CLOSE") {
      interpreter.close();
      commandPort.close();
    }
  });
}

class VisionService {
  Isolate? _workerIsolate;
  SendPort? _workerSendPort;
  List<String> _labels = [];
  CameraController? _cameraController;

  bool _isWorkerReady = false;
  bool _isProcessing = false;

  bool get isReady =>
      _isWorkerReady &&
      _cameraController != null &&
      _cameraController!.value.isInitialized;

  bool get isBusy => _isProcessing;

  CameraController? get controller => _cameraController;

  Future<void> initialize() async {
    await _loadLabels();
    await _spawnWorker();
    await _initCamera();
  }

  Future<void> _loadLabels() async {
    try {
      final data = await rootBundle.loadString('assets/models/labels.txt');
      _labels = data
          .split('\n')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      debugPrint(">>> [Vision] Loaded ${_labels.length} labels: $_labels");
    } catch (e) {
      debugPrint(">>> [Vision] Error loading labels.txt: $e");
    }
  }

  Future<void> _spawnWorker() async {
    try {
      final byteData = await rootBundle.load('assets/models/best.tflite');
      final modelBytes = byteData.buffer.asUint8List();

      final receivePort = ReceivePort();
      _workerIsolate = await Isolate.spawn(
        _visionWorkerEntry,
        _WorkerInit(receivePort.sendPort, modelBytes, _labels),
      );

      final Map<String, dynamic> initReply =
          await receivePort.first as Map<String, dynamic>;
      _workerSendPort = initReply['port'] as SendPort;
      _isWorkerReady = true;
      debugPrint(">>> [Vision] Worker ready | ${initReply['info']}");
    } catch (e) {
      debugPrint(">>> [Vision] Failed to start worker: $e");
    }
  }

  Future<void> _initCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) return;
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      _cameraController = CameraController(
        back,
        ResolutionPreset.high,
        enableAudio: false,
      );
      await _cameraController!.initialize();

      try {
        await _cameraController!.setFlashMode(FlashMode.off);
        await _cameraController!.setFocusMode(FocusMode.auto);
        await _cameraController!.setExposureMode(ExposureMode.auto);
      } catch (_) {}

      debugPrint(">>> [Vision] Camera ready (high-res JPEG + Auto-Torch).");
    } catch (e) {
      debugPrint(">>> [Vision] Camera init failed: $e");
    }
  }

  Future<VisionResult> _captureAndInfer() async {
    final XFile photo = await _cameraController!.takePicture();
    final Uint8List jpegBytes = await photo.readAsBytes();
    try {
      await File(photo.path).delete();
    } catch (_) {}

    final replyPort = ReceivePort();
    _workerSendPort!.send(
      _JpegPacket(replyPort: replyPort.sendPort, jpegBytes: jpegBytes),
    );
    return await replyPort.first as VisionResult;
  }

  Future<VisionResult?> analyzeCurrentScene() async {
    if (!isReady || _isProcessing || _workerSendPort == null) {
      return null;
    }
    _isProcessing = true;

    try {
      final sw = Stopwatch()..start();
      VisionResult result = await _captureAndInfer();

      if (result.meanLuma < 35.0) {
        debugPrint(
            ">>> [Vision] Low light (luma=${result.meanLuma.toStringAsFixed(1)}), enabling torch...");
        try {
          await _cameraController!.setFlashMode(FlashMode.torch);
          await Future.delayed(const Duration(milliseconds: 250));
          result = await _captureAndInfer();
        } finally {
          try {
            await _cameraController!.setFlashMode(FlashMode.off);
          } catch (_) {}
        }
      }

      debugPrint(">>> [Vision] ${sw.elapsedMilliseconds}ms "
          "Blocker: ${result.label} [${result.debugSummary}]");
      return result;
    } catch (e) {
      debugPrint(">>> [Vision] Inference error: $e");
      return null;
    } finally {
      _isProcessing = false;
    }
  }

  void dispose() {
    _cameraController?.dispose();
    _workerSendPort?.send("CLOSE");
    _workerIsolate?.kill(priority: Isolate.immediate);
  }
}