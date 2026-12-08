import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show immutable;

import 'package:medi_vision/features/faces/domain/face_models.dart';

/// Cosine similarity threshold for `possible match` in on-phone recognition.
///
/// Placeholder development threshold only: the real calibrated threshold comes
/// from the Software Testing Document (`D-22`) alongside MobileFaceNet at `MS-05`.
const double kFaceMatchSimilarityThreshold = 0.65;

/// Exact UC-14 recognition outcomes (`frontend/AGENTS.md` §5).
enum FaceMatchOutcomeType {
  possibleMatch('possible match'),
  notRecognised('Not Recognised'),
  unableToRecognise('Unable to Recognise');

  const FaceMatchOutcomeType(this.label);

  final String label;
}

/// Result produced locally on the phone by a [FaceMatcher].
@immutable
class FaceMatchResult {
  const FaceMatchResult({
    required this.outcome,
    required this.detailMessage,
    this.matchedEnrolment,
    this.similarityScore,
  });

  const FaceMatchResult.possibleMatch({
    required FaceEnrolment enrolment,
    required double score,
    String detailMessage = 'This looks like a possible match from your saved people.',
  }) : this(
          outcome: FaceMatchOutcomeType.possibleMatch,
          matchedEnrolment: enrolment,
          similarityScore: score,
          detailMessage: detailMessage,
        );

  const FaceMatchResult.notRecognised({
    String detailMessage =
        'This person did not match anyone in your saved list.',
  }) : this(
          outcome: FaceMatchOutcomeType.notRecognised,
          detailMessage: detailMessage,
        );

  const FaceMatchResult.unableToRecognise({
    String detailMessage =
        'Could not recognise a clear face. Try again in better lighting.',
  }) : this(
          outcome: FaceMatchOutcomeType.unableToRecognise,
          detailMessage: detailMessage,
        );

  final FaceMatchOutcomeType outcome;
  final FaceEnrolment? matchedEnrolment;
  final double? similarityScore;
  final String detailMessage;
}

/// Preprocessing and cosine-matching specification matching `docs/FACE_ENGINE.md`
/// (`112x112` RGB, `(x - 127.5) / 128.0`, L2 normalization, 128-float embeddings).
abstract final class FacePreprocessingSpec {
  static const int inputWidth = 112;
  static const int inputHeight = 112;
  static const int channels = 3;
  static const int embeddingDimensions = 128;

  /// Normalizes one 8-bit RGB channel value with `(x - 127.5) / 128.0`.
  static double normalizeChannel(int channelByte) {
    return (channelByte - 127.5) / 128.0;
  }

  /// Converts an aligned `112x112` RGB byte buffer (`37632` bytes) to normalized
  /// `float32` tensor input using `(x - 127.5) / 128.0`.
  static Float32List normalizeRgb112x112(List<int> rgbBytes) {
    const expectedLength = inputWidth * inputHeight * channels;
    if (rgbBytes.length != expectedLength) {
      throw ArgumentError.value(
        rgbBytes.length,
        'rgbBytes',
        'Expected $expectedLength RGB bytes for ${inputWidth}x$inputHeight.',
      );
    }
    final normalized = Float32List(expectedLength);
    for (var i = 0; i < expectedLength; i++) {
      normalized[i] = normalizeChannel(rgbBytes[i]);
    }
    return normalized;
  }

  /// L2-normalizes a face embedding vector so cosine similarity equals dot product.
  static List<double> l2Normalize(List<double> vector) {
    var sumSquares = 0.0;
    for (final value in vector) {
      sumSquares += value * value;
    }
    final norm = math.sqrt(sumSquares);
    if (norm <= 0.0 || !norm.isFinite) {
      return List<double>.filled(vector.length, 0.0, growable: false);
    }
    return vector
        .map((double value) => value / norm)
        .toList(growable: false);
  }

  /// Computes cosine similarity in `[-1.0, 1.0]` between two equal-length vectors.
  static double cosineSimilarity(List<double> a, List<double> b) {
    if (a.isEmpty || a.length != b.length) {
      return -1.0;
    }
    var dot = 0.0;
    var normA = 0.0;
    var normB = 0.0;
    for (var i = 0; i < a.length; i++) {
      final va = a[i];
      final vb = b[i];
      dot += va * vb;
      normA += va * va;
      normB += vb * vb;
    }
    final denom = math.sqrt(normA) * math.sqrt(normB);
    if (denom <= 0.0 || !denom.isFinite) {
      return -1.0;
    }
    return dot / denom;
  }

