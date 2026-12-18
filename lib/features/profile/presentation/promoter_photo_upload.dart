import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as images;
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../../core/network/api_client.dart';
import '../../../core/security/token_store.dart';
import '../../sales/data/offline_sales_queue.dart';

const _pickerState = 'promoter_photo_picker';
const _maxPhotoBytes = 10 * 1024 * 1024;

class RecoveredPhoto {
  const RecoveredPhoto(this.file, this.source, this.profile);

  final XFile file;
  final ImageSource source;
  final bool profile;
}

Future<RecoveredPhoto?> recoverPromoterPhoto(
  String owner, {
  String? punchId,
}) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
  final queue = await OfflineSalesQueue.open();
  final pending = await queue.readSnapshot(owner, _pickerState);
  if (pending is! Map ||
      pending['camera'] is! bool ||
      pending['profile'] is! bool ||
      pending['punchId'] != punchId)
    return null;
  try {
    final result = await ImagePicker().retrieveLostData();
    final files = result.files;
    if (files == null || files.isEmpty) return null;
    return RecoveredPhoto(
      files.first,
      pending['camera'] == true ? ImageSource.camera : ImageSource.gallery,
      pending['profile'] == true,
    );
  } finally {
    await queue.saveSnapshot(owner, _pickerState, const <String, bool>{});
  }
}

class PromoterPhotoUpload extends StatefulWidget {
  const PromoterPhotoUpload({
    super.key,
    required this.owner,
    required this.profile,
    this.recovered,
    this.punchId,
  });

  final String owner;
  final bool profile;
  final RecoveredPhoto? recovered;
  final String? punchId;

  @override
  State<PromoterPhotoUpload> createState() => _PromoterPhotoUploadState();
}

class _PromoterPhotoUploadState extends State<PromoterPhotoUpload> {
  final _note = TextEditingController();
  Uint8List? _photo;
  String? _uploadId;
  ImageSource? _source;
  DateTime? _capturedAt;
  String? _message;
  bool _busy = false;
  bool get _workPhoto => !widget.profile && widget.punchId == null;

  @override
  void initState() {
    super.initState();
    final recovered = widget.recovered;
    if (recovered != null) {
      _prepareImage(recovered.file, recovered.source, recovered: true);
    }
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final queue = await OfflineSalesQueue.open();
      await queue.saveSnapshot(widget.owner, _pickerState, {
        'camera': source == ImageSource.camera,
        'profile': widget.profile,
        if (widget.punchId != null) 'punchId': widget.punchId,
      });
      XFile? photo;
      try {
        photo = await ImagePicker().pickImage(
          source: source,
          maxWidth: 1920,
          maxHeight: 1920,
          imageQuality: 90,
          requestFullMetadata: false,
        );
      } finally {
        await queue.saveSnapshot(
          widget.owner,
          _pickerState,
          const <String, bool>{},
        );
      }
      if (photo != null && mounted) await _prepareImage(photo, source);
    } catch (_) {
      if (mounted)
        setState(() => _message = 'Could not open the camera or gallery.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _prepareImage(
    XFile file,
    ImageSource source, {
    bool recovered = false,
  }) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final capturedAt =
          source == ImageSource.camera
              ? (recovered ? await file.lastModified() : DateTime.now())
              : null;
      if (await file.length() > _maxPhotoBytes) {
        if (mounted) setState(() => _message = 'Choose a photo under 10 MB.');
        return;
      }
      final jpeg = await compute(_normalizePhoto, await file.readAsBytes());
      if (!mounted) return;
      setState(() {
        _photo = jpeg;
        _uploadId = const Uuid().v4();
        _source = source;
        _capturedAt = capturedAt;
      });
    } catch (_) {
      if (mounted)
        setState(
          () => _message = 'Choose a supported image, such as JPEG or PNG.',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Position> _workLocation() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw StateError('Turn on location to upload a work photo.');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied)
      permission = await Geolocator.requestPermission();
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      throw StateError(
        'Allow location in your phone settings to upload a work photo.',
      );
    }
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 25),
      ),
    );
    if (position.isMocked)
      throw StateError('Turn off mock location and try again.');
    return position;
  }

  Future<void> _upload() async {
    final jpeg = _photo;
    if (_busy || jpeg == null) return;
    final api = context.read<ApiClient>();
    final tokens = context.read<TokenStore>();
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final position = _workPhoto ? await _workLocation() : null;
      if (!mounted || await tokens.userId() != widget.owner || !mounted) return;
      final url = await api.uploadPromoterPhoto(jpeg, {
        'uploadId': widget.punchId ?? _uploadId,
        'kind':
            widget.punchId != null
                ? 'PUNCH_IN'
                : (widget.profile ? 'PROFILE' : 'WORK'),
        'source': _source == ImageSource.camera ? 'CAMERA' : 'GALLERY',
        if (_capturedAt != null)
          'capturedAt': _capturedAt!.toUtc().toIso8601String(),
        if (position != null) ...{
          'latitude': position.latitude,
          'longitude': position.longitude,
          'accuracyMeters': position.accuracy,
          'locationAt': position.timestamp.toUtc().toIso8601String(),
          'note': _note.text.trim(),
        },
      });
      if (mounted) Navigator.of(context).pop(url);
    } on StateError catch (error) {
      if (mounted) setState(() => _message = error.message);
    } on DioException catch (error) {
      final data = error.response?.data;
      final detail = data is Map ? data['message'] : null;
      if (mounted)
        setState(
          () =>
              _message =
                  detail?.toString() ??
                  'Could not upload photo. Check your connection and try again.',
        );
    } catch (_) {
      if (mounted)
        setState(
          () =>
              _message =
                  _workPhoto
                      ? 'Could not get a GPS fix. Try again with location turned on.'
                      : 'Could not upload photo. Try again.',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final photo = _photo;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.punchId != null
                ? 'Punch-in photo'
                : (widget.profile ? 'Profile photo' : 'Upload work photo'),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (widget.punchId != null)
              const Text('Add a photo for this punch-in, or skip for now.'),
            if (photo != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(
                  photo,
                  height: 290,
                  fit: BoxFit.contain,
                  semanticLabel: 'Photo preview',
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _pick(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Camera'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _pick(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Gallery'),
                ),
              ],
            ),
            if (_workPhoto) ...[
              const SizedBox(height: 16),
              const Text(
                'Your GPS location is recorded when you upload this work photo.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _note,
                maxLength: 300,
                maxLines: 2,
                enabled: !_busy,
                decoration: const InputDecoration(labelText: 'Note (optional)'),
              ),
            ],
            const SizedBox(height: 12),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  _message!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            FilledButton(
              onPressed: _busy || photo == null ? null : _upload,
              child: const Text('Upload photo'),
            ),
            if (widget.punchId != null)
              TextButton(
                onPressed: _busy ? null : () => Navigator.of(context).pop(),
                child: const Text('Skip'),
              ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(),
              ),
          ],
        ),
      ),
    );
  }
}

Uint8List _normalizePhoto(Uint8List original) {
  final decoded = images.decodeImage(original);
  if (decoded == null)
    throw const FormatException('Image could not be decoded.');
  var photo = images.bakeOrientation(decoded);
  if (photo.width > 1920 || photo.height > 1920) {
    photo =
        photo.width >= photo.height
            ? images.copyResize(photo, width: 1920)
            : images.copyResize(photo, height: 1920);
  }
  return images.encodeJpg(photo, quality: 88);
}
