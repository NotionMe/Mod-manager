import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/wine_runners.dart';

/// The Proton builds first run and Settings recommend, by folder name (`docs/first-run.md` §4, Recommended builds).
void main() {
  WineRunner proton(String name, [WineRunnerSource source = WineRunnerSource.steam]) =>
      WineRunner(path: '/x/$name/proton', name: name, kind: WineRunnerKind.proton, source: source);

  test('Proton-GE, Proton-Cachy and DWProton are recommended by folder name, in any case', () {
    expect({
      for (final name in [
        'GE-Proton11-17-x86_64',
        'GE-Proton10-34',
        'ge-proton9-27',
        'proton-cachyos-slr',
        'proton-cachyos-native',
        'proton-cachyos-10.0-20250714-slr-x86_64',
        'dwproton-11.0-18-x86_64',
        'DWProton-11.0-5',
        'Proton 10.0',
        'Proton Hotfix',
        'UMU-Proton-9.0-4e',
        'Proton-Tkg',
      ])
        name: ProtonFamily.ofName(name),
    }, {
      'GE-Proton11-17-x86_64': ProtonFamily.protonGe,
      'GE-Proton10-34': ProtonFamily.protonGe,
      'ge-proton9-27': ProtonFamily.protonGe,
      'proton-cachyos-slr': ProtonFamily.protonCachy,
      'proton-cachyos-native': ProtonFamily.protonCachy,
      'proton-cachyos-10.0-20250714-slr-x86_64': ProtonFamily.protonCachy,
      'dwproton-11.0-18-x86_64': ProtonFamily.dwProton,
      'DWProton-11.0-5': ProtonFamily.dwProton,
      'Proton 10.0': null,
      'Proton Hotfix': null,
      'UMU-Proton-9.0-4e': null,
      'Proton-Tkg': null,
    });
  });

  test('a Wine build is never recommended, whatever its name', () {
    const wine = WineRunner(
      path: '/x/GE-Proton8-26/bin/wine',
      name: 'GE-Proton8-26',
      kind: WineRunnerKind.wine,
      source: WineRunnerSource.lutris,
    );
    expect(wine.isRecommended, isFalse);
    expect(proton('GE-Proton8-26').isRecommended, isTrue);
  });

  test('a stored runner no scan found is recommended by the same rule', () {
    expect(isRecommendedRunnerPath('/opt/GE-Proton11-2/proton'), isTrue);
    expect(isRecommendedRunnerPath('/opt/dwproton-11.0-5/proton'), isTrue);
    expect(isRecommendedRunnerPath('/opt/My-Proton/proton'), isFalse);
    expect(isRecommendedRunnerPath('/opt/GE-Proton8-26/bin/wine'), isFalse, reason: 'a Wine build');
  });

  test('recommended builds come first, each group in the scan order', () {
    final runners = [
      proton('Proton 10.0'),
      proton('dwproton-11.0-18-x86_64'),
      proton('Proton Hotfix'),
      proton('GE-Proton10-34', WineRunnerSource.heroic),
    ];
    expect([for (final r in recommendedFirst(runners)) r.name],
        ['dwproton-11.0-18-x86_64', 'GE-Proton10-34', 'Proton 10.0', 'Proton Hotfix']);
  });

  test('the newest recommended build is picked by the numbers after its family name', () {
    expect(
      newestRecommended([
        proton('Proton 12.0'),
        proton('GE-Proton10-34'),
        proton('GE-Proton11-17-x86_64'),
        proton('GE-Proton9-27'),
        proton('proton-cachyos-slr'),
      ])?.name,
      'GE-Proton11-17-x86_64',
    );
    expect(
      newestRecommended([proton('dwproton-11.0-15'), proton('dwproton-11.0-18-x86_64'), proton('GE-Proton10-34')])
          ?.name,
      'dwproton-11.0-18-x86_64',
    );
    expect(newestRecommended([proton('proton-cachyos-slr'), proton('proton-cachyos-native')])?.name,
        'proton-cachyos-slr', reason: 'no numbers in either, so the first stays');
    expect(newestRecommended([proton('Proton 10.0')]), isNull);
  });
}
