import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../network/api_client.dart';
import '../network/api_exception.dart';
import 'common.dart';

/// Downloads a server-generated PDF with the user's token and opens it in the phone's PDF viewer
/// (from where it can be shared on WhatsApp / email or printed).
Future<void> openServerPdf(BuildContext context, ApiClient api, String path, String fileName, {Map<String, dynamic>? query}) async {
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(const SnackBar(content: Text('Preparing PDF…'), duration: Duration(seconds: 20)));
  try {
    final dir = await getTemporaryDirectory();
    final safe = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
    final file = File('${dir.path}/$safe');
    final r = await api.dio.get<List<int>>(path, queryParameters: query, options: Options(responseType: ResponseType.bytes));
    await file.writeAsBytes(r.data ?? const []);
    messenger.hideCurrentSnackBar();
    final result = await OpenFilex.open(file.path, type: 'application/pdf');
    if (result.type != ResultType.done && context.mounted) {
      showSnack(context, 'No PDF viewer found on this phone (${result.message}).', error: true);
    }
  } on DioException catch (e) {
    messenger.hideCurrentSnackBar();
    var err = ApiException.fromDio(e);
    final data = e.response?.data;
    if (data is List<int>) {
      try {
        err = ApiException.fromBody(e.response?.statusCode, String.fromCharCodes(data));
      } catch (_) {}
    }
    if (context.mounted) showSnack(context, err.message, error: true);
  }
}

/// Same as [openServerPdf] for any authenticated file (bill photos, PDFs): the type comes from the response.
Future<void> openServerFile(BuildContext context, ApiClient api, String path, String baseName) async {
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(const SnackBar(content: Text('Opening file…'), duration: Duration(seconds: 20)));
  try {
    final r = await api.dio.get<List<int>>(path, options: Options(responseType: ResponseType.bytes, followRedirects: true));
    final type = (r.headers.value('content-type') ?? 'application/octet-stream').split(';').first.trim();
    final ext = switch (type) {
      'application/pdf' => 'pdf',
      'image/png' => 'png',
      'image/jpeg' => 'jpg',
      'image/webp' => 'webp',
      _ => 'bin',
    };
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/${baseName.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_')}.$ext');
    await file.writeAsBytes(r.data ?? const []);
    messenger.hideCurrentSnackBar();
    await OpenFilex.open(file.path, type: type);
  } on DioException catch (e) {
    messenger.hideCurrentSnackBar();
    if (context.mounted) showSnack(context, ApiException.fromDio(e).message, error: true);
  }
}
