from collections import deque
from math import ceil, isfinite, log1p
from statistics import median


SAMPLE_MS = 200


class AutoBrightness:
    def __init__(self):
        self.samples = deque(maxlen=5)
        self.reset()

    def reset(self):
        self.samples.clear()
        self.anchor = None
        self.direction = 0
        self.since = 0.0
        self.ramp = None

    def update(self, lux, current, maximum, now):
        if lux is None or not isfinite(lux) or lux < 0 or maximum <= 0:
            self.reset()
            return None
        self.samples.append(0.12 + 0.83 * min(log1p(lux / 6) / log1p(1600 / 6), 1))
        if len(self.samples) < self.samples.maxlen:
            return None
        if self.anchor is None:
            self.anchor = current / maximum
        target = median(self.samples)
        delta = target - self.anchor
        direction = 1 if delta >= 0.045 else -1 if delta <= -0.06 else 0
        if direction != self.direction:
            self.direction = direction
            self.since = now
        if direction and now - self.since >= (1.6 if direction > 0 else 4.0):
            self.anchor = target
            self.direction = 0
            target_level = round(target * maximum)
            steps = max(8 if direction > 0 else 16, ceil(abs(target_level - current) / (maximum * 0.015)))
            self.ramp = (current, target_level, 0, steps)
        if self.ramp is None:
            return None
        initial, target_level, step, steps = self.ramp
        step += 1
        progress = step / steps
        eased = progress * progress * (3 - 2 * progress)
        value = round(initial + (target_level - initial) * eased)
        self.ramp = (initial, target_level, step, steps) if step < steps else None
        return value if value != current else None
