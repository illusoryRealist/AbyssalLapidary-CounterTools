#!/usr/bin/env python3
"""离线回归测试运行器。

需要 Lua 5.3 的 64 位动态库（lua53-64.dll，随 Cheat Engine 7.5 分发）。
通过环境变量 LUA53_DLL 或参数 --lua53 指定路径。

用法：
    python tests/run_tests.py --lua53 "C:/Program Files/Cheat Engine 7.5/lua53-64.dll"
"""

import argparse
import ctypes as c
import os
import sys
from pathlib import Path

SUITES = [
    ("panel", 25),
    ("counter", 51),
    ("loupe", 27),
    ("outfit", 12),
    ("display", 20),
    ("geometry", 3),
    ("polish", 17),
    ("tools", 4),
    ("precision", 21),
    ("shop", 11),
    ("saw", 8),
]

HARNESS = r"""
local out = print
local n, fail, errors = 0, 0, 0

print = function(s, ...)
    local t = tostring(s)
    if t == 'PASS' then n = n + 1; return end
    if t == 'FAIL' then fail = fail + 1; out(s, ...); return end

    if t:find('%.lua:%d+')
        or t:find('handle_unreal_property_value')
        or t:find('图鉴色名读取失败')
        or t:find('stack traceback')
        or t:find('异常：')
        or t:find('块出错') then
        errors = errors + 1
        out(s, ...)
    elseif t:find('失败') or t:find('[1-9]%d* 出错') then
        out(s, ...)
    end
end

local ok, err = pcall(dofile, 'tests/__TEST__.lua')
out('__TEST__', n, 'passed', fail, 'failed', errors, 'runtime errors', err or '')
assert(ok and n == __EXPECTED__ and errors == 0 and fail == 0)
return n
"""


def find_lua_dll(explicit):
    candidates = []
    if explicit:
        candidates.append(explicit)
    env = os.environ.get("LUA53_DLL")
    if env:
        candidates.append(env)
    if os.name == "nt":
        for base in (os.environ.get("ProgramFiles", r"C:\Program Files"),
                     os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)")):
            for ver in ("7.5", "7.4", "7.3"):
                candidates.append(os.path.join(base, f"Cheat Engine {ver}", "lua53-64.dll"))
    else:
        candidates.append("liblua5.3.so.0")
        candidates.append("liblua53.so")

    for path in candidates:
        if not path:
            continue
        if os.path.isabs(path) or os.sep in path or "/" in path:
            if os.path.isfile(path):
                return path
        else:
            try:
                c.CDLL(path)
                return path
            except OSError:
                pass
    return None


def load_lua(path):
    lib = c.CDLL(path)
    lib.luaL_newstate.restype = c.c_void_p
    lib.lua_tolstring.restype = c.c_char_p
    return lib


def run_suite(lib, root, test, expected):
    state = c.c_void_p(lib.luaL_newstate())
    lib.luaL_openlibs(state)

    code = HARNESS.replace("__TEST__", test).replace("__EXPECTED__", str(expected))
    status = (
        lib.luaL_loadstring(state, code.encode("utf-8"))
        or lib.lua_pcallk(state, 0, 1, 0, 0, None)
    )
    result = lib.lua_tolstring(state, -1, None)
    text = result.decode("utf-8", "replace") if result else ""
    lib.lua_close(state)
    return status, text


def main():
    parser = argparse.ArgumentParser(description="运行 CounterTools 离线回归测试")
    parser.add_argument("--lua53", help="Lua 5.3 64 位动态库路径（或设置环境变量 LUA53_DLL）")
    args = parser.parse_args()

    root = Path(__file__).resolve().parent.parent
    os.chdir(root)

    dll = find_lua_dll(args.lua53)
    if not dll:
        print("找不到 Lua 5.3 64 位动态库，请用 --lua53 或环境变量 LUA53_DLL 指定 lua53-64.dll")
        return 2

    lib = load_lua(dll)
    bad = False
    total = 0

    for test, expected in SUITES:
        status, text = run_suite(lib, root, test, expected)
        if status:
            bad = True
            print(text, flush=True)
        else:
            total += expected

    print(f"Verified tests: {total}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
