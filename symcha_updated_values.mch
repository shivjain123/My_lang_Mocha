from "mocha-SymCha" import *;

function main(didLoad) -> null {
    var x: Expr = var_e("x");

    print("--- #1 fold guard ---", "\n");
    print("1/0 stays symbolic: ", sym_print(sym_simplify_full(div_e(num(1.0), num(0.0)))), "\n");   // 1/0

    print("--- #2 integral of 1/x ---", "\n");
    print("int 1/x 1..2: ", sym_integral(pow_e(x, num(-1.0)), "x", 1.0, 2.0), "\n");   // 0.6931

    print("--- #3 x^n ln(x) guard ---", "\n");
    print("int ln(x)/x 1..2: ", sym_integral(mul(pow_e(x, num(-1.0)), ln_e(x)), "x", 1.0, 2.0), "\n");   // 0.2402
    print("int x^0.5 ln(x) 1..2: ", sym_integral(mul(pow_e(x, num(0.5)), ln_e(x)), "x", 1.0, 2.0), "\n");   // 0.4943

    print("--- #6, #7, #12 hidden division in limits ---", "\n");
    print("lim sin(x)/x + 1: ", sym_limit(add(div_e(sin_e(x), x), num(1.0)), "x", 0.0), "\n");   // 2
    print("lim x * (1/x): ", sym_limit(mul(x, div_e(num(1.0), x)), "x", 0.0), "\n");   // 1
    print("lim sin(x) * x^-1 + 1: ", sym_limit(add(mul(sin_e(x), pow_e(x, num(-1.0))), num(1.0)), "x", 0.0), "\n");   // 2

    print("--- #10 negative base ---", "\n");
    print("(-2)^3 eval: ", sym_eval(pow_e(num(-2.0), num(3.0)), "x", 0.0), "\n");   // -8

    print("--- #11 lagrange (valid call) ---", "\n");
    var xs: float[3] = alloc float[3];
    var ys: float[3] = alloc float[3];
    xs[0] = 0.0; xs[1] = 1.0; xs[2] = 2.0;
    ys[0] = 1.0; ys[1] = 2.0; ys[2] = 5.0;
    print("lagrange: ", sym_print(sym_lagrange(xs, ys, 3, "x")), "\n");   // x² + 1

    print("--- #13 simpson fallback ---", "\n");
    print("int 2 sin(x^2) 0..1: ", sym_integral(mul(num(2.0), sin_e(pow_e(x, num(2.0)))), "x", 0.0, 1.0), "\n");   // 0.6205
    print("int sin(x^2) + x 0..1: ", sym_integral(add(sin_e(pow_e(x, num(2.0))), x), "x", 0.0, 1.0), "\n");   // 0.8103
    print("int x^2 + 1 0..1: ", sym_integral(add(pow_e(x, num(2.0)), num(1.0)), "x", 0.0, 1.0), "\n");   // 1.3333 (symbolic path)

    print("--- #14 negative exponent ---", "\n");
    print("2^-2 eval: ", sym_eval(pow_e(x, num(-2.0)), "x", 2.0), "\n");   // 0.25

    print("--- #17 x ln(x) at 0 ---", "\n");
    print("lim x ln(x): ", sym_limit(mul(x, ln_e(x)), "x", 0.0), "\n");   // 0
    print("lim ln(x) x: ", sym_limit(mul(ln_e(x), x), "x", 0.0), "\n");   // 0

    print("--- #18 ln of a negative ---", "\n");
    print("int 1/x -2..-1: ", sym_integral(pow_e(x, num(-1.0)), "x", -2.0, -1.0), "\n");   // -0.6931

    print("--- #19 0 * ln(0) ---", "\n");
    print("int ln(x) 0..1: ", sym_integral(ln_e(x), "x", 0.0, 1.0), "\n");   // -1

    print("--- #21 pole in lhopital ---", "\n");
    print("lim sin(x)/x^2 (warning expected): ", sym_limit(div_e(sin_e(x), pow_e(x, num(2.0))), "x", 0.0), "\n");   // about 0, with the disagree warning

    print("--- #22 print_antidv ---", "\n");
    print(sym_print_antidv(sin_e(pow_e(x, num(2.0))), "x"), "\n");   // no closed-form message
    print(sym_print_antidv(add(x, sin_e(pow_e(x, num(2.0)))), "x"), "\n");   // no closed-form message
    print(sym_print_antidv(num(3.0), "x"), "\n");   // 3x + C
    print(sym_print_antidv(sin_e(x), "x"), "\n");   // -cos(x) + C

    print("--- #23 laurent ---", "\n");
    print("laurent sin(x)/x: ", sym_print(sym_laurent(div_e(sin_e(x), x), "x", 3)), "\n");   // expansion starting at 1, no error
};