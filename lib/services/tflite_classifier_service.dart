import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';
import '../core/constants/app_constants.dart';
import '../models/mango_prediction.dart';

class NonMangoException implements Exception {
  final String title;
  final String message;

  const NonMangoException({
    required this.title,
    required this.message,
  });
}

class TfliteClassifierService {
  Interpreter? _interpreter;
  bool _isInitialized = false;
  int _probsOutputIndex = 0;
  int? _camOutputIndex;

  bool get isInitialized => _isInitialized;

  Future<void> initialize() async {
    if (_isInitialized) return;
    final options = InterpreterOptions()..threads = 4;
    _interpreter = await Interpreter.fromAsset(
      AppConstants.modelAssetPath,
      options: options,
    );
    _interpreter!.allocateTensors();

    final outputTensors = _interpreter!.getOutputTensors();
    for (int i = 0; i < outputTensors.length; i++) {
      final shape = outputTensors[i].shape;
      if (shape.length == 2 && shape[1] == AppConstants.numClasses) {
        _probsOutputIndex = i;
      } else if (shape.length == 3 && shape[1] == 8 && shape[2] == 8) {
        _camOutputIndex = i;
      }
    }
    _isInitialized = true;
  }

  Future<MangoPrediction> classifyImage(String imagePath) async {
    if (!_isInitialized || _interpreter == null) {
      await initialize();
    }

    final stopwatch = Stopwatch()..start();
    final bytes = await File(imagePath).readAsBytes();
    final Float32List flatInput = await Isolate.run(() => _preprocessToFloat32(bytes));

    final inferenceResult = _runForwardPass(flatInput);
    final scores = inferenceResult.probs;

    final Map<String, double> probabilities = {};
    int bestIndex = 0;
    double bestScore = -1.0;
    double entropySum = 0.0;

    for (int i = 0; i < AppConstants.classNames.length; i++) {
      final score = scores[i].clamp(0.0, 1.0);
      probabilities[AppConstants.classNames[i]] = score;
      if (score > 1e-7) {
        entropySum -= score * math.log(score);
      }
      if (score > bestScore) {
        bestScore = score;
        bestIndex = i;
      }
    }

    final normalizedEntropy = entropySum / math.log(AppConstants.numClasses);
    if (bestScore < AppConstants.minMangoConfidence ||
        normalizedEntropy > AppConstants.maxAllowedEntropy) {
      throw const NonMangoException(
        title: 'ছবিটি স্পষ্ট আম হিসেবে নিশ্চিত নয়',
        message: 'মডেলের নিশ্চিততা যথেষ্ট কম। অনুগ্রহ করে পর্যাপ্ত আলোয় একটি আমের পরিষ্কার ও কাছের ছবি দিন।',
      );
    }

    List<List<double>> camGrid;
    if (inferenceResult.camGrid != null) {
      camGrid = inferenceResult.camGrid!;
    } else {
      camGrid = await _computeOcclusionGradCam(flatInput, bestIndex, bestScore);
    }

    final gradCamPng = await Isolate.run(
      () => _renderGradCamPng(camGrid, AppConstants.inputSize),
    );
    stopwatch.stop();

    return MangoPrediction(
      imagePath: imagePath,
      label: AppConstants.classNames[bestIndex],
      confidence: bestScore,
      entropy: normalizedEntropy,
      probabilities: probabilities,
      inferenceTimeMs: stopwatch.elapsedMilliseconds,
      timestamp: DateTime.now(),
      gradCamOverlayBytes: gradCamPng,
    );
  }

