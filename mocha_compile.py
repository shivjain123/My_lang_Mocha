import glob
import sys, os, subprocess, shutil, io

def _after_arrow(s):
    # text after the '->' that follows the parenthesis closing the parameter list
    depth = 0
    for i, ch in enumerate(s):
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
            if depth == 0:
                return s[i:].split("->", 1)[1]
    return s.split("->")[1]
from typing import Optional, Set
from mocha_lexer import Lexer, MochaLexError
from mocha_parser import Parser, MochaParseError
from mocha_typeChecker import TypeChecker, MochaTypeError
from mocha_codegen import CodeGen, MochaCodeGenError, mangle_function_name, to_llvm_type, _tag_types_registry
from mocha_ast import (
    FieldDecl, ImportStmt, FunctionDecl, MethodDecl, ConstDecl, 
    ExtendDecl, ReturnStmt, ClassDecl, ArrayLiteral,
    IntLiteral, FloatLiteral, BoolLiteral, StrLiteral,
    Identifier, TagDecl, UnaryOp
)

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8')
sys.stderr = io.TextIOWrapper(sys.stderr.buffer, encoding='utf-8')

import functools
print = functools.partial(print, flush=True)

import platform
IS_WINDOWS = platform.system() == "Windows"
IS_MACOS   = platform.system() == "Darwin"
IS_LINUX   = platform.system() == "Linux"
EXE_EXT    = ".exe" if IS_WINDOWS else ""

# ============================================================
# AUTO-DETECT COMPILER TOOLS
# ============================================================

def find_tool(name: str, common_paths: list) -> str | None:
    found = shutil.which(name)
    if found:
        return found
    for path in common_paths:
        if os.path.exists(path):
            return path
    return None

CLANG_PATH = find_tool("clang", [
    r"C:\Program Files\LLVM\bin\clang.exe",
    r"C:\LLVM\bin\clang.exe",
    "/usr/bin/clang",
    "/usr/local/bin/clang",
])

MINGW_GCC = find_tool("gcc", [
    r"C:\mingw64\mingw64\bin\gcc.exe",
    r"C:\mingw64\bin\gcc.exe",
    r"C:\MinGW\bin\gcc.exe",
    "/usr/bin/gcc",
    "/usr/local/bin/gcc",
])

SCRIPT_DIR  = os.path.dirname(os.path.abspath(__file__))
RUNTIME_C   = os.path.join(SCRIPT_DIR, "mocha_runtime.c")
RUNTIME_OBJ = os.path.join(SCRIPT_DIR, "mocha_runtime.o")
LIB_DIR     = os.path.join(SCRIPT_DIR, "lib")
SQLITE3_C   = os.path.join(SCRIPT_DIR, "sqlite-amalgamation-3510300", "sqlite3.c")
SQLITE3_OBJ = os.path.join(SCRIPT_DIR, "sqlite-amalgamation-3510300", "sqlite3.o")
CPP_FILE    = os.path.join(SCRIPT_DIR, "hello_cpp.cpp")
CPP_OBJ     = os.path.join(SCRIPT_DIR, "hello_cpp.o")
RUST_LIB    = os.path.join(SCRIPT_DIR, "rust_ffi.a")
ZIG_PATH    = os.path.join(SCRIPT_DIR, "zig.exe" if IS_WINDOWS else "zig")
ZIG_LIB     = os.path.join(SCRIPT_DIR, "zig_ffi.lib" if IS_WINDOWS else "libzig_ffi.a")
LUA_DIR     = os.path.join(SCRIPT_DIR, "lua-5.5.0_Win64_dllw6_lib" if IS_WINDOWS else "lua-5.5.0_unix")
LUA_LIB     = os.path.join(LUA_DIR, "liblua55.a")
LUA_INCLUDE = os.path.join(LUA_DIR, "include")
WREN_DIR     = os.path.join(SCRIPT_DIR, "wren")
WREN_C       = os.path.join(SCRIPT_DIR, "build", "wren.c")
WREN_OBJ     = os.path.join(SCRIPT_DIR, "build", "wren.o")
WREN_INCLUDE = os.path.join(WREN_DIR, "include")

CUDA_OBJ      = os.path.join(SCRIPT_DIR, "mocha_cuda_runtime.obj")
CUDA_LIB_DIR  = r"C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA\v13.3\lib\x64"
NVCC_PATH     = "nvcc"
MSVC_CL       = r"C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Tools\MSVC\14.44.35207\bin\Hostx64\x64\cl.exe"
def _find_clang_rt():
    """The newest LLVM install that has clang_rt.builtins; falls back to the LLVM 21 path."""
    import glob
    hits = sorted(glob.glob(r"C:\Program Files\LLVM\lib\clang\*\lib\windows\clang_rt.builtins-x86_64.lib"))
    return hits[-1] if hits else r"C:\Program Files\LLVM\lib\clang\21\lib\windows\clang_rt.builtins-x86_64.lib"


CLANG_RT_LIB  = _find_clang_rt()
LUA_MSVC_LIB  = os.path.join(SCRIPT_DIR, "lua-5.5.0_Win64_dllw6_lib", "lua55_msvc.lib")

import urllib.request, zipfile, tarfile, tempfile

ZIG_VERSION = "0.17.0-dev.313+27be3b069" if IS_WINDOWS else "0.16.0"
ZIG_DOWNLOADS = {
    "windows": "https://github.com/shivjain123/My_lang_Mocha/releases/download/zig-toolchain/zig-windows-x86_64.zip",
    "linux":   "https://ziglang.org/download/0.16.0/zig-x86_64-linux-0.16.0.tar.xz",
}

def ensure_lua_mac():
    """macOS only: build a Mac liblua55 from Lua's source the first time it is needed."""
    global LUA_LIB
    import platform, shutil
    arch = "arm64" if platform.machine() == "arm64" else "x86_64"
    mac_lib = os.path.join(LUA_DIR, f"liblua55_mac_{arch}.a")
    LUA_LIB = mac_lib
    if os.path.exists(mac_lib):
        print("  ⚡ lua cached", flush=True)
        return True
    print("  ⬇  Building Lua for macOS (one-time, may take a minute)...", flush=True)
    tmp = tempfile.mkdtemp()
    try:
        tgz = os.path.join(tmp, "lua.tar.gz")
        urllib.request.urlretrieve("https://www.lua.org/ftp/lua-5.5.0.tar.gz", tgz)
        with tarfile.open(tgz) as t:
            t.extractall(tmp)
        src = os.path.join(tmp, "lua-5.5.0", "src")
        objs = []
        for name in sorted(os.listdir(src)):
            if not name.endswith(".c") or name in ("lua.c", "luac.c"):
                continue
            obj = os.path.join(tmp, name[:-2] + ".o")
            result = subprocess.run(
                [CLANG_PATH, "-O2", "-target", f"{arch}-apple-darwin", "-DLUA_USE_MACOSX", # type: ignore
                 "-c", os.path.join(src, name), "-o", obj],
                capture_output=True, text=True, encoding='utf-8'
            ) # type: ignore
            if result.returncode != 0:
                print(f"  ❌ lua compile failed ({name}):\n{result.stderr}")
                return False
            objs.append(obj)
        result = subprocess.run(["ar", "rcs", mac_lib] + objs,
                                capture_output=True, text=True, encoding='utf-8')
        if result.returncode != 0:
            print(f"  ❌ lua archive failed:\n{result.stderr}")
            return False
    except Exception as e:
        print(f"  ❌ Could not build Lua for macOS: {e}")
        return False
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    return True

def ensure_zig():
    zig_lib_dir = os.path.join(SCRIPT_DIR, "zig-lib")
    if os.path.exists(ZIG_PATH) and os.path.isdir(zig_lib_dir):
        return True
    downloads = dict(ZIG_DOWNLOADS)
    downloads["macos_arm64"]  = "https://ziglang.org/download/0.16.0/zig-aarch64-macos-0.16.0.tar.xz"
    downloads["macos_x86_64"] = "https://ziglang.org/download/0.16.0/zig-x86_64-macos-0.16.0.tar.xz"
    if IS_WINDOWS:
        key = "windows"
    elif IS_MACOS:
        import platform
        key = "macos_arm64" if platform.machine() == "arm64" else "macos_x86_64"
    else:
        key = "linux"
    url = downloads.get(key)
    if not url or "YOUR_NAME" in url:
        print(f"  ❌ This program uses Zig FFI (mocha_zig_ functions), but Zig was not found at:\n     {ZIG_PATH}")
        print(f"     Install Zig {ZIG_VERSION} there, or set the download link in mocha_compile.py.")
        return False
    print(f"  ⬇  Zig not found. Downloading Zig {ZIG_VERSION} (one-time, may take a minute)...", flush=True)
    tmp = tempfile.mkdtemp()
    try:
        archive = os.path.join(tmp, "zig_archive")
        with urllib.request.urlopen(url, timeout=30) as resp, open(archive, "wb") as f:
            total = int(resp.headers.get("Content-Length") or 0)
            done = 0
            while True:
                chunk = resp.read(1024 * 256)
                if not chunk:
                    break
                f.write(chunk)
                done += len(chunk)
                if total:
                    print(f"\r     {done * 100 // total}% ({done // (1024 * 1024)} MB)", end="", flush=True)
            if total:
                print("", flush=True)
        out = os.path.join(tmp, "out")
        if url.endswith(".zip"):
            with zipfile.ZipFile(archive) as z:
                z.extractall(out)
        else:
            with tarfile.open(archive, "r:xz") as t:
                if hasattr(tarfile, "data_filter"):
                    t.extractall(out, filter="data")
                else:
                    t.extractall(out)
        zig_name = os.path.basename(ZIG_PATH)
        root = next((d for d, _, files in os.walk(out) if zig_name in files), None)
        if root is None:
            print("  ❌ Downloaded archive did not contain a Zig executable.")
            return False
        shutil.copy2(os.path.join(root, zig_name), ZIG_PATH)
        lib_src = next((os.path.join(root, n) for n in ("zig-lib", "lib")
                        if os.path.isdir(os.path.join(root, n))), None)
        if lib_src is None:
            print("  ❌ Downloaded archive did not contain Zig's lib folder.")
            return False
        lib_tmp = zig_lib_dir + ".tmp"
        if os.path.isdir(lib_tmp):
            shutil.rmtree(lib_tmp)
        shutil.copytree(lib_src, lib_tmp)
        if os.path.isdir(zig_lib_dir):
            shutil.rmtree(zig_lib_dir)
        os.replace(lib_tmp, zig_lib_dir)
        if not IS_WINDOWS:
            os.chmod(ZIG_PATH, 0o755)
        print("  ✅ Zig installed", flush=True)
        return True
    except Exception as e:
        print(f"  ❌ Could not download Zig: {e}")
        print(f"     You can download it manually from: {url}")
        return False
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

if not CLANG_PATH:
    print("❌ clang not found! Mocha needs LLVM (tested with version 21).")
    if IS_WINDOWS:
        print("   Install it with:  winget install LLVM.LLVM")
    elif sys.platform == "darwin":
        print("   Install it with:  brew install llvm")
    else:
        print("   Install it with:  sudo apt install clang lld   (or your distribution's package manager)")
    print("   Or download it from https://llvm.org/releases/")
    sys.exit(1)

if not MINGW_GCC:
    print("❌ gcc not found! Please install MinGW from https://www.mingw-w64.org/")
    sys.exit(1)

assert CLANG_PATH is not None
assert MINGW_GCC is not None

PORTABLE_BUILD = False   # becomes True when the user passes --portable

def native_flags() -> list:
    """-march=native tunes the program to THIS machine's CPU (fast, but it can crash with
    'illegal instruction' on an older CPU). A portable build leaves it out, so the program
    runs on any CPU of the target type."""
    return [] if PORTABLE_BUILD else ["-march=native"]

def get_clang_flags() -> tuple[str, str | None]:
    if IS_WINDOWS:
        mingw_sysroot = os.path.dirname(os.path.dirname(MINGW_GCC)) if MINGW_GCC else None
        return "x86_64-w64-mingw32", mingw_sysroot
    elif IS_MACOS:
        import platform
        arch = "arm64" if platform.machine() == "arm64" else "x86_64"
        return f"{arch}-apple-darwin", None
    else:
        return "x86_64-linux-gnu", None

