import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'offiboxdata_cache.dart';

Directory? _cacheDir;

Future<Directory> _getCacheDir() async {
  if (_cacheDir != null) return _cacheDir!;
  final appDir = await getApplicationSupportDirectory();
  _cacheDir = Directory('${appDir.path}/offiboxdata_cache');
  if (!await _cacheDir!.exists()) {
    await _cacheDir!.create(recursive: true);
  }
  return _cacheDir!;
}

String _urlToKey(String url) {
  final hash = url.hashCode.abs().toRadixString(16);
  return hash.length > 12 ? hash.substring(0, 12) : hash;
}

bool _isCacheable(String url) {
  final rawOd = url.contains('raw.githubusercontent.com') &&
      url.contains('offiboxdata');
  final apiOd =
      url.contains('api.github.com/repos/AlexandrePerrault/offiboxdata');
  return rawOd || apiOd;
}

String? _etagOf(http.Response response) {
  final v = response.headers['etag']?.trim();
  if (v == null || v.isEmpty) return null;
  return v;
}

Future<OffiboxDataCacheEntry?> getStale(String url, bool enabled) async {
  if (!enabled || !_isCacheable(url)) return null;
  try {
    final dir = await _getCacheDir();
    final file = File('${dir.path}/${_urlToKey(url)}.dat');
    final metaFile = File('${dir.path}/${_urlToKey(url)}.meta');
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) return null;
    String? etag;
    if (await metaFile.exists()) {
      try {
        final meta =
            json.decode(await metaFile.readAsString()) as Map<String, dynamic>;
        final raw = meta['etag'] as String?;
        if (raw != null && raw.trim().isNotEmpty) etag = raw.trim();
      } catch (_) {}
    }
    return OffiboxDataCacheEntry(bytes: bytes, etag: etag);
  } catch (_) {
    return null;
  }
}

Future<void> put(String url, http.Response response, bool enabled) async {
  if (!enabled || !_isCacheable(url) || response.statusCode != 200) return;
  try {
    final dir = await _getCacheDir();
    final file = File('${dir.path}/${_urlToKey(url)}.dat');
    final metaFile = File('${dir.path}/${_urlToKey(url)}.meta');
    await file.writeAsBytes(response.bodyBytes, flush: true);
    await metaFile.writeAsString(
      json.encode({
        'url': url,
        'ts': DateTime.now().millisecondsSinceEpoch,
        'etag': _etagOf(response),
      }),
      flush: true,
    );
  } catch (_) {}
}

Future<void> clear() async {
  try {
    final dir = await _getCacheDir();
    if (await dir.exists()) {
      await for (final e in dir.list()) {
        if (e is File) await e.delete();
      }
    }
    if (kDebugMode) debugPrint('[Offibox] Cache offiboxdata vidé');
  } catch (_) {}
}
