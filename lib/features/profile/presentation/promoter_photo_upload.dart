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
      pending['issue'] == true ||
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
    this.issue = false,
  }) : punchId = null,
       openCamera = false;

  const PromoterPhotoUpload.attendance({
    super.key,
    required this.owner,
    required String punchId,
    this.recovered,
    this.openCamera = false,
  }) : punchId = punchId,
       profile = false,
       issue = false;

  final String owner;
  final bool profile;
  final RecoveredPhoto? recovered;
  final String? punchId;
  final bool issue;
  final bool openCamera;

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
  String _progress = '';
  bool get _punch => widget.punchId != null;
  bool get _workPhoto => !widget.profile && !_punch && !widget.issue;
  final _shots =
      <({Uint8List bytes, String id, DateTime time, Position gps})>[];

  @override
  void initState() {
    super.initState();
    final recovered = widget.recovered;
    if (recovered != null) {
      _prepareImage(recovered.file, recovered.source, recovered: true);
    } else if (widget.openCamera) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_busy) _pick(ImageSource.camera);
      });
    }
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    setState(() {
      _progress = 'Opening camera…';
      _busy = true;
      _message = null;
    });
    try {
      final queue = await OfflineSalesQueue.open();
      await queue.saveSnapshot(widget.owner, _pickerState, {
        'camera': source == ImageSource.camera,
        'profile': widget.profile,
        'issue': widget.issue,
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
        setState(() => _message = 'Could not open the selected photo source.');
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
      _progress = 'Preparing photo and checking GPS…';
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
      if (_punch && source != ImageSource.camera)
        throw StateError('Take a new camera photo.');
      Position? location;
      late final Uint8List jpeg;
      await Future.wait<void>([
        if (_punch)
          _workLocation().then<void>((value) {
            location = value;
          }),
        file.readAsBytes().then<void>((bytes) async {
          jpeg = await compute(_normalizePhoto, bytes);
        }),
      ], eagerError: true);
      final gps = location;
      if (gps != null &&
          (gps.timestamp.difference(capturedAt!).abs() >
                  const Duration(seconds: 90) ||
              gps.timestamp.difference(DateTime.now()).abs() >
                  const Duration(seconds: 60))) {
        throw StateError('GPS was not current. Please take another photo.');
      }
      if (!mounted) return;
      setState(() {
        if (gps != null) {
          _shots.add((
            bytes: jpeg,
            id: const Uuid().v4(),
            time: capturedAt!,
            gps: gps,
          ));
          return;
        }
        _photo = jpeg;
        _uploadId = const Uuid().v4();
        _source = source;
        _capturedAt = capturedAt;
      });
    } on StateError catch (error) {
      if (mounted) setState(() => _message = error.message);
    } catch (_) {
      if (mounted)
        setState(
          () =>
              _message =
                  _punch
                      ? 'Could not capture a photo with GPS. Check location and try again.'
                      : 'Choose a supported image, such as JPEG or PNG.',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Position> _workLocation() async {
    final photoType = _punch ? 'an attendance photo' : 'a work photo';
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw StateError('Turn on location to upload $photoType.');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied)
      permission = await Geolocator.requestPermission();
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      throw StateError(
        'Allow location in your phone settings to upload $photoType.',
      );
    }
    if (_punch && !kIsWeb) {
      // Attendance tracking may already have a recent, precise fix.
      Position? recent;
      try {
        recent = await Geolocator.getLastKnownPosition().timeout(
          const Duration(milliseconds: 500),
          onTimeout: () => null,
        );
      } catch (_) {
        // Some devices only support requesting a live fix.
      }
      if (recent != null &&
          !recent.isMocked &&
          recent.accuracy > 0 &&
          recent.accuracy <= 25 &&
          !recent.timestamp.isAfter(DateTime.now()) &&
          DateTime.now().difference(recent.timestamp) <=
              const Duration(seconds: 10)) {
        return recent;
      }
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
    if (_busy || (_punch ? _shots.isEmpty : jpeg == null)) return;
    if (widget.issue && _note.text.trim().isEmpty) {
      setState(() => _message = 'Describe the issue before sending.');
      return;
    }
    final api = context.read<ApiClient>();
    final tokens = context.read<TokenStore>();
    setState(() {
      _progress = 'Uploading photos…';
      _busy = true;
      _message = null;
    });
    try {
      if (_punch) {
        while (_shots.isNotEmpty) {
          final shot = _shots.first;
          if (await tokens.userId() != widget.owner ||
              await tokens.punchedPresenceId() != widget.punchId ||
              !mounted)
            return;
          if (DateTime.now().difference(shot.gps.timestamp) >
              const Duration(minutes: 5)) {
            throw StateError(
              'The first photo is more than five minutes old. Remove it and take a fresh photo.',
            );
          }
          final url = await api.uploadPromoterPhoto(shot.bytes, {
            'uploadId': shot.id,
            'punchId': widget.punchId,
            'kind': 'PUNCH_IN',
            'source': 'CAMERA',
            'capturedAt': shot.time.toUtc().toIso8601String(),
            'latitude': shot.gps.latitude,
            'longitude': shot.gps.longitude,
            'accuracyMeters': shot.gps.accuracy,
            'locationAt': shot.gps.timestamp.toUtc().toIso8601String(),
          });
          if (!mounted) return;
          setState(() => _shots.removeAt(0));
          if (_shots.isEmpty) {
            Navigator.of(context).pop(url);
            return;
          }
        }
        return;
      }
      final position = _workPhoto ? await _workLocation() : null;
      if (!mounted || await tokens.userId() != widget.owner || !mounted) return;
      final url = await api.uploadPromoterPhoto(jpeg!, {
        'uploadId': _uploadId,
        'kind': widget.issue ? 'ISSUE' : (widget.profile ? 'PROFILE' : 'WORK'),
        if (widget.issue) 'note': _note.text.trim(),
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

  Widget _attendancePage(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final count = _shots.length;
    void capture() => _pick(ImageSource.camera);
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Attendance photos')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Row(
                children: [
                  Icon(
                    Icons.check_circle,
                    color: Colors.green.shade700,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Text('Punched in', style: theme.textTheme.titleSmall),
                ],
              ),
              const SizedBox(height: 20),
              if (count == 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 32,
                  ),
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: colors.primary.withValues(alpha: 0.16),
                    ),
                  ),
                  child: Column(
                    children: [
                      Icon(
                        Icons.storefront_outlined,
                        size: 56,
                        color: colors.primary,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Show your store',
                        style: theme.textTheme.titleLarge,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Take a clear photo of your store or kiosk with the display in view.',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              for (final (index, shot) in _shots.indexed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.memory(
                      shot.bytes,
                      width: 56,
                      height: 56,
                      fit: BoxFit.cover,
                      cacheWidth: 160,
                    ),
                  ),
                  title: Text('Store photo ${index + 1}'),
                  subtitle: Text(
                    MaterialLocalizations.of(context).formatTimeOfDay(
                      TimeOfDay.fromDateTime(shot.time.toLocal()),
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: 'Remove photo',
                    onPressed:
                        _busy
                            ? null
                            : () => setState(() => _shots.remove(shot)),
                    icon: const Icon(Icons.close),
                  ),
                ),

              const SizedBox(height: 16),
              Row(
                children: [
                  Icon(
                    Icons.location_on_outlined,
                    size: 20,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'GPS location and time are saved with each photo.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(_message!, style: TextStyle(color: colors.error)),
                ),
              if (_busy)
                Semantics(
                  liveRegion: true,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 12),
                      Flexible(child: Text(_progress)),
                    ],
                  ),
                )
              else if (count == 0) ...[
                FilledButton.icon(
                  onPressed: capture,
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Take store photo'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Add photos later'),
                ),
              ] else ...[
                FilledButton.icon(
                  onPressed: _upload,
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: Text(
                    count == 1 ? 'Upload 1 photo' : 'Upload $count photos',
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: capture,
                  icon: const Icon(Icons.add_a_photo_outlined),
                  label: const Text('Add another photo'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_punch) return _attendancePage(context);
    final photo = _photo;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.issue
                ? 'Report an issue'
                : (widget.profile ? 'Profile photo' : 'Upload work photo'),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (widget.issue)
              const Text(
                'Take a photo and describe the problem. Your manager can use your registered contact details to follow up.',
              ),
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
                if (!widget.issue)
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _pick(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('Gallery'),
                  ),
              ],
            ),
            if (_workPhoto || widget.issue) ...[
              const SizedBox(height: 16),
              if (_workPhoto)
                const Text(
                  'Your GPS location is recorded when you upload this work photo.',
                ),
              const SizedBox(height: 12),
              TextField(
                controller: _note,
                maxLength: 300,
                maxLines: 2,
                enabled: !_busy,
                decoration: InputDecoration(
                  labelText:
                      widget.issue ? 'Describe the issue' : 'Note (optional)',
                ),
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
              child: Text(widget.issue ? 'Send report' : 'Upload photo'),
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