# ============================================================
# CODE SIGNING
# ============================================================

def sign_executable(exe_path: str) -> str:
    if not IS_WINDOWS:
        return "skipped"  # code signing handled differently on Linux/macOS
    ps_script = r'''
$ErrorActionPreference = "Stop"
try {
    $now = Get-Date
    $all = @(Get-ChildItem Cert:\CurrentUser\My, Cert:\LocalMachine\My |
        Where-Object { $_.Subject -eq "CN=MochaLang" -and $_.HasPrivateKey })
    if ($all.Count -eq 0) { Write-Output "no_cert" }
    else {
        $ok = @($all | Where-Object { $_.NotAfter -gt $now })
        if ($ok.Count -eq 0) { Write-Output "expired" }
        else {
            $cert = $ok | Sort-Object `
                @{ Expression = { $_.PSParentPath -like "*CurrentUser*" }; Descending = $true }, `
                @{ Expression = "NotAfter"; Descending = $true } |
                Select-Object -First 1
            $r = Set-AuthenticodeSignature -FilePath "__EXE__" -Certificate $cert
            if ($r.Status -eq "Valid") { Write-Output "signed" } else { Write-Output "sign_failed" }
        }
    }
} catch { Write-Output "sign_failed" }
'''.replace("__EXE__", exe_path)
    # PowerShell 7 passes its own PSModulePath down to child processes, which breaks
    # Windows PowerShell 5.1 (the Cert: drive disappears). Remove it so each shell
    # rebuilds its own default module path.
    env = os.environ.copy()
    env.pop("PSModulePath", None)
    last = ""
    for shell in ("powershell", "pwsh"):
        try:
            result = subprocess.run(
                [shell, "-NoProfile", "-NonInteractive", "-Command", ps_script],
                capture_output=True, text=True, encoding='utf-8', env=env
            )
        except FileNotFoundError:
            continue
        out = result.stdout.strip()
        if out == "signed":
            return "signed"
        if out:
            last = out
    return last

# ============================================================
# load_lib_manifest
#
# Twin of register_lib_in_codegen but for the TYPE CHECKER
# instead of CodeGen. Reads a .mchi and declares everything
# into the TC's symbol table so type checking passes before
# codegen even runs.
#
# PARAMS:
#   alias  — import alias, registers as alias.fn if set
#   seen   — circular dep guard, always pass None from outside
#
# HANDLES THESE LINE TYPES:
#   // mocha-lib-deps: → recursively load deps first
#   function           → declare return type in TC symbols
#   const              → declare as const in TC symbols  
#   extend type_name   → declare as "type_name.func" in TC symbols
#                        so e.g. float[].mean() type-checks correctly
#   local function     → declared with "local" visibility (file-restricted)
#   class              → declare class name, its fields, and its methods
#   tag                → declare the tag type and each member
#
# NOTE: All declares are wrapped in try/except — if a symbol
#   is already declared (e.g. dep loaded twice via different
#   paths), silently skip rather than throw a redeclaration error
# ============================================================
def load_lib_manifest(lib_name: str, lib_dir: str, type_checker: TypeChecker, alias: Optional[str], seen: Optional[Set] = None):
    if seen is None:
        seen = set() #Set because only one value allowed
    if lib_name in seen:
        return  # ← circular dependency protection
    seen.add(lib_name)
    
    mchi_path = os.path.join(lib_dir, f"{lib_name}.mchi")
    if not os.path.exists(mchi_path):
        print(f"  ⚠️  No manifest (.mchi) found for '{lib_name}' at {mchi_path}")
        return

    with open(mchi_path, 'r', encoding='utf-8') as f:
        lines = f.readlines()

    for line in lines:
        line = line.strip()

        # Check deps before skipping comments
        if line.startswith("// mocha-lib-deps:"):
            deps_str = line.replace("// mocha-lib-deps:", "").strip()
            dep_libs = [d.strip() for d in deps_str.split(",")]
            for dep in dep_libs:
                load_lib_manifest(dep, lib_dir, type_checker, None, seen)
            continue

        if not line or line.startswith("//"):
            continue

        if line.startswith("function "):
            after_func = line[len("function "):]
            func_name  = after_func[:after_func.index("(")].strip()
            ret_part   = _after_arrow(after_func).strip().rstrip(";").strip()
            if " native " in ret_part:
                ret_type = ret_part.split(" native ")[0].strip()
            else:
                ret_type = ret_part
            key = f"{alias}.{func_name}" if alias else func_name
            try:
                type_checker.symbols.declare(key, ret_type, is_function=True)
            except MochaTypeError:
                pass

        elif line.startswith("local function "):
            after_func = line[len("local function "):]
            func_name  = after_func[:after_func.index("(")].strip()
            ret_type   = _after_arrow(after_func).strip().rstrip(";").strip()
            key = f"{alias}.{func_name}" if alias else func_name
            try:
                type_checker.symbols.declare(key, ret_type, is_function=True,
                                             visibility="local", file=f"mchi:{lib_name}")
            except MochaTypeError:
                pass
            
        elif line.startswith("const "):
            after_const = line[len("const "):]
            const_name  = after_const[:after_const.index(":")].strip()
            type_part   = after_const.split(":")[1].strip()
            const_type  = type_part.split("=")[0].strip().rstrip(";").strip()
            key = f"{alias}.{const_name}" if alias else const_name
            try:
                type_checker.symbols.declare(key, const_type, is_const=True)
            except MochaTypeError:
                pass

        elif line.startswith("extend "):
            parts = line.split()
            type_name  = parts[1]
            after_func = line[line.index("function ") + len("function "):]
            func_name  = after_func[:after_func.index("(")].strip()
            ret_part   = _after_arrow(after_func).strip().rstrip(";").strip()
            if " native " in ret_part:
                ret_type = ret_part.split(" native ")[0].strip()
            else:
                ret_type = ret_part
            key = f"{type_name}.{func_name}"
            try:
                type_checker.symbols.declare(key, ret_type, is_function=True)
            except MochaTypeError:
                pass

        elif line.startswith("class ") and line.endswith(";") and " field " not in line and " function " not in line:
            class_name = line[6:-1].strip()
            try:
                type_checker.symbols.declare(class_name, class_name, is_class=True)
            except MochaTypeError:
                pass
            type_checker.class_nodes[class_name] = True
            
        elif line.startswith("class ") and " field " in line and " function " not in line:
            parts = line.split(" field ")
            class_name = parts[0][6:].strip()
            field_parts = parts[1].rstrip(";").split(":")
            field_name = field_parts[0].strip()
            field_type = field_parts[1].strip()
            key = f"{class_name}.{field_name}"
            try:
                type_checker.symbols.declare(key, field_type)
            except MochaTypeError:
                pass

        elif line.startswith("class ") and " function " in line and " field " not in line:
            parts = line.split(" function ")
            class_name = parts[0][6:].strip()
            after_func = parts[1]
            func_name  = after_func[:after_func.index("(")].strip()
            ret_part   = _after_arrow(after_func).strip().rstrip(";").strip()
            if " native " in ret_part:
                ret_type = ret_part.split(" native ")[0].strip()
            else:
                ret_type = ret_part
            key = f"{class_name}.{func_name}"
            try:
                type_checker.symbols.declare(key, ret_type, is_function=True)
            except MochaTypeError:
                pass
        
        elif line.startswith("tag "):
            tag_name = line[4:line.index("{")].strip()
            members_str = line[line.index("{")+1:line.index("}")].strip()
            members = [m.strip() for m in members_str.split(",") if m.strip()]
            try:
                type_checker.symbols.declare(tag_name, tag_name, is_class=True)
                type_checker.tag_types.add(tag_name)
            except MochaTypeError:
                pass
            for i, member in enumerate(members):
                key = f"{tag_name}.{member}"
                try:
                    type_checker.symbols.declare(key, tag_name)
                except MochaTypeError:
                    pass

