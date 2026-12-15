@echo off
setlocal enabledelayedexpansion

set MOCHA_DIR=%~dp0
set COMPILER=%MOCHA_DIR%mocha_compile.py
set REPL=%MOCHA_DIR%mocha_repl.py
set DOC=%MOCHA_DIR%mocha_doc.py
if exist "%MOCHA_DIR%python\python.exe" set "PATH=%MOCHA_DIR%python;%PATH%"

if "%1"=="" goto :show_help_noargs
if "%1"=="help" goto :show_help
if "%1"=="--help" goto :show_help
if "%1"=="-h" goto :show_help
goto :after_help

:show_help_noargs
call :print_help
exit /b 1

:show_help
call :print_help
exit /b 0

:print_help
echo Mocha Compiler CLI
echo.
echo Usage:
echo   mocha ^<file.mch^>                 Compile a file
echo   mocha ^<file.mch^> --debug         Compile with debug output
echo   mocha ^<file.mch^> --portable      Compile without -march=native, so it runs on older CPUs
echo   mocha execute ^<file.mch^> [args...]     Compile and run; the arguments go to the program
echo   mocha execute ^<file.mch^> [args...] --portable   Same, with a portable build
echo   mocha --lib ^<libfile.mch^>        Compile a library
echo   mocha doc ^<file.mch^>             Generate documentation
echo   mocha reverse ^<file.ll^> [-o out.mch] [--force]   Turn a compiled .ll back into Mocha source
echo   mocha repl                       Launch interactive REPL
echo   mocha wasm ^<file.mch^> [fn ...]   Build a WebAssembly module
echo   mocha help                       Show this message
echo   mocha serve [page.html] [port]   Open a wasm page in the browser
echo   mocha web ^<file.mch^> [fn ...]    Build as WebAssembly and open it in the browser
echo   mocha update                     Pull the latest compiler + libraries
echo   mocha libs [name ...]            Rebuild all libraries (or just the named ones)
echo   mocha libs --portable            Rebuild the libraries without -march=native
exit /b

:after_help

if "%1"=="update" (
    python "%MOCHA_DIR%mocha_update.py" update
    exit /b
)

python "%MOCHA_DIR%mocha_update.py" check

if "%1"=="libs" (
    python "%MOCHA_DIR%mocha_libs.py" %2 %3 %4 %5 %6 %7 %8 %9
    exit /b
)

if "%1"=="repl" (
    python "%REPL%"
    exit /b
)

if "%1"=="reverse" (
    python "%MOCHA_DIR%mocha_reverse.py" "%~2" "%~3" "%~4" "%~5" "%~6"
    exit /b
)

if "%1"=="doc" (
    python "%DOC%" "%~f2"
    exit /b
)

if "%1"=="execute" goto :do_execute
goto :after_execute

:do_execute
set EXEFILE=%~f2
set EXENAME=%~n2
set EXECFLAGS=
set PROGARGS=
shift
shift
:exec_args
if "%~1"=="" goto :exec_run
if "%~1"=="--portable" (
    set EXECFLAGS=!EXECFLAGS! --portable
) else if "%~1"=="--selfhosted" (
    set EXECFLAGS=!EXECFLAGS! --selfhosted
) else (
    set PROGARGS=!PROGARGS! "%~1"
)
shift
goto :exec_args
:exec_run
python "%COMPILER%" "%EXEFILE%" "%CD%\%EXENAME%" !EXECFLAGS!
if not !errorlevel!==0 exit /b !errorlevel!
"%CD%\%EXENAME%.exe" !PROGARGS!
set EXECEXIT=!errorlevel!
echo.
if !EXECEXIT!==0 (
    echo ✅ Execution Done.
) else (
    echo ❌ Execution failed ^(exit code !EXECEXIT!^)
)
exit /b !EXECEXIT!

:after_execute

if "%1"=="--lib" (
    python "%COMPILER%" --lib "%~f2"
    exit /b
)

if "%1"=="wasm" (
    if "%2"=="" (
        echo Usage: mocha wasm ^<file.mch^> [function ...]
        exit /b 1
    )
    python "%COMPILER%" --wasm "%~f2" "%~dpn2" %3 %4 %5 %6 %7 %8 %9
    exit /b
)

if "%1"=="serve" (
    if "%2"=="" (
        python "%MOCHA_DIR%mocha_serve.py"
    ) else (
        python "%MOCHA_DIR%mocha_serve.py" "%~f2" %3
    )
    exit /b
)

if "%1"=="web" (
    if "%2"=="" (
        echo Usage: mocha web ^<file.mch^> [function ...]
        exit /b 1
    )
    python "%COMPILER%" --wasm "%~f2" "%~dpn2" %3 %4 %5 %6 %7 %8 %9
    if !errorlevel!==0 python "%MOCHA_DIR%mocha_serve.py" "%~dpn2.html"
    exit /b !errorlevel!
)

if /i not "%~x1"==".mch" (
    echo Unknown command '%1'. Run 'mocha help' to see available commands.
    exit /b 1
)

set INPUT=%~f1
set OUTPUT=%~dpn1
set EXTRA_FLAGS=

if "%2"=="--debug" set EXTRA_FLAGS=!EXTRA_FLAGS! --debug
if "%3"=="--debug" set EXTRA_FLAGS=!EXTRA_FLAGS! --debug
if "%2"=="--portable" set EXTRA_FLAGS=!EXTRA_FLAGS! --portable
if "%3"=="--portable" set EXTRA_FLAGS=!EXTRA_FLAGS! --portable
if "%2"=="--selfhosted" set EXTRA_FLAGS=!EXTRA_FLAGS! --selfhosted
if "%3"=="--selfhosted" set EXTRA_FLAGS=!EXTRA_FLAGS! --selfhosted

python "%COMPILER%" "%INPUT%" "%OUTPUT%" !EXTRA_FLAGS!