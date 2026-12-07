"""
   MochaMath v0.7 — Mocha Standard Math Library
   Save as: lib/mocha-math.mch
   Compile with: mocha libs math

   License: Mocha License v1.0 (see LICENSE)
"""
//FFI
local function c_print_err(msg: str) -> null native mocha_print_stderr;
local function c_exit(code: int) -> null native mocha_exit;
local function mocha_ext_float_cosec_ffi(x: float, mes: int) -> float native mocha_ext_float_cosec_impl;
local function mocha_ext_float_sec_ffi(x: float, mes: int) -> float native mocha_ext_float_sec_impl;
local function mocha_ext_float_cot_ffi(x: float, mes: int) -> float native mocha_ext_float_cot_impl;
local function mocha_ext_float_inv_cosec_ffi(x: float) -> Complex native mocha_ext_float_inv_cosec_impl;
local function mocha_ext_float_inv_sec_ffi(x: float) -> Complex native mocha_ext_float_inv_sec_impl;
local function mocha_ext_float_inv_cot_ffi(x: float) -> float native mocha_ext_float_inv_cot_impl;
local function mocha_ext_float_cosech_ffi(x: float) -> float native mocha_ext_float_cosech_c;
local function mocha_ext_float_sech_ffi(x: float) -> float native mocha_ext_float_sech_c;
local function mocha_ext_float_coth_ffi(x: float) -> float native mocha_ext_float_coth_c;
local function mocha_ext_float_inv_cosech_ffi(x: float) -> float native mocha_ext_float_inv_cosech_c;
local function mocha_ext_float_inv_sech_ffi(x: float) -> Complex native mocha_ext_float_inv_sech_c;
local function mocha_ext_float_inv_coth_ffi(x: float) -> float native mocha_ext_float_inv_coth_c;

// =============================================
// CONSTANTS
// =============================================

const PI: float = 3.14159265358979323846;
const E: float = 2.71828182845904523536;
const TAU: float = 6.28318530717958647692;
const PHI: float = 1.61803398874989484820;
const INF: float = 99999999999999999.0;

const DEG_TO_RAD: float = 0.017453292519943295;
const RAD_TO_DEG: float = 57.29577951308232;

const SPEED_OF_LIGHT: float = 2.99792458E8;
const AVOGADRO: float = 6.02214076E23;        // mol^-1

// Measurement units for trig functions
const RAD: int = 0;
const DEG: int = 1;

// =============================================
// ROUNDING — pure Mocha 🐶
// (This emojis indicates Pure non-C dependent Mocha code)
// =============================================

function abs(x: float) -> float {
    if (x < 0.0) {
        return x * -1.0;
    };
    return x;
};

function rdown(x: float) -> float {
    var truncated: float = float(int(x));
    if (x < 0.0 && truncated != x) {
        return truncated - 1.0;
    };
    return truncated;
};

function rup(x: float) -> float {
    var truncated: float = float(int(x));
    if (x > 0.0 && truncated != x) {
        return truncated + 1.0;
    };
    return truncated;
};

function round(x: float) -> float {
    if (x >= 0.0) {
        return rdown(x + 0.5);
    };
    return rup(x - 0.5);
};

