"""Unit test of the aged restore's count comparison: python3 -m unittest dev/aged/test_verify_counts.py"""
import os, sys, unittest

sys.path.insert(0, os.path.dirname(__file__))
from verify_counts import differences

MANIFEST = {
    "postgres_rows": {"commanding.command_group_events": 1407, "fleet.spacecraft": 500},
    "observations_written": 9000,
}
GOOD = {"commanding.command_group_events": 1407, "fleet.spacecraft": 500}


class DifferencesTest(unittest.TestCase):
    def test_a_faithful_restore_has_no_difference(self):
        self.assertEqual(differences(MANIFEST, GOOD, 9000), [])

    def test_a_one_row_difference_is_reported_exactly(self):
        # BUG-AU2-10's drift (a row the booted product wrote): the check must see it, which is why
        # aged_restore runs it before boot, when it can only mean a broken restore.
        drift = dict(GOOD, **{"commanding.command_group_events": 1408})
        self.assertEqual(differences(MANIFEST, drift, 9000), [("commanding.command_group_events", 1407, 1408)])

    def test_a_missing_table_and_a_short_questdb_are_reported(self):
        self.assertEqual(
            differences(MANIFEST, {"fleet.spacecraft": 500}, 8999),
            [("commanding.command_group_events", 1407, None), ("questdb telemetry_observations", 9000, 8999)],
        )

    def test_extra_tables_are_not_this_checks_business(self):
        self.assertEqual(differences(MANIFEST, dict(GOOD, **{"other.t": 3}), 9000), [])


if __name__ == "__main__":
    unittest.main()
