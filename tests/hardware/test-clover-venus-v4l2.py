import ctypes
import errno
import fcntl
import mmap
import os
from pathlib import Path
import platform
import select
import struct
import sys
import time


CAPTURE = 9
OUTPUT = 10
MMAP = 1
FRAME_COUNT = 30
if (platform.machine() != 'aarch64' or sys.byteorder != 'little' or len(sys.argv) != 5
        or sys.argv[1] not in ('h264', 'hevc') or sys.argv[2] not in ('joined', 'separate')
        or sys.argv[4] not in ('640x480', '1280x720', '1920x1200')):
    raise SystemExit('On ARM64 Clover: test-clover-venus-v4l2.py <h264|hevc> <joined|separate> <new-output> <640x480|1280x720|1920x1200>')
WIDTH, HEIGHT = map(int, sys.argv[4].split('x'))


def ioctl(device, number, data, direction=3):
    fcntl.ioctl(device, (direction << 30) | (len(data) << 16) | (ord('V') << 8) | number, data, True)


def set_format(device, queue, fourcc):
    data = bytearray(208)
    struct.pack_into('=I4xII4sI', data, 0, queue, WIDTH, HEIGHT, fourcc, 1)
    ioctl(device, 5, data)
    assert data[16:20] == fourcc
    return struct.unpack_from('=II', data, 28)


def buffer_call(device, number, queue, index=0, length=0, used=0, tick=0):
    plane = (ctypes.c_ubyte * 64)()
    struct.pack_into('=II', plane, 0, used, length)
    data = bytearray(88)
    struct.pack_into('=II', data, 0, index, queue)
    struct.pack_into('=qq', data, 24, tick // 30, tick % 30 * 33333)
    struct.pack_into('=I', data, 60, MMAP)
    struct.pack_into('=QI', data, 64, ctypes.addressof(plane), 1)
    ioctl(device, number, data)
    return data, plane


def allocate(device, queue):
    request = bytearray(struct.pack('=III8x', 4, queue, MMAP))
    ioctl(device, 8, request)
    count = struct.unpack_from('=I', request)[0]
    buffers = []
    for index in range(count):
        _, plane = buffer_call(device, 9, queue, index)
        size, offset = struct.unpack_from('=II', plane, 4)
        buffers.append(mmap.mmap(device, size, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=offset))
    return buffers


def submit(device, buffers, index, framesize, stride, tick):
    picture = buffers[index]
    luma = stride * ((HEIGHT + 31) // 32 * 32)
    assert luma * 3 // 2 <= framesize <= len(picture)
    picture[:luma] = bytes([48 + (tick * 5) % 170]) * luma
    picture[luma:framesize] = b'\x80' * (framesize - luma)
    buffer_call(device, 15, OUTPUT, index, len(picture), framesize, tick)


def dequeue(device, queue):
    try:
        return buffer_call(device, 17, queue)
    except OSError as error:
        if error.errno != errno.EAGAIN:
            raise
        return None


def convert(device, codec, mode, output):
    set_format(device, CAPTURE, codec)
    framesize, stride = set_format(device, OUTPUT, b'NV12')
    ioctl(device, 28, bytearray(struct.pack('=Ii', 0x00990900 + 216, mode)))
    capture = allocate(device, CAPTURE)
    source = allocate(device, OUTPUT)
    for index, picture in enumerate(capture):
        buffer_call(device, 15, CAPTURE, index, len(picture))
    for index in range(len(source)):
        submit(device, source, index, framesize, stride, index)
    queued = len(source)
    for queue in (CAPTURE, OUTPUT):
        ioctl(device, 18, bytearray(struct.pack('=I', queue)), 1)
    poll = select.poll()
    poll.register(device, select.POLLIN | select.POLLOUT)
    deadline = time.monotonic() + 8
    ending = False
    total = 0
    while time.monotonic() < deadline:
        item = dequeue(device, CAPTURE)
        if item:
            data, plane = item
            index = struct.unpack_from('=I', data)[0]
            flags = struct.unpack_from('=I', data, 12)[0]
            used = struct.unpack_from('=I', plane)[0]
            offset = struct.unpack_from('=I', plane, 16)[0]
            if used:
                output.write(capture[index][offset:used])
                total += 1
            if flags & 0x00100000:
                if total != FRAME_COUNT:
                    raise RuntimeError(f'Expected {FRAME_COUNT} output buffers, received {total}')
                print(f'Venus {codec.decode()} mode={mode} buffers={total}, last=True')
                return
            buffer_call(device, 15, CAPTURE, index, len(capture[index]))
        while (done := dequeue(device, OUTPUT)) is not None:
            index = struct.unpack_from('=I', done[0])[0]
            if queued < FRAME_COUNT:
                submit(device, source, index, framesize, stride, queued)
                queued += 1
        if queued == FRAME_COUNT and not ending:
            ioctl(device, 77, bytearray(struct.pack('=I36x', 1)))
            ending = True
        if not item:
            poll.poll(25)
            time.sleep(.002)
    raise TimeoutError(f'Encoder did not drain: {total} capture buffers')


codec = {'h264': b'H264', 'hevc': b'HEVC'}[sys.argv[1]]
mode = {'joined': 1, 'separate': 0}[sys.argv[2]]
nodes = [entry for entry in Path('/sys/class/video4linux').glob('video*')
         if (entry / 'name').read_text().strip() == 'qcom-venus-encoder']
assert len(nodes) == 1
device = os.open('/dev/' + nodes[0].name, os.O_RDWR | os.O_NONBLOCK | os.O_CLOEXEC)
try:
    with Path(sys.argv[3]).open('xb') as output:
        convert(device, codec, mode, output)
finally:
    os.close(device)
