#!/usr/bin/env python3
from ctypes import CDLL, POINTER, byref, c_char_p, c_int, c_ssize_t, c_uint, c_void_p


def api(library, name, result, *args):
    function = getattr(library, name)
    function.restype = result
    function.argtypes = args
    return function


def require(condition, description):
    if not condition:
        raise SystemExit(description)


def main():
    egl = CDLL("libEGL.so.1")
    gl = CDLL("libGLESv2.so.2")
    egl_attrs = POINTER(c_int)
    display = api(egl, "eglGetPlatformDisplay", c_void_p, c_uint, c_void_p, c_void_p)(0x31DD, None, None)
    require(display and api(egl, "eglInitialize", c_uint, c_void_p, egl_attrs, egl_attrs)(display, None, None),
            "Cannot initialize surfaceless EGL")
    require(api(egl, "eglBindAPI", c_uint, c_uint)(0x30A0), "Cannot bind OpenGL ES")
    config = c_void_p()
    count = c_int()
    attrs = (c_int * 5)(0x3033, 1, 0x3040, 0x40, 0x3038)
    choose = api(egl, "eglChooseConfig", c_uint, c_void_p, egl_attrs, POINTER(c_void_p), c_int, egl_attrs)
    require(choose(display, attrs, byref(config), 1, byref(count)) and count.value == 1,
            "No EGL ES 3 config")
    create = api(egl, "eglCreateContext", c_void_p, c_void_p, c_void_p, c_void_p, egl_attrs)
    context = create(display, config, None, (c_int * 5)(0x3098, 3, 0x30FB, 1, 0x3038))
    current = api(egl, "eglMakeCurrent", c_uint, c_void_p, c_void_p, c_void_p, c_void_p)
    require(context and current(display, None, None, context), "Cannot create a GLES 3.1 context")
    get_string = api(gl, "glGetString", c_char_p, c_uint)
    renderer = get_string(0x1F01)
    version = get_string(0x1F02)
    require(renderer and (b"FD512" in renderer or b"Adreno (TM) 512" in renderer),
            f"Expected Adreno 512, got {renderer!r}")

    shader = api(gl, "glCreateShader", c_uint, c_uint)(0x91B9)
    source = c_char_p(b"""#version 310 es
layout(local_size_x = 16) in;
layout(std430, binding = 0) buffer Output { uint values[]; } result;
void main() {
    uint index = gl_GlobalInvocationID.x;
    result.values[index] = index * index + 17u;
}
""")
    api(gl, "glShaderSource", None, c_uint, c_int, POINTER(c_char_p), POINTER(c_int))(shader, 1, byref(source), None)
    api(gl, "glCompileShader", None, c_uint)(shader)
    status = c_int()
    api(gl, "glGetShaderiv", None, c_uint, c_uint, POINTER(c_int))(shader, 0x8B81, byref(status))
    require(status.value, "Compute shader compilation failed")
    program = api(gl, "glCreateProgram", c_uint)()
    api(gl, "glAttachShader", None, c_uint, c_uint)(program, shader)
    api(gl, "glLinkProgram", None, c_uint)(program)
    api(gl, "glGetProgramiv", None, c_uint, c_uint, POINTER(c_int))(program, 0x8B82, byref(status))
    require(status.value, "Compute shader link failed")
    api(gl, "glUseProgram", None, c_uint)(program)

    target = 0x90D2
    buffer_id = c_uint()
    initial = (c_uint * 64)(*[0xFFFFFFFF] * 64)
    size = len(initial) * 4
    api(gl, "glGenBuffers", None, c_int, POINTER(c_uint))(1, byref(buffer_id))
    api(gl, "glBindBuffer", None, c_uint, c_uint)(target, buffer_id)
    api(gl, "glBufferData", None, c_uint, c_ssize_t, c_void_p, c_uint)(target, size, initial, 0x88E9)
    api(gl, "glBindBufferBase", None, c_uint, c_uint, c_uint)(target, 0, buffer_id)
    api(gl, "glDispatchCompute", None, c_uint, c_uint, c_uint)(4, 1, 1)
    api(gl, "glMemoryBarrier", None, c_uint)(0x0200)
    map_buffer = api(gl, "glMapBufferRange", POINTER(c_uint), c_uint, c_ssize_t, c_ssize_t, c_uint)
    mapped = map_buffer(target, 0, size, 1)
    require(mapped, "Cannot map compute output")
    values = mapped[:len(initial)]
    require(api(gl, "glUnmapBuffer", c_uint, c_uint)(target), "Invalid compute output buffer")
    require(api(gl, "glGetError", c_uint)() == 0, "GLES reported an error")
    require(values == [index * index + 17 for index in range(len(initial))], "Incorrect compute output")
    print(f"{renderer.decode()} / {version.decode()}: {len(values)} compute results verified")


if __name__ == "__main__":
    main()
