#!/usr/bin/env python3
import argparse
import json
import os
from pathlib import Path
import select
import signal
import subprocess
import tempfile
import time


class DevTools:
    def __init__(self, process):
        self.process = process
        self.pending = b''
        self.request_id = 0
        self.players = {}

    def request(self, method, params=None, session=None, timeout=15):
        self.request_id += 1
        message = dict(id=self.request_id, method=method, params=params or {})
        if session:
            message['sessionId'] = session
        self.process.stdin.write(json.dumps(message).encode() + b'\0')
        self.process.stdin.flush()
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if b'\0' not in self.pending:
                readable, _, _ = select.select([self.process.stdout], [], [], max(0, deadline - time.monotonic()))
                if not readable:
                    break
                chunk = os.read(self.process.stdout.fileno(), 65536)
                if not chunk:
                    raise RuntimeError('Chrome closed the DevTools pipe')
                self.pending += chunk
                continue
            raw, self.pending = self.pending.split(b'\0', 1)
            reply = json.loads(raw)
            if reply.get('id') != self.request_id:
                if reply.get('method') == 'Media.playerPropertiesChanged':
                    update = reply['params']
                    properties = self.players.setdefault(update['playerId'], {})
                    properties.update((item['name'], item['value']) for item in update['properties'])
                continue
            if 'error' in reply:
                raise RuntimeError(reply['error']['message'])
            return reply['result']
        raise RuntimeError(f'Chrome timed out during {method}')


def main():
    parser = argparse.ArgumentParser(description='Verify a real GPU context in sandboxed Chrome on the Clover desktop')
    parser.add_argument('--browser', default='/usr/local/bin/clover-chrome')
    parser.add_argument('--video', type=Path, help='also require a platform decoder while playing this local MP4 fixture')
    parser.add_argument('--video-frames', type=int, help='require a complete short clip and this many frames')
    parser.add_argument('--webgpu-gles', action='store_true', help='also test the opt-in OpenGL ES compatibility adapter')
    options = parser.parse_args()
    if not os.environ.get('WAYLAND_DISPLAY') or os.getuid() == 0:
        parser.error('run as the desktop user inside the active Wayland session')
    if options.video and not options.video.is_file():
        parser.error('--video must be a readable local MP4 file')
    if options.video_frames is not None and (not options.video or options.video_frames < 15):
        parser.error('--video-frames requires a video and at least 15 expected frames')
    gpu_args = ['--use-webgpu-adapter=opengles'] if options.webgpu_gles else []
    with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryFile() as log:
        process = subprocess.Popen([
            'sh', '-c', 'exec 3<&0 4>&1; exec "$@" >&2', 'chrome', options.browser,
            f'--user-data-dir={directory}', '--remote-debugging-pipe', '--no-first-run',
            '--no-default-browser-check', '--disable-background-networking', '--disable-component-update',
            '--disable-sync', '--password-store=basic', *gpu_args, 'about:blank',
        ], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=log, start_new_session=True)
        try:
            devtools = DevTools(process)
            version = devtools.request('Browser.getVersion', timeout=90)['product']
            target = next(item['targetId'] for item in devtools.request('Target.getTargets')['targetInfos']
                          if item['type'] == 'page')
            session = devtools.request('Target.attachToTarget', dict(targetId=target, flatten=True))['sessionId']
            context = devtools.request('Runtime.evaluate', dict(expression='''(() => {
                const gl = document.createElement('canvas').getContext('webgl2');
                if (!gl) return null;
                const ext = gl.getExtension('WEBGL_debug_renderer_info');
                if (!ext) return null;
                const pixel = new Uint8Array(4);
                gl.clearColor(0, 1, 0, 1);
                gl.clear(gl.COLOR_BUFFER_BIT);
                gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, pixel);
                return {renderer: gl.getParameter(ext.UNMASKED_RENDERER_WEBGL), pixel: Array.from(pixel)};
            })()''', returnByValue=True), session)['result'].get('value')
            gpu = devtools.request('SystemInfo.getInfo')['gpu']
            features = gpu.get('featureStatus', {})
            print(f'{version}: WebGL2={context}', flush=True)
            print('GPU features:', {name: features.get(name) for name in ('gpu_compositing', 'rasterization', 'video_decode')}, flush=True)
            assert context and context['pixel'] == [0, 255, 0, 255], 'WebGL2 GPU readback failed'
            renderer = context['renderer'].lower()
            assert ('fd512' in renderer or 'adreno' in renderer) and not any(
                software in renderer for software in ('llvmpipe', 'swiftshader', 'software')), renderer
            assert features.get('gpu_compositing') == 'enabled', 'GPU compositing was not enabled'
            assert features.get('rasterization') == 'enabled', 'GPU rasterization was not enabled'
            if options.webgpu_gles:
                verify_webgpu(devtools, session, Path(directory))
            if options.video:
                verify_video(devtools, session, options.video.resolve().as_uri(), options.video_frames)
            devtools.request('Browser.close')
        except (RuntimeError, AssertionError):
            log.seek(0)
            print(log.read().decode(errors='replace')[-3000:], flush=True)
            raise
        finally:
            if process.poll() is None:
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid, signal.SIGTERM)
                    try:
                        process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        os.killpg(process.pid, signal.SIGKILL)
                        process.wait(timeout=5)


