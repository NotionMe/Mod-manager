import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/backup/retention.dart';

void main() {
  final now = DateTime.utc(2026, 8, 9, 12);
  const mb = 1024 * 1024;

  SnapshotRef snap(
    String mod,
    int daysAgo, {
    int sizeMb = 20,
    String? id,
  }) =>
      SnapshotRef(
        // The grouping key, which is a mod's uid rather than its folder name —
        // spelled here as a readable stand-in.
        modUid: mod,
        id: id ?? 'd$daysAgo',
        takenAt: now.subtract(Duration(days: daysAgo)),
        sizeBytes: sizeMb * mb,
      );

  test('the newest snapshot of a mod is never pruned', () {
    // It is the entire rollback story for that mod. A policy that can delete it
    // makes the update path's accepted losses undefendable.
    final plan = planRetention(
      [snap('ellen', 900, sizeMb: 4000)],
      policy: const RetentionPolicy(keepPerMod: 1, maxTotalBytes: mb),
    );
    expect(plan.prune, isEmpty);
    expect(plan.overBudgetBytes, greaterThan(0));
  });

  test('a mod keeps exactly the count it is set to, however recent they are', () {
    final plan = planRetention(
      [for (var i = 0; i < 6; i++) snap('ellen', 0, id: 'a$i')],
      policy: const RetentionPolicy(keepPerMod: 2),
    );
    expect(plan.prune.map((s) => s.id), ['a0', 'a1', 'a2', 'a3']);
  });

  test('the newest of several is kept even with a count of one', () {
    final plan = planRetention(
      [snap('ellen', 1), snap('ellen', 2), snap('ellen', 3)],
      policy: const RetentionPolicy(keepPerMod: 1),
    );
    expect(plan.prune.map((s) => s.id), ['d2', 'd3']);
  });

  test('beyond the count is pruned at any age', () {
    final plan = planRetention(
      [
        snap('ellen', 1),
        snap('ellen', 2),
        snap('ellen', 3),
        snap('ellen', 100),
        snap('ellen', 200),
      ],
    );
    expect(plan.prune.map((s) => s.id), ['d100', 'd200']);
  });

  test('size pressure reaches the snapshots inside the count, oldest first', () {
    final plan = planRetention(
      [
        snap('ellen', 0, sizeMb: 600),
        snap('ellen', 1, sizeMb: 600),
        snap('ellen', 2, sizeMb: 600),
      ],
      policy: const RetentionPolicy(maxTotalBytes: 700 * mb),
    );
    expect(plan.prune.map((s) => s.id), ['d1', 'd2']);
    expect(plan.keptBytes, 600 * mb);
  });

  test('the budget spans mods, and each keeps its newest', () {
    final plan = planRetention(
      [
        snap('ellen', 0, sizeMb: 900),
        snap('ellen', 5, sizeMb: 900),
        snap('lycaon', 0, sizeMb: 900),
        snap('lycaon', 6, sizeMb: 900),
      ],
      policy: const RetentionPolicy(maxTotalBytes: 2000 * mb),
    );
    expect(plan.prune.map((s) => '${s.modUid}/${s.id}'), [
      'ellen/d5',
      'lycaon/d6',
    ]);
    expect(plan.keptBytes, 1800 * mb);
    expect(plan.overBudgetBytes, 0);
  });

  test('an irreducible remainder is reported, not forced', () {
    // Two mods with one snapshot each, both over budget on their own. The
    // honest answer is to say so, not to leave someone with no rollback.
    final plan = planRetention(
      [snap('ellen', 0, sizeMb: 1200), snap('lycaon', 0, sizeMb: 1200)],
      policy: const RetentionPolicy(maxTotalBytes: 2000 * mb),
    );
    expect(plan.prune, isEmpty);
    expect(plan.overBudgetBytes, 400 * mb);
  });

  test('an empty library plans nothing', () {
    expect(planRetention(const []).isEmpty, isTrue);
  });
}
