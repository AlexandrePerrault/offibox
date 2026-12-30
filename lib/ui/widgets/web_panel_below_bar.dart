import 'dart:async';
import 'dart:convert';
import 'dart:ui' show FilterQuality;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:offibox/constants/offibox_window_ui.dart';
import 'package:offibox/data/offiboxdata_fetch.dart';
import 'package:offibox/ui/widgets/document_viewer_toolbar.dart';
import 'package:offibox/utils/open_url.dart';
import 'package:offibox/utils/platform_utils.dart';
import 'package:webview_windows/webview_windows.dart';

String _urlPathWithoutQuery(String url) {
  return url.split(RegExp(r'[?#]')).first.trim();
}

bool _isPdfUrl(String url) {
  return _urlPathWithoutQuery(url).toLowerCase().endsWith('.pdf');
}

bool _urlPathEndsWithHtml(String url) {
  final path = _urlPathWithoutQuery(url).toLowerCase();
  return path.endsWith('.html') || path.endsWith('.htm');
}

bool _isGithubBlobPage(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return false;
  final host = uri.host.toLowerCase();
  if (host != 'github.com' && host != 'www.github.com') return false;
  final segs = uri.pathSegments;
  return segs.length >= 5 && segs[2] == 'blob';
}

/// github.com/owner/repo/blob/ref/path → raw.githubusercontent.com/owner/repo/ref/path
String? _githubBlobToRawUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return null;
  final host = uri.host.toLowerCase();
  if (host != 'github.com' && host != 'www.github.com') return null;
  final segs = uri.pathSegments;
  if (segs.length < 5 || segs[2] != 'blob') return null;
  final path = segs.sublist(4).join('/');
  return 'https://raw.githubusercontent.com/${segs[0]}/${segs[1]}/${segs[3]}/$path';
}

bool _looksLikeHtmlDocument(String body) {
  var t = body.trimLeft();
  if (t.startsWith('\uFEFF')) t = t.substring(1).trimLeft();
  if (t.isEmpty) return false;
  final head = (t.length > 64 ? t.substring(0, 64) : t).toLowerCase();
  return head.startsWith('<!doctype html') || head.startsWith('<html');
}

String _injectBaseHref(String html, String pageUrl) {
  if (RegExp(r'<base\s', caseSensitive: false).hasMatch(html)) return html;
  final escaped = pageUrl.replaceAll('&', '&amp;').replaceAll('"', '&quot;');
  final baseTag = '<base href="$escaped">';
  final headOpen = RegExp(r'<head[^>]*>', caseSensitive: false).firstMatch(html);
  if (headOpen != null) {
    return html.replaceRange(headOpen.end, headOpen.end, baseTag);
  }
  final htmlOpen = RegExp(r'<html[^>]*>', caseSensitive: false).firstMatch(html);
  if (htmlOpen != null) {
    return html.replaceRange(
      htmlOpen.end,
      htmlOpen.end,
      '<head>$baseTag</head>',
    );
  }
  return '<!DOCTYPE html><head>$baseTag</head>$html';
}

/// Jamais `loadUrl` d’un raw GitHub (`text/plain`). Fetch brut + NavigateToString.
Future<String?> _fetchHtmlFileBody(String pageUrl) async {
  final fetchUrl = _githubBlobToRawUrl(pageUrl) ?? pageUrl;
  try {
    final http.Response res = isOffiboxDataRawUrl(fetchUrl)
        ? await OffiboxDataFetch.get(fetchUrl)
        : await http.get(Uri.parse(fetchUrl));
    if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
      final body = utf8.decode(res.bodyBytes, allowMalformed: true);
      if (_urlPathEndsWithHtml(pageUrl) || _looksLikeHtmlDocument(body)) {
        return body;
      }
    }
  } catch (_) {}
  return null;
}

