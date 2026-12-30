// Cache disque des CSV/JSON offiboxdata.
//
// - Dossier : getApplicationSupportDirectory()/offiboxdata_cache/
// - Clé fichier : hash de l'URL
// - Ne sert jamais un fichier de 7 jours sans revalidation (voir OffiboxDataFetch)
// - Hors-ligne : getStale() renvoie le dernier corps connu (ETag + octets)
// - Web : pas de cache (dart:io)

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'offiboxdata_cache_stub.dart'
    if (dart.library.io) 'offiboxdata_cache_io.dart' as cache_impl;

/// Bumper cet entier pour vider le dossier cache au premier lancement du nouveau binaire.
const int kOffiboxDataCacheSchemaVersion = 1;

const String _kSchemaKey = 'offiboxdata_cache_schema_version';
const String _kCacheEnabledKey = 'offiboxdata_cache_enabled';

/// Entrée disque (corps + ETag), même périmée.
class OffiboxDataCacheEntry {
  const OffiboxDataCacheEntry({
    required this.bytes,
    this.etag,
  });

  final List<int> bytes;
  final String? etag;

  http.Response toResponse() => http.Response.bytes(bytes, 200);
}

/// Cache des réponses HTTP pour les URLs offiboxdata.
class OffiboxDataCache {
  OffiboxDataCache._();
  static final OffiboxDataCache instance = OffiboxDataCache._();

  bool? _enabled;
  bool _schemaReady = false;

  Future<bool> get enabled async {
    if (_enabled != null) return _enabled!;
    final prefs = await SharedPreferences.getInstance();
    _enabled = prefs.getBool(_kCacheEnabledKey) ?? true;
    return _enabled!;
  }

  /// Enregistre le schéma. Un bump (current != null && current != constante)
  /// vide le dossier — à utiliser pour invalider un format cache périmé.
  /// null → v1 : on ne vide pas (garde le disque pour le hors-ligne ; la
  /// revalidation ETag au cold start ignore déjà le TTL 7 j).
  Future<void> ensureSchema() async {
    if (kIsWeb || _schemaReady) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final current = prefs.getInt(_kSchemaKey);
      if (current != kOffiboxDataCacheSchemaVersion) {
        if (current != null) {
          await clear();
        }
        await prefs.setInt(_kSchemaKey, kOffiboxDataCacheSchemaVersion);
        if (kDebugMode) {
          debugPrint(
            '[Offibox] Cache offiboxdata schéma $current → '
            '$kOffiboxDataCacheSchemaVersion'
            '${current != null ? ' (vidé)' : ''}',
          );
        }
      }
    } catch (_) {}
    _schemaReady = true;
  }

  /// Dernière copie disque, sans TTL (pour If-None-Match / hors-ligne).
  Future<OffiboxDataCacheEntry?> getStale(String url) async {
    if (kIsWeb) return null;
    final en = await enabled;
    return cache_impl.getStale(url, en);
  }

  Future<void> put(String url, http.Response response) async {
    if (kIsWeb) return;
    final en = await enabled;
    await cache_impl.put(url, response, en);
  }

  Future<void> clear() async {
    if (kIsWeb) return;
    await cache_impl.clear();
  }
}
