#!/usr/bin/env python3
import argparse
import ctypes as c
from itertools import product
import sys


UINT, INT, PTR = c.c_uint, c.c_int, c.c_void_p
TEXTURE_2D, COLOR_ATTACHMENT = 0x0DE1, 0x8CE0
READ_FRAMEBUFFER, DRAW_FRAMEBUFFER = 0x8CA8, 0x8CA9
RGB, RGBA, RGB565, RGBA8 = 0x1907, 0x1908, 0x8D62, 0x8058
UNSIGNED_BYTE, UNSIGNED_565 = 0x1401, 0x8363


def bind(library, name, result, *args):
    function = getattr(library, name)
    function.restype, function.argtypes = result, args
    return function


def setup():
    egl = c.CDLL('libEGL.so.1')
    attrs = c.POINTER(INT)
    display = bind(egl, 'eglGetPlatformDisplay', PTR, UINT, PTR, PTR)(0x31DD, None, None)
    assert display and bind(egl, 'eglInitialize', UINT, PTR, attrs, attrs)(display, None, None), 'EGL initialize'
    assert bind(egl, 'eglBindAPI', UINT, UINT)(0x30A0)
    config, count = PTR(), INT()
    assert bind(egl, 'eglChooseConfig', UINT, PTR, attrs, c.POINTER(PTR), INT, attrs)(
        display, (INT * 5)(0x3033, 1, 0x3040, 0x40, 0x3038), c.byref(config), 1, c.byref(count)) and count.value
    context = bind(egl, 'eglCreateContext', PTR, PTR, PTR, PTR, attrs)(
        display, config, None, (INT * 3)(0x3098, 3, 0x3038))
    assert context and bind(egl, 'eglMakeCurrent', UINT, PTR, PTR, PTR, PTR)(display, None, None, context)
    return bind(egl, 'eglGetProcAddress', PTR, c.c_char_p)


