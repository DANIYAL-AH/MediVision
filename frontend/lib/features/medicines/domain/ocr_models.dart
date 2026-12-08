import 'package:flutter/foundation.dart';

import 'package:medi_vision/features/wallet/domain/wallet_models.dart';

/// Response returned by `POST /ocr` (`OcrOut`).
@immutable
class OcrResponse {
  const OcrResponse({
    required this.usable,
    required this.message,
    required this.lines,
    required this.processingMs,
    this.medicine,
  });

  final bool usable;
  final String message;
  final List<String> lines;
  final int processingMs;
  final WalletMedicine? medicine;

  factory OcrResponse.fromJson(Map<String, dynamic> json) {
    final rawLines = json['lines'];
    final rawMedicine = json['medicine'];
    return OcrResponse(
      usable: (json['usable'] as bool?) ?? false,
      message: (json['message'] as String?) ?? '',
      lines: rawLines is List<dynamic>
          ? rawLines.whereType<String>().toList(growable: false)
          : const <String>[],
      processingMs: (json['processing_ms'] as int?) ?? 0,
      medicine: rawMedicine is Map<String, dynamic>
          ? WalletMedicine.fromJson(rawMedicine)
          : null,
    );
  }
}

/// Optional route payload passed when opening [MedicineReviewScreen].
@immutable
class MedicineReviewRouteArgs {
  const MedicineReviewRouteArgs({
    this.medicine,
    this.ocrLines = const <String>[],
    this.ocrMessage,
    this.processingMs,
  });

  final WalletMedicine? medicine;
  final List<String> ocrLines;
  final String? ocrMessage;
  final int? processingMs;
}

/// Optional route payload passed when opening [ManualMedicineScreen].
@immutable
class ManualMedicineRouteArgs {
  const ManualMedicineRouteArgs({
    this.initialMessage,
  });

  final String? initialMessage;
}

/// Optional route payload passed when opening [MedicineScheduleScreen].
@immutable
class MedicineScheduleRouteArgs {
  const MedicineScheduleRouteArgs({
    this.medicine,
  });

  final WalletMedicine? medicine;
}
