# Third-Party Licenses

Mocha is licensed under the Mocha License v1.0 (see LICENSE). It ships with the
following third-party software, each under its own license.

## Lua 5.5.0

Copyright (C) 1994-2025 Lua.org, PUC-Rio.

Permission is hereby granted, free of charge, to any person obtaining
a copy of this software and associated documentation files (the
"Software"), to deal in the Software without restriction, including
without limitation the rights to use, copy, modify, merge, publish,
distribute, sublicense, and/or sell copies of the Software, and to
permit persons to whom the Software is furnished to do so, subject to
the following conditions:

The above copyright notice and this permission notice shall be
included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,
TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

## Wren

MIT License

Copyright (c) 2013-2021 Robert Nystrom and Wren Contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## SQLite

The SQLite source is in the public domain. Its authors disclaim copyright
and offer this blessing instead of a legal notice: May you do good and not
evil. May you find forgiveness for yourself and forgive others. May you
share freely, never taking more than you give. Thanks to the SQLite
developers.

## Zig

The Zig toolchain is MIT licensed. The bundled libc and runtime pieces
under `zig-lib` (glibc, mingw-w64, WASI libc, libc++, libc++abi,
libunwind, libtsan) keep their own license files inside their folders,
which are left untouched.

## Credits

Mocha is built on the work of other projects. The ones above ship with
Mocha and are covered by their licences. The ones below are used to build and
run Mocha, but are not shipped with it. Users install them separately.

* **Python** runs the compiler: the lexer, parser, type checker and code
  generator.
* **C** is the language of the runtime: strings, arrays, dictionaries,
  reference counting, exceptions and the wrappers around the libraries.
* **LLVM and Clang** turn the LLVM IR that Mocha writes into native machine
  code.
* **Zig** (`zig cc`) builds Mocha's WebAssembly output and the Zig FFI.
* **CUDA and cuBLAS** power the GPU backend of `mocha-neuron`.
* **C, C++, Rust, D, Fortran and Nim** code can be linked into a Mocha
  program through `// mocha-native:`, so Mocha works as part of a larger
  ecosystem.

Lua, Wren and SQLite are embedded and shipped with Mocha. Their licences are
given in full above.