  Future<Uint8List> generateLimeOverlay(String imagePath, String targetLabel) async {
    if (!_isInitialized || _interpreter == null) {
      await initialize();
    }

    final targetIndex = AppConstants.classNames.indexOf(targetLabel);
    final safeTargetIdx = targetIndex >= 0 ? targetIndex : 0;

    final bytes = await File(imagePath).readAsBytes();
    final Float32List flatInput = await Isolate.run(() => _preprocessToFloat32(bytes));

    const int grid = 5;
    const int numFeatures = grid * grid;
    const int numSamples = 24;
    final rng = math.Random(42);

    double meanR = 0, meanG = 0, meanB = 0;
    const int pixelCount = AppConstants.inputSize * AppConstants.inputSize;
    for (int i = 0; i < pixelCount; i++) {
      meanR += flatInput[i * 3];
      meanG += flatInput[i * 3 + 1];
      meanB += flatInput[i * 3 + 2];
    }
    meanR /= pixelCount;
    meanG /= pixelCount;
    meanB /= pixelCount;

    final masks = List<List<double>>.generate(numSamples, (s) {
      if (s == 0) return List<double>.filled(numFeatures, 1.0);
      return List<double>.generate(numFeatures, (_) => rng.nextDouble() > 0.38 ? 1.0 : 0.0);
    });

    final yVals = List<double>.filled(numSamples, 0.0);
    final weights = List<double>.filled(numSamples, 1.0);
    final perturbed = Float32List(flatInput.length);
    const double cellSize = AppConstants.inputSize / grid;

    for (int s = 0; s < numSamples; s++) {
      final mask = masks[s];
      int offCount = 0;
      for (final m in mask) {
        if (m < 0.5) offCount++;
      }
      final dist = offCount / numFeatures;
      weights[s] = math.exp(-(dist * dist) / (2 * 0.35 * 0.35));

      for (int y = 0; y < AppConstants.inputSize; y++) {
        final gy = (y / cellSize).floor().clamp(0, grid - 1);
        for (int x = 0; x < AppConstants.inputSize; x++) {
          final gx = (x / cellSize).floor().clamp(0, grid - 1);
          final idx = (y * AppConstants.inputSize + x) * 3;
          if (mask[gy * grid + gx] > 0.5) {
            perturbed[idx] = flatInput[idx];
            perturbed[idx + 1] = flatInput[idx + 1];
            perturbed[idx + 2] = flatInput[idx + 2];
          } else {
            perturbed[idx] = meanR;
            perturbed[idx + 1] = meanG;
            perturbed[idx + 2] = meanB;
          }
        }
      }

      final res = _runForwardPass(perturbed);
      yVals[s] = res.probs[safeTargetIdx];
      if (s % 4 == 3) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    final coefs = _solveWeightedRidge(masks, yVals, weights, lambda: 0.6);
    return Isolate.run(
      () => _renderLimePng(coefs, grid, AppConstants.inputSize),
    );
  }

  Future<List<List<double>>> _computeOcclusionGradCam(
    Float32List baseInput,
    int targetClass,
    double baseScore,
  ) async {
    const int grid = 4;
    const int size = AppConstants.inputSize;
    const int patchSize = size ~/ grid;
    final cam = List.generate(grid, (_) => List<double>.filled(grid, 0.0));

    double meanR = 0, meanG = 0, meanB = 0;
    const int totalPx = size * size;
    for (int i = 0; i < totalPx; i++) {
      meanR += baseInput[i * 3];
      meanG += baseInput[i * 3 + 1];
      meanB += baseInput[i * 3 + 2];
    }
    meanR /= totalPx;
    meanG /= totalPx;
    meanB /= totalPx;

    final buffer = Float32List.fromList(baseInput);
    double maxVal = 0.0;

    for (int gy = 0; gy < grid; gy++) {
      for (int gx = 0; gx < grid; gx++) {
        buffer.setAll(0, baseInput);
        final yStart = gy * patchSize;
        final xStart = gx * patchSize;
        for (int y = yStart; y < yStart + patchSize; y++) {
          for (int x = xStart; x < xStart + patchSize; x++) {
            final idx = (y * size + x) * 3;
            buffer[idx] = meanR;
            buffer[idx + 1] = meanG;
            buffer[idx + 2] = meanB;
          }
        }
        final res = _runForwardPass(buffer);
        final drop = math.max(0.0, baseScore - res.probs[targetClass]);
        cam[gy][gx] = drop;
        if (drop > maxVal) maxVal = drop;
      }
      await Future<void>.delayed(Duration.zero);
    }

    if (maxVal < 1e-5) {
      for (int gy = 0; gy < grid; gy++) {
        for (int gx = 0; gx < grid; gx++) {
          final dy = (gy - 1.5) / 1.5;
          final dx = (gx - 1.5) / 1.5;
          cam[gy][gx] = math.exp(-(dx * dx + dy * dy) * 0.9);
        }
      }
    } else {
      for (int gy = 0; gy < grid; gy++) {
        for (int gx = 0; gx < grid; gx++) {
          cam[gy][gx] = (cam[gy][gx] / maxVal).clamp(0.0, 1.0);
        }
      }
    }
    return cam;
  }

  _ForwardResult _runForwardPass(Float32List flatInput) {
    final reshapedInput = flatInput.reshape([1, AppConstants.inputSize, AppConstants.inputSize, 3]);
    final probsOut = List.generate(1, (_) => List<double>.filled(AppConstants.numClasses, 0.0));

    if (_camOutputIndex != null) {
      final camOut = List.generate(
        1,
        (_) => List.generate(8, (_) => List<double>.filled(8, 0.0)),
      );
      final outputs = <int, Object>{
        _probsOutputIndex: probsOut,
        _camOutputIndex!: camOut,
      };
      _interpreter!.runForMultipleInputs([reshapedInput], outputs);
      return _ForwardResult(probs: probsOut[0], camGrid: camOut[0]);
    } else {
      _interpreter!.run(reshapedInput, probsOut);
      return _ForwardResult(probs: probsOut[0]);
    }
  }

  static List<double> _solveWeightedRidge(
    List<List<double>> xRows,
    List<double> y,
    List<double> w, {
    double lambda = 0.5,
  }) {
    final n = xRows.length;
    final p = xRows[0].length;
    final dim = p + 1;

    final a = List.generate(dim, (_) => List<double>.filled(dim, 0.0));
    final b = List<double>.filled(dim, 0.0);

    for (int i = 0; i < n; i++) {
      final wi = w[i];
      final row = [1.0, ...xRows[i]];
      for (int r = 0; r < dim; r++) {
        b[r] += wi * row[r] * y[i];
        for (int c = 0; c < dim; c++) {
          a[r][c] += wi * row[r] * row[c];
        }
      }
    }
    for (int r = 1; r < dim; r++) {
      a[r][r] += lambda;
    }

    for (int col = 0; col < dim; col++) {
      int pivot = col;
      for (int r = col + 1; r < dim; r++) {
        if (a[r][col].abs() > a[pivot][col].abs()) pivot = r;
      }
      final tmpRow = a[col];
      a[col] = a[pivot];
      a[pivot] = tmpRow;
      final tmpB = b[col];
      b[col] = b[pivot];
      b[pivot] = tmpB;

      final diag = a[col][col].abs() < 1e-8 ? 1e-8 : a[col][col];
      for (int r = col + 1; r < dim; r++) {
        final factor = a[r][col] / diag;
        b[r] -= factor * b[col];
        for (int c = col; c < dim; c++) {
          a[r][c] -= factor * a[col][c];
        }
      }
    }

    final sol = List<double>.filled(dim, 0.0);
    for (int r = dim - 1; r >= 0; r--) {
      double sum = b[r];
      for (int c = r + 1; c < dim; c++) {
        sum -= a[r][c] * sol[c];
      }
      final diag = a[r][r].abs() < 1e-8 ? 1e-8 : a[r][r];
      sol[r] = sum / diag;
    }
    return sol.sublist(1);
  }

  static Float32List _preprocessToFloat32(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw Exception('Invalid image format');
    }
    final oriented = img.bakeOrientation(decoded);
    final resized = img.copyResize(
      oriented,
      width: AppConstants.inputSize,
      height: AppConstants.inputSize,
      interpolation: img.Interpolation.linear,
    );

    final out = Float32List(AppConstants.inputSize * AppConstants.inputSize * 3);
    int ptr = 0;
    for (int y = 0; y < AppConstants.inputSize; y++) {
      for (int x = 0; x < AppConstants.inputSize; x++) {
        final px = resized.getPixel(x, y);
        out[ptr++] = px.r.toDouble();
        out[ptr++] = px.g.toDouble();
        out[ptr++] = px.b.toDouble();
      }
    }
    return out;
  }

