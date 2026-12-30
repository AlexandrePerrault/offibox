import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:offibox/services/firestore_user_cache.dart';
import 'package:webview_windows/webview_windows.dart';

/// Coordonnées officine pour les HTML TROD cystite (`#pharmacie-signature`).
///
/// Il n’y a pas de gabarit de signature dans l’envoi de mail (Gmail / mailto
/// n’ouvrent que le destinataire ; `buildComposeEmailContent` n’ajoute pas de
/// pied pharmacie). Les champs viennent du compte `users/{uid}` :
/// inscription (`saveRegistrationData` : nom, prenom, pharmacy, address, zip,
/// city, email) et première connexion (`login_page` : firstName, lastName,
/// pharmacyName, phone, fax).
///
/// Interdit : CIP, point de vente, code CERP.
final _skipKey = RegExp(
  r'^(cip|cip13|pdv|point.?de.?vente|cerp|code.?cerp|id.?cerp|cerpBaClient.*)$',
  caseSensitive: false,
);

bool isTrodCystiteQuestionnaireUrl(String url) {
  final u = url.toLowerCase();
  return u.contains('questionnaire-trod-cystite');
}

String? _trimField(Map<String, dynamic> data, List<String> keys) {
  for (final key in keys) {
    if (_skipKey.hasMatch(key)) continue;
    final raw = data[key];
    if (raw == null || raw is Map || raw is Iterable) continue;
    final text = raw.toString().trim();
    if (text.isEmpty) continue;
    if (_skipKey.hasMatch(text)) continue;
    return text;
  }
  return null;
}

void _put(Map<String, String> out, String key, String? value) {
  if (_skipKey.hasMatch(key)) return;
  final text = value?.trim() ?? '';
  if (text.isEmpty) return;
  if (_skipKey.hasMatch(text)) return;
  out[key] = text;
}

/// Champs injectés dans `window.OFFIBOX_PHARMACIE`.
Map<String, String> pharmacieFieldsFromUserDoc(
  Map<String, dynamic>? data, {
  String? authEmail,
}) {
  final out = <String, String>{};
  if (data == null && (authEmail == null || authEmail.trim().isEmpty)) {
    return out;
  }
  final doc = data ?? const <String, dynamic>{};

  final enseigne = _trimField(doc, ['pharmacy', 'pharmacyName', 'enseigne']);
  final nom = _trimField(doc, ['pharmacy', 'pharmacyName', 'clientName', 'nom']);
  final first = _trimField(doc, ['firstName', 'prenom']);
  final last = _trimField(doc, ['lastName', 'nom']);
  var titulaire = _trimField(doc, ['titulaire', 'pharmacien']);
  if (titulaire == null) {
    final parts = [first, last].whereType<String>().where((s) => s.isNotEmpty);
    final joined = parts.join(' ').trim();
    if (joined.isNotEmpty) titulaire = joined;
  }
  final adresse = _trimField(doc, ['address', 'adresse', 'adresse1']);
  final adresse2 = _trimField(doc, ['adresse2', 'address2']);
  final codePostal = _trimField(doc, ['zip', 'codePostal']);
  final ville = _trimField(doc, ['city', 'ville']);
  final telephone = _trimField(doc, ['phone', 'telephone', 'tel']);
  final email = _trimField(doc, ['email', 'mail']) ?? authEmail?.trim();
  final rpps = _trimField(doc, ['rpps']);
  final finess = _trimField(doc, ['finess']);
  final fax = _trimField(doc, ['fax']);

  _put(out, 'nom', enseigne ?? nom);
  _put(out, 'enseigne', enseigne);
  _put(out, 'titulaire', titulaire);
  _put(out, 'adresse', adresse);
  _put(out, 'adresse1', adresse);
  _put(out, 'adresse2', adresse2);
  _put(out, 'codePostal', codePostal);
  _put(out, 'ville', ville);
  _put(out, 'telephone', telephone);
  _put(out, 'email', email);
  _put(out, 'rpps', rpps);
  _put(out, 'finess', finess);
  _put(out, 'fax', fax);
  return out;
}

String pharmacieInjectJs(Map<String, String> fields) {
  final json = jsonEncode(fields);
  return '''
(function() {
  window.OFFIBOX_PHARMACIE = $json;
  if (window.OffiboxSetPharmacie) {
    window.OffiboxSetPharmacie(window.OFFIBOX_PHARMACIE);
  }
  return true;
})();
''';
}

Future<void> injectPharmacieSignature(
  WebviewController controller,
  String url,
) async {
  if (!isTrodCystiteQuestionnaireUrl(url)) return;
  if (!controller.value.isInitialized) return;
  final user = FirebaseAuth.instance.currentUser;
  Map<String, dynamic>? data;
  if (user != null) {
    try {
      data = await getUserDocCached(user.uid);
    } catch (_) {
      data = null;
    }
  }
  final fields = pharmacieFieldsFromUserDoc(
    data,
    authEmail: user?.email,
  );
  if (fields.isEmpty) return;
  final js = pharmacieInjectJs(fields);
  Future<void> run() async {
    try {
      await controller.executeScript(js);
    } catch (_) {}
  }

  await run();
  await Future<void>.delayed(const Duration(milliseconds: 400));
  if (!controller.value.isInitialized) return;
  await run();
}
