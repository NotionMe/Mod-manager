import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/wine_runners.dart';

/// How first run and Settings sort the Proton builds, and which one they recommend (`docs/first-run.md` §4, Which builds are shown).
void main() {
  WineRunner proton(String name, [String? release]) => WineRunner(
    path: '/x/$name/proton',
    name: name,
    kind: WineRunnerKind.proton,
    source: WineRunnerSource.steam,
    release: release,
  );
  List<String> newest(List<WineRunner> builds) => [for (final b in ProtonChoices.of(builds).newest) b.name];

  test('Proton-GE, Proton-Cachy and DWProton are known by name, in any case', () {
    expect({
      for (final name in [
        'GE-Proton11-17-x86_64',
        'GE-Proton10-34',
        'ge-proton9-27',
        'proton-cachyos-slr',
        'proton-cachyos-native',
        'proton-cachyos-10.0-20250714-slr-x86_64',
        'cachyos-11.0-20261203-slr',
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
      'cachyos-11.0-20261203-slr': ProtonFamily.protonCachy,
      'dwproton-11.0-18-x86_64': ProtonFamily.dwProton,
      'DWProton-11.0-5': ProtonFamily.dwProton,
      'Proton 10.0': null,
      'Proton Hotfix': null,
      'UMU-Proton-9.0-4e': null,
      'Proton-Tkg': null,
    });
  });

  test('a folder with another name is known by its release', () {
    expect(proton('DW-Proton Latest', 'dwproton-11.0-19').family, ProtonFamily.dwProton);
    expect(proton('Proton-GE Latest', 'GE-Proton11-19').family, ProtonFamily.protonGe);
    expect(proton('Proton 10.0', 'proton-10.0-4b').family, isNull);
  });

  test('a release is only told when the name has no version in it', () {
    expect(proton('Proton-GE Latest', 'GE-Proton11-19').releaseNotInName, 'GE-Proton11-19');
    expect(proton('proton-cachyos-slr', 'cachyos-11.0-20261015-slr').releaseNotInName, 'cachyos-11.0-20261015-slr');
    expect(proton('GE-Proton7-20', 'GE-Proton7-19-10-gbd34ec8b').releaseNotInName, isNull);
  });

  test('a Wine build is left out, whatever its name', () {
    const wine = WineRunner(
      path: '/x/GE-Proton8-26/bin/wine',
      name: 'GE-Proton8-26',
      kind: WineRunnerKind.wine,
      source: WineRunnerSource.lutris,
    );
    expect(ProtonChoices.of([wine]).all, isEmpty);
    expect(ProtonChoices.of([wine]).recommended, isNull);
  });

  test('a machine full of builds: the newest of each family, and the rest under its family, newest first', () {
    final choices = ProtonChoices.of([
      proton('cachyos-11.0-20260702-slr', 'cachyos-11.0-20260702-slr'),
      proton('cachyos-11.0-20261203-slr', 'cachyos-11.0-20261203-slr'),
      proton('dwproton-10.0-26'),
      proton('dwproton-10.0-26-x86_64'),
      proton('dwproton-11.0-5'),
      proton('dwproton-11.0-15'),
      proton('DW-Proton Latest', 'dwproton-11.0-19'),
      proton('EM-10.0-37-HDR'),
      proton('GE-Proton8-28'),
      proton('GE-Proton11-14'),
      proton('Proton 7.0'),
      proton('Proton 10.0'),
      proton('Proton Hotfix', 'hotfix-20261207-2-x86_64'),
      proton('Proton - Experimental', 'experimental-11.0-20261209-x86_64'),
      proton('proton-cachyos-10.0-20260330-slr-x86_64_v3'),
      proton('Proton-CachyOS Latest', 'cachyos-11.0-20261203-slr'),
      proton('Proton-GE Latest', 'GE-Proton11-19'),
    ]);

    expect(choices.recommended?.name, 'Proton-GE Latest');
    expect([for (final b in choices.newest) b.name], ['Proton-GE Latest', 'DW-Proton Latest', 'Proton-CachyOS Latest']);
    expect([for (final (family, builds) in choices.others) (family, [for (final b in builds) b.name].join(', '))], [
      (ProtonFamily.protonGe, 'GE-Proton11-14, GE-Proton8-28'),
      (ProtonFamily.dwProton, 'dwproton-11.0-15, dwproton-11.0-5, dwproton-10.0-26, dwproton-10.0-26-x86_64'),
      (
        ProtonFamily.protonCachy,
        'cachyos-11.0-20261203-slr, cachyos-11.0-20260702-slr, proton-cachyos-10.0-20260330-slr-x86_64_v3',
      ),
      (null, 'Proton - Experimental, EM-10.0-37-HDR, Proton 10.0, Proton 7.0, Proton Hotfix'),
    ]);
    expect(choices.all, hasLength(17));
  });

  test('the recommended build is the newest by its numbers, and first', () {
    expect(newest([proton('Proton 12.0'), proton('GE-Proton10-34'), proton('dwproton-11.0-18-x86_64')]),
        ['dwproton-11.0-18-x86_64', 'GE-Proton10-34']);
    expect(newest([proton('proton-cachyos-slr'), proton('GE-Proton9-27')]), ['GE-Proton9-27', 'proton-cachyos-slr'],
        reason: 'a build with no version anywhere is the oldest');
  });

  test('without any of the families, the newest other build is shown and none is recommended', () {
    final choices = ProtonChoices.of([proton('Proton 9.0'), proton('Proton 10.0')]);
    expect([for (final b in choices.newest) b.name], ['Proton 10.0']);
    expect(choices.recommended, isNull);
  });
}