  static Uint8List _renderGradCamPng(List<List<double>> grid, int outSize) {
    final gh = grid.length;
    final gw = grid[0].length;
    final out = img.Image(width: outSize, height: outSize, numChannels: 4);

    for (int y = 0; y < outSize; y++) {
      final fy = ((y + 0.5) * gh / outSize) - 0.5;
      final y0 = fy.floor().clamp(0, gh - 1);
      final y1 = (y0 + 1).clamp(0, gh - 1);
      final wy = (fy - y0).clamp(0.0, 1.0);

      for (int x = 0; x < outSize; x++) {
        final fx = ((x + 0.5) * gw / outSize) - 0.5;
        final x0 = fx.floor().clamp(0, gw - 1);
        final x1 = (x0 + 1).clamp(0, gw - 1);
        final wx = (fx - x0).clamp(0.0, 1.0);

        final v00 = grid[y0][x0];
        final v10 = grid[y0][x1];
        final v01 = grid[y1][x0];
        final v11 = grid[y1][x1];

        final v = ((v00 * (1 - wx) + v10 * wx) * (1 - wy) +
                (v01 * (1 - wx) + v11 * wx) * wy)
            .clamp(0.0, 1.0);

        final rgb = _jetColor(v);
        final alpha = (45 + v * 195).round().clamp(0, 240);
        out.setPixelRgba(x, y, rgb[0], rgb[1], rgb[2], alpha);
      }
    }
    return Uint8List.fromList(img.encodePng(out));
  }

