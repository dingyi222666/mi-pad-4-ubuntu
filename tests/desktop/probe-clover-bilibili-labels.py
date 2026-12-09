#!/usr/bin/env python3
import argparse
import json
import os
from pathlib import Path
import runpy
import signal
import subprocess
import tempfile
import time


LABELS = '''(() => {
    const records = Array.from(document.querySelectorAll('.channel-link__text'), label => {
        const bounds = label.getBoundingClientRect();
        const style = getComputedStyle(label);
        const uncovered = [.15, .5, .85].every(column => [.25, .75].every(row =>
            label.contains(document.elementFromPoint(bounds.x + column * bounds.width,
                                                     bounds.y + row * bounds.height))));
        return { text: label.textContent.trim(), x: bounds.x, y: bounds.y,
            width: bounds.width, height: bounds.height, color: style.color,
            opacity: Number(style.opacity), visibility: style.visibility,
            font: style.fontFamily, uncovered };
    }).filter(label => label.text && label.width > 0 && label.height > 0 &&
        label.x >= 1 && label.y >= 1 && label.x + label.width <= innerWidth - 1 &&
        label.y + label.height <= innerHeight - 1);
    return { hostname: location.hostname, dpr: devicePixelRatio, labels: records };
})()'''

FREEDRENO_MODES = ('sysmem', 'nobin', 'nofp16', 'noblit', 'inorder')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('transport', type=Path)
    parser.add_argument('mode', choices=('default', 'cpu-raster', 'full-raster', 'installed', *FREEDRENO_MODES))
    parser.add_argument('--mesa', type=Path, help='use an isolated Mesa EGL/GBM from this directory')
    options = parser.parse_args()
    if os.getuid() == 0 or not os.environ.get('WAYLAND_DISPLAY'):
        parser.error('run as the Wayland desktop user')
    devtools_class = runpy.run_path(str(options.transport))['DevTools']
    switches = {'cpu-raster': ['--disable-gpu-rasterization'],
                'full-raster': ['--disable-partial-raster']}.get(options.mode, [])
    environment = os.environ.copy()
    if options.mode != 'installed':
        environment['FD_MESA_DEBUG'] = ''
    if options.mode in FREEDRENO_MODES:
        environment['FD_MESA_DEBUG'] = options.mode
    if options.mode == 'installed':
        environment.pop('FD_MESA_DEBUG', None)
    browser = '/usr/local/bin/clover-chrome'
    if options.mesa:
        browser = '/opt/google/chrome/google-chrome'
        switches += ['--ozone-platform=wayland', '--use-gl=angle', '--use-angle=gles', '--disable-software-rasterizer']
        environment.update(LD_LIBRARY_PATH=str(options.mesa), GBM_BACKENDS_PATH=str(options.mesa / 'gbm'))
    with tempfile.TemporaryDirectory(prefix='clover-labels.') as directory, tempfile.TemporaryFile() as log:
        process = subprocess.Popen([
            'sh', '-c', 'exec 3<&0 4>&1; exec "$@" >&2', 'chrome', browser,
            f'--user-data-dir={directory}', '--remote-debugging-pipe', '--no-first-run',
            '--no-default-browser-check', '--disable-background-networking', '--disable-component-update',
            '--disable-sync', '--disable-extensions', '--autoplay-policy=user-gesture-required',
            '--password-store=basic', '--start-fullscreen', *switches, 'about:blank',
        ], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=log, start_new_session=True, env=environment)
        try:
            devtools = devtools_class(process)
            version = devtools.request('Browser.getVersion', timeout=25)['product']
            target = next(item['targetId'] for item in devtools.request('Target.getTargets')['targetInfos']
                          if item['type'] == 'page')
            session = devtools.request('Target.attachToTarget', dict(targetId=target, flatten=True))['sessionId']

            def evaluate(expression):
                return devtools.request('Runtime.evaluate', dict(expression=expression, returnByValue=True),
                                        session, timeout=5)['result'].get('value')

            navigation = devtools.request('Page.navigate', dict(url='https://www.bilibili.com/'), session, timeout=15)
            if navigation.get('errorText'):
                raise RuntimeError(navigation['errorText'])
            deadline = time.monotonic() + 14
            while time.monotonic() < deadline:
                snapshot = evaluate(LABELS)
                if snapshot and snapshot['hostname'] == 'www.bilibili.com' and len(snapshot['labels']) >= 8:
                    break
                time.sleep(.2)
            else:
                raise RuntimeError('Bilibili did not expose the expected visible channel labels')

            status = devtools.request('SystemInfo.getInfo')['gpu']['featureStatus']
            loaded_mesa = None
            if options.mesa:
                pid = next(item['id'] for item in devtools.request('SystemInfo.getProcessInfo')['processInfo']
                           if item['type'] == 'GPU')
                maps = Path(f'/proc/{pid}/maps').read_text()
                libraries = list(options.mesa.glob('libgallium-*.so'))
                loaded_mesa = len(libraries) == 1 and str(libraries[0]) in maps
                if not loaded_mesa:
                    raise RuntimeError('Chrome did not load the staged Gallium driver')
            renderer = evaluate('''(() => {
                const gl = document.createElement('canvas').getContext('webgl2');
                const debug = gl?.getExtension('WEBGL_debug_renderer_info');
                return debug ? gl.getParameter(debug.UNMASKED_RENDERER_WEBGL) : null;
            })()''')
            print(json.dumps(dict(mode=options.mode, version=version, renderer=renderer,
                                  gpu=status.get('gpu_compositing'), raster=status.get('rasterization'),
                                  video_decode=status.get('video_decode'), isolated_mesa=loaded_mesa),
                             ensure_ascii=False), flush=True)
            for delay in (0, 1.5, 3):
                time.sleep(delay)
                for attempt in range(3):
                    snapshot = evaluate(LABELS)
                    if snapshot['hostname'] != 'www.bilibili.com' or not snapshot['labels']:
                        raise RuntimeError('Public fixture changed or no longer has usable labels')
                    labels = snapshot['labels']
                    left = int(min(label['x'] for label in labels))
                    top = int(min(label['y'] for label in labels))
                    right = int(max(label['x'] + label['width'] for label in labels)) + 1
                    bottom = int(max(label['y'] + label['height'] for label in labels)) + 1
                    clip = dict(x=left, y=top, width=right - left, height=bottom - top, scale=1)
                    screenshot = devtools.request('Page.captureScreenshot', dict(format='png', fromSurface=True,
                                                  captureBeyondViewport=False, clip=clip), session, timeout=6)
                    if snapshot == evaluate(LABELS):
                        break
                else:
                    raise RuntimeError('Channel labels or overlay changed during every screenshot attempt')
                print(json.dumps(dict(delay=delay, clip=clip, labels=labels, png=screenshot['data']),
                                 ensure_ascii=False), flush=True)
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGTERM)
                try:
                    process.wait(timeout=4)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid, signal.SIGKILL)
                    process.wait(timeout=4)


if __name__ == '__main__':
    main()
