import 'package:offibox/data/cis_dispo_loader.dart';
import 'package:offibox/services/ansm_statuts_csv_service.dart';

/// Dernier segment d'une URL fiche ANSM, sans suffixe `-maj` (tableau HTML).
String ansmMedicamentsUrlSlug(String url) {
  final raw = url.trim();
  if (raw.isEmpty) return '';
  final absolute = raw.startsWith('http')
      ? raw
      : (raw.startsWith('/')
          ? 'https://ansm.sante.fr$raw'
          : 'https://ansm.sante.fr/$raw');
  final uri = Uri.tryParse(absolute);
  final segs =
      uri?.pathSegments.where((s) => s.isNotEmpty).toList() ?? const <String>[];
  if (segs.isEmpty) return '';
  var slug = segs.last.toLowerCase();
  if (slug.endsWith('-maj')) {
    slug = slug.substring(0, slug.length - 4);
  }
  return slug.replaceAll(RegExp(r'^-+|-+$'), '');
}

/// Relie une ligne Actualité ANSM (HTML / CSV) à un CIS BDM via CIS explicite,
/// slug d'URL, ou préfixe de spécialité (ex. cidermex-pommade).
String? resolveCisForAnsmActualiteItem(
  AnsmStatutItem item,
  Map<String, String> cisByUrlSlug,
) {
  final fromItem = item.cis.replaceAll(RegExp(r'\D'), '').trim();
  if (fromItem.length >= 7) return fromItem;

  final slug = ansmMedicamentsUrlSlug(item.url);
  if (slug.isNotEmpty) {
    final direct = cisByUrlSlug[slug];
    if (direct != null && direct.isNotEmpty) return direct;
    for (final e in cisByUrlSlug.entries) {
      if (e.key.isEmpty) continue;
      if (e.key == slug) return e.value;
      if (e.key.startsWith('$slug-') || slug.startsWith('${e.key}-')) {
        return e.value;
      }
    }
  }

  final spec = item.specialite.trim().isNotEmpty
      ? item.specialite
      : _specialiteFromLegacyLabel(item.label);
  final tokens = _slugTokens(spec);
  if (tokens.length >= 2) {
    final prefix = '${tokens[0]}-${tokens[1]}';
    for (final e in cisByUrlSlug.entries) {
      if (e.key == prefix || e.key.startsWith('$prefix-')) return e.value;
    }
  }
  return null;
}

/// Recopie chaque ligne Actualité ANSM sur la fiche CIS correspondante.
/// Une entrée par CIS : la première (liste déjà triée du plus récent).
void overlayAnsmActualiteOnCisMap({
  required Map<String, AnsmStatutInfo> target,
  required List<AnsmStatutItem> actualiteItems,
  required Map<String, String> cisByUrlSlug,
}) {
  final applied = <String>{};
  for (final item in actualiteItems) {
    final cis = resolveCisForAnsmActualiteItem(item, cisByUrlSlug);
    if (cis == null || cis.isEmpty) continue;
    if (!applied.add(cis)) continue;
    final dateMaj = item.dateMaj.trim().isNotEmpty
        ? item.dateMaj.trim()
        : (_dateFromLabel(item.label) ?? '');
    final libelle = libelleFromAnsmActualiteItem(item);
    final lower = libelle.toLowerCase();
    final isRemise = item.statusLevel == 4 ||
        (lower.contains('remis') && lower.contains('disposition'));
    target[cis] = AnsmStatutInfo(
      dateMaj: dateMaj,
      dateRemise: isRemise ? dateMaj : '',
      libelle: libelle,
      url: item.url.trim().isNotEmpty
          ? item.url.trim()
          : 'https://ansm.sante.fr/',
      isRemise: isRemise,
    );
  }
}

String libelleFromAnsmActualiteItem(AnsmStatutItem item) {
  final label = item.label.trim();
  final cut = label.indexOf(' (');
  var head = cut > 0 ? label.substring(0, cut).trim() : label;
  head = head.replaceFirst(
    RegExp(r'^info\s*:\s*ANSM:\s*', caseSensitive: false),
    '',
  );
  return head.trim();
}

String _specialiteFromLegacyLabel(String label) {
  final i = label.indexOf(' – ');
  if (i < 0) return '';
  return label.substring(i + 3).trim();
}

String? _dateFromLabel(String label) {
  final m = RegExp(r'\((\d{1,2}/\d{1,2}/\d{4})\)').firstMatch(label);
  return m?.group(1);
}

List<String> _slugTokens(String specialite) {
  if (specialite.trim().isEmpty) return const [];
  var s = specialite.toLowerCase().replaceAll(' – ', ' ').replaceAll(
        RegExp(r'\[|\]'),
        '',
      );
  const accents = {
    'à': 'a',
    'á': 'a',
    'â': 'a',
    'ä': 'a',
    'é': 'e',
    'è': 'e',
    'ê': 'e',
    'ë': 'e',
    'î': 'i',
    'ï': 'i',
    'ô': 'o',
    'ö': 'o',
    'ù': 'u',
    'û': 'u',
    'ü': 'u',
    'ç': 'c',
    'œ': 'oe',
    'æ': 'ae',
  };
  for (final e in accents.entries) {
    s = s.replaceAll(e.key, e.value);
  }
  return s
      .replaceAll(RegExp(r'[^a-z0-9\s-]'), ' ')
      .split(RegExp(r'[\s-]+'))
      .where((t) => t.isNotEmpty)
      .toList();
}