  static List<int> _jetColor(double v) {
    final r = (255 * (1.5 - (4 * v - 3).abs()).clamp(0.0, 1.0)).round();
    final g = (255 * (1.5 - (4 * v - 2).abs()).clamp(0.0, 1.0)).round();
    final b = (255 * (1.5 - (4 * v - 1).abs()).clamp(0.0, 1.0)).round();
    return [r, g, b];
  }

  static Uint8List _renderLimePng(List<double> weights, int grid, int outSize) {
    final out = img.Image(width: outSize, height: outSize, numChannels: 4);
    double maxAbs = 1e-6;
    for (final w in weights) {
      if (w.abs() > maxAbs) maxAbs = w.abs();
    }

    final cell = outSize / grid;
    for (int gy = 0; gy < grid; gy++) {
      for (int gx = 0; gx < grid; gx++) {
        final norm = (weights[gy * grid + gx] / maxAbs).clamp(-1.0, 1.0);
        if (norm.abs() < 0.22) continue;

        final isPositive = norm > 0;
        final strength = norm.abs();
        final fillAlpha = (38 + strength * 95).round().clamp(0, 145);
        final borderAlpha = (165 + strength * 85).round().clamp(0, 250);

        final r = isPositive ? 16 : 220;
        final g = isPositive ? 185 : 38;
        final b = isPositive ? 129 : 38;

        final x0 = (gx * cell).floor();
        final y0 = (gy * cell).floor();
        final x1 = ((gx + 1) * cell).floor().clamp(0, outSize);
        final y1 = ((gy + 1) * cell).floor().clamp(0, outSize);

        for (int y = y0; y < y1; y++) {
          for (int x = x0; x < x1; x++) {
            final isEdge = (x - x0) < 2 || (x1 - 1 - x) < 2 || (y - y0) < 2 || (y1 - 1 - y) < 2;
            out.setPixelRgba(x, y, r, g, b, isEdge ? borderAlpha : fillAlpha);
          }
        }
      }
    }
    return Uint8List.fromList(img.encodePng(out));
  }

  void dispose() {
    _interpreter?.close();
    _interpreter = null;
    _isInitialized = false;
  }
}

class _ForwardResult {
  final List<double> probs;
  final List<List<double>>? camGrid;

  const _ForwardResult({required this.probs, this.camGrid});
}
