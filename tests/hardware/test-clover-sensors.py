#!/usr/bin/env python3
import argparse
import os
import re
import select
import statistics
import struct
import time
from pathlib import Path


IIO = Path('/sys/bus/iio/devices')
SENSORS = {
    'qcom-smgr-accel': ('accel', 3, True),
    'qcom-smgr-gyro': ('anglvel', 3, True),
    'qcom-smgr-mag': ('magn', 3, True),
    'qcom-smgr-light': ('illuminance', 1, False),
}


def capture(device, prefix, axes, signed, rate, count):
    elements = device / 'scan_elements'
    enable = device / 'buffer/enable'
    frequency = device / f'in_{prefix}_sampling_frequency'
    clock = device / 'current_timestamp_clock'
    flags = sorted(elements.glob('*_en'))
    initial = {flag: flag.read_text().strip() for flag in flags}
    original_rate = frequency.read_text().strip()
    original_clock = clock.read_text().strip()
    assert enable.read_text().strip() == '0', f'{device.name} already in use'
    assert re.fullmatch(r'(le|be):s64/64>>0', (elements / 'in_timestamp_type').read_text().strip())
    try:
        selected = set(axes) | {'in_timestamp_en'}
        for flag in flags:
            flag.write_text(f'{int(flag.name in selected)}\n')
        for invalid in ('0', '70000'):
            try:
                frequency.write_text(f'{invalid}\n')
            except OSError as error:
                if error.errno != 22:
                    raise
            else:
                raise AssertionError(f'Unexpectedly accepted {invalid} Hz')
        frequency.write_text(f'{rate}\n')
        clock.write_text('monotonic\n')
        record = struct.Struct('<' + ('i' if signed else 'I') * len(axes) + 'x' * (-4 * len(axes) % 8) + 'q')
        start = time.monotonic_ns()
        enable.write_text('1\n')
        try:
            frequency.write_text(f'{rate}\n')
        except OSError as error:
            if error.errno != 16:
                raise
        else:
            raise AssertionError('Accepted a rate change while streaming')
        with open(Path('/dev') / device.name, 'rb', buffering=0) as stream:
            os.set_blocking(stream.fileno(), False)
            data = bytearray()
            deadline = time.monotonic() + 6
            while len(data) < count * record.size:
                remaining = deadline - time.monotonic()
                if remaining <= 0 or not select.select([stream], [], [], remaining)[0]:
                    raise TimeoutError(f'{device.name} produced {len(data) // record.size} scan records')
                data.extend(stream.read(count * record.size - len(data)) or b'')
        samples = list(record.iter_unpack(data))
        timestamps = [sample[-1] for sample in samples]
        assert start <= timestamps[0] < timestamps[-1] <= time.monotonic_ns(), timestamps
        assert all(after > before for before, after in zip(timestamps, timestamps[1:])), timestamps
    finally:
        enable.write_text('0\n')
        observed_rate = frequency.read_text().strip()
        for flag, value in initial.items():
            flag.write_text(f'{value}\n')
        frequency.write_text(f'{original_rate}\n')
        clock.write_text(f'{original_clock}\n')
    assert observed_rate == str(rate), f'{device.name}: rate lost on disable'
    interval = statistics.median(after - before for before, after in zip(timestamps, timestamps[1:]))
    nonzero = sum(any(sample[:-1]) for sample in samples)
    print(f'{prefix}: {len(axes)} channels, {len(samples)} records, {nonzero} nonzero; '
          f'{rate} Hz requested, median {interval / 1e6:.1f} ms', flush=True)
    return nonzero


def main():
    parser = argparse.ArgumentParser(description='Check IIO buffering without taking over an active sensor')
    parser.add_argument('--sensor', action='append', choices=SENSORS, help='select an individual sensor; repeat to test several')
    options = parser.parse_args()
    selected = options.sensor or SENSORS
    devices = {device.joinpath('name').read_text().strip(): device for device in IIO.glob('iio:device*')}
    for name in selected:
        if name not in devices:
            parser.error(f'{name} is not registered')
        if devices[name].joinpath('buffer/enable').read_text().strip() != '0':
            parser.error(f'{name} is already in use; do not stop an active desktop session to run this test')
    for name in selected:
        prefix, count, signed = SENSORS[name]
        device = devices[name]
        axes = sorted(flag.name for flag in device.glob(f'scan_elements/in_{prefix}*_en'))
        assert len(axes) == count, axes
        nonzero = capture(device, prefix, axes, signed, 5, 12)
        if name != 'qcom-smgr-light':
            assert nonzero, f'{name} gave only zero samples'
        if name == 'qcom-smgr-accel':
            capture(device, prefix, [axes[-1]], signed, 10, 16)
        elif name == 'qcom-smgr-light' and not nonzero:
            print('ALS transport passed; nonzero illuminance has not been verified', flush=True)


if __name__ == '__main__':
    main()
