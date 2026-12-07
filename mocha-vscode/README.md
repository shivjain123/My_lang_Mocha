# Mocha Language

Language support for [Mocha](https://github.com/shivjain123/My_lang_Mocha),
a compiled, statically-typed language for scientific computing.
It recognises `.mch` and `.mchi` files.

Requires VS Code 1.91 or newer.

## What you get

* **Syntax highlighting** for the whole language, including doc comments
  (`~~`), block comments (`"""`), format strings (`$name`, `$0|2f`), tags
  and tuples
* **23 snippets**: type the prefix and press Tab
* **Editor behaviour**: automatic closing of `{ [ ( "` and `"""`, comment
  toggling, and indentation after `{`. `<` does not close automatically,
  because it is also the less-than operator.
* **Language server** (optional): diagnostics, go-to-definition and
  signature help

Highlighting, snippets and bracket handling work on their own. Only the
language server needs the setup below.

## Language server setup

The language server is `mocha_lsp.py`, which is part of the Mocha
repository. You need Python and a clone of the repository.

1. Open **Settings** and search for `mocha`.
2. Set **Mocha: Install Path** to the full path of `mocha_lsp.py`, for
   example `C:\path\to\mocha_lsp.py`.
3. If your Python is not called `python`, set **Mocha: Python Path** (for
   example `python3`, `py`, or the path of a virtual environment).

| Setting | Default | Meaning |
|---|---|---|
| `mocha.installPath` | (empty) | Path to `mocha_lsp.py` |
| `mocha.pythonPath` | `python` | The Python that runs the server |

If `mocha.installPath` is empty, the extension shows a message and does not
start the server. Highlighting and snippets still work.

## Snippets

| Prefix | Inserts |
|---|---|
| `fn` | Function declaration |
| `entry` | Entry point: `function main(didLoad) -> null` |
| `cls` | Class with a field and a constructor |
| `if`, `ife` | `if` and `if` / `else` |
| `match` | `match` with `case` and `default` |
| `for`, `foreach` | C-style loop and `for each` loop |
| `while` | `while` loop |
| `var`, `const` | Variable and constant declarations |
| `lam` | Lambda expression |
| `native` | Native (FFI) function declaration |
| `importall` | `from "mocha-math" import *;` |
| `importas` | Named import |
| `print` | `print("Hello", newLine=true);` |
| `arr`, `dict`, `set` | Array, dict and set declarations |
| `extend` | Extension method block |
| `symdiff` | Symbolic differentiation with mocha-SymCha |
| `iface` | Interface declaration |
| `tag` | Tag (enum) declaration |

## Colours

The extension names the scopes, and your colour theme decides the colours.
To colour Mocha's tags and functions yourself, add `tokenColorCustomizations`
to your settings. The grammar's own suggestion is light blue for the `tag`
keyword, gold for tag names and variants, and yellow for function names.

## Licence

Mocha, including this extension, is licensed under the Mocha License v1.0.
See the `LICENSE` file.