def main():
    parser = argparse.ArgumentParser(description='Probe A512 framebuffer and texture copy pixels without Chrome')
    parser.add_argument('--rounds', type=int, default=4)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument('--framebuffer', action='store_true')
    modes.add_argument('--buffer', action='store_true')
    parser.add_argument('--finish-before-copy', action='store_true')
    args = parser.parse_args()
    lookup = setup()

    def gl(name, result, *params):
        address = lookup(('gl' + name).encode())
        assert address, name
        return c.CFUNCTYPE(result, *params)(address)

    renderer = gl('GetString', c.c_char_p, UINT)(0x1F01)
    version = gl('GetString', c.c_char_p, UINT)(0x1F02)
    assert renderer and b'FD512' in renderer, renderer
    print(renderer.decode(), version.decode(), flush=True)
    if args.buffer:
        return probe_buffer(gl, args.rounds)
    blit = gl('BlitFramebuffer', None, *([INT] * 8), UINT, UINT)
    extensions = gl('GetString', c.c_char_p, UINT)(0x1F03).split()
    copy_image = None
    if not args.framebuffer:
        for suffix in ('OES', 'EXT'):
            if f'GL_{suffix}_copy_image'.encode() in extensions:
                copy_image = gl('CopyImageSubData' + suffix, None, UINT, UINT, *([INT] * 4),
                                UINT, UINT, *([INT] * 7))
                break
        assert copy_image, 'Mesa does not advertise CopyImageSubData'
    gen_textures = gl('GenTextures', None, INT, c.POINTER(UINT))
    bind_texture = gl('BindTexture', None, UINT, UINT)
    allocate = gl('TexStorage2D', None, UINT, INT, UINT, INT, INT)
    upload = gl('TexSubImage2D', None, UINT, INT, INT, INT, INT, INT, UINT, UINT, PTR)
    attach = gl('FramebufferTexture2D', None, UINT, UINT, UINT, UINT, INT)
    status = gl('CheckFramebufferStatus', UINT, UINT)
    read = gl('ReadPixels', None, INT, INT, INT, INT, UINT, UINT, PTR)
    get_error = gl('GetError', UINT)
    finish = gl('Finish', None)
    delete_textures = gl('DeleteTextures', None, INT, c.POINTER(UINT))
    gl('PixelStorei', None, UINT, INT)(0x0CF5, 1)
    framebuffers = (UINT * 2)()
    gl('GenFramebuffers', None, INT, c.POINTER(UINT))(2, framebuffers)
    bind_framebuffer = gl('BindFramebuffer', None, UINT, UINT)
    errors, count = [], 0
    for internal, pattern in product((RGB565, RGBA8), ((64, 32, 0, 0), (236, 54, 0, 89), (28, 25, 255, 0),
                                                     (142, 28, 280, 26), (37, 13, 53, 213),
                                                     (31, 19, 1, 3), (129, 17, 381, 253))):
        width, height, x, y = pattern
        textures = (UINT * 2)()
        gen_textures(2, textures)
        for name, dimensions in zip(textures, ((width, height), (512, 512))):
            bind_texture(TEXTURE_2D, name)
            allocate(TEXTURE_2D, 1, internal, *dimensions)
            gl('TexParameteri', None, UINT, UINT, INT)(TEXTURE_2D, 0x2801, 0x2600)
            gl('TexParameteri', None, UINT, UINT, INT)(TEXTURE_2D, 0x2800, 0x2600)
            assert not (error := get_error()), f'allocate: {error:#x}'
        expected = (c.c_ubyte * (width * height * 4))()
        observed = (c.c_ubyte * len(expected))()

        def read_texture(texture, output_x, output_y, output, read_width=width, read_height=height):
            attach(READ_FRAMEBUFFER, COLOR_ATTACHMENT, TEXTURE_2D, texture, 0)
            assert status(READ_FRAMEBUFFER) == 0x8CD5
            read(output_x, output_y, read_width, read_height, RGBA, UNSIGNED_BYTE, output)
            assert get_error() == 0, 'RGBA readback'

        neighbor = (c.c_ubyte * 4)()
        sentinel = (255, 0, 255, 255)
        for iteration in range(args.rounds):
            colors = ((255, 0, 0, 255), (0, 255, 0, 255), (0, 0, 255, 255), (255, 255, 255, 255))
            indices = [(column + row * 3 + iteration) % 4 for row in range(height) for column in range(width)]
            if internal == RGB565:
                packed = (c.c_uint16 * len(indices))(*[(0xF800, 0x07E0, 0x001F, 0xFFFF)[index] for index in indices])
                fill = (c.c_uint16 * (512 * 512)).from_buffer_copy(b'\x1f\xf8' * (512 * 512))
                image_format, data_type = RGB, UNSIGNED_565
            else:
                packed = (c.c_ubyte * len(expected))(*(value for index in indices for value in colors[index]))
                fill = (c.c_ubyte * (512 * 512 * 4)).from_buffer_copy(bytes(sentinel) * (512 * 512))
                image_format, data_type = RGBA, UNSIGNED_BYTE
            bind_texture(TEXTURE_2D, textures[1])
            upload(TEXTURE_2D, 0, 0, 0, 512, 512, image_format, data_type, fill)
            bind_texture(TEXTURE_2D, textures[0])
            upload(TEXTURE_2D, 0, 0, 0, width, height, image_format, data_type, packed)
            bind_framebuffer(READ_FRAMEBUFFER, framebuffers[0])
            bind_framebuffer(DRAW_FRAMEBUFFER, framebuffers[1])
            attach(READ_FRAMEBUFFER, COLOR_ATTACHMENT, TEXTURE_2D, textures[0], 0)
            attach(DRAW_FRAMEBUFFER, COLOR_ATTACHMENT, TEXTURE_2D, textures[1], 0)
            assert not (error := get_error()), f'prepare copy: {error:#x}'
            if args.finish_before_copy:
                read_texture(textures[0], 0, 0, expected)
                read_texture(textures[1], x, y, neighbor, 1, 1)
                assert tuple(neighbor) == sentinel, 'destination setup'
                read_texture(textures[0], 0, 0, expected)
                finish()
            if copy_image:
                copy_image(textures[0], TEXTURE_2D, 0, 0, 0, 0, textures[1], TEXTURE_2D, 0, x, y, 0, width, height, 1)
            else:
                blit(0, 0, width, height, x, y, x + width, y + height, 0x4000, 0x2600)
            assert not (error := get_error()), f'texture copy: {error:#x}'
            read_texture(textures[1], x, y, observed)
            read_texture(textures[0], 0, 0, expected)
            assert bytes(expected) == bytes(value for index in indices for value in colors[index]), 'source pixels'
            for check_x, check_y in ((x + width, y), (x, y + height), (511, 511)):
                read_texture(textures[1], check_x, check_y, neighbor, 1, 1)
                assert tuple(neighbor) == sentinel, f'overwrote neighbor at {check_x},{check_y}'
            count += 1
            mismatch = sum(tuple(observed[index:index + 4]) != tuple(expected[index:index + 4])
                           for index in range(0, len(expected), 4))
            if mismatch:
                errors.append((hex(internal), pattern, iteration, mismatch))
                if iteration == 0:
                    unchanged = bytes(observed) == bytes(sentinel) * (width * height)
                    print(f'{hex(internal)} {pattern}: expected {list(expected[:16])}, got {list(observed[:16])}; '
                          f'unchanged={unchanged}',
                          flush=True)
        delete_textures(2, textures)
    print(f'{count - len(errors)}/{count} exact copies; mismatches: {errors[:20]}', flush=True)
    sys.exit(bool(errors))


def probe_buffer(gl, rounds):
    read_target, write_target = 0x8F36, 0x8F37
    names = (UINT * 2)()
    gl('GenBuffers', None, INT, c.POINTER(UINT))(2, names)
    bind_buffer = gl('BindBuffer', None, UINT, UINT)
    data = gl('BufferData', None, UINT, c.c_ssize_t, PTR, UINT)
    copy = gl('CopyBufferSubData', None, UINT, UINT, *([c.c_ssize_t] * 3))
    map_range = gl('MapBufferRange', PTR, UINT, c.c_ssize_t, c.c_ssize_t, UINT)
    unmap = gl('UnmapBuffer', c.c_ubyte, UINT)
    get_error = gl('GetError', UINT)
    bind_buffer(read_target, names[0])
    bind_buffer(write_target, names[1])
    size = 32768
    sentinel = b'\xaf' * size
    failures = []
    for iteration in range(rounds):
        source = bytes((index + iteration) % 251 for index in range(size))
        for target, contents in ((read_target, source), (write_target, sentinel)):
            data(target, size, c.c_char_p(contents), 0x88E8)
        source_offset, dest_offset, length = 3, 71, 20001
        copy(read_target, write_target, source_offset, dest_offset, length)
        assert get_error() == 0, 'buffer copy'
        address = map_range(write_target, 0, size, 1)
        assert address
        observed = c.string_at(address, size)
        assert unmap(write_target)
        expected = sentinel[:dest_offset] + source[source_offset:source_offset + length] + sentinel[dest_offset + length:]
        if observed != expected:
            failures.append((iteration, observed == sentinel))
    print(f'{rounds - len(failures)}/{rounds} exact buffer copies; (iteration, unchanged): {failures}', flush=True)
    sys.exit(bool(failures))


if __name__ == '__main__':
    main()