# ============================================================
# register_lib_in_codegen
#
# Reads a .mchi (Mocha lib interface file, like a C header)
# and registers its contents into the CodeGen object so the
# compiler knows about the lib when generating LLVM IR.
#
# Has a type map and parse_llvm nested function 
#
# PARAMS:
#   lib_name  — e.g. "mocha-stats"
#   alias     — import alias, registers under both alias.fn AND fn
#   is_native — skips global init registration if True
#   seen      — circular dep guard, always pass None from outside
#
# HANDLES THESE LINE TYPES IN .mchi:
#   // mocha-lib-deps:  → recursively register deps first
#   function            → register in lib_functions + emit declare
#   const               → register in lib_constants
#   extend              → register extension method + emit declare
#   class ... function  → register class method + emit declare
#                         (added for clang — without it, calls to
#                          lib class methods produce unknown symbol errors)
#   tag                 → register members as external i32 globals
#
# FINALLY: if lib has top-level globals, registers its
#   __mocha_globals_init_* so main() calls it at startup
# ============================================================
def register_lib_in_codegen(lib_name: str, lib_dir: str, codegen: CodeGen, alias: Optional[str], is_native: bool = False, seen: Optional[Set]=None):
    if seen is None:
        seen = set()
    if lib_name in seen:
        return
    seen.add(lib_name)
    mchi_path = os.path.join(lib_dir, f"{lib_name}.mchi")
    if not os.path.exists(mchi_path):
        return

    with open(mchi_path, 'r', encoding='utf-8') as f:
        lines = f.readlines()

    type_map = {
        "int":   "i32",
        "vast":  "i64",
        "float": "double",
        "str":   "i8*",
        "bool":  "i8",
        "null":  "void",
        "Complex":       "%struct.MochaComplex*",
        "StringBuilder": "%struct.MochaStringBuilder*",
        "File": "%struct.MochaFile*",
        "HashTable": "%struct.MochaHashTable*",
    }

    def parse_llvm_type(ptype, is_param=False, is_native=False):
        if ptype == "null" and (is_param or is_native):
            return "i8*"
        if ptype == "null":
            return "void"
        if ptype.startswith("("):
            return "%MochaTuple*"
        if "[][]" in ptype:
            return "%MochaArray2D*"
        if "[]" in ptype or ("[" in ptype and "]" in ptype):
            return "%MochaArray*"
        if ptype == "dict":
            return "%MochaDict*"
        if ptype.startswith("set<"):
            return "%MochaSet*"
        if ptype == "lambda" or ptype.startswith("lambda->"):
            return "i8*"
        if ptype in _tag_types_registry:
            return "i32"
        return type_map.get(ptype, "i8*")

    # defaults written by generate_manifest: "// default Class.method param = value llvm_type"
    lib_defaults = {}
    for dl in lines:
        dl = dl.strip()
        if dl.startswith("// default "):
            try:
                head, rest = dl[len("// default "):].split(" = ", 1)
                cm, pname = head.split(" ", 1)
                val, dtype = rest.rsplit(" ", 1)
                lib_defaults[(cm, pname.strip())] = (val.strip(), dtype.strip())
            except ValueError:
                pass

    # constructor parameter lists: "// ctor Class (a: int, b: float)"
    for cl in lines:
        cl = cl.strip()
        if cl.startswith("// ctor "):
            try:
                cname, rest = cl[len("// ctor "):].split(" (", 1)
                cparams_str = rest.rsplit(")", 1)[0]
                clist = []
                for param in cparams_str.split(","):
                    param = param.strip()
                    if ":" in param:
                        pn, pt = [x.strip() for x in param.split(":", 1)]
                        clist.append((pn, parse_llvm_type(pt),
                                      lib_defaults.get((f"{cname}.constructor", pn))))
                codegen.method_params[f"{cname}_constructor"] = clist
            except ValueError:
                pass

    for line in lines:
        line = line.strip()

        # MUST check deps before skipping comments
        if line.startswith("// mocha-lib-deps:"):
            deps_str = line.replace("// mocha-lib-deps:", "").strip()
            dep_libs = [d.strip() for d in deps_str.split(",")]
            for dep in dep_libs:
                register_lib_in_codegen(dep, lib_dir, codegen, None, False, seen)
            continue

        if not line or line.startswith("//"): continue

        if line.startswith("function "):
            after_func = line[len("function "):]
            func_name  = after_func[:after_func.index("(")].strip()

            is_native_func = " native " in line  # ← detect here

            if " native " in line:
                c_name      = line.split(" native ")[1].strip().rstrip(";")
                actual_name = c_name
            else:
                actual_name = mangle_function_name(func_name)

            ret_part = _after_arrow(after_func).strip().rstrip(";").strip()
            if " native " in ret_part:
                ret_type = ret_part.split(" native ")[0].strip()
            else:
                ret_type = ret_part

            llvm_ret = parse_llvm_type(ret_type, is_native=is_native_func)

            codegen.func_mocha_return_types[func_name] = ret_type

            params_str  = after_func[after_func.index("(")+1:after_func.index(")")].strip()
            llvm_params = []
            param_names = []
            if params_str:
                for param in params_str.split(","):
                    param = param.strip()
                    if ":" in param:
                        pname = param.split(":")[0].strip()
                        ptype = param.split(":")[1].strip()
                        llvm_params.append(parse_llvm_type(ptype, is_param=True))
                        param_names.append(pname)

            if alias:
                codegen.lib_functions[f"{alias}.{func_name}"] = (actual_name, llvm_ret, llvm_params, param_names)
                codegen.lib_functions[func_name] = (actual_name, llvm_ret, llvm_params, param_names)
            else:
                codegen.lib_functions[func_name] = (actual_name, llvm_ret, llvm_params, param_names)
                codegen.lib_functions[f"{lib_name}.{func_name}"] = (actual_name, llvm_ret, llvm_params, param_names)

            # Name mangling: declare the function so codegen uses it instead of C stdlib
            param_str = ", ".join(llvm_params)
            declare_str = f"declare {llvm_ret} @{actual_name}({param_str})"
            if declare_str not in codegen.extra_declares:
                codegen.extra_declares.append(declare_str)

            codegen.method_return_types[func_name]   = llvm_ret
            codegen.method_return_types[actual_name] = llvm_ret

        elif line.startswith("const "):
            after      = line[len("const "):]
            const_name = after[:after.index(":")].strip()
            rest       = after.split("=")
            const_val  = rest[1].strip().rstrip(";") if len(rest) > 1 else "0.0"
            const_type = after.split(":")[1].split("=")[0].strip()
            llvm_type  = type_map.get(const_type, "double")

            if alias:
                codegen.lib_constants[f"{alias}.{const_name}"] = (const_val, llvm_type)
            else:
                codegen.lib_constants[const_name] = (const_val, llvm_type)
                codegen.lib_constants[f"{lib_name}.{const_name}"] = (const_val, llvm_type)

        elif line.startswith("extend "):
            parts      = line.split()
            type_name  = parts[1]
            after_func = line[line.index("function ") + len("function "):]
            func_name  = after_func[:after_func.index("(")].strip()
            ret_part   = _after_arrow(after_func).strip().rstrip(";").strip()

            # sanitize type_name for LLVM — [] is invalid in identifiers
            sanitized_type = type_name.replace("[]", "_arr").replace("[", "_").replace("]", "")

            if " native " in ret_part:
                c_func_name = ret_part.split(" native ")[1].strip()   # native name unchanged!
                ret_type    = ret_part.split(" native ")[0].strip()
            else:
                c_func_name = f"mocha_ext_{sanitized_type}_{func_name}"  # sanitized
                ret_type    = ret_part

            llvm_ret = parse_llvm_type(ret_type)

            # register under BOTH raw and sanitized keys so lookups work
            codegen.method_return_types[c_func_name] = llvm_ret
            codegen.method_return_types[f"mocha_ext_{sanitized_type}_{func_name}"] = llvm_ret
            codegen.method_return_types[f"mocha_ext_{type_name}_{func_name}"] = llvm_ret
            codegen.ext_native_names[f"mocha_ext_{type_name}_{func_name}"]    = c_func_name
            codegen.ext_native_names[f"mocha_ext_{sanitized_type}_{func_name}"] = c_func_name

            params_str  = after_func[after_func.index("(")+1:after_func.index(")")].strip()

            # parameter names, types and manifest defaults, for named args and omitted args
            ext_plist = []
            if params_str:
                for param in params_str.split(","):
                    param = param.strip()
                    if ":" in param:
                        pn, pt = [x.strip() for x in param.split(":", 1)]
                        ext_plist.append((pn, parse_llvm_type(pt),
                                          lib_defaults.get((f"{type_name}.{func_name}", pn))))
            codegen.method_params[f"mocha_ext_{sanitized_type}_{func_name}"] = ext_plist
            codegen.method_params[f"mocha_ext_{type_name}_{func_name}"] = ext_plist

            # this param uses the actual LLVM struct type based on dimensions
            if "[][]" in type_name:
                this_llvm = "%MochaArray2D*"
            elif "[]" in type_name:
                this_llvm = "%MochaArray*"
            else:
                this_llvm = parse_llvm_type(type_name)

            llvm_params = [this_llvm]
            if params_str:
                for param in params_str.split(","):
                    param = param.strip()
                    if ":" in param:
                        ptype = param.split(":")[1].strip()
                        llvm_params.append(parse_llvm_type(ptype))
            param_str = ", ".join(llvm_params)

            declare_str = f"declare {llvm_ret} @{c_func_name}({param_str})"
            if declare_str not in codegen.extra_declares:
                codegen.extra_declares.append(declare_str)

        elif line.startswith("class ") and " field " in line and " function " not in line:
            parts = line.split(" field ")
            class_name = parts[0][6:].strip()
            field_parts = parts[1].rstrip(";").split(":")
            field_name = field_parts[0].strip()
            field_type = field_parts[1].strip()
            if class_name not in codegen.class_fields:
                codegen.class_fields[class_name] = []
            # avoid duplicates
            existing = [f[0] for f in codegen.class_fields[class_name]]
            if field_name not in existing:
                codegen.class_fields[class_name].append((field_name, field_type))
                # also populate class_mocha_fields for type inference
                if class_name not in codegen.class_mocha_fields:
                    codegen.class_mocha_fields[class_name] = []
                existing_mocha = [f[0] for f in codegen.class_mocha_fields[class_name]]
                if field_name not in existing_mocha:
                    codegen.class_mocha_fields[class_name].append((field_name, field_type))
        
        elif line.startswith("class ") and " function " in line and " field " not in line:
            parts = line.split(" function ")
            class_name = parts[0][6:].strip()
            # Ensure type definition exists before any declares reference it
            type_def = f"%struct.{class_name} = type opaque"
            if type_def not in codegen.type_declarations:
                codegen.type_declarations.append(type_def)
                
            after_func = parts[1]
            func_name = after_func[:after_func.index("(")].strip()
            ret_type = _after_arrow(after_func).strip().rstrip(";").strip()
            llvm_ret = parse_llvm_type(ret_type)
            method_key = f"{class_name}_{func_name}"
            codegen.method_return_types[method_key] = llvm_ret

            # Emit declare so the function is known to the IR
            params_str = after_func[after_func.index("(")+1:after_func.index(")")].strip()
            this_llvm = f"%struct.{class_name}*"
            llvm_params = [this_llvm]
            if params_str:
                for param in params_str.split(","):
                    param = param.strip()
                    if ":" in param:
                        ptype = param.split(":")[1].strip()
                        llvm_params.append(parse_llvm_type(ptype))
            param_str = ", ".join(llvm_params)
            declare_str = f"declare {llvm_ret} @{method_key}({param_str})"
            if declare_str not in codegen.extra_declares:
                codegen.extra_declares.append(declare_str)

            # parameter names, types and manifest defaults, for named args and omitted args
            plist = []
            if params_str:
                for param in params_str.split(","):
                    param = param.strip()
                    if ":" in param:
                        pname = param.split(":")[0].strip()
                        ptype = param.split(":")[1].strip()
                        plist.append((pname, parse_llvm_type(ptype),
                                      lib_defaults.get((f"{class_name}.{func_name}", pname))))
            codegen.method_params[method_key] = plist
        
        elif line.startswith("tag "):
            tag_name = line[4:line.index("{")].strip()
            members_str = line[line.index("{")+1:line.index("}")].strip()
            members = [m.strip() for m in members_str.split(",") if m.strip()]
            _tag_types_registry.add(tag_name)
            codegen.lib_tag_names.add(tag_name)
            for i, member in enumerate(members):
                global_name = f"@{tag_name}__{member}"
                codegen.globals[f"{tag_name}.{member}"] = (global_name, "i32")
                # DON'T emit constant here — already defined in lib .o
                # Just declare as external so the IR can reference it
                declare = f"{global_name} = external constant i32"
                if declare not in codegen.extra_declares:
                    codegen.extra_declares.append(declare)

    lib_c_name = lib_name.replace('-', '_')
    if not is_native:
        has_globals = any(
            l.strip().startswith("const ") or l.strip().startswith("var ")
            for l in lines
        )
        if has_globals:
            init_func = f"__mocha_globals_init_{lib_c_name}"
            if init_func not in codegen.lib_init_calls:
                codegen.extra_declares.append(f"declare void @{init_func}()")
                codegen.lib_init_calls.append(init_func)

# ============================================================
# collect_dep_objects
#
# Recursively collects all .o files needed for a lib and its
# transitive dependencies into link_objects.
#
# e.g. mocha-processing depends on mocha-stats which depends
# on mocha-math — this ensures all three .o files get linked
# even if only mocha-processing was explicitly imported.
#
# seen set prevents double-adding and infinite loops.
# ============================================================
def collect_dep_objects(lib_name: str, lib_dir: str, link_objects: list, seen: Optional[Set] = None):
    if seen is None:
        seen = set()
    if lib_name in seen:
        return
    seen.add(lib_name)
    dep_obj = os.path.join(lib_dir, f"{lib_name}.o")
    if dep_obj not in link_objects and os.path.exists(dep_obj):
        link_objects.append(dep_obj)
        print(f"  📦 Auto-linking dep: {lib_name}")
    mchi_path = os.path.join(lib_dir, f"{lib_name}.mchi")
    if not os.path.exists(mchi_path):
        return
    with open(mchi_path, encoding='utf-8') as f:
        for line in f:
            line = line.strip()
            if line.startswith("// mocha-lib-deps:"):
                for dep in line.replace("// mocha-lib-deps:", "").strip().split(","):
                    collect_dep_objects(dep.strip(), lib_dir, link_objects, seen)

# ============================================================
# resolve_imports
#
# Processes all ImportStmt nodes in the AST and prepares
# everything needed for compilation and linking.
# Returns: (link_objects, native_libs, class_decls, injected_stmts)
#
# PARAMS:
#   ast          — the parsed AST of the current file
#   lib_dir      — directory where .mchi/.o/.ll lib files live
#   current_file — path of file being compiled (for relative imports)
#   seen_files   — circular import guard, always pass None from outside
#
# HANDLES TWO IMPORT TYPES:
#
#   1. .mch FILE IMPORTS  e.g. from "utils.mch" import *
#      Lexes + parses the imported file, recursively resolves
#      its own imports, then injects all its statements into
#      the current AST so they compile together as one unit.
#      Circular imports detected via seen_files set.
#
#   2. LIBRARY IMPORTS  e.g. from "mocha-stats" import *
#      Two-pass approach:
#
#      PASS 1 — needs linking?
#        Scans .mchi for non-native functions or extend blocks.
#        Native-only libs (all `native` declarations) need no .o
#        Pure Mocha libs need their .o linked into the executable.
#
#      PASS 2 — collect classes + deps
#        Scans .mchi for class declarations → added to class_decls
#        so codegen knows struct layouts exist.
#        Scans for // mocha-lib-deps: → calls collect_dep_objects
#        to pull in transitive dependency .o files too.
#
#      LINKING:
#        .o exists  → add to link_objects directly
#        .ll exists → compile to .o first then add (JIT lib compile)
#        neither    → warn user to run mocha --lib on the lib file
#
# RETURNS:
#   link_objects   — list of .o paths to pass to clang linker
#   native_libs    — set of native-only lib names (no .o needed)
#   class_decls    — class names from libs for codegen struct awareness
#   injected_stmts — AST statements from .mch imports to compile inline
# ============================================================

