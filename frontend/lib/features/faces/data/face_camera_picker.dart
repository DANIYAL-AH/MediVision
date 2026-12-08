import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:medi_vision/features/faces/domain/face_matcher.dart';
import 'package:medi_vision/features/wallet/data/prescription_image_picker.dart';

/// Abstraction over camera permission + live camera capture for face enrolment
/// and on-phone recognition (`UC-13` / `UC-14`), so tests can verify consent gating
/// and recognition outcomes without device hardware.
abstract interface class FaceCameraPicker {
  Future<PickedImageData?> captureFacePhoto();
}

/// Requests camera permission via `permission_handler` and reads photo bytes in
/// memory without keeping any persistent image copy.
class DeviceFaceCameraPicker implements FaceCameraPicker {
  DeviceFaceCameraPicker({ImagePicker? picker})
      : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  @override
  Future<PickedImageData?> captureFacePhoto() async {
    if (!kIsWeb) {
      final status = await Permission.camera.request();
      if (!status.isGranted && !status.isLimited) {
        throw const ImagePickPermissionException(
          'Camera permission is required to take a face photo.',
        );
      }
    }

    final file = await _picker.pickImage(
      source: ImageSource.camera,
      preferredCameraDevice: CameraDevice.front,
    );
    if (file == null) {
      return null;
    }

    final bytes = await file.readAsBytes();
    final name = file.name.trim().isNotEmpty ? file.name.trim() : 'face.jpg';
    return PickedImageData(bytes: bytes, filename: name);
  }
}

final faceCameraPickerProvider = Provider<FaceCameraPicker>((ref) {
  return DeviceFaceCameraPicker();
});

final faceMatcherProvider = Provider<FaceMatcher>((ref) {
  return const DevelopmentFaceMatcher();
});