  /// Compares an L2-normalized probe embedding against stored local signatures.
  static FaceMatchResult matchEmbedding({
    required List<double> probeEmbedding,
    required List<FaceEnrolment> enrolledFaces,
    double threshold = kFaceMatchSimilarityThreshold,
  }) {
    final normalizedProbe = l2Normalize(probeEmbedding);
    final candidates = enrolledFaces
        .where((FaceEnrolment face) => face.hasSignature)
        .toList(growable: false);

    if (candidates.isEmpty) {
      return const FaceMatchResult.unableToRecognise(
        detailMessage: 'No saved face signatures are stored on this phone yet.',
      );
    }

    FaceEnrolment? bestFace;
    var bestScore = -1.0;
    for (final candidate in candidates) {
      final score = cosineSimilarity(normalizedProbe, candidate.signature!);
      if (score > bestScore) {
        bestScore = score;
        bestFace = candidate;
      }
    }

    if (bestFace != null && bestScore >= threshold) {
      return FaceMatchResult.possibleMatch(
        enrolment: bestFace,
        score: bestScore,
      );
    }

    return const FaceMatchResult.notRecognised();
  }
}

/// On-device face matcher abstraction (`UC-14`). Recognition never leaves the phone.
abstract interface class FaceMatcher {
  Future<FaceMatchResult> match({
    required Uint8List imageBytes,
    required List<FaceEnrolment> enrolledFaces,
  });
}

/// Safe placeholder matcher while the backend runs `FACE_ENGINE=stub` (`docs/FACE_ENGINE.md`).
///
/// Never claims a real biometric identity and never bundles a fake model.
class DevelopmentFaceMatcher implements FaceMatcher {
  const DevelopmentFaceMatcher();

  @override
  Future<FaceMatchResult> match({
    required Uint8List imageBytes,
    required List<FaceEnrolment> enrolledFaces,
  }) async {
    if (imageBytes.isEmpty) {
      return const FaceMatchResult.unableToRecognise(
        detailMessage: 'No face photo was captured. Please try again.',
      );
    }

    final hasAnySignature = enrolledFaces.any((FaceEnrolment e) => e.hasSignature);
    if (!hasAnySignature) {
      return const FaceMatchResult.unableToRecognise(
        detailMessage: 'No saved face signatures are stored on this phone yet.',
      );
    }

    // Backend FACE_ENGINE=stub produces non-biometric SHA-512 test vectors, so
    // on-device matching stays in development mode until MobileFaceNet lands at MS-05.
    return const FaceMatchResult.unableToRecognise(
      detailMessage:
          'Development mode is active while the on-device MobileFaceNet model '
          'is being finalized (MS-05). No identity claim was made.',
    );
  }
}

/// Seam for the MS-05 on-device MobileFaceNet matcher (`docs/FACE_ENGINE.md`).
///
/// Subclasses must detect and align the face to `112x112` RGB, normalize using
/// [FacePreprocessingSpec.normalizeRgb112x112] (`(x - 127.5) / 128.0`), run
/// MobileFaceNet inference matching the backend weights, and L2-normalize the
/// resulting 128-float embedding with [FacePreprocessingSpec.l2Normalize].
abstract class MobileFaceNetMatcherBase implements FaceMatcher {
  const MobileFaceNetMatcherBase();

  /// Returns an L2-normalized 128-float embedding, or `null` when no clear face is found.
  Future<List<double>?> extractEmbedding112x112(Uint8List imageBytes);

  @override
  Future<FaceMatchResult> match({
    required Uint8List imageBytes,
    required List<FaceEnrolment> enrolledFaces,
  }) async {
    if (imageBytes.isEmpty) {
      return const FaceMatchResult.unableToRecognise(
        detailMessage: 'No face photo was captured. Please try again.',
      );
    }
    final embedding = await extractEmbedding112x112(imageBytes);
    if (embedding == null ||
        embedding.length != FacePreprocessingSpec.embeddingDimensions) {
      return const FaceMatchResult.unableToRecognise();
    }
    return FacePreprocessingSpec.matchEmbedding(
      probeEmbedding: embedding,
      enrolledFaces: enrolledFaces,
      threshold: kFaceMatchSimilarityThreshold,
    );
  }
}