def resolve_imports(ast, lib_dir: str, current_file: str = "", seen_files: Optional[Set] = None) -> tuple:
    if seen_files is None:
        seen_files = set()

    for node in ast.statements:
        node.source_file = current_file

    link_objects   = []
    native_libs    = set()
    class_decls    = []
    injected_stmts = []

    for node in ast.statements:
        if not isinstance(node, ImportStmt):
            continue

        # ── .mch file import ──
        if node.source.endswith(".mch"):
            base_dir = os.path.dirname(os.path.abspath(current_file)) if current_file else os.getcwd()
            mch_path = os.path.normpath(os.path.join(base_dir, node.source))

            if not os.path.exists(mch_path):
                print(f"  ❌ Cannot find imported file: {mch_path}")
                continue

            if mch_path in seen_files:
                print(f"  ⚠️  Circular import detected, skipping: {node.source}")
                continue

            seen_files.add(mch_path)

            with open(mch_path, encoding='utf-8') as f:
                src = f.read()

            tokens     = Lexer(src).tokenise()
            import_ast = Parser(tokens).parse()

            # Recursively resolve imports in the imported file

            sub_objects, _, sub_classes, sub_stmts = resolve_imports(
                import_ast, lib_dir,
                current_file=mch_path,
                seen_files=seen_files
            )
            for obj in sub_objects:
                if obj not in link_objects:
                    link_objects.append(obj)
            class_decls.extend(sub_classes)
            injected_stmts.extend(sub_stmts)
            injected_stmts.extend(import_ast.statements)
            print(f"  ✅ Imported: {node.source}")
            continue

        # ── library import: find .mchi/.o/.ll in lib_dir ──
        mchi_path = os.path.join(lib_dir, f"{node.source}.mchi")
        obj_path  = os.path.join(lib_dir, f"{node.source}.o")
        ll_path   = os.path.join(lib_dir, f"{node.source}.ll")

        # Pass 1 — check if lib needs linking
        has_non_native = False
        if os.path.exists(mchi_path):
            with open(mchi_path, encoding='utf-8') as f:
                for line in f:
                    line = line.strip()
                    if line == "// mocha-lib-type: compiled":
                        has_non_native = True
                        break
                    if line.startswith("function ") and " native " not in line:
                        has_non_native = True
                        break
                    if line.startswith("extend "):
                        has_non_native = True
                        break
        else:
            has_non_native = True

        # Pass 2 — collect class declarations and dependencies
        if os.path.exists(mchi_path):
            with open(mchi_path, encoding='utf-8') as f:
                for line in f:
                    line = line.strip()
                    if line.startswith("class ") and line.endswith(";") and " function " not in line:
                        class_name = line[6:-1].strip()
                        if class_name not in class_decls:
                            class_decls.append(class_name)
                    if line.startswith("// mocha-lib-deps:"):
                        deps_str = line.replace("// mocha-lib-deps:", "").strip()
                        dep_libs = [d.strip() for d in deps_str.split(",")]
                        for dep in dep_libs:
                            collect_dep_objects(dep, lib_dir, link_objects)

        # Link the .o if needed
        if has_non_native:
            if obj_path not in link_objects:
                if os.path.exists(obj_path):
                    link_objects.append(obj_path)
                    print(f"  📦 Linking lib: {node.source}")
                elif os.path.exists(ll_path):
                    print(f"  🔧 Compiling lib from .ll: {node.source}...")
                    lib_target, lib_sysroot = get_clang_flags()
                    lib_cmd = [str(CLANG_PATH), "-c", ll_path, "-o", obj_path, "-target", lib_target]
                    if lib_sysroot:
                        lib_cmd += ["--sysroot", lib_sysroot]
                    result = subprocess.run(
                        lib_cmd,
                        capture_output=True, text=True, encoding='utf-8'
                    )
                    if result.returncode != 0:
                        print(f"  ❌ Failed to compile lib {node.source}:\n{result.stderr}")
                    else:
                        link_objects.append(obj_path)
                        print(f"  ✅ Compiled and linking: {node.source}")
                else:
                    print(f"  ⚠️  Library '{node.source}' not found in {lib_dir}/")
                    print(f"      Run: mocha --lib lib/{node.source}.mch")
        else:
            native_libs.add(node.source)
            print(f"  📦 Native lib (no .o needed): {node.source}")

    return link_objects, native_libs, class_decls, injected_stmts


# ============================================================
# LIBRARY PRE-COMPILATION
# ============================================================

# ============================================================
# compile_lib
#
# Compiles a .mch library file into a linkable .o + .mchi manifest.
# Called when user runs: mocha --lib lib/mocha-stats.mch
#
# OUTPUT FILES:
#   .ll   — LLVM IR of the library
#   .o    — compiled object file for linking
#   .mchi — interface manifest (like a C header) for TC + codegen
#
# PIPELINE:
#   1. Lex + Parse the lib source file
#   2. resolve_imports — find deps, inject imported statements
#   3. Load dep manifests into TC (both ImportStmt AND
#      // mocha-lib-deps: lines — checked separately because
#      mocha-lib-deps bypasses the ImportStmt AST node)
#   4. Type check — entry point error filtered out since
#      libs deliberately have no didLoad function
#   5. Register dep functions into CodeGen (same dual-source
#      as step 3 — ImportStmt + mocha-lib-deps both handled)
#   6. Register dep global inits so lib's own globals
#      initialise after its dependencies are ready
#   7. Codegen → .ll
#   8. clang -c → .o
#   9. generate_manifest → .mchi
#
# SPECIAL CASE:
#   mocha-SymCha gets an extra forward declare for pow()
#   because it uses symbolic calculus which calls pow directly.
#   Only lib that needs this — hardcoded by name.
# ============================================================
def compile_lib(source_file: str) -> bool:
    print(f"🔧 Compiling Mocha library: {source_file}")

    if not os.path.exists(source_file):
        print(f"❌ File not found: {source_file}")
        return False

    lib_name = os.path.splitext(os.path.basename(source_file))[0]

    with open(source_file, 'r', encoding='utf-8') as f:
        source = f.read()

    try:
        tokens = Lexer(source).tokenise()
    except MochaLexError as e:
        print(f"❌ {e}")
        return False

    try:
        ast = Parser(tokens).parse()
    except MochaParseError as e:
        print(f"❌ {e}")
        return False

    # Resolve imports so dependencies are known during lib compilation
    link_objects, native_libs, class_decls, injected_stmts = resolve_imports(ast, LIB_DIR, current_file=source_file)
    ast.statements = injected_stmts + ast.statements

    type_checker = TypeChecker()
    # Load dep manifests into type checker
    for node in ast.statements:
        if isinstance(node, ImportStmt):
            if not node.source.startswith("./") and not node.source.startswith("../"):
                load_lib_manifest(node.source, LIB_DIR, type_checker, None)
    
    # ALSO load deps declared via // mocha-lib-deps: in the source file
    # These are parsed by resolve_imports but not visible as ImportStmt nodes
    for line in source.splitlines():
        line = line.strip()
        if line.startswith("// mocha-lib-deps:"):
            deps_str = line.replace("// mocha-lib-deps:", "").strip()
            for dep in [d.strip() for d in deps_str.split(",")]:
                if dep:
                    load_lib_manifest(dep, LIB_DIR, type_checker, None)
            break  # only one deps line ever

    errors = type_checker.check(ast)
    errors = [e for e in errors if "entry point" not in str(e).lower()]
    if errors:
        print("❌ Type errors in library:")
        for e in errors:
            print(f"   {e}")
        return False

    codegen = CodeGen(is_lib=True, lib_name=lib_name, source_file=source_file)

    # Register dep functions in codegen
    for node in ast.statements:
        if isinstance(node, ImportStmt):
            register_lib_in_codegen(node.source, LIB_DIR, codegen, None,
                                    is_native=(node.source in native_libs))
    
    # Register deps declared via // mocha-lib-deps:
    for line in source.splitlines():
        line = line.strip()
        if line.startswith("// mocha-lib-deps:"):
            deps_str = line.replace("// mocha-lib-deps:", "").strip()
            for dep in [d.strip() for d in deps_str.split(",")]:
                if dep:
                    register_lib_in_codegen(dep, LIB_DIR, codegen, None, is_native=False)
            break

    # Register lib init calls for dependencies
    for obj in link_objects:
        dep_name = os.path.splitext(os.path.basename(obj))[0]
        init_fn  = f"__mocha_globals_init_{dep_name.replace('-','_')}"
        if init_fn not in codegen.lib_init_calls:
            codegen.lib_init_calls.append(init_fn)

    # Forward declare pow so IR can verify it — only needed for mocha-SymCha (uses symbolic calculus)
    if lib_name == "mocha-SymCha":
        codegen.extra_declares.append("declare double @pow(double, i32)")

    llvm_ir = codegen.generate(ast)

    base      = os.path.splitext(source_file)[0]
    ll_file   = f"{base}.ll"
    obj_file  = f"{base}.o"
    mchi_file = f"{base}.mchi"

    with open(ll_file, 'w', encoding='utf-8') as f:
        f.write(llvm_ir)

    generate_manifest(ast, mchi_file, source_file)

    clang_target, mingw_sysroot = get_clang_flags()
    clang_flags = ["-O2"] + native_flags() + ["-flto", "-target", clang_target]
    if mingw_sysroot:
        clang_flags += ["--sysroot", mingw_sysroot]

    result = subprocess.run(
        [str(CLANG_PATH)] + clang_flags + ["-c", ll_file, "-o", obj_file],
        capture_output=True, text=True, encoding='utf-8'
    )
    if result.returncode != 0:
        print(f"❌ clang failed:\n{result.stderr}")
        return False

    print(f"✅ Library compiled: {obj_file}")
    print(f"✅ Manifest generated: {mchi_file}")
    print(f"   Import with: import {lib_name} from \"{lib_name}\" as alias;")
    print(f"            OR: from \"{lib_name}\" import *;")
    return True

def get_lib_deps(source_file: str) -> list[str]:
    """Extract direct dependencies from a lib's .mchi manifest."""
    deps = []
    mchi_path = os.path.splitext(source_file)[0] + ".mchi"
    if not os.path.exists(mchi_path):
        # fallback to source parsing if manifest not yet generated
        with open(source_file, 'r', encoding='utf-8') as f:
            for line in f:
                line = line.strip()
                if line.startswith('from "') and 'import' in line:
                    parts = line.split('"')
                    if len(parts) >= 2:
                        dep = parts[1]
                        if dep and not dep.startswith("./"):
                            deps.append(dep)
                if line.startswith("// mocha-lib-deps:"):
                    for dep in line.replace("// mocha-lib-deps:", "").strip().split(","):
                        if dep.strip():
                            deps.append(dep.strip())
        return list(dict.fromkeys(deps))
    
    with open(mchi_path, encoding='utf-8') as f:
        for line in f:
            line = line.strip()
            if line.startswith("// mocha-lib-deps:"):
                for dep in line.replace("// mocha-lib-deps:", "").strip().split(","):
                    if dep.strip():
                        deps.append(dep.strip())
    return list(dict.fromkeys(deps))


def resolve_lib_build_order(source_file: str, lib_dir: str,
                             visited: Optional[Set] = None, stack: Optional[list] = None) -> list[str]:
    """Topological sort of lib dependencies. Returns list of lib names to
    compile in order, deepest dependency first."""
    if visited is None:
        visited = set()
    if stack is None:
        stack = []

    lib_name = os.path.splitext(os.path.basename(source_file))[0]
    if lib_name in visited:
        return stack
    visited.add(lib_name)

    deps = get_lib_deps(source_file)
    for dep in deps:
        dep_mch = os.path.join(lib_dir, f"{dep}.mch")  # flat structure
        if not os.path.exists(dep_mch):
            dep_mch = os.path.join(lib_dir, dep, f"{dep}.mch")  # fallback to subdirectory
        if os.path.exists(dep_mch):
            resolve_lib_build_order(dep_mch, lib_dir, visited, stack)

    stack.append(source_file)
    return stack


