import 'package:flutter_test/flutter_test.dart';
import 'package:offibox/data/ansm_actualite_fiche_overlay.dart';
import 'package:offibox/data/cis_dispo_loader.dart';
import 'package:offibox/services/ansm_statuts_csv_service.dart';
import 'package:offibox/ui/statuts/ansm_helpers.dart';

void main() {
  test('HTML Cidermex data-href → slug CIS + overlay arrêt', () {
    const html = '''
<tr class="product-item"
    data-id="1042"
    data-href="/disponibilites-des-produits-de-sante/medicaments/cidermex-pommade-ophtalmique-neomycine-sulfate-de-triamcinolone-acetonide-de"
>
    <td class="text-danger">Arrêt de commercialisation</td>
    <td data-value="2026/12/31">31/12/2026</td>
    <td>Cidermex, pommade ophtalmique – [néomycine (sulfate de), triamcinolone (acétonide de)] [MAJ]</td>
    <td></td>
    <td>Ophtalmologie</td>
</tr>
''';
    final items = AnsmStatutsCsvService.parseAllStatutItemsFromHtml(html);
    expect(items, isNotEmpty);
    expect(items.first.statusLevel, 3);
    expect(items.first.dateMaj, '31/12/2026');
    expect(
      ansmMedicamentsUrlSlug(items.first.url),
      'cidermex-pommade-ophtalmique-neomycine-sulfate-de-triamcinolone-acetonide-de',
    );

    final map = <String, AnsmStatutInfo>{};
    overlayAnsmActualiteOnCisMap(
      target: map,
      actualiteItems: items,
      cisByUrlSlug: {
        'cidermex-pommade-ophtalmique-neomycine-sulfate-de-triamcinolone-acetonide-de':
            '65539860',
      },
    );
    expect(map.containsKey('65539860'), isTrue);
    expect(map['65539860']!.libelle.toLowerCase(), contains('arrêt'));
    expect(map['65539860']!.dateMaj, '31/12/2026');
  });

  test('slug -maj rejoint le CIS BDPM sans -maj', () {
    expect(
      ansmMedicamentsUrlSlug(
        'https://ansm.sante.fr/disponibilites-des-produits-de-sante/medicaments/cidermex-pommade-ophtalmique-neomycine-sulfate-de-triamcinolone-acetonide-de-maj',
      ),
      'cidermex-pommade-ophtalmique-neomycine-sulfate-de-triamcinolone-acetonide-de',
    );
  });

  test('ansm helpers: arrêt n’est pas vert « Remis à disposition »', () {
    expect(ansmLabel('Arrêt de commercialisation'), 'Arrêt de commercialisation');
    expect(ansmLabel('Rupture'), 'Rupture');
    expect(ansmLabel("Tension d'approvisionnement"), "Tension d'approvisionnement");
    expect(ansmLabel('Remise à disposition'), 'Remis à disposition');
  });

  test('rupture HTML n’est pas écrasée par un second CIS', () {
    final items = [
      const AnsmStatutItem(
        label: 'Rupture (01/12/2026) – Autre',
        url: 'https://ansm.sante.fr/disponibilites-des-produits-de-sante/medicaments/autre-rupture',
        statusLevel: 1,
        specialite: 'Autre',
        dateMaj: '01/12/2026',
      ),
      const AnsmStatutItem(
        label: 'Arrêt de commercialisation (31/12/2026) – Cidermex, pommade ophtalmique',
        url: 'https://ansm.sante.fr/disponibilites-des-produits-de-sante/medicaments/cidermex-pommade-ophtalmique-neomycine-sulfate-de-triamcinolone-acetonide-de',
        statusLevel: 3,
        specialite: 'Cidermex, pommade ophtalmique',
        dateMaj: '31/12/2026',
      ),
    ];
    final map = <String, AnsmStatutInfo>{
      '11111111': const AnsmStatutInfo(
        dateMaj: '01/12/2026',
        dateRemise: '',
        libelle: 'Rupture',
        url: 'https://ansm.sante.fr/',
        isRemise: false,
      ),
    };
    overlayAnsmActualiteOnCisMap(
      target: map,
      actualiteItems: items,
      cisByUrlSlug: {
        'autre-rupture': '11111111',
        'cidermex-pommade-ophtalmique-neomycine-sulfate-de-triamcinolone-acetonide-de':
            '65539860',
      },
    );
    expect(map['11111111']!.libelle.toLowerCase(), contains('rupture'));
    expect(map['65539860']!.libelle.toLowerCase(), contains('arrêt'));
  });
}
