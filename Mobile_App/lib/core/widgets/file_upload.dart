import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../network/api_client.dart';
import '../network/api_exception.dart';

/// A file picked on the phone (camera photo, gallery image or document).
class PickedFile {
  const PickedFile({required this.path, required this.name});
  final String path;
  final String name;
}

/// Uploaded file as returned by the ERP upload endpoints (`{url, filename}`).
class UploadedFile {
  const UploadedFile({required this.url, required this.name});
  final String url;
  final String name;
}

/// Asks camera / gallery / document, like attaching a file on the web.
Future<PickedFile?> pickFile(BuildContext context, {bool allowDocuments = true}) async {
  final source = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Take photo'), onTap: () => Navigator.pop(ctx, 'camera')),
        ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Choose from gallery'), onTap: () => Navigator.pop(ctx, 'gallery')),
        if (allowDocuments)
          ListTile(leading: const Icon(Icons.description_outlined), title: const Text('Choose document (PDF…)'), onTap: () => Navigator.pop(ctx, 'file')),
      ]),
    ),
  );
  if (source == null) return null;
  if (source == 'file') {
    final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'webp', 'doc', 'docx', 'xls', 'xlsx']);
    final f = r?.files.single;
    if (f == null || f.path == null) return null;
    return PickedFile(path: f.path!, name: f.name);
  }
  final x = await ImagePicker().pickImage(source: source == 'camera' ? ImageSource.camera : ImageSource.gallery, imageQuality: 80, maxWidth: 2200);
  if (x == null) return null;
  return PickedFile(path: x.path, name: x.name);
}

/// POST multipart `file` to an ERP upload endpoint (e.g. /sales/upload-po).
Future<UploadedFile> uploadFile(ApiClient api, String path, PickedFile file, {String field = 'file'}) async {
  try {
    final form = FormData.fromMap({field: await MultipartFile.fromFile(file.path, filename: file.name)});
    final r = await api.dio.post(path, data: form);
    final data = ApiClient.unwrap(r.data);
    final m = data is Map ? data : const {};
    final url = '${m['url'] ?? m['file_url'] ?? m['path'] ?? ''}';
    if (url.isEmpty) throw ApiException(message: 'Upload failed: the server returned no file address.');
    return UploadedFile(url: url, name: '${m['filename'] ?? m['file_name'] ?? file.name}');
  } on DioException catch (e) {
    throw ApiException.fromDio(e);
  }
}

/// Form row: "Attach X" button that picks + uploads, then shows the file name.
class UploadField extends StatefulWidget {
  const UploadField({super.key, required this.label, required this.api, required this.endpoint, required this.onChanged, this.required = false});
  final String label;
  final ApiClient api;
  final String endpoint;
  final bool required;
  final ValueChanged<UploadedFile?> onChanged;
  @override
  State<UploadField> createState() => _UploadFieldState();
}

class _UploadFieldState extends State<UploadField> {
  UploadedFile? _file;
  bool _busy = false;
  String? _error;

  Future<void> _pick() async {
    final picked = await pickFile(context);
    if (picked == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final up = await uploadFile(widget.api, widget.endpoint, picked);
      setState(() => _file = up);
      widget.onChanged(up);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          OutlinedButton.icon(
            icon: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(_file == null ? Icons.attach_file : Icons.check_circle, color: _file == null ? null : Colors.green),
            label: Text(_file == null ? '${widget.label}${widget.required ? ' *' : ''}' : _file!.name, overflow: TextOverflow.ellipsis),
            onPressed: _busy ? null : _pick,
          ),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 12))),
        ]),
      );
}


/// Several photos / videos at once to an endpoint taking `files` (e.g. /sales/upload-dispatch-media).
/// Returns the server's descriptors, sent back unchanged in `dispatch_media`.
Future<List<Map<String, dynamic>>> pickAndUploadMedia(BuildContext context, ApiClient api, String path) async {
  final source = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Take photo'), onTap: () => Navigator.pop(ctx, 'camera')),
        ListTile(leading: const Icon(Icons.videocam_outlined), title: const Text('Record video'), onTap: () => Navigator.pop(ctx, 'video')),
        ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Choose photos'), onTap: () => Navigator.pop(ctx, 'gallery')),
      ]),
    ),
  );
  if (source == null) return const [];
  final picker = ImagePicker();
  final files = <XFile>[];
  if (source == 'gallery') {
    files.addAll(await picker.pickMultiImage(imageQuality: 80, maxWidth: 2200));
  } else if (source == 'camera') {
    final x = await picker.pickImage(source: ImageSource.camera, imageQuality: 80, maxWidth: 2200);
    if (x != null) files.add(x);
  } else {
    final x = await picker.pickVideo(source: ImageSource.camera, maxDuration: const Duration(minutes: 2));
    if (x != null) files.add(x);
  }
  if (files.isEmpty) return const [];
  try {
    final form = FormData();
    for (final f in files) {
      form.files.add(MapEntry('files', await MultipartFile.fromFile(f.path, filename: f.name)));
    }
    final r = await api.dio.post(path, data: form);
    final data = ApiClient.unwrap(r.data);
    final list = data is List ? data : (data is Map ? (data['items'] ?? data['files'] ?? data['media'] ?? const []) : const []);
    return (list as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  } on DioException catch (e) {
    throw ApiException.fromDio(e);
  }
}
