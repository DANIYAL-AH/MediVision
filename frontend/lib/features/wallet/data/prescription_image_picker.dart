import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

/// Picked image bytes and filename ready for multipart upload.
@immutable
class PickedImageData {
  const PickedImageData({
    required this.bytes,
    required this.filename,
  });

  final Uint8List bytes;
  final String filename;
}

/// Thrown when the user denies the camera or gallery permission required to pick an image.
class ImagePickPermissionException implements Exception {
  const ImagePickPermissionException(this.message);

  final String message;
}

/// Abstraction over permission check + `image_picker` so UI tests can mock picks cleanly.
abstract interface class PrescriptionImagePicker {
  Future<PickedImageData?> pickImage(ImageSource source);
}

/// Requests camera or gallery permission via `permission_handler` before invoking `ImagePicker`.
class DevicePrescriptionImagePicker implements PrescriptionImagePicker {
  DevicePrescriptionImagePicker({ImagePicker? picker})
      : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  @override
  Future<PickedImageData?> pickImage(ImageSource source) async {
    final granted = await _requestPermission(source);
    if (!granted) {
      throw ImagePickPermissionException(
        source == ImageSource.camera
            ? 'Camera permission is required to take a prescription photo.'
            : 'Photos/storage permission is required to choose a prescription image.',
      );
    }

    final file = await _picker.pickImage(source: source);
    if (file == null) {
      return null;
    }

    final bytes = await file.readAsBytes();
    final name = file.name.trim().isNotEmpty ? file.name.trim() : 'prescription.jpg';
    return PickedImageData(bytes: bytes, filename: name);
  }

  Future<bool> _requestPermission(ImageSource source) async {
    if (kIsWeb) {
      return true;
    }

    if (source == ImageSource.camera) {
      final status = await Permission.camera.request();
      return status.isGranted || status.isLimited;
    }

    final photosStatus = await Permission.photos.request();
    if (photosStatus.isGranted || photosStatus.isLimited) {
      return true;
    }

    if (defaultTargetPlatform == TargetPlatform.android) {
      final storageStatus = await Permission.storage.request();
      return storageStatus.isGranted || storageStatus.isLimited;
    }

    return false;
  }
}

final prescriptionImagePickerProvider =
    Provider<PrescriptionImagePicker>((ref) {
  return DevicePrescriptionImagePicker();
});
