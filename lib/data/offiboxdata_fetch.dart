// lib/data/offiboxdata_fetch.dart
//
// Requêtes HTTP vers le repo GitHub offiboxdata (privé).
// Si [OFFIBOXDATA_GITHUB_TOKEN] est défini (--dart-define ou env), les requêtes
// vers raw.githubusercontent.com/.../offiboxdata/... incluent l’en-tête Authorization.
//
// Utilisation (même token pour Windows et Web) :
//   flutter run --dart-define=OFFIBOXDATA_GITHUB_TOKEN=xxx
//   flutter build windows --dart-define=OFFIBOXDATA_GITHUB_TOKEN=xxx
//   flutter build web --dart-define=OFFIBOXDATA_GITHUB_TOKEN=xxx
// Les CSV/HTML et toute ressource raw offiboxdata chargée via ce module sont concernés.
// Créer un PAT : GitHub → Settings → Developer settings → Personal access tokens (scope : repo).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../cache/offiboxdata_cache.dart';

/// Code HTTP synthétique : échec réseau (évite les crashs non gérés).
const int kOffiboxDataNetworkErrorStatus = 598;

/// Token GitHub (PAT) pour repo privé. Optionnel si offiboxdata est public (web utilise l'API sans token).
/// Défini au build : --dart-define=OFFIBOXDATA_GITHUB_TOKEN=ghp_xxx
final String _githubToken = const String.fromEnvironment(
  'OFFIBOXDATA_GITHUB_TOKEN',
  defaultValue: '',
);

/// Indique si l’URL pointe vers raw.githubusercontent.com pour le repo offiboxdata.
bool isOffiboxDataRawUrl(String url) {
  return url.contains('raw.githubusercontent.com') &&
      url.contains('offiboxdata');
}

/// Chemin du fichier (pour log 404), cohérent avec _rawUrlToApiUrl.
String _rawUrlPathForLog(String rawUrl) {
  final segs = Uri.parse(rawUrl).pathSegments;
  if (segs.length < 4) return rawUrl;
  if (segs.length >= 6 && segs[2] == 'refs' && segs[3] == 'heads') {
    return segs.sublist(5).join('/');
  }
  return segs.sublist(3).join('/');
}

/// Convertit une URL raw (raw.githubusercontent.com/owner/repo/ref/path)
/// en URL API Contents (api.github.com/repos/owner/repo/contents/path?ref=ref).
/// Gère ref = "main" ou ref = "refs/heads/main".
String? _rawUrlToApiUrl(String rawUrl) {
  final uri = Uri.parse(rawUrl);
  if (uri.host != 'raw.githubusercontent.com') return null;
  final segs = uri.pathSegments;
  if (segs.length < 4) return null;
  final owner = segs[0];
  final repo = segs[1];
  final String branch;
  final String path;
  if (segs.length >= 6 && segs[2] == 'refs' && segs[3] == 'heads') {
    branch = 'refs/heads/${segs[4]}';
    path = segs.sublist(5).map((s) => Uri.encodeComponent(s)).join('/');
  } else {
    branch = segs[2];
    path = segs.sublist(3).map((s) => Uri.encodeComponent(s)).join('/');
  }
  return 'https://api.github.com/repos/$owner/$repo/contents/$path?ref=${Uri.encodeComponent(branch)}';
}

bool _loggedApiUsage = false;
bool _loggedNoToken = false;

void _addIfNoneMatch(Map<String, String> headers, String? ifNoneMatch) {
  final tag = ifNoneMatch?.trim();
  if (tag == null || tag.isEmpty) return;
  headers['If-None-Match'] = tag;
}

Future<http.Response> _get(String url, {String? ifNoneMatch}) async {
  if (isOffiboxDataRawUrl(url)) {
    // Web : toujours passer par l'API GitHub (CORS autorisé). raw.githubusercontent.com bloque les requêtes cross-origin.
    // Repo public = API sans token OK. Repo privé = token requis (secret sur GitHub Actions).
    final useApi = kIsWeb || _githubToken.isNotEmpty;
    if (useApi) {
      final apiUrl = _rawUrlToApiUrl(url);
      if (apiUrl != null) {
        if (kDebugMode && !_loggedApiUsage) {
          _loggedApiUsage = true;
          debugPrint(
            _githubToken.isEmpty
                ? '[Offibox] OffiboxData: accès via API GitHub (repo public, sans token)'
                : '[Offibox] OffiboxData: accès via API GitHub (token défini)',
          );
        }
        final headers = <String, String>{
          'Accept': 'application/vnd.github.raw+json',
          'X-GitHub-Api-Version': '2022-11-28',
        };
        if (_githubToken.isNotEmpty) {
          headers['Authorization'] = _githubToken.startsWith('github_pat_')
              ? 'Bearer $_githubToken'
              : 'token $_githubToken';
        }
        _addIfNoneMatch(headers, ifNoneMatch);
        final res = await http.get(Uri.parse(apiUrl), headers: headers);
        if (res.statusCode == 200 || res.statusCode == 304) return res;
        final pathForLog = _rawUrlPathForLog(url);
        if (kDebugMode) {
          if (res.statusCode == 404) {
            debugPrint('[Offibox] OffiboxData: API 404 pour $pathForLog (fichier absent ?)');
          } else if (res.statusCode == 401) {
            debugPrint('[Offibox] OffiboxData: API 401 → repo privé : définir OFFIBOXDATA_GITHUB_TOKEN.');
          } else if (res.statusCode == 403 || res.statusCode == 422) {
            debugPrint('[Offibox] OffiboxData: API ${res.statusCode} pour $pathForLog → ${res.body.length > 300 ? '${res.body.substring(0, 300)}…' : res.body}');
          }
        }
        if (res.statusCode != 404) return res;
      }
    } else if (_githubToken.isEmpty && !_loggedNoToken) {
      _loggedNoToken = true;
      debugPrint(
        '[Offibox] OffiboxData: token non défini (desktop). Repo privé = 404. '
        'Build avec --dart-define=OFFIBOXDATA_GITHUB_TOKEN=votre_PAT',
      );
    }
  }
  final uri = Uri.parse(url);
  final headers = <String, String>{};
  if (_githubToken.isNotEmpty && isOffiboxDataRawUrl(url)) {
    final auth = _githubToken.startsWith('github_pat_')
        ? 'Bearer $_githubToken'
        : 'token $_githubToken';
    headers['Authorization'] = auth;
  }
  _addIfNoneMatch(headers, ifNoneMatch);
  return http.get(uri, headers: headers.isEmpty ? null : headers);
}

/// Requêtes GET identiques en cours : une seule HTTP partagée.
final Map<String, Future<http.Response>> _pendingGetByUrl =
    <String, Future<http.Response>>{};

bool _isOfflineOrServerError(http.Response res) {
  return res.statusCode == kOffiboxDataNetworkErrorStatus ||
      res.statusCode >= 500;
}

/// Classe utilisée par les loaders pour les requêtes vers offiboxdata (avec token si défini).
class OffiboxDataFetch {
  OffiboxDataFetch._();

  /// Effectue un GET. Si [url] est une URL raw offiboxdata et qu’un token est défini,
  /// ajoute l’en-tête Authorization pour le repo privé.
  ///
  /// Cold start : revalide via If-None-Match (ETag GitHub). 304 → copie disque.
  /// Réseau ko → copie disque si elle existe (hors-ligne).
  /// Bump [kOffiboxDataCacheSchemaVersion] : vide le dossier si un schéma précédent existait.
  static Future<http.Response> get(String url) {
    return _pendingGetByUrl.putIfAbsent(url, () async {
      try {
        OffiboxDataCacheEntry? stale;
        if (!kIsWeb) {
          try {
            await OffiboxDataCache.instance.ensureSchema();
            stale = await OffiboxDataCache.instance.getStale(url);
          } catch (_) {}
        }

        http.Response response;
        try {
          response = await _get(url, ifNoneMatch: stale?.etag);
        } catch (e) {
          if (stale != null) {
            if (kDebugMode) {
              debugPrint(
                '[Offibox] OffiboxData hors-ligne, cache : ${_rawUrlPathForLog(url)} ($e)',
              );
            }
            return stale.toResponse();
          }
          if (kDebugMode) {
            debugPrint('[Offibox] OffiboxData GET échec : $url — $e');
          }
          return http.Response('', kOffiboxDataNetworkErrorStatus);
        }

        if (response.statusCode == 304) {
          if (stale != null) {
            if (kDebugMode && isOffiboxDataRawUrl(url)) {
              debugPrint(
                '[Offibox] OffiboxData 304 (ETag) : ${_rawUrlPathForLog(url)}',
              );
            }
            return stale.toResponse();
          }
        }

        if (!kIsWeb && response.statusCode == 200) {
          try {
            unawaited(OffiboxDataCache.instance.put(url, response));
          } catch (_) {}
          return response;
        }

        if (stale != null && _isOfflineOrServerError(response)) {
          if (kDebugMode) {
            debugPrint(
              '[Offibox] OffiboxData HTTP ${response.statusCode}, cache : '
              '${_rawUrlPathForLog(url)}',
            );
          }
          return stale.toResponse();
        }

        return response;
      } finally {
        _pendingGetByUrl.remove(url);
      }
    });
  }
}
