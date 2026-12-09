import importlib.util
from pathlib import Path
import unittest


source = Path(__file__).resolve().parents[2] / 'desktop/clover_auto_brightness.py'
spec = importlib.util.spec_from_file_location('clover_auto_brightness', source)
assert spec and spec.loader
implementation = importlib.util.module_from_spec(spec)
spec.loader.exec_module(implementation)


class AutoBrightnessTest(unittest.TestCase):
    maximum = 4095

    def setUp(self):
        self.policy = implementation.AutoBrightness()
        self.current = 2048
        self.tick = 0

    def feed(self, samples):
        writes = []
        for lux in samples:
            now = self.tick * implementation.SAMPLE_MS / 1000
            target = self.policy.update(lux, self.current, self.maximum, now)
            if target is not None:
                self.current = target
                writes.append((now, target))
            self.tick += 1
        return writes

    def test_stable_jitter_never_writes(self):
        self.assertEqual(self.feed([68, 72, 75, 70, 69] * 50), [])

    def test_short_glare_and_shadow_do_not_start_a_ramp(self):
        self.assertEqual(self.feed(([70] * 10 + [1200] * 4 + [70] * 10 + [1] * 12) * 4), [])

    def test_sustained_transitions_are_delayed_and_monotonic(self):
        self.feed([70] * 12)
        bright_start = self.tick * .2
        bright = self.feed([900] * 70)
        self.assertGreaterEqual(bright[0][0] - bright_start, 1.6)
        self.assertTrue(all(before[1] < after[1] for before, after in zip(bright, bright[1:])))
        self.assertGreater(self.current, 3200)
        dark_start = self.tick * .2
        dark = self.feed([2] * 85)
        self.assertGreaterEqual(dark[0][0] - dark_start, 4)
        self.assertTrue(all(before[1] > after[1] for before, after in zip(dark, dark[1:])))
        self.assertLess(self.current, 800)
        for writes in (bright, dark):
            self.assertTrue(all(abs(after[1] - before[1]) <= 94 for before, after in zip(writes, writes[1:])))
        self.assertEqual(self.feed([2] * 60), [])

    def test_invalid_sample_cancels_pending_ramp(self):
        self.assertTrue(self.feed([1000] * 18))
        self.assertIsNotNone(self.policy.ramp)
        self.assertEqual(self.feed([float('nan')]), [])
        self.assertIsNone(self.policy.ramp)
        self.assertEqual(self.feed([1000] * 8), [])

    def test_sleep_or_owner_reset_does_not_resume_old_fade(self):
        self.assertTrue(self.feed([1000] * 18))
        self.policy.reset()
        self.assertEqual(self.feed([1] * 18), [])
        self.assertIsNone(self.policy.ramp)


if __name__ == '__main__':
    unittest.main()