def compile_lib_with_deps(source_file: str) -> bool:
    """Compile a lib and all its transitive dependencies in topological order,
    skipping any that are already up to date."""
    lib_dir = LIB_DIR
    if not os.path.isfile(source_file):
        print(f"❌ Could not find '{source_file}'.")
        print("   Check the file name and that you're in the right folder.")
        return False
    build_order = resolve_lib_build_order(source_file, lib_dir)

    print(f"🔍 Dependency build order:")
    for path in build_order:
        name = os.path.splitext(os.path.basename(path))[0]
        obj  = os.path.splitext(path)[0] + ".o"
        status = "needs compile" if needs_recompile(path, obj) else "✅ up to date"
        print(f"   {name} — {status}")
    print()

    recompiled = set()  # track what we rebuilt this run

    for lib_path in build_order:
        lib_name = os.path.splitext(os.path.basename(lib_path))[0]
        obj_file = os.path.splitext(lib_path)[0] + ".o"

        # Recompile if: source newer than obj, OR any dep was recompiled this run
        deps = get_lib_deps(lib_path)
        dep_was_recompiled = any(d in recompiled for d in deps)
        # A native and a portable build must never share objects: remember which one made this .o
        mode_file = obj_file + ".mode"
        mode_now = "portable" if PORTABLE_BUILD else "native"
        old_mode = "native"      # objects made before this check existed were built native
        if os.path.exists(mode_file):
            with open(mode_file) as f:
                old_mode = f.read().strip()
        mode_changed = old_mode != mode_now
        if mode_changed:
            print(f"  Recompiling {lib_name} ({mode_now} build)")
        if needs_recompile(lib_path, obj_file) or dep_was_recompiled or mode_changed:
            if dep_was_recompiled and not needs_recompile(lib_path, obj_file):
                print(f"  ↻ Recompiling {lib_name} (dependency changed)")
            success = compile_lib(lib_path)
            if not success:
                print(f"  ❌ Failed at {lib_name}, stopping.")
                return False
            with open(mode_file, 'w') as f:
                f.write(mode_now)
            recompiled.add(lib_name)
        else:
            print(f"  ⚡ {lib_name} cached")

    return True

# ============================================================
# generate_manifest
#
# Generates the .mchi interface file for a compiled lib.
# The .mchi is Mocha's equivalent of a C header — it describes
# what a lib exports without the implementation details.
# Auto-called at end of compile_lib, never called manually.
#
# OUTPUT FORMAT (written to .mchi):
#   // Auto-generated manifest for mocha-stats.mch
#   // mocha-lib-type: compiled
#   // mocha-lib-deps: mocha-math
#   function mean(...) -> float native mocha_stats_mean;
#   const PI: float = 3.14159;
#   extend float[] function mean() -> float;
#   class StandardScaler;
#   class StandardScaler function transform(...) -> float[];
#
# HANDLES THESE NODE TYPES:
#
#   FunctionDecl — three sub-cases:
#     is_native     → emit as-is with native c_name
#     is_dummy_body → single-literal-return body signals C-backed
#                     function (pre-FFI design), emit with
#                     c_prefix_funcname as native name
#     normal        → mangle the name, emit as native if mangled
#                     (mangling = name differs from original),
#                     plain emit if no mangling needed
#     local         → emit "local function ..."
#
#   ConstDecl — only primitive literals supported
#               (int, float, bool, str). Array consts skipped.
#
#   ExtendDecl — emits one line per method in the extend block
#                native extends keep their c_name,
#                pure Mocha extends just declare signature
#
#   ClassDecl — emits "class Name;" for struct awareness
#               then one line per non-constructor method as
#               "class Name function method(...) -> type;"
#               constructor skipped — never called by name externally
#
#   TagDecl - emits "tag Name { A, B, C };"
#
#
# DEP PRESERVATION:
#   Copies // mocha-lib-deps: line from source file verbatim
#   so transitive dep resolution works when this lib is imported.
#   Also collects ImportStmt nodes as additional deps.
#
# ============================================================

def generate_manifest(ast, mchi_path: str, source_file: str):

    lib_base = os.path.splitext(os.path.basename(source_file))[0]
    c_prefix = lib_base.replace("-", "_")

    lines = [f"// Auto-generated manifest for {os.path.basename(source_file)}"]
    lines.append("// Warning: Do not edit manually; regenerate with --lib\n")
    lines.append("// mocha-lib-type: compiled\n")

    # Preserve mocha-lib-deps from source
    with open(source_file, 'r', encoding='utf-8') as f:
        for line in f:
            if line.strip().startswith("// mocha-lib-deps:"):
                lines.append(line.strip() + "\n")
                break

    # Collect dependencies from imports
    deps = []
    for node in ast.statements:
        if isinstance(node, ImportStmt):
            deps.append(node.source)
    if deps:
        lines.append(f"// mocha-lib-deps: {','.join(deps)}\n")

    with open(source_file, 'r', encoding='utf-8') as f:
        for line in f:
            line = line.strip()
            if line.startswith("// mocha-extern-class "):
                extern_decl = line[len("// mocha-extern-class "):]
                lines.append(f"class {extern_decl}")

    def is_dummy_body(func_node):
        if len(func_node.body) != 1:
            return False
        stmt = func_node.body[0]
        if not isinstance(stmt, ReturnStmt):
            return False
        return isinstance(stmt.value, (IntLiteral, FloatLiteral, StrLiteral, Identifier))

    for node in ast.statements:
        if isinstance(node, FunctionDecl):
            params = ", ".join(
                f"{p.name}: {p.type}" for p in node.params
                if not getattr(p, 'has_didLoad', False)
            )
            if getattr(node, 'is_local', False):
                # signature only, so the type checker can say "local to its file"; no native name, never called
                lines.append(f"local function {node.name}({params}) -> {node.return_type};")
                continue
            if node.is_native:
                lines.append(f"function {node.name}({params}) -> {node.return_type} native {node.native_name};")
            elif is_dummy_body(node):
                lines.append(f"function {node.name}({params}) -> {node.return_type} native {c_prefix}_{node.name};")
            else:
                mangled = mangle_function_name(node.name)
                if mangled != node.name:
                    # store mangled name as native so dependents call the right symbol
                    lines.append(f"function {node.name}({params}) -> {node.return_type} native {mangled};")
                else:
                    lines.append(f"function {node.name}({params}) -> {node.return_type};")

        elif isinstance(node, ConstDecl):
            if isinstance(node.value, (IntLiteral, FloatLiteral, BoolLiteral, StrLiteral)):
                lines.append(f"const {node.name}: {node.type} = {node.value.value};")
            elif isinstance(node.value, UnaryOp):
                if node.value.op == '-':
                    if isinstance(node.value.right, IntLiteral):
                        lines.append(f"const {node.name}: {node.type} = -{node.value.right.value};")
                    elif isinstance(node.value.right, FloatLiteral):
                        lines.append(f"const {node.name}: {node.type} = -{node.value.right.value};")
                    else:
                        raise Exception(f"Unsupported const value type: {type(node.value)}")
            elif isinstance(node.value, ArrayLiteral):
                pass
            else:
                raise Exception(f"Unsupported const value type: {type(node.value)}")

        elif isinstance(node, ExtendDecl):
            for func in node.body:
                params = ", ".join(f"{p.name}: {p.type}" for p in func.params)
                if getattr(func, 'is_native', False) and func.native_name:
                    lines.append(f"extend {node.type_name} function {func.name}({params}) -> {func.return_type} native {func.native_name};")
                else:
                    lines.append(f"extend {node.type_name} function {func.name}({params}) -> {func.return_type};")
                for p in func.params:
                    d = getattr(p, 'default', None)
                    kind = type(d).__name__ if d is not None else ""
                    if kind == "BoolLiteral":
                        assert d is not None
                        lines.append(f"// default {node.type_name}.{func.name} {p.name} = {1 if d.value else 0} i8")
                    elif kind == "IntLiteral":
                        assert d is not None
                        lines.append(f"// default {node.type_name}.{func.name} {p.name} = {d.value} i32")
                    elif kind == "FloatLiteral":
                        assert d is not None
                        lines.append(f"// default {node.type_name}.{func.name} {p.name} = {d.value} double")

        elif isinstance(node, ClassDecl):
            lines.append(f"class {node.name};")
            
            # emit field declarations
            for member in node.body:
                if isinstance(member, FieldDecl):
                    lines.append(f"class {node.name} field {member.name}: {member.type};")
            
            for member in node.body:
                if isinstance(member, MethodDecl):
                    if member.name == "constructor":
                        # constructors get no "class ... function" line (it would declare twice);
                        # their parameter list and defaults go in comment lines instead
                        cparams = ", ".join(f"{p.name}: {p.type}" for p in member.params
                                            if not getattr(p, 'has_didLoad', False))
                        lines.append(f"// ctor {node.name} ({cparams})")
                        for p in member.params:
                            d = getattr(p, 'default', None)
                            kind = type(d).__name__ if d is not None else ""
                            if kind == "BoolLiteral":
                                assert d is not None
                                lines.append(f"// default {node.name}.constructor {p.name} = {1 if d.value else 0} i8")
                            elif kind == "IntLiteral":
                                assert d is not None
                                lines.append(f"// default {node.name}.constructor {p.name} = {d.value} i32")
                            elif kind == "FloatLiteral":
                                assert d is not None
                                lines.append(f"// default {node.name}.constructor {p.name} = {d.value} double")
                        continue
                    params = ", ".join(f"{p.name}: {p.type}" for p in member.params
                                    if not getattr(p, 'has_didLoad', False))
                    lines.append(f"class {node.name} function {member.name}({params}) -> {member.return_type};")
                    # literal defaults, for call sites that omit the argument:
                    #   // default Class.method param = <llvm constant> <llvm type>
                    for p in member.params:
                        d = getattr(p, 'default', None)
                        kind = type(d).__name__ if d is not None else ""
                        if kind == "BoolLiteral":
                            assert d is not None
                            lines.append(f"// default {node.name}.{member.name} {p.name} = {1 if d.value else 0} i8")
                        elif kind == "IntLiteral":
                            assert d is not None
                            lines.append(f"// default {node.name}.{member.name} {p.name} = {d.value} i32")
                        elif kind == "FloatLiteral":
                            assert d is not None
                            lines.append(f"// default {node.name}.{member.name} {p.name} = {d.value} double")
        elif isinstance(node, TagDecl):
            members = ", ".join(node.members)
            lines.append(f"tag {node.name} {{ {members} }};")
    with open(mchi_path, 'w', encoding='utf-8') as f:
        f.write('\n'.join(lines))

def parse_native_decls(source: str, source_file: str) -> list:
    """Reads '// mocha-native: path, path' lines; paths are relative to the .mch file."""
    base = os.path.dirname(os.path.abspath(source_file))
    paths = []
    for line in source.splitlines():
        line = line.strip()
        if line.startswith("// mocha-native:"):
            for item in line.replace("// mocha-native:", "", 1).split(","):
                item = item.strip()
                if not item:
                    continue
                item = os.path.expandvars(item)
                if item.startswith("-I") or item.startswith("-L"):
                    d = item[2:].strip()
                    if d and not os.path.isabs(d):
                        d = os.path.normpath(os.path.join(base, d))
                    paths.append(item[:2] + d)
                    continue
                if item.startswith("-l") or item.startswith("@"):
                    paths.append(item)
                    continue
                p = item if os.path.isabs(item) else os.path.join(base, item)
                paths.append(os.path.normpath(p))
    return paths

# INCREMENTAL BUILD CHECK
def resolve_libs(names, lib_dir: str) -> tuple:
    # same as the library branch of resolve_imports, driven by library names (no AST)
    link_objects = []
    native_libs = set()
    class_decls = []
    for name in names:
        mchi_path = os.path.join(lib_dir, f"{name}.mchi")
        obj_path  = os.path.join(lib_dir, f"{name}.o")
        ll_path   = os.path.join(lib_dir, f"{name}.ll")
        has_non_native = False
        if os.path.exists(mchi_path):
            with open(mchi_path, encoding='utf-8') as f:
                for line in f:
                    line = line.strip()
                    if line == "// mocha-lib-type: compiled":
                        has_non_native = True
                        break
                    if line.startswith("function ") and " native " not in line:
                        has_non_native = True
                        break
                    if line.startswith("extend "):
                        has_non_native = True
                        break
        else:
            has_non_native = True
        if os.path.exists(mchi_path):
            with open(mchi_path, encoding='utf-8') as f:
                for line in f:
                    line = line.strip()
                    if line.startswith("class ") and line.endswith(";") and " function " not in line:
                        class_name = line[6:-1].strip()
                        if class_name not in class_decls:
                            class_decls.append(class_name)
                    if line.startswith("// mocha-lib-deps:"):
                        for dep in line.replace("// mocha-lib-deps:", "").strip().split(","):
                            collect_dep_objects(dep.strip(), lib_dir, link_objects)
        if has_non_native:
            if obj_path not in link_objects:
                if os.path.exists(obj_path):
                    link_objects.append(obj_path)
                    print(f"  📦 Linking lib: {name}")
                elif os.path.exists(ll_path):
                    print(f"  🔧 Compiling lib from .ll: {name}...")
                    lib_target, lib_sysroot = get_clang_flags()
                    lib_cmd = [str(CLANG_PATH), "-c", ll_path, "-o", obj_path, "-target", lib_target]
                    if lib_sysroot:
                        lib_cmd += ["--sysroot", lib_sysroot]
                    result = subprocess.run(lib_cmd, capture_output=True, text=True, encoding='utf-8')
                    if result.returncode != 0:
                        print(f"  ❌ Failed to compile lib {name}:\n{result.stderr}")
                    else:
                        link_objects.append(obj_path)
                        print(f"  ✅ Compiled and linking: {name}")
                else:
                    print(f"  ⚠️  Library '{name}' not found in {lib_dir}/")
                    print(f"      Run: mocha --lib lib/{name}.mch")
        else:
            native_libs.add(name)
            print(f"  📦 Native lib (no .o needed): {name}")
    return link_objects, native_libs, class_decls


def needs_recompile(src: str, obj: str) -> bool:
    if not os.path.exists(src):
        raise FileNotFoundError(f"Source file not found: {src}")
    if not os.path.exists(obj):
        return True
    obj_mtime = os.path.getmtime(obj)
    if os.path.getmtime(src) > obj_mtime:
        return True
    # Also check if compiler itself changed
    compiler_files = [
        os.path.join(SCRIPT_DIR, "mocha_codegen.py"),
        os.path.join(SCRIPT_DIR, "mocha_typeChecker.py"),
        os.path.join(SCRIPT_DIR, "mocha_compile.py"),
        os.path.join(SCRIPT_DIR, "mocha_parser.py"),
        os.path.join(SCRIPT_DIR, "mocha_lexer.py"),
        os.path.join(SCRIPT_DIR, "mocha_ast.py"),
    ]
    return any(os.path.getmtime(cf) > obj_mtime for cf in compiler_files)

# ============================================================
# MAIN COMPILER
# ============================================================

def _selfhosted_ir(source_file):
    exe = os.path.join(SCRIPT_DIR, "self_hosted", "codegen.exe" if IS_WINDOWS else "codegen")
    if not os.path.exists(exe):
        print(f"  ❌ self-hosted compiler not found: {exe}")
        sys.exit(1)
    out = source_file + ".ll"
    if os.path.exists(out):
        os.remove(out)
    print("  🧬 Using the self-hosted code generator")
    r = subprocess.run([exe, source_file], capture_output=True, text=True, encoding="utf-8", errors="replace")
    if not os.path.exists(out):
        errs = [l.strip() for l in ((r.stdout or "") + "\n" + (r.stderr or "")).splitlines() if "MochaTypeError" in l]
        if errs:
            print("  ❌ Type errors found:\n")
            for e in errs:
                print(f"     {e}")
        else:
            print((r.stdout or "")[-1500:])
            print((r.stderr or "")[-1500:])
        sys.exit(1)
    with open(out, encoding="utf-8") as f:
        ir = f.read()
    os.remove(out)
    return ir


def compile_mocha(source_file: str, output_name: str = "a.out", debug: bool = False, check_only: bool = False, wasm_exports=None) -> bool:
    import time
    start = time.time()

    print(f"🔥 Mocha Compiler v1.9")
    print(f"📄 Compiling: {source_file}\n")

    if not source_file.endswith('.mch'):
        print("⚠️  Warning: Mocha files should use the .mch extension\n")

    if not os.path.isfile(source_file):
        print(f"❌ Could not find '{source_file}'.")
        print("   Check the file name and that you're in the right folder.")
        return False

    """
    with open(source_file, 'rb') as f:
        raw = f.read(512)
        if b'\x00' in raw:
            print("❌ Cannot compile binary file — source code must be plain text")
            return False
    """
            
    with open(source_file, 'r', encoding='utf-8') as f:
        source = f.read()
    
    # ── FFI detection (source or lib level, for compile-time flags) ──
    needs_lua  = 'mocha_lua_'  in source or '"mocha-lua"'  in source
    needs_wren = 'mocha_wren_' in source or '"mocha-wren"' in source
    needs_zig  = 'mocha_zig_'  in source or '"mocha-zig"'  in source

    user_native = parse_native_decls(source, source_file)
    user_native_libs = []
    user_native_cpp = []
    user_native_tail = []
    user_native_inc = []
    user_native_ldflags = []
    for _p in user_native:
        if _p.startswith("-I"):
            user_native_inc.append(_p[2:])
            continue
        if _p.startswith("-L") or _p.startswith("-l"):
            user_native_ldflags.append(_p)
            print(f"  🔗 Native ({_p})", flush=True)
            continue
        if _p.startswith("@"):
            _short = _p.lower()
            if _short not in ("@fortran", "@pthread"):
                print(f"  ❌ mocha-native: unknown shorthand '{_p}' (known: @fortran, @pthread)")
                return False
            if not IS_WINDOWS or not MINGW_GCC:
                print(f"  ❌ mocha-native: {_p} is only supported on Windows (mingw) for now.")
                return False
            _root = os.path.dirname(os.path.dirname(MINGW_GCC))
            _pth = os.path.join(_root, "x86_64-w64-mingw32", "lib", "libwinpthread.a")
            if _short == "@fortran":
                _wanted = [os.path.join(_root, "lib", "libgfortran.a"),
                           os.path.join(_root, "lib", "libquadmath.a"), _pth]
            else:
                _wanted = [_pth]
            for _f in _wanted:
                if not os.path.exists(_f):
                    print(f"  ❌ mocha-native: {_p} needs {_f}, but it does not exist.")
                    return False
                if _f not in user_native_tail:
                    user_native_tail.append(_f)
                    print(f"  🔗 Native ({_p}): {_f}", flush=True)
            continue
        if not os.path.exists(_p):
            print(f"  ❌ mocha-native file not found: {_p}")
            return False
        _ext = os.path.splitext(_p)[1].lower()
        if _ext in (".a", ".lib", ".o", ".obj"):
            user_native_libs.append(_p)
            print(f"  🔗 Native: {_p}", flush=True)
        elif _ext in (".c", ".cpp", ".cc", ".cxx"):
            user_native_cpp.append(_p)
            print(f"  🔗 Native ({'C' if _ext == '.c' else 'C++'}): {_p}", flush=True)
        else:
            print(f"  ❌ mocha-native: '{_ext}' files are not supported yet ({_p})")
            return False

    # FASTPATH: self-hosted front end (no Python lexer/parser/type checker)
    if globals().get("SELF_HOSTED") and not check_only and not debug:
        exe = os.path.join(SCRIPT_DIR, "self_hosted", "codegen.exe" if IS_WINDOWS else "codegen")
        if not os.path.exists(exe):
            print(f"  ❌ self-hosted compiler not found: {exe}")
            sys.exit(1)
        print("  🧬 Self-hosted front end: lex, parse, type check, code generation")
        src_abs = os.path.abspath(source_file)
        for _x in (src_abs + ".ll", src_abs + ".libs"):
            if os.path.exists(_x):
                os.remove(_x)
        r = subprocess.run([exe, src_abs], capture_output=True, text=True, encoding="utf-8", errors="replace", cwd=os.path.join(SCRIPT_DIR, "self_hosted"))
        if not os.path.exists(src_abs + ".ll"):
            errs = [l.strip() for l in ((r.stdout or "") + "\n" + (r.stderr or "")).splitlines() if "MochaTypeError" in l]
            if errs:
                print("  ❌ Type errors found:\n")
                for e in errs:
                    print(f"     {e}")
                return False
            print((r.stdout or "")[-1500:])
            print((r.stderr or "")[-1500:])
            sys.exit(1)
        names = []
        if os.path.exists(src_abs + ".libs"):
            names = [l.strip() for l in open(src_abs + ".libs", encoding="utf-8") if l.strip()]
            os.remove(src_abs + ".libs")
        print("Step 2.5: Resolving imports...")
        link_objects, native_libs, class_decls = resolve_libs(names, LIB_DIR)
        if link_objects:
            print(f"  ✅ {len(link_objects)} lib(s) resolved\n")
        with open(src_abs + ".ll", encoding="utf-8") as f:
            llvm_ir = f.read()
        os.remove(src_abs + ".ll")
        ll_file = f"{output_name}.ll"
        with open(ll_file, 'w', encoding='utf-8') as f:
            f.write(llvm_ir)
        print(f"  ✅ Generated {ll_file}\n")
    else:
        print("Step 1: Lexing...")
        try:
            tokens = Lexer(source).tokenise()
        except MochaLexError as e:
            print(f"  ❌ {e}")
            sys.exit(1)
        print(f"  ✅ {len(tokens)} tokens\n")

        print("Step 2: Parsing...")
        try:
            ast = Parser(tokens).parse()
        except MochaParseError as e:
            print(f"  ❌ {e}")
            sys.exit(1)
        print(f"  ✅ AST generated\n")

        # Debug mode — dump tokens and AST
        if debug:
            from mocha_debug import print_tokens, print_ast
            print("\n=== DEBUG: TOKEN STREAM ===", file=sys.stderr)
            print_tokens(tokens, stream=sys.stderr)
            print("\n=== DEBUG: AST ===", file=sys.stderr)
            print_ast(ast, stream=sys.stderr)
            print("=== END DEBUG ===\n", file=sys.stderr)

        print("Step 2.5: Resolving imports...")
        link_objects, native_libs, class_decls, injected_stmts = resolve_imports(ast, LIB_DIR, current_file=source_file)
        ast.statements = injected_stmts + ast.statements

        if link_objects or injected_stmts:
            if link_objects:
                print(f"  ✅ {len(link_objects)} lib(s) resolved\n")
            # sibling imports already printed individually inside resolve_imports
        else:
            print(f"  ✅ No imports\n")

        print()

        print("Step 3: Type Checking...")
        type_checker = TypeChecker()

        for node in ast.statements:
            if isinstance(node, ImportStmt):
                if node.source.startswith("./") or node.source.startswith("../"):
                    continue  # sibling file, already merged into AST
                alias = node.alias if node.alias else node.module
                load_lib_manifest(node.source, LIB_DIR, type_checker, alias)
                if node.imports is not None:
                    load_lib_manifest(node.source, LIB_DIR, type_checker, None)
                    # from "x" import * — also register under bare names (no alias)
                    # so sin() works directly without MochaMath.sin() prefix

        errors = [] if (globals().get("SELF_HOSTED") and not check_only) else type_checker.check(ast)  # SELFHOSTED_CHECK: codegen.exe type-checks in Step 4
        if errors:
            print(f"  ❌ Type errors found:\n")
            for e in errors:
                print(f"     {e}")
            return False
        print(f"  ✅ Type check passed\n")

        # LSP check-only mode: stop here, no codegen or clang needed
        if check_only:
            return True

        print("Step 4: Code Generation...")
        codegen = CodeGen(source_file=source_file)

        for node in ast.statements:
            if isinstance(node, ImportStmt):
                alias = node.alias if node.alias else node.module
                register_lib_in_codegen(node.source, LIB_DIR, codegen, alias,
                                        is_native=(node.source in native_libs))
                if node.imports is not None:
                    # from "x" import * — also register under bare names (no alias)
                    # so sin() works directly without MochaMath.sin() prefix
                    register_lib_in_codegen(node.source, LIB_DIR, codegen, None,
                                            is_native=(node.source in native_libs))

        for class_name in class_decls:
            if " " in class_name:
                continue
            # remove any existing opaque definition first
            existing = [d for d in codegen.type_declarations if d.startswith(f"%struct.{class_name} ")]
            for e in existing:
                codegen.type_declarations.remove(e)
            
            if class_name in codegen.class_fields and codegen.class_fields[class_name]:
                fields = codegen.class_fields[class_name]
                llvm_fields = ", ".join(to_llvm_type(f[1]) for f in fields)
                struct_decl = f"%struct.{class_name} = type {{ {llvm_fields} }}"
                has_body = True
            else:
                struct_decl = f"%struct.{class_name} = type opaque"
                has_body = False

            codegen.type_declarations.append(struct_decl)

            if has_body:
                # RC: an imported class with fields is an RC-allocated Mocha object whose lib
                # defines Name_release, so user code treats it like a same-file class
                codegen.rc_classes.add(class_name)
                rel_decl = f"declare void @{class_name}_release(%struct.{class_name}*)"
                if rel_decl not in codegen.type_declarations:
                    codegen.type_declarations.append(rel_decl)

        try:
            llvm_ir = _selfhosted_ir(source_file) if globals().get("SELF_HOSTED") else codegen.generate(ast)
        except MochaCodeGenError as e:
            print(f"  ❌ {e}")
            sys.exit(1)

        ll_file = f"{output_name}.ll"
        with open(ll_file, 'w', encoding='utf-8') as f:
            f.write(llvm_ir)
        print(f"  ✅ Generated {ll_file}\n")

    # --- wasm --- build a .wasm instead of a native executable
    if wasm_exports is not None:
        from mocha_wasm import compile_wasm, auto_exports
        print("Step 5: Building WebAssembly...")
        if not ensure_zig():
            return False
        if not wasm_exports:
            wasm_exports, skipped = auto_exports(source)
            for s in skipped:
                print(f"  ℹ️  not exported (not plain numbers): {s}")
            if not wasm_exports:
                print("  ❌ No exportable functions found (need public functions with int/float/vast/bool parameters)")
                return False
        print(f"  📤 Exporting: {', '.join(wasm_exports)}")
        lib_lls = [os.path.splitext(o)[0] + ".ll" for o in link_objects]
        ok = compile_wasm(ll_file, f"{output_name}.wasm", wasm_exports, lib_lls,
                          zig_path=ZIG_PATH, zig_lib_dir=os.path.join(SCRIPT_DIR, "zig-lib"))
        if ok:
            from mocha_wasm import write_html, get_signatures
            sigs = get_signatures(source)
            page_sigs = {n: sigs[n] for n in wasm_exports if n in sigs}
            html_path = write_html(f"{output_name}.wasm", page_sigs)
            if html_path:
                print(f"  🌐 Wrote {html_path} (demo page)")
        return ok

    print("Step 5: Compiling to executable...")

    if not os.path.exists(RUNTIME_C):
        print(f"  ❌ Runtime not found: {RUNTIME_C}")
        return False

    assert CLANG_PATH is not None

    if IS_WINDOWS:
        assert MINGW_GCC is not None
        MINGW_SYSROOT = os.path.dirname(os.path.dirname(MINGW_GCC))
        CLANG_TARGET  = "x86_64-w64-mingw32"
    elif IS_MACOS:
        import platform
        MINGW_SYSROOT = None
        CLANG_TARGET  = "arm64-apple-darwin" if platform.machine() == "arm64" else "x86_64-apple-darwin"
    else:
        MINGW_SYSROOT = None
        CLANG_TARGET  = "x86_64-linux-gnu"
    
    clang_target, mingw_sysroot = get_clang_flags()
    def base_clang_flags():
        flags = ["-O2"] + native_flags() + ["-flto", "-target", clang_target, "-g"]
        if mingw_sysroot:
            flags += ["--sysroot", mingw_sysroot]
        return flags

    # Compile C runtime
    flag_file = RUNTIME_OBJ + ".flags"
    expected_sig = ("lua" if needs_lua else "") + ("_wren" if needs_wren else "") or "base"
    if os.path.exists(flag_file):
        with open(flag_file) as f:
            if f.read().strip() != expected_sig and os.path.exists(RUNTIME_OBJ):
                os.remove(RUNTIME_OBJ)  # flags changed — force recompile

    # A portable build and a native build must never share objects: if the mode changed, rebuild everything
    mode_file = RUNTIME_OBJ + ".mode"
    mode_now = "portable" if PORTABLE_BUILD else "native"
    old_mode = "native"      # objects made before this check existed were built native
    if os.path.exists(mode_file):
        with open(mode_file) as f:
            old_mode = f.read().strip()
    if old_mode != mode_now:
        for obj in (RUNTIME_OBJ, CPP_OBJ, SQLITE3_OBJ, WREN_OBJ, *glob.glob(os.path.join(SCRIPT_DIR, "build", "user_native_*.o"))):
            if os.path.exists(obj):
                os.remove(obj)
    with open(mode_file, 'w') as f:
        f.write(mode_now)

    if needs_recompile(RUNTIME_C, RUNTIME_OBJ):
        runtime_compile_cmd = [CLANG_PATH] + base_clang_flags() + ["-c", RUNTIME_C, "-o", RUNTIME_OBJ]
        if needs_lua:
            runtime_compile_cmd += [f"-I{LUA_INCLUDE}", "-DMOCHA_WITH_LUA"]
        if needs_wren:
            runtime_compile_cmd += [f"-I{WREN_INCLUDE}", "-DMOCHA_WITH_WREN"]
        result = subprocess.run(runtime_compile_cmd, capture_output=True, text=True, encoding='utf-8')
        if result.returncode != 0:
            print(f"  ❌ runtime compile failed:\n{result.stderr}")
            return False
        with open(flag_file, 'w') as f:
            f.write(expected_sig)
    else:
        print("  ⚡ runtime cached", flush=True)

    # Compile C++ file
    if os.path.exists(CPP_FILE):
        if needs_recompile(CPP_FILE, CPP_OBJ):
            clangpp = CLANG_PATH.replace("clang.exe", "clang++.exe") if IS_WINDOWS else CLANG_PATH.replace("clang", "clang++")
            result = subprocess.run(
                [clangpp] + base_clang_flags() + ["-c", CPP_FILE, "-o", CPP_OBJ],
                capture_output=True, text=True, encoding='utf-8'
            )
            if result.returncode != 0:
                print(f"  ❌ C++ compile failed:\n{result.stderr}")
                return False
        else:
            print("  ⚡ C++ cached", flush=True)

    # Compile user C++ files from // mocha-native: lines
    for _src in user_native_cpp:
        import hashlib
        _tag = hashlib.md5((_src.lower() + "|" + "|".join(user_native_inc).lower()).encode("utf-8")).hexdigest()[:10]
        os.makedirs(os.path.join(SCRIPT_DIR, "build"), exist_ok=True)
        _uobj = os.path.join(SCRIPT_DIR, "build", f"user_native_{_tag}.o")
        if needs_recompile(_src, _uobj):
            _is_c = _src.lower().endswith(".c")
            _cc = CLANG_PATH if _is_c else (CLANG_PATH.replace("clang.exe", "clang++.exe") if IS_WINDOWS else CLANG_PATH.replace("clang", "clang++"))
            result = subprocess.run(
                [_cc] + base_clang_flags() + [f"-I{_d}" for _d in user_native_inc] + ["-c", _src, "-o", _uobj],
                capture_output=True, text=True, encoding='utf-8'
            )
            if result.returncode != 0:
                print(f"  ❌ C++ compile failed ({_src}):\n{result.stderr}")
                return False
        else:
            print("  ⚡ user native source cached", flush=True)
        user_native_libs.append(_uobj)

    # Compile sqlite3
    if needs_recompile(SQLITE3_C, SQLITE3_OBJ):
        result = subprocess.run(
            [CLANG_PATH] + base_clang_flags() + ["-c", SQLITE3_C, "-o", SQLITE3_OBJ],
            capture_output=True, text=True, encoding='utf-8'
        )
        if result.returncode != 0:
            print(f"  ❌ sqlite3 compile failed:\n{result.stderr}")
            return False
    else:
        print("  ⚡ sqlite3 cached", flush=True)

    # Build Lua for macOS (the Linux library can't be used on a Mac)
    if needs_lua and IS_MACOS:
        if not ensure_lua_mac():
            return False
        
    # Compile Wren
    if needs_wren:
        if needs_recompile(WREN_C, WREN_OBJ):
            result = subprocess.run(
                [CLANG_PATH] + base_clang_flags() + ["-c", WREN_C, "-o", WREN_OBJ, f"-I{WREN_INCLUDE}"],
                capture_output=True, text=True, encoding='utf-8'
            )
            if result.returncode != 0:
                print(f"  ❌ wren compile failed:\n{result.stderr}")
                return False
        else:
            print("  ⚡ wren cached", flush=True)

    # Compile Zig
    zig_src = os.path.join(SCRIPT_DIR, "zig_ffi.zig")
    zig_out = os.path.join(SCRIPT_DIR, "zig_ffi.lib" if IS_WINDOWS else "libzig_ffi.a")
    if needs_zig and not ensure_zig():
        return False
    if needs_zig and needs_recompile(zig_src, zig_out):
        if IS_WINDOWS:
            zig_target = "x86_64-windows-gnu"
        elif IS_MACOS:
            import platform
            zig_target = "aarch64-macos-none" if platform.machine() == "arm64" else "x86_64-macos-none"
        else:
            zig_target = "x86_64-linux-gnu"
        result = subprocess.run(
            [ZIG_PATH, "build-lib", "zig_ffi.zig",
            "--zig-lib-dir", os.path.join(SCRIPT_DIR, "zig-lib"),
            "-target", zig_target,
            "-O", "ReleaseFast"],
            capture_output=True, text=True, encoding='utf-8',
            cwd=SCRIPT_DIR
        )
        if result.returncode != 0:
            print(f"  ❌ zig compile failed:\n{result.stderr}")
            return False
    elif needs_zig:
        print("  ⚡ zig cached", flush=True)

    # Compile IR to object file
    obj_file = f"{output_name}.o"
    result = subprocess.run(
        [CLANG_PATH] + base_clang_flags() + ["-c", ll_file, "-o", obj_file],
        capture_output=True, text=True, encoding='utf-8'
    )
    if result.returncode != 0:
        print(f"  ❌ clang failed:\n{result.stderr}")
        return False


    # Detect which FFI libs are actually needed
    with open(ll_file, 'r', encoding='utf-8') as f:
        ir_content = f.read()

    needs_rust = 'mocha_rust_' in ir_content
    needs_cpp  = 'mocha_cpp_'  in ir_content
    needs_zig  = 'mocha_zig_'  in ir_content
    needs_cuda = 'mocha_tensor_' in ir_content or 'mocha_cuda_' in ir_content
    needs_lua  = 'mocha_lua_'  in ir_content or '"mocha-lua"'  in source
    needs_wren = 'mocha_wren_' in ir_content or '"mocha-wren"' in source

    exe_file = f"{output_name}{EXE_EXT}"

    if needs_cuda:
        if user_native_libs or user_native_tail or user_native_ldflags:
            print("  ❌ // mocha-native: is not supported together with CUDA (mocha-neuron GPU) programs yet.")
            print("     The CUDA link path builds its own objects, so your native files would be ignored.")
            return False
        if IS_WINDOWS:
            # Windows CUDA path — MSVC COFF format required by nvcc
            msvc_bin  = os.path.dirname(MSVC_CL)
            cuda_env  = os.environ.copy()
            cuda_env["PATH"] = msvc_bin + os.pathsep + cuda_env["PATH"]

            # Recompile IR → MSVC COFF
            msvc_obj = f"{output_name}_msvc.obj"
            result = subprocess.run(
                [CLANG_PATH, "-O2", "-c", ll_file, "-o", msvc_obj,
                 "-target", "x86_64-pc-windows-msvc"],
                capture_output=True, text=True, encoding='utf-8'
            )
            if result.returncode != 0:
                print(f"  ❌ msvc IR compile failed:\n{result.stderr}")
                return False

            # Recompile runtime → MSVC COFF
            msvc_runtime_obj = os.path.join(SCRIPT_DIR, "mocha_runtime_msvc.obj")
            if needs_recompile(RUNTIME_C, msvc_runtime_obj):
                msvc_runtime_cmd = [
                    CLANG_PATH, "-O2", "-c", RUNTIME_C, "-o", msvc_runtime_obj,
                    "-target", "x86_64-pc-windows-msvc",
                ]
                if needs_lua:
                    msvc_runtime_cmd += [f"-I{LUA_INCLUDE}", "-DMOCHA_WITH_LUA"]
                if needs_wren:
                    msvc_runtime_cmd += [f"-I{WREN_INCLUDE}", "-DMOCHA_WITH_WREN"]
                result = subprocess.run(msvc_runtime_cmd, capture_output=True, text=True, encoding='utf-8')
                if result.returncode != 0:
                    print(f"  ❌ msvc runtime compile failed:\n{result.stderr}")
                    return False

            # Recompile sqlite3 → MSVC COFF
            msvc_sqlite_obj = os.path.join(SCRIPT_DIR, "sqlite3_msvc.obj")
            if needs_recompile(SQLITE3_C, msvc_sqlite_obj):
                result = subprocess.run(
                    [CLANG_PATH, "-O2", "-c", SQLITE3_C, "-o", msvc_sqlite_obj,
                     "-target", "x86_64-pc-windows-msvc"],
                    capture_output=True, text=True, encoding='utf-8'
                )
                if result.returncode != 0:
                    print(f"  ❌ msvc sqlite3 compile failed:\n{result.stderr}")
                    return False

            # Recompile Wren → MSVC COFF
            if needs_wren:
                msvc_wren_obj = os.path.join(SCRIPT_DIR, "wren_msvc.obj")
                if needs_recompile(WREN_C, msvc_wren_obj):
                    result = subprocess.run(
                        [CLANG_PATH, "-O2", "-c", WREN_C, "-o", msvc_wren_obj,
                         "-target", "x86_64-pc-windows-msvc",
                         f"-I{WREN_INCLUDE}"],
                        capture_output=True, text=True, encoding='utf-8'
                    )
                    if result.returncode != 0:
                        print(f"  ❌ msvc wren compile failed:\n{result.stderr}")
                        return False

            # Recompile lib objects → MSVC COFF
            msvc_link_objects = []
            for obj in link_objects:
                msvc_obj_path = obj.replace(".o", "_msvc.obj")
                ll_path = obj.replace(".o", ".ll")
                if os.path.exists(ll_path):
                    if needs_recompile(ll_path, msvc_obj_path):
                        result = subprocess.run(
                            [CLANG_PATH, "-O2", "-c", ll_path, "-o", msvc_obj_path,
                            "-target", "x86_64-pc-windows-msvc"],
                            capture_output=True, text=True, encoding='utf-8'
                        )
                        if result.returncode != 0:
                            print(f"  ❌ msvc lib compile failed for {obj}:\n{result.stderr}")
                            return False
                else:
                    print(f"  ⚠️  No .ll for {obj}, using MinGW .o (may fail)")
                    msvc_obj_path = obj
                msvc_link_objects.append(msvc_obj_path)

            # Link with nvcc on Windows
            cuda_link_cmd = [
                NVCC_PATH, "-O2", "-arch=sm_86",
                msvc_obj, msvc_runtime_obj, msvc_sqlite_obj,
                CUDA_OBJ,
            ]
            if needs_wren:
                cuda_link_cmd.append(msvc_wren_obj)
            cuda_link_cmd += msvc_link_objects + [
                "-o", exe_file,
                "-Xlinker", "/MAP",
                f"-L{CUDA_LIB_DIR}",
                "-lcublas", "-lcudart",
                CLANG_RT_LIB,
            ]
            if needs_lua:
                cuda_link_cmd.append(LUA_MSVC_LIB)

            result = subprocess.run(cuda_link_cmd, capture_output=True, text=True,
                                    encoding='utf-8', env=cuda_env)
            if result.returncode != 0:
                print(f"  ❌ cuda linking failed:\n{result.stderr}\n{result.stdout}")
                return False

        else:
            # Linux/macOS CUDA path — ELF objects, no MSVC dance needed
            cuda_obj = f"{output_name}_cuda.o"
            result = subprocess.run(
                [CLANG_PATH] + base_clang_flags() + ["-c", ll_file, "-o", cuda_obj],
                capture_output=True, text=True, encoding='utf-8'
            )
            if result.returncode != 0:
                print(f"  ❌ cuda IR compile failed:\n{result.stderr}")
                return False

            cuda_link_cmd = [
                NVCC_PATH, "-O2", "-arch=sm_86",
                cuda_obj, RUNTIME_OBJ, SQLITE3_OBJ,
                CUDA_OBJ,
            ]
            if needs_wren:
                cuda_link_cmd.append(WREN_OBJ)
            cuda_link_cmd += link_objects + [
                "-o", exe_file,
                f"-L{CUDA_LIB_DIR}",
                "-lcublas", "-lcudart",
            ]
            if needs_lua:
                cuda_link_cmd.append(LUA_LIB)

            result = subprocess.run(cuda_link_cmd, capture_output=True, text=True,
                                    encoding='utf-8')
            if result.returncode != 0:
                print(f"  ❌ cuda linking failed:\n{result.stderr}\n{result.stdout}")
                return False

        print("  ⚡ Linked with CUDA")

    else:
        link_cmd = [
            CLANG_PATH, "-O2", *native_flags(), "-flto", "-fexceptions",
            obj_file, RUNTIME_OBJ, SQLITE3_OBJ,
        ]

        if needs_cpp:
            link_cmd.append(CPP_OBJ)

        link_cmd += link_objects + ["-o", exe_file]
        link_cmd += ["-target", CLANG_TARGET]

        if IS_WINDOWS:
            link_cmd += [
                "--sysroot", MINGW_SYSROOT,
                "-fuse-ld=lld",
                "-lm",
                "-lbcrypt",
            ]
        else:
            if sys.platform != "darwin":
                link_cmd.append("-fuse-ld=lld")
            link_cmd.append("-lm")

        if needs_lua:
            link_cmd.append(LUA_LIB)
        if needs_wren:
            link_cmd.append(WREN_OBJ)
        # The program's own native libs (// mocha-native:) go before the built-in
        # rust_ffi.a, so their symbols win over its older copies
        link_cmd += user_native_libs
        if needs_rust:
            link_cmd.append(RUST_LIB)
        if needs_rust and IS_WINDOWS:
            link_cmd += [
                "-lntdll",
                "-lws2_32",
                "-luserenv",
                "-ladvapi32",
                "-ldbghelp",
            ]
        if needs_zig:
            link_cmd.append(ZIG_LIB)
        for _p in user_native_tail:
            link_cmd.append(_p)
        link_cmd += user_native_ldflags
        if user_native_libs and IS_WINDOWS:
            link_cmd += ["-lntdll", "-lws2_32", "-luserenv", "-ladvapi32", "-ldbghelp"]

        if IS_WINDOWS:
            link_cmd += ["-lgcc_eh", "-lgcc"]
        

        result = subprocess.run(link_cmd, capture_output=True, text=True, encoding='utf-8')
        if result.returncode != 0:
            import re
            link_out = result.stderr + result.stdout
            missing = [n for n in re.findall(r'native\s+(\w+)\s*;', source)
                       if n in link_out and not n.startswith('mocha_zig_')]
            if missing:
                print("  ❌ Linking failed: Mocha couldn't find the code for these native functions:")
                for n in missing:
                    print(f"       • {n}")
                print()
                print("  💡 If these are Zig functions, the name after 'native' must start with")
                print("     'mocha_zig_' (that prefix is how Mocha knows to link Zig).")
                print("     Example:  function zig_add(a: int, b: int) -> int native mocha_zig_add;")
                print("     The Zig function needs the same name:  export fn mocha_zig_add(...)")
            else:
                print(f"  ❌ linking failed:\n{result.stderr}\n{result.stdout}")
            return False
        else:
            print(f"    ✅ Linking succeeded!")

    # Sign the executable
    print("  🔏 Signing executable...")
    sign_result = sign_executable(exe_file)
    if sign_result == "signed":
        print(f"  ✅ Signed with MochaLang certificate")
    elif sign_result == "no_cert":
        print(f"  ⚠️  MochaLang cert not found — run setup_cert.ps1 to create it")
    elif sign_result == "expired":
        print(f"  ⚠️  MochaLang cert expired — run setup_cert.ps1 to renew it")
    else:
        print(f"  ⚠️  Signing skipped due to powershell internal issue or you might be on Linux/Macintosh.")

    print(f"  ✅ Generated {exe_file}\n")
    print(f"🎉 Compilation successful!")
    print(f"▶  Run with: {exe_file}")

    elapsed = time.time() - start
    print(f"⏱  Compiled in {elapsed:.2f}s")

    return True

