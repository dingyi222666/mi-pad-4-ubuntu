#!/usr/bin/env python3
import argparse
import base64
from io import BytesIO
import json
from pathlib import Path

from PIL import Image


def candidates(path):
    header = None
    for line in path.read_text().splitlines():
        row = json.loads(line)
        if 'mode' in row:
            header = row
        elif 'png' in row and header:
            yield header, row


def label_masks(row):
    image = Image.open(BytesIO(base64.b64decode(row['png'], validate=True))).convert('L')
    clip = row['clip']
    scale_x, scale_y = image.width / clip['width'], image.height / clip['height']
    masks = {}
    for label in row['labels']:
        if not label.get('uncovered', True):
            continue
        if label['opacity'] != 1 or label['visibility'] != 'visible':
            raise ValueError(f"Unexpected visibility of {label['text']}")
        left = label['x'] - clip['x']
        top = label['y'] - clip['y']
        box = (round(left * scale_x), round(top * scale_y),
               round((left + label['width']) * scale_x), round((top + label['height']) * scale_y))
        crop = image.crop(box)
        masks[label['text']] = crop.size, {index for index, pixel in enumerate(crop.getdata()) if pixel < 165}
    return masks


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('reference', type=Path, help='capture with a clean cpu-raster sample')
    parser.add_argument('evidence', type=Path, nargs='+')
    parser.add_argument('--require', choices=('installed', 'default'), help='require all samples in this mode to pass')
    options = parser.parse_args()
    reference = next(label_masks(row) for header, row in candidates(options.reference)
                     if header['mode'] == 'cpu-raster')
    if len(reference) < 8 or any(not 40 <= len(points) <= 1100 for _, points in reference.values()):
        raise ValueError('Reference labels are not clean enough to compare')
    required = []
    full_coverage = False
    for file in options.evidence:
        for header, row in candidates(file):
            actual = label_masks(row)
            matched = 0
            missing = []
            distorted = []
            comparable = len(actual) >= 8 and actual.keys() <= reference.keys()
            for text, (size, found) in actual.items():
                shape, wanted = reference.get(text, (None, set()))
                if len(found) <= 3:
                    missing.append(text)
                elif shape == size and len(wanted & found) / len(wanted | found) >= .8:
                    matched += 1
                else:
                    distorted.append(text)
            print(json.dumps(dict(mode=header['mode'], gpu=header['gpu'], raster=header['raster'],
                                  angle=header['renderer'], delay=row['delay'], comparable=comparable,
                                  matched=matched, total=len(actual), missing=missing, distorted=distorted),
                             ensure_ascii=False))
            if header['mode'] == options.require:
                renderer = (header['renderer'] or '').lower()
                required.append(comparable and matched == len(actual) and header['gpu'] == 'enabled'
                                and header['raster'] == 'enabled' and header['video_decode'] == 'enabled'
                                and ('fd512' in renderer or 'adreno' in renderer))
                full_coverage |= actual.keys() == reference.keys()
    if options.require and (len(required) < 3 or not all(required) or not full_coverage):
        raise SystemExit(f'{options.require} did not render every label in all samples using FD512 composition')


if __name__ == '__main__':
    main()
