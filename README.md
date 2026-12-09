# ☕ Mocha

**Failures are loud, never silent.**

Mocha is a compiled, statically-typed language for scientific computing.
It turns your program into native code through LLVM IR and Clang, so there
is no interpreter and no JIT warm-up. It comes with 24 libraries (maths,
statistics, machine learning, chemistry, geology, astronomy and more), a
reference-counted runtime, and a CUDA backend.

Mocha is the Mocha that Brendan Eich himself named. Welcome back.

Mocha is **free to use and not for sale**. See [License](#-license).
It is **source-available**, also called as **fair-source**.

> **Status:** Mocha is under active development. Syntax and libraries can
> still change between versions.

> **Documentation:** the full language reference is the
> [Mocha specification (v1.9)](Specs%20of%20Mocha/Mocha_spec_v1.9.docx).

## ✨ A first look

```mocha
function main(didLoad, name: str, count: int = 3) -> null {
    for (var i: int = 0; i < count; i++) {
        print("Hello, $0! (round $1)".format(name, i + 1), newLine=true);
    };
};
```

* Per file, only 1 and atleast 1 entry function is required. The entry function can be named anything, but the first parameter must be **`didLoad`**.
* Parameters after `didLoad` are command-line arguments. A default value
  makes one optional.
* Every statement ends with a **semicolon**, and so does every closing
  brace: `};`. In Mocha the semicolon is part of the structure of the
  language, not a matter of style.
* Nothing is converted behind your back. A mistake stops the program with
  a clear message, at compile time or at run time.

## 🚀 Install

Mocha runs from a clone of this repository. A packaged installer is
planned for a later release.

**You need:**

* Git
* Python 3.8 or newer
* LLVM, which provides Clang (tested with LLVM 21). Install it yourself:
  * Windows: `winget install LLVM.LLVM`
  * macOS: `xcode-select --install`
  * Linux: `sudo apt install clang lld` (or your distribution's package
    manager)
  * or download it from https://llvm.org/releases/
* Windows, Linux or macOS. Every push is checked on macOS automatically,
  and Mocha has also been run on Linux.

**Steps:**

```
git clone https://github.com/shivjain123/My_lang_Mocha.git
cd My_lang_Mocha
```

Add the folder to your `PATH`, so that the `mocha` command works from
anywhere (`mocha.bat` on Windows, the `mocha` script on Linux and macOS).
Then build the libraries once:

```
mocha libs
```

The first build of a program or library takes tens of seconds, because
the runtime is compiled once and cached. After that, a typical compile
takes one to two seconds.

## ▶️ Quick start

Save the example above as `hello.mch`, then:

```
mocha execute hello.mch Alice 2
```

This compiles the program, runs it, and passes `Alice` and `2` to it.
To build the executable without running it:

```
mocha hello.mch
./hello Alice 2          # hello.exe on Windows
```

| Command | What it does |
|---|---|
| `mocha execute <file.mch> [args...]` | Compile and run; the arguments go to the program |
| `mocha <file.mch>` | Compile only |
| `mocha repl` | Interactive prompt |
| `mocha doc <file.mch>` | Generate an HTML page from the `~~` doc comments |
| `mocha reverse <file.ll>` | Turn compiled LLVM IR back into Mocha source |
| `mocha wasm <file.mch>` / `mocha web <file.mch>` | Build for the browser (WebAssembly) |
| `mocha libs` | Rebuild the libraries |
| `mocha update` | Pull the latest compiler and libraries (needs a git clone) |
| `mocha help` | List every command |

Add `--portable` to leave out `-march=native`, so the program also runs
on older CPUs.

## 🧰 What you get

**The language**

* Static types: `int`, `float`, `bool`, `str`, `vast` (64-bit integer),
  `dict`, `set`, tuples, arrays and 2D arrays, complex numbers
* Classes with inheritance, interfaces, tags (enums), lambdas, and
  extension methods (`extend`)
* Named and default arguments
* `try` / `rescue` / `fail`
* Reference counting for every type, with block scoping and weak fields
  to prevent cycles
* Move-only class instances
* Calls into C, C++, Rust, Zig, Lua, Wren and SQLite
* A `didLoad` entry point with command-line arguments

**Exact decimal arithmetic.** Float arithmetic in the normal range runs on
128-bit fixed-point numbers scaled by 10¹² (about twelve decimal places),
which removes the usual IEEE 754 drift. Adding `0.1` ten million times
gives exactly `1000000.0`.

**Speed.** Measured with `-O3`, fib(40) takes 247 ms (Julia 231 ms), and a
2D-array benchmark of 100,000 elements takes 719 ms (Julia 739 ms). Rust,
Java and Node are faster on that second test. Mocha is competitive with
Julia, and it does not need a JIT warm-up.

**Libraries** (24, each loaded with `from "mocha-name" import *;`)

| Library | What it covers |
|---|---|
| `mocha-math` | Trigonometry, complex numbers, numerical tools |
| `mocha-matvec` | Vectors, matrices, SVD, eigenvalues |
| `mocha-blas` | Fast vector and matrix operations through BLAS |
| `mocha-SymCha` | Symbolic maths: derivatives, integrals, limits, series |
| `mocha-stats` | Statistics and probability distributions |
| `mocha-forge` | Machine learning: regression, trees, forests, SVM, k-means |
| `mocha-neuron` | Neural networks (CUDA), Hopfield networks, BERT, GRU |
| `mocha-processing` | Functional helpers (filter, map, reduce), scalers (standard, min-max, robust) and PCA |
| `mocha-ds` | Data structures: trees, graphs, heaps, queues |
| `mocha-string` | Strings, regular expressions, CSV, tokenizer |
| `mocha-ink` | Charts and plots (SVG) |
| `mocha-chem` | Chemistry |
| `mocha-bio` | Biomedical calculations |
| `mocha-geo` | Geology and hydrology |
| `mocha-meteoro` | Meteorology |
| `mocha-space` | Orbital mechanics and astronomy |
| `mocha-astro` | Astrological calculations |
| `mocha-society` | Anthropology and society indicators |
| `mocha-finance` | Finance |
| `mocha-stopwatch` | Timing |
| `mocha-lua`, `mocha-wren`, `mocha-sqlite` | Embedded Lua, Wren and SQLite |
| `mocha-ptr` | Raw array addresses for native code |

**Editor support.** Install **Mocha (.mch) Lang** for VS Code from the
[Marketplace](https://marketplace.visualstudio.com/items?itemName=shiv-jain.mocha-language)
(publisher `shiv-jain`). Syntax highlighting and 23 snippets work on their own. For
diagnostics, go-to-definition and signature help, set `mocha.installPath`
to the path of `mocha_lsp.py`, and `mocha.pythonPath` if your Python is
not called `python`.

## ⚠️ Known limits

* Lambdas that return `vast` are not supported. Use a regular function.
* Named arguments do not work on the built-in array, 2D array and `str`
  methods. The compiler stops with an error.
* `mocha-space` and `mocha-astro` cannot be imported into the same
  program, because their names clash.
* A program that uses `// mocha-native:` cannot also use `mocha-neuron`
  (CUDA).
* The CUDA backend on Windows currently expects CUDA 13.3, Visual Studio
  2022 and a GPU of the `sm_86` generation, at their default install
  paths.
* `mocha-ink` knows 20 named colours. Hex codes are not supported.
* `mocha update` needs Mocha to be a git clone, and git installed.
* The decompiler (`mocha reverse`) does not recover default values or
  named arguments.
* The compiler is written in Python. A self-hosted version is in
  progress, but the Python compiler is the one to use.

## 🌱 Origin and philosophy

Mocha is not a copy of Brendan's language, the JS/Node framework, or any other known framework.
It is not a web language.
It is a compiled, statically-typed, scientific computing language.

In 1995, Brendan Eich named his new language *Mocha* at Netscape. Before
it shipped, it was renamed LiveScript and then JavaScript. He built the
first version in ten days, to meet a browser release deadline. The name
Mocha was discarded. This language reclaims it.

Mocha is what CoffeeScript wanted to be — but CoffeeScript transpiled to JS and inherited its issues.

* Mocha is what a language can be when it is allowed one year, not ten
  days, and does not chase another language's syntax.
* It compiles to native code through LLVM IR and Clang, with no layer of
  another language underneath it, though with a C runtime.
* It shares the scientific focus of Julia, and it gets its speed from
  ahead-of-time compilation.
* It breaks backward compatibility where it must, in favour of easier
  syntax. It is strict like Rust, flexible like Swift, pragmatic like
  Kotlin, practical like Go, and cute like Lua.

Core principle: **failures are loud, never silent.**

## 🤝 Built with

Mocha stands on the work of other projects, and it would not exist without them.

* **Python** runs the compiler: the lexer, parser, type checker and code
  generator are written in it.
* **C** is the language of the runtime: strings, arrays, dictionaries,
  reference counting, exceptions and the C-side wrappers for the libraries.
* **LLVM and Clang** turn Mocha's LLVM IR into native machine code.
* **Zig** (`zig cc`) builds the WebAssembly output and the Zig FFI.
* **CUDA and cuBLAS** power the GPU backend of `mocha-neuron`.
* **Lua** (5.5.0), **Wren** (0.4.0) and **SQLite** (3.51.3) are embedded and
  shipped with Mocha.
* **C, C++, Rust, Zig, D, Fortran and Nim** can be linked into a Mocha
  program through `// mocha-native:`, so Mocha works as part of a larger
  ecosystem and not as an island.

Their licences are listed in [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).

## 📜 License

Mocha is licensed under the **Mocha License v1.0** (see [LICENSE](LICENSE)).

* **Free:** personal, educational, hobby, research and open projects, and
  commercial products that earn less than USD 1,000,000 in total revenue.
* **Credit:** keep the LICENSE and its Required Notice with every copy of
  Mocha, and credit every program built with it: *Built with Mocha by
  Shiv Jain (https://github.com/shivjain123/My_lang_Mocha)*.
* **Royalty:** a product that earns more than USD 1,000,000 owes 5% of the
  revenue above that amount.
* **Not for sale:** Mocha itself cannot be sold as a standalone product.

[COMMERCIAL.md](COMMERCIAL.md) explains this in plain words.
[THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) lists the licences of
the software that ships with Mocha (Lua, Wren, SQLite and Zig).

Code submitted to this repository is licensed to the author with the right
to relicense it, and the author decides what is merged.