~~ Round half to even (Banker's rounding). 
~~ If exactly 0.5, rounds to the nearest even integer to prevent statistical bias.
function round_even(x: float) -> float {
    if (x > 2147483646.0 || x < -2147483646.0) {
        c_print_err("MochaLibError (mocha-math): round_even input is out of 32-bit int range.");
        c_exit(2);
    };
    var is_neg: bool = false;
    var val: float = x;
    
    if (x < 0.0) {
        is_neg = true;
        val = abs(x);
    };

    var truncated: float = rdown(val);
    var frac: float = val - truncated;
    
    if (frac == 0.5) {
        // Check if the integer part is even
        if ((truncated / 2.0) == rdown(truncated / 2.0)) {
            // Truncated is even, so keep it (e.g., 2.5 -> 2.0)
            if (is_neg) { return -truncated; };
            return truncated;
        } else {
            // Truncated is odd, round to next even (e.g., 3.5 -> 4.0)
            if (is_neg) { return -(truncated + 1.0); };
            return truncated + 1.0;
        };
    };
    
    // If it's not exactly .5, just use your existing standard round
    return round(x);
};

// =============================================
// POWERS
// =============================================

~~Does rapid exponentiation but exp cannot be a decimal
function fast_pow(base: float, exp: int) -> float native mocha_math_fast_pow;

~~normal C's slow but exp handling as float pow. Manual guard inserted to prevent NaN
function c_pow(base: float, exp: float) -> float native mocha_math_c_pow;

~~To be used if a number is not purely real
function complex_pow(base: Complex, exp: float) -> Complex native mocha_math_complex_pow;

// =========================================================
// TRIG, ROOTS, LOGS, CALC, and LIMS — float extension methods
// mes=RAD for radians, mes=DEG for degrees
// =========================================================

extend float {
    function sin(mes: int) -> float native mocha_ext_float_sin;
    function cos(mes: int) -> float native mocha_ext_float_cos;
    function tan(mes: int) -> float native mocha_ext_float_tan;
    function inv_sin() -> Complex native mocha_ext_float_inv_sin;
    function inv_cos() -> Complex native mocha_ext_float_inv_cos;
    function inv_tan() -> float native mocha_ext_float_inv_tan;
    function sinh() -> float native mocha_ext_float_sinh;
    function cosh() -> float native mocha_ext_float_cosh;
    function tanh() -> float native mocha_ext_float_tanh;
    function inv_sinh() -> float native mocha_ext_float_inv_sinh;
    function inv_cosh() -> Complex native mocha_ext_float_inv_cosh;
    function inv_tanh() -> float native mocha_ext_float_inv_tanh;
    function sqrt() -> Complex native mocha_ext_float_sqrt;
    function cubrot() -> float native mocha_ext_float_cubrot;
    function log() -> Complex native mocha_ext_float_log;
    function log2() -> Complex native mocha_ext_float_log2;
    function log10() -> Complex native mocha_ext_float_log10;
    function derivative(f: lambda -> float) -> float native mocha_math_derivative;
    function limit(f: lambda -> float) -> float native mocha_math_limit;
    function erf() -> float native mocha_wrap_erf;
    function cosec(mes: int) -> float {
        return mocha_ext_float_cosec_ffi(this, mes);
    };
    function sec(mes: int) -> float {
        return mocha_ext_float_sec_ffi(this, mes);
    };
    function cot(mes: int) -> float {
        return mocha_ext_float_cot_ffi(this, mes);
    };
    function inv_cosec() -> Complex {
        return mocha_ext_float_inv_cosec_ffi(this);
    };
    function inv_sec() -> Complex {
        return mocha_ext_float_inv_sec_ffi(this);
    };
    function inv_cot() -> float {
        return mocha_ext_float_inv_cot_ffi(this);
    };
    function cosech() -> float {
        return mocha_ext_float_cosech_ffi(this);
    };
    function sech() -> float {
        return mocha_ext_float_sech_ffi(this);
    };
    function coth() -> float {
        return mocha_ext_float_coth_ffi(this);
    };
    function inv_cosech() -> float {
        return mocha_ext_float_inv_cosech_ffi(this);
    };
    function inv_sech() -> Complex {
        return mocha_ext_float_inv_sech_ffi(this);
    };
    function inv_coth() -> float {
        return mocha_ext_float_inv_coth_ffi(this);
    };
};

"""
atan2(y, x) -> float
Two-argument arctangent (rad).
atan2(-0.0, x) with x < 0 returns π not *-π*. Different from C and IEEE 754
"""
function atan2(y: float, x: float) -> float {
    if (x > 0.0) {
        return (y / x).inv_tan();
    };
    if (x < 0.0 && y >= 0.0) {
        return (y / x).inv_tan() + PI;
    };
    if (x < 0.0 && y < 0.0) {
        return (y / x).inv_tan() - PI;
    };
    if (x == 0.0 && y > 0.0) {
        return PI / 2.0;
    };
    if (x == 0.0 && y < 0.0) {
        return -(PI / 2.0);
    };
    return 0.0;
};

~~ integral needs a and b — standalone function
function integral(f: lambda -> float, a: float, b: float) -> float native mocha_math_integral;

~~ limit at infinity — no point needed
function limit_inf(f: lambda -> float) -> float native mocha_math_limit_inf;

~~ Seeded pseudo-random numbers (SplitMix64). Same seed gives the same sequence on every platform. Not cryptographic.
~~ rand_int / rand_vast include both ends; rand_float returns min <= x < max. If max < min they are swapped.
function rand_int(min: int, max: int) -> int native mocha_rand_int;
function rand_vast(min: vast, max: vast) -> vast native mocha_rand_vast;
function rand_float(min: float, max: float) -> float native mocha_rand_float;
function rand_seed(seed: int) -> null native mocha_rand_seed;

~~ ── Cryptographic RNG — OS entropy source (BCrypt/getrandom/getentropy) ──
function crypto_rand_int(min: int, max: int) -> int native mocha_bcrypt_rand_int;
function crypto_rand_vast(min: vast, max: vast) -> vast native mocha_bcrypt_rand_vast;
function crypto_rand_float(min: float, max: float) -> float native mocha_bcrypt_rand_float;
function crypto_rand_unit() -> float native mocha_bcrypt_rand_unit;
function crypto_rand_ints(min: int, max: int, count: int) -> str native mocha_bcrypt_rand_ints;
function crypto_rand_bool() -> bool native mocha_bcrypt_rand_bool;
function crypto_rand_seed() -> int native mocha_bcrypt_rand_seed;