def verify_webgpu(devtools, session, directory):
    page = directory / 'webgpu.html'
    page.write_text('<!doctype html><title>Clover WebGPU compatibility probe</title>', encoding='utf-8')
    devtools.request('Page.navigate', dict(url=page.as_uri()), session)
    gpu_pid = next(row['id'] for row in devtools.request('SystemInfo.getProcessInfo')['processInfo']
                   if row['type'] == 'GPU')
    start = time.monotonic()
    result = devtools.request('Runtime.evaluate', dict(expression='''(async () => {
        const adapter = await navigator.gpu?.requestAdapter({featureLevel: 'compatibility'});
        if (!adapter || adapter.info.isFallbackAdapter) throw Error('No non-fallback GLES adapter');
        const device = await adapter.requestDevice();
        device.pushErrorScope('validation');
        const target = device.createTexture({size: [1, 1], format: 'rgba8unorm',
            usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC});
        const readback = device.createBuffer({size: 256, usage: GPUBufferUsage.MAP_READ | GPUBufferUsage.COPY_DST});
        const shader = device.createShaderModule({code: `
            @vertex fn vertex(@builtin(vertex_index) index: u32) -> @builtin(position) vec4<f32> {
                let vertices = array(vec2(-1.0, -1.0), vec2(3.0, -1.0), vec2(-1.0, 3.0));
                return vec4(vertices[index], 0.0, 1.0);
            }
            @fragment fn fragment() -> @location(0) vec4<f32> {
                return vec4(0.0, 1.0, 0.0, 1.0);
            }`});
        const pipeline = await device.createRenderPipelineAsync({layout: 'auto',
            vertex: {module: shader, entryPoint: 'vertex'},
            fragment: {module: shader, entryPoint: 'fragment', targets: [{format: 'rgba8unorm'}]}});
        const encoder = device.createCommandEncoder();
        const pass = encoder.beginRenderPass({colorAttachments: [{view: target.createView(),
            clearValue: {r: 1, g: 0, b: 0, a: 1}, loadOp: 'clear', storeOp: 'store'}]});
        pass.setPipeline(pipeline);
        pass.draw(3);
        pass.end();
        encoder.copyTextureToBuffer({texture: target}, {buffer: readback, bytesPerRow: 256}, [1, 1]);
        device.queue.submit([encoder.finish()]);
        await readback.mapAsync(GPUMapMode.READ);
        const pixel = Array.from(new Uint8Array(readback.getMappedRange(), 0, 4));
        readback.unmap();
        const validation = await device.popErrorScope();
        if (validation) throw Error(validation.message);
        device.destroy();
        return pixel;
    })()''', returnByValue=True, awaitPromise=True), session)
    end = time.monotonic()
    if 'exceptionDetails' in result:
        raise RuntimeError(result['result'].get('description', str(result['exceptionDetails'])))
    pixel = result['result'].get('value')
    assert pixel == [0, 255, 0, 255], f'WGSL triangle readback failed: {pixel!r}'
    print(f'WGSL compatibility: triangle pixel verified, GPU PID {gpu_pid}, monotonic {start:.6f}–{end:.6f}', flush=True)


def verify_video(devtools, session, url, expected_frames=None):
    devtools.request('Media.enable', session=session)
    navigation = devtools.request('Page.navigate', dict(url=url), session)
    if navigation.get('errorText'):
        raise RuntimeError(navigation['errorText'])
    playback = {}
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        playback = devtools.request('Runtime.evaluate', dict(expression='''(() => {
            const video = document.querySelector('video');
            if (!video) return {};
            video.muted = true;
            if (video.paused && !video.ended) video.play().catch(() => {});
            const quality = video.getVideoPlaybackQuality();
            return {frames: quality.totalVideoFrames, dropped: quality.droppedVideoFrames,
                    ended: video.ended, error: video.error?.code ?? null};
        })()''', returnByValue=True), session)['result'].get('value', {})
        if playback.get('error'):
            raise RuntimeError(f'Chrome media error: {playback}')
        has_decoder = any('kVideoDecoderName' in player for player in devtools.players.values())
        if has_decoder and (playback.get('ended') if expected_frames else playback.get('frames', 0) >= 15):
            break
        time.sleep(.25)
    decoders = [(player.get('kVideoDecoderName'), player.get('kIsPlatformVideoDecoder'))
                for player in devtools.players.values() if 'kVideoDecoderName' in player]
    print(f'Chrome playback: {playback}, (decoder, platform)={decoders}', flush=True)
    assert playback.get('frames', 0) >= 15, 'Chrome did not present enough video frames'
    if expected_frames is not None:
        assert playback.get('ended') and playback['frames'] == expected_frames, 'Chrome did not play the complete clip'
    assert len(decoders) == 1 and decoders[0][1] == 'true', 'Chrome did not use a platform video decoder'


if __name__ == '__main__':
    main()