# ============================================================
# ENTRY POINT
# ============================================================

if __name__ == "__main__":
    # --- wasm --- `mocha wasm file.mch [function ...]` arrives here as: --wasm <src> <output-base> [function ...]
    if len(sys.argv) > 1 and sys.argv[1] == "--wasm":
        if len(sys.argv) < 4:
            print("Usage: mocha wasm <file.mch> [function ...]")
            sys.exit(1)
        ok = compile_mocha(sys.argv[2], sys.argv[3], wasm_exports=sys.argv[4:])
        sys.exit(0 if ok else 1)
        
    # Pull the option flags out of argv so the rest are file names 
    # for cleaner processing
    debug_mode  = "--debug"      in sys.argv
    check_only  = "--check-only" in sys.argv
    wasm_mode   = "--wasm"       in sys.argv     # --- wasm ---
    SELF_HOSTED = "--selfhosted" in sys.argv
    PORTABLE_BUILD = "--portable" in sys.argv    # leaves out -march=native, so the program runs on older CPUs
    if PORTABLE_BUILD:
        print("  🧳 Portable build: -march=native left out, the program will run on older CPUs too")
    wasm_exports = []                            # --- wasm ---
    argv = list(sys.argv)
    while "--export" in argv:                    # --- wasm ---
        j = argv.index("--export")
        wasm_exports.append(argv[j + 1])
        del argv[j:j + 2]
    args = [a for a in argv if a not in ("--debug", "--check-only", "--wasm", "--portable", "--selfhosted")]
    if wasm_mode and not wasm_exports:           # --- wasm ---
        print("Usage: mocha --wasm <file.mch> --export <function> [--export <function> ...]")
        sys.exit(1)
    
    if len(args) < 2:
        print("Usage: mocha <file.mch>")
        print("       mocha --lib <libfile.mch>")
        sys.exit(1)

    if args[1] == "--lib":
        if len(args) < 3:
            print("Usage: mocha --lib <libfile.mch>")
            sys.exit(1)
        success = compile_lib_with_deps(args[2])
        sys.exit(0 if success else 1)

    source_file = args[1]
    output_name = args[2] if len(args) > 2 else os.path.splitext(source_file)[0]
    success = compile_mocha(source_file, output_name, debug=debug_mode, check_only=check_only,
                             wasm_exports=wasm_exports if wasm_mode else None)
    sys.exit(0 if success else 1)