Future<void> _loadWebPanelUrl(
  WebviewController controller,
  String rawUrl,
) async {
  final url = rawUrl.trim();
  if (url.isEmpty) return;
  if (_isPdfUrl(url)) {
    await controller.loadUrl(url);
    return;
  }
  if (!_urlPathEndsWithHtml(url)) {
    await controller.loadUrl(url);
    return;
  }

  final body = await _fetchHtmlFileBody(url);
  if (body != null) {
    final baseUrl = _githubBlobToRawUrl(url) ?? url;
    await controller.loadStringContent(_injectBaseHref(body, baseUrl));
    return;
  }
  if (_isGithubBlobPage(url)) {
    await controller.loadUrl(url);
    return;
  }
}

bool _shouldInterceptHtmlNavigation(String url) {
  final u = url.trim();
  if (u.isEmpty) return false;
  final lower = u.toLowerCase();
  if (lower.startsWith('about:') ||
      lower.startsWith('data:') ||
      lower.startsWith('blob:')) {
    return false;
  }
  if (_isPdfUrl(u)) return false;
  return _urlPathEndsWithHtml(u);
}

const String _kHtmlNavHookJs = r'''
(function() {
  if (window.__offiboxHtmlNavHook) return;
  window.__offiboxHtmlNavHook = true;
  function targetUrl(href) {
    try {
      var u = new URL(href, location.href);
      var path = u.pathname.toLowerCase();
      if (path.endsWith('.html') || path.endsWith('.htm')) return u.href;
    } catch (e) {}
    return null;
  }
  document.addEventListener('click', function(e) {
    var a = e.target && e.target.closest && e.target.closest('a[href]');
    if (!a) return;
    var hit = targetUrl(a.getAttribute('href') || a.href);
    if (!hit) return;
    e.preventDefault();
    e.stopPropagation();
    try { chrome.webview.postMessage({offiboxHtmlNav: hit}); } catch (err) {}
  }, true);
})();
''';

/// webview_windows 0.4.0 n’expose pas NavigationStarting.
/// On intercepte les clics <a href> (preventDefault) et SourceChanged (url stream).
class _HtmlNavGuard {
  _HtmlNavGuard(this.controller);

  final WebviewController controller;
  StreamSubscription<String>? _urlSub;
  StreamSubscription<LoadingState>? _loadSub;
  StreamSubscription<dynamic>? _msgSub;
  bool _rewriting = false;
  String? _lastHtml;

  void attach() {
    _urlSub = controller.url.listen((url) {
      if (_rewriting) return;
      if (!_shouldInterceptHtmlNavigation(url)) return;
      if (url == _lastHtml) return;
      unawaited(_rewrite(url));
    });
    _loadSub = controller.loadingState.listen((state) {
      if (state == LoadingState.navigationCompleted) {
        unawaited(controller.executeScript(_kHtmlNavHookJs));
      }
    });
    _msgSub = controller.webMessage.listen((msg) {
      String? href;
      if (msg is Map && msg['offiboxHtmlNav'] is String) {
        href = msg['offiboxHtmlNav'] as String;
      } else if (msg is String && msg.contains('offiboxHtmlNav')) {
        try {
          final decoded = json.decode(msg);
          if (decoded is Map && decoded['offiboxHtmlNav'] is String) {
            href = decoded['offiboxHtmlNav'] as String;
          }
        } catch (_) {}
      }
      if (href != null && _shouldInterceptHtmlNavigation(href)) {
        unawaited(_rewrite(href));
      }
    });
  }

  Future<void> _rewrite(String url) async {
    _rewriting = true;
    _lastHtml = url;
    try {
      try {
        await controller.stop();
      } catch (_) {}
      await _loadWebPanelUrl(controller, url);
    } finally {
      _rewriting = false;
    }
  }

  void dispose() {
    _urlSub?.cancel();
    _loadSub?.cancel();
    _msgSub?.cancel();
  }
}

/// Panneau Web sous la barre : affiche une URL (site) dans une WebView, même zone que PDF/Word/XLS.
class WebPanelBelowBar extends StatefulWidget {
  const WebPanelBelowBar({
    super.key,
    required this.url,
    required this.barWidth,
    required this.onClose,
  });

  final String url;
  final double barWidth;
  final VoidCallback onClose;

  @override
  State<WebPanelBelowBar> createState() => _WebPanelBelowBarState();
}

class _WebPanelBelowBarState extends State<WebPanelBelowBar> {
  final WebviewController _webViewController = WebviewController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  Timer? _searchDebounce;
  StreamSubscription<LoadingState>? _loadingSubscription;
  _HtmlNavGuard? _htmlNavGuard;

  double _opacity = 0;
  bool _closing = false;
  bool _initError = false;
  String? _initErrorMessage;
  bool _searchExpanded = false;
  String _activeSearchQuery = '';

  double get _panelHeight => widget.barWidth * 9 / 16;

  String _escapeJsString(String s) {
    return s.replaceAll(r'\', r'\\').replaceAll("'", r"\'").replaceAll('\n', r'\n').replaceAll('\r', r'\r');
  }

  Future<bool> _runFind(String query, {required bool backwards}) async {
    if (!_webViewController.value.isInitialized) return false;
    final escaped = _escapeJsString(query);
    try {
      final result = await _webViewController.executeScript('''
        (function() {
          if (typeof window.find !== 'function') return false;
          return window.find('$escaped', false, $backwards, true, false, true, false);
        })();
      ''');
      return result == 'true' || result == true;
    } catch (_) {
      return false;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_closing) setState(() => _opacity = 1);
    });
    if (isWindows) {
      _initWebView();
    } else {
      setState(() {
        _initError = true;
        _initErrorMessage = 'Aperçu web disponible sous Windows';
      });
    }
  }

  /// Améliore la clarté sans forcer la couleur : ombre légère pour liser le texte sur fond clair ou foncé.
  Future<void> _injectClarityStyle() async {
    if (!_webViewController.value.isInitialized || _closing) return;
    try {
      await _webViewController.executeScript('''
        (function() {
          var s = document.createElement('style');
          s.id = 'offibox-webview-clarity';
          s.textContent = 'body, body *, p, span, div, a, li, td, th, h1, h2, h3, h4, label, input, button { text-shadow: 0 0 1px rgba(0,0,0,0.4), 0 1px 2px rgba(0,0,0,0.15); -webkit-font-smoothing: antialiased; }';
          (document.head || document.documentElement).appendChild(s);
          return 'ok';
        })();
      ''');
    } catch (_) {}
  }

  Future<void> _initWebView() async {
    try {
      await _webViewController.initialize();
      await _webViewController.setBackgroundColor(Colors.white);
      await _webViewController.setPopupWindowPolicy(WebviewPopupWindowPolicy.sameWindow);
      _htmlNavGuard = _HtmlNavGuard(_webViewController)..attach();
      _loadingSubscription = _webViewController.loadingState.listen((LoadingState state) {
        if (state == LoadingState.navigationCompleted) _injectClarityStyle();
      });
      await _loadWebPanelUrl(_webViewController, widget.url);
      if (!mounted) return;
      setState(() {});
    } on MissingPluginException catch (_) {
      if (!mounted) return;
      setState(() {
        _initError = true;
        _initErrorMessage = 'WebView indisponible';
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _initError = true;
        _initErrorMessage = e.message ?? e.code;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initError = true;
        _initErrorMessage = e.toString();
      });
    }
  }

  Future<void> _closeWithFade() async {
    if (_closing) return;
    setState(() => _closing = true);
    await Future<void>.delayed(const Duration(milliseconds: 280));
    if (mounted) widget.onClose();
  }

  void _openFullscreen() {
    if (_closing || !mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => FullscreenDocumentPage(
          onClose: () => Navigator.of(context).pop(),
          child: _WebFullscreenContent(url: widget.url),
        ),
      ),
    );
  }

  Future<void> _printPage() async {
    if (_closing) return;
    if (!_webViewController.value.isInitialized) {
      openUrlExternal(widget.url);
      return;
    }
    try {
      await _webViewController.executeScript(r'''
        (function() {
          try { window.focus(); } catch (e) {}
          try { window.print(); return true; } catch (e) {}
          return false;
        })();
      ''');
    } catch (_) {
      openUrlExternal(widget.url);
    }
  }

  Widget _buildSearchBarContent() {
    return TextField(
      controller: _searchController,
      focusNode: _searchFocusNode,
      decoration: InputDecoration(
        hintText: 'Rechercher...',
        hintStyle: const TextStyle(color: Colors.white70, fontSize: 13),
        prefixIcon: const Icon(Icons.search, size: 20, color: Colors.white70),
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.35),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
        isDense: true,
      ),
      style: const TextStyle(color: Colors.white, fontSize: 13),
      onSubmitted: (value) {
        if (value.trim().isEmpty) return;
        setState(() => _activeSearchQuery = value.trim());
        _runFind(value.trim(), backwards: false);
      },
    );
  }

  Widget _buildSearchResultWidget() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(6),
          ),
          child: const Text('Résultat', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
        ),
        IconButton(
          tooltip: 'Occurrence précédente',
          icon: const Icon(Icons.keyboard_arrow_up, color: Colors.white),
          onPressed: () {
            if (_activeSearchQuery.isEmpty) return;
            _runFind(_activeSearchQuery, backwards: true);
          },
        ),
        IconButton(
          tooltip: 'Occurrence suivante',
          icon: const Icon(Icons.keyboard_arrow_down, color: Colors.white),
          onPressed: () {
            if (_activeSearchQuery.isEmpty) return;
            _runFind(_activeSearchQuery, backwards: false);
          },
        ),
        IconButton(
          tooltip: 'Effacer la recherche',
          icon: const Icon(Icons.clear, color: Colors.white, size: 20),
          onPressed: () {
            _searchController.clear();
            setState(() => _activeSearchQuery = '');
          },
        ),
      ],
    );
  }

  Widget _buildFallback() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.language, size: 48, color: Colors.grey.shade400),
          const SizedBox(height: 12),
          Text(
            'Page web',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.grey.shade700),
          ),
          const SizedBox(height: 8),
          Text(
            _initErrorMessage ?? 'Aperçu non disponible',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          TextButton.icon(
            onPressed: () {
              openUrlExternal(widget.url);
              _closeWithFade();
            },
            icon: const Icon(Icons.open_in_browser, size: 18),
            label: const Text('Ouvrir dans le navigateur'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _loadingSubscription?.cancel();
    _htmlNavGuard?.dispose();
    _searchDebounce?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    if (_webViewController.value.isInitialized) {
      _webViewController.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: _closing ? 0 : _opacity,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      child: Material(
        color: Colors.white,
        child: Container(
          width: double.infinity,
          height: _panelHeight,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(OffiboxWindowUI.borderRadius),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(OffiboxWindowUI.borderRadius),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DocumentViewerToolbar(
                  barHeight: 44,
                  backgroundColor: Colors.white,
                  onPrint: _printPage,
                  onDownload: () => openUrlExternal(widget.url),
                  downloadLabel: 'Ouvrir dans navigateur',
                  downloadTooltip: 'Ouvrir dans le navigateur',
                  downloadIcon: Icons.open_in_browser,
                  onExpandFullscreen: _openFullscreen,
                  onClose: _closeWithFade,
                  onSearchTap: isWindows && !_initError && _webViewController.value.isInitialized
                      ? () => setState(() => _searchExpanded = !_searchExpanded)
                      : null,
                  searchExpanded: _searchExpanded,
                  searchBarContent: _searchExpanded && isWindows && !_initError ? _buildSearchBarContent() : null,
                  searchResultWidget: _searchExpanded && isWindows && !_initError && _activeSearchQuery.isNotEmpty
                      ? _buildSearchResultWidget()
                      : null,
                  sourceWidget: documentViewerSourceLabel(
                    label: shortUrlForDisplay(widget.url),
                    url: widget.url,
                    textColor: Colors.black87,
                  ),
                ),
                Expanded(
                  child: Container(
                    color: Colors.white,
                    padding: const EdgeInsets.all(8),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: ColoredBox(
                        color: Colors.white,
                        child: isWindows
                            ? (_initError
                                ? _buildFallback()
                                : _webViewController.value.isInitialized
                                    ? LayoutBuilder(
                                        builder: (context, constraints) {
                                          final dpr = MediaQuery.devicePixelRatioOf(context);
                                          final w = (constraints.maxWidth * dpr).floorToDouble() / dpr;
                                          final h = (constraints.maxHeight * dpr).floorToDouble() / dpr;
                                          return Webview(
                                            _webViewController,
                                            width: w,
                                            height: h,
                                            scaleFactor: dpr,
                                            filterQuality: FilterQuality.none,
                                            permissionRequested: (
                                              String url,
                                              WebviewPermissionKind kind,
                                              bool isUserInitiated,
                                            ) async =>
                                                WebviewPermissionDecision.allow,
                                          );
                                        },
                                      )
                                    : const Center(
                                        child: CircularProgressIndicator(color: Colors.teal),
                                      ))
                            : _buildFallback(),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Contenu plein écran pour une page web.
class _WebFullscreenContent extends StatefulWidget {
  const _WebFullscreenContent({required this.url});

  final String url;

  @override
  State<_WebFullscreenContent> createState() => _WebFullscreenContentState();
}

class _WebFullscreenContentState extends State<_WebFullscreenContent> {
  final WebviewController _controller = WebviewController();
  StreamSubscription<LoadingState>? _loadingSubscription;
  _HtmlNavGuard? _htmlNavGuard;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _injectClarityStyle() async {
    if (!_controller.value.isInitialized) return;
    try {
      await _controller.executeScript('''
        (function() {
          var s = document.createElement('style');
          s.id = 'offibox-webview-clarity-fullscreen';
          s.textContent = 'body, body *, p, span, div, a, li, td, th, h1, h2, h3, h4, label, input, button { text-shadow: 0 0 1px rgba(0,0,0,0.4), 0 1px 2px rgba(0,0,0,0.15); -webkit-font-smoothing: antialiased; }';
          (document.head || document.documentElement).appendChild(s);
          return 'ok';
        })();
      ''');
    } catch (_) {}
  }

  Future<void> _init() async {
    try {
      await _controller.initialize();
      await _controller.setBackgroundColor(Colors.white);
      await _controller.setPopupWindowPolicy(WebviewPopupWindowPolicy.sameWindow);
      _htmlNavGuard = _HtmlNavGuard(_controller)..attach();
      _loadingSubscription = _controller.loadingState.listen((LoadingState state) {
        if (state == LoadingState.navigationCompleted) _injectClarityStyle();
      });
      await _loadWebPanelUrl(_controller, widget.url);
      if (mounted) setState(() => _initialized = true);
    } catch (_) {
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    _loadingSubscription?.cancel();
    _htmlNavGuard?.dispose();
    if (_controller.value.isInitialized) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_initialized) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final w = (constraints.maxWidth * dpr).floorToDouble() / dpr;
        final h = (constraints.maxHeight * dpr).floorToDouble() / dpr;
        return Webview(
          _controller,
          width: w,
          height: h,
          scaleFactor: dpr,
          filterQuality: FilterQuality.none,
          permissionRequested: (
            String url,
            WebviewPermissionKind kind,
            bool isUserInitiated,
          ) async =>
              WebviewPermissionDecision.allow,
        );
      },
    );
  }
}
