// mocha-lib-deps: mocha-math

"""
mocha-SymCha v0.8 — Symbolic Mathematics Library for Mocha

Section 1: Expression Trees (Expr class, constructors such as num, var_e, add,
           sub, mul, div_e, pow_e, neg, and sin_e / cos_e / ln_e / exp_e etc.)
Section 2: Differentiation (sym_diff, sym_grad, sym_partial2)
Section 3: Printing (sym_print with precedence and Unicode superscripts)
Section 4: Simplification (sym_simplify, sym_simplify_full, sym_equal)
Section 5: Evaluation (sym_eval)
Section 6: Integration (sym_antidv indefinite, sym_integral definite)
Section 7: Limits (sym_limit with L'Hopital, numerical fallback)
Section 8: Series & Interpolation (sym_taylor, sym_laurent, sym_fourier,
           sym_chebyshev, sym_lagrange)
Section 9: Equation Solving (sym_solve, Newton-Raphson)

Notes: There is no parser; build expressions from the constructors, e.g.
add(pow_e(var_e("x"), num(2.0)), num(1.0)). Trig functions work in radians.
sym_diff simplifies its result, and sym_print_antidv adds " + C". The
simplifier is rule-based, not a full CAS, and its log rules assume positive
arguments (ln(x^2) becomes 2*ln(x)). Integration covers sums, constant
multiples, linear chains of the basic functions, and x^n times sin, cos, exp
or ln by parts (up to degree 2, any degree for ln); anything else makes
sym_integral fall back to Simpson's rule. sym_limit tries direct evaluation,
then L'Hopital (5 rounds), then a numerical estimate. sym_solve returns one
root near the starting guess. Unsupported expression kinds stop sym_eval with an error.
sym_print_antidv prints a "no closed-form antiderivative" message instead of
an antiderivative when any part of the integrand is unsupported; use
sym_integral for a numerical value in that case. sym_laurent handles f(x)/x^n
with a whole n of 1 or more and a single function on top (sin(x)/x works), but
a sum on top such as (1+x)/x stops with a pole error.

Part of the Mocha Scientific Library Ecosystem
License: Mocha License v1.0 (see LICENSE)

"""

local function c_print_err(msg: str) -> null native mocha_print_stderr;
local function c_exit(code: int) -> null native mocha_exit;
// =============================================
// NODE KIND CONSTANTS
// =============================================

const NUM: int = 0;
const VAR: int = 1;
const ADD: int = 2;
const SUB: int = 3;
const MUL: int = 4;
const DIV: int = 5;
const POW: int = 6;
const NEG: int = 7;
const SIN: int = 8;
const COS: int = 9;
const LN:  int = 10;
const EXP: int = 11;
const TAN:  int = 12;
const INV_SIN: int = 13;
const INV_COS: int = 14;
const INV_TAN: int = 15;
const SINH: int = 16;
const COSH: int = 17;
const TANH: int = 18;

// =============================================
// EXPRESSION NODE
// =============================================

class Expr {
    var kind:  int;
    var value: float;
    var name:  str;
    var left:  Expr;
    var right: Expr;

    function constructor(kind: int, value: float, name: str, left: Expr, right: Expr) -> null {
        this.kind  = kind;
        this.value = value;
        this.name  = name;
        this.left  = left;
        this.right = right;
    };
};


// =============================================
// SMART CONSTRUCTORS
// =============================================

function num(v: float) -> Expr {
    return Expr(NUM, v, "", null, null);
};

function var_e(name: str) -> Expr {
    return Expr(VAR, 0.0, name, null, null);
};

function add(a: Expr, b: Expr) -> Expr {
    return Expr(ADD, 0.0, "", a, b);
};

function sub(a: Expr, b: Expr) -> Expr {
    return Expr(SUB, 0.0, "", a, b);
};

function mul(a: Expr, b: Expr) -> Expr {
    return Expr(MUL, 0.0, "", a, b);
};

function div_e(a: Expr, b: Expr) -> Expr {
    return Expr(DIV, 0.0, "", a, b);
};

function pow_e(base: Expr, exp: Expr) -> Expr {
    return Expr(POW, 0.0, "", base, exp);
};

function neg(a: Expr) -> Expr {
    return Expr(NEG, 0.0, "", a, null);
};

function sin_e(a: Expr) -> Expr {
    return Expr(SIN, 0.0, "", a, null);
};

function cos_e(a: Expr) -> Expr {
    return Expr(COS, 0.0, "", a, null);
};

function ln_e(a: Expr) -> Expr {
    return Expr(LN, 0.0, "", a, null);
};

function exp_e(a: Expr) -> Expr {
    return Expr(EXP, 0.0, "", a, null);
};

function tan_e(a: Expr) -> Expr {
    return Expr(TAN, 0.0, "", a, null);
};

function asin_e(a: Expr) -> Expr {
    return Expr(INV_SIN, 0.0, "", a, null);
};

function acos_e(a: Expr) -> Expr {
    return Expr(INV_COS, 0.0, "", a, null);
};

function atan_e(a: Expr) -> Expr {
    return Expr(INV_TAN, 0.0, "", a, null);
};

function sinh_e(a: Expr) -> Expr {
    return Expr(SINH, 0.0, "", a, null);
};

function cosh_e(a: Expr) -> Expr {
    return Expr(COSH, 0.0, "", a, null);
};

function tanh_e(a: Expr) -> Expr {
    return Expr(TANH, 0.0, "", a, null);
};

// =============================================
// SYMBOLIC DIFFERENTIATION
// sym_diff_pass(expr, "x") → d/dx of expr
// Rules: constant, variable, sum, product,
//        quotient, power, log diff, trig, ln, exp
// =============================================

local function sym_diff_pass(e: Expr, var_name: str) -> Expr {
    match(e.kind) {

        // d/dx(c) = 0
        case NUM: return num(0.0);

        // d/dx(x) = 1, d/dx(y) = 0
        case VAR:
            if (e.name == var_name) {
                return num(1.0);
            };
            return num(0.0);

        // d/dx(f + g) = f' + g'
        case ADD:
            return add(sym_diff(e.left, var_name), sym_diff(e.right, var_name));

        // d/dx(f - g) = f' - g'
        case SUB:
            return sub(sym_diff(e.left, var_name), sym_diff(e.right, var_name));

        // d/dx(f * g) = f'g + fg'  (product rule)
        case MUL:
            return add(
                mul(sym_diff(e.left, var_name), e.right),
                mul(e.left, sym_diff(e.right, var_name))
            );

        // d/dx(f / g) = (f'g - fg') / g²  (quotient rule)
        case DIV:
            return div_e(
                sub(
                    mul(sym_diff(e.left, var_name), e.right),
                    mul(e.left, sym_diff(e.right, var_name))
                ),
                mul(e.right, e.right)
            );

        // d/dx(f^n) = n*f^(n-1)*f'               (power rule, constant exponent)
        // d/dx(f^g) = f^g*(g'*ln(f) + g*f'/f)    (logarithmic diff, variable exponent)
        case POW:
            if (e.right.kind == NUM) {
                return mul(mul(e.right, pow_e(e.left, sub(e.right, num(1.0)))), sym_diff(e.left, var_name));
            };
            var ld_f: Expr = e.left;
            var ld_g: Expr = e.right;
            var ld_base: Expr = pow_e(ld_f, ld_g);
            var ld_fp: Expr = sym_diff(ld_f, var_name);
            var ld_gp: Expr = sym_diff(ld_g, var_name);
            var ld_term1: Expr = mul(ld_gp, ln_e(ld_f));
            var ld_term2: Expr = div_e(mul(ld_g, ld_fp), ld_f);
            var ld_result: Expr = mul(ld_base, add(ld_term1, ld_term2));
            return ld_result;

        // d/dx(-f) = -f'
        case NEG:
            return neg(sym_diff(e.left, var_name));

        // d/dx(sin(f)) = cos(f) * f'
        case SIN:
            return mul(cos_e(e.left), sym_diff(e.left, var_name));

        // d/dx(cos(f)) = -sin(f) * f'
        case COS:
            return neg(mul(sin_e(e.left), sym_diff(e.left, var_name)));

        // d/dx(ln(f)) = f' / f
        case LN:
            return div_e(sym_diff(e.left, var_name), e.left);

        // d/dx(e^f) = e^f * f'
        case EXP:
            return mul(exp_e(e.left), sym_diff(e.left, var_name));
        
        // d/dx(tan(f)) = f' / cos²(f)
        case TAN:
            return div_e(sym_diff(e.left, var_name), pow_e(cos_e(e.left), num(2.0)));

        // d/dx(asin(f)) = f' / sqrt(1 - f²)
        case INV_SIN:
            return div_e(
                sym_diff(e.left, var_name),
                pow_e(sub(num(1.0), pow_e(e.left, num(2.0))), num(0.5))
            );

        // d/dx(acos(f)) = -f' / sqrt(1 - f²)
        case INV_COS:
            return neg(div_e(
                sym_diff(e.left, var_name),
                pow_e(sub(num(1.0), pow_e(e.left, num(2.0))), num(0.5))
            ));

        // d/dx(atan(f)) = f' / (1 + f²)
        case INV_TAN:
            return div_e(
                sym_diff(e.left, var_name),
                add(num(1.0), pow_e(e.left, num(2.0)))
            );

        // d/dx(sinh(f)) = cosh(f) * f'
        case SINH:
            return mul(cosh_e(e.left), sym_diff(e.left, var_name));

        // d/dx(cosh(f)) = sinh(f) * f'
        case COSH:
            return mul(sinh_e(e.left), sym_diff(e.left, var_name));

        // d/dx(tanh(f)) = f' / cosh²(f)
        case TANH:
            return div_e(sym_diff(e.left, var_name), pow_e(cosh_e(e.left), num(2.0)));

        default: return num(0.0);
    };
};

function sym_grad(e: Expr, var1: str, var2: str) -> Expr[] {
    var result: Expr[2] = alloc Expr[2];
    result[0] = sym_diff(e, var1);
    result[1] = sym_diff(e, var2);
    return result;
};

function sym_partial2(e: Expr, var1: str, var2: str) -> Expr {
    return sym_diff(sym_diff(e, var1), var2);
};

// =============================================
// UNICODE SUPERSCRIPT HELPER
// Converts digit string to superscript Unicode
// e.g. "23" → "²³", "-1" → "⁻¹"
// Since Unicode only resolves 0-9 by default,
// I made a loop to compensate
// =============================================

local function to_superscript(s: str) -> str {
    var result: str = "";
    var i: int = 0;
    while (i < s.length) {
        var ch: str = s.charAt(i);
        if (ch == "0") { result = result + "⁰"; };
        if (ch == "1") { result = result + "¹"; };
        if (ch == "2") { result = result + "²"; };
        if (ch == "3") { result = result + "³"; };
        if (ch == "4") { result = result + "⁴"; };
        if (ch == "5") { result = result + "⁵"; };
        if (ch == "6") { result = result + "⁶"; };
        if (ch == "7") { result = result + "⁷"; };
        if (ch == "8") { result = result + "⁸"; };
        if (ch == "9") { result = result + "⁹"; };
        if (ch == "-") { result = result + "⁻"; };
        if (ch == "+") { result = result + "⁺"; };
        if (ch == "(") { result = result + "⁽"; };
        if (ch == ")") { result = result + "⁾"; };
        i = i + 1;
    };
    return result;
};

// =============================================
// PRECEDENCE HELPER
// Higher number = tighter binding
// =============================================
local function sym_precedence(e: Expr) -> int {
    if (e.kind == NUM) { return 5; };
    if (e.kind == VAR) { return 5; };
    if (e.kind == SIN) { return 5; };
    if (e.kind == COS) { return 5; };
    if (e.kind == LN)  { return 5; };
    if (e.kind == EXP) { return 5; };
    if (e.kind == TAN)  { return 5; };
    if (e.kind == INV_SIN) { return 5; };
    if (e.kind == INV_COS) { return 5; };
    if (e.kind == INV_TAN) { return 5; };
    if (e.kind == SINH) { return 5; };
    if (e.kind == COSH) { return 5; };
    if (e.kind == TANH) { return 5; };
    if (e.kind == POW) { return 4; };
    if (e.kind == MUL) { return 3; };
    if (e.kind == DIV) { return 3; };
    if (e.kind == NEG) { return 2; };
    if (e.kind == ADD) { return 1; };
    if (e.kind == SUB) { return 1; };
    return 0;
};

// Wrap in parens if child has lower precedence than parent
local function sym_print_parens(e: Expr, parent_prec: int) -> str {
    if (sym_precedence(e) < parent_prec) {
        return "(" + sym_print(e) + ")";
    };
    return sym_print(e);
};

// =============================================
// SYMBOLIC PRINT (precedence aware)
// sym_print(expr) → human readable Unicode string
// e.g. x^2 + 3x + 1, cos(x), 2^x·ln(2)
// =============================================
function sym_print(e: Expr) -> str {
    match(e.kind) {

        case NUM:
            if (e.value == float(int(e.value))) {
                return str(int(e.value));
            };
            return str(e.value);

        case VAR:
            return e.name;

        case ADD:
            // a + (negative_num * ...) → print as "a - b"
            if (e.right.kind == MUL && e.right.left.kind == NUM) {
                if (e.right.left.value < 0.0) {
                    var pos_node: Expr = mul(num(0.0 - e.right.left.value), e.right.right);
                    return sym_print(e.left) + " - " + sym_print(pos_node);
                };
            };
            // a + (-b) → print as "a - b"  
            if (e.right.kind == NEG) {
                return sym_print(e.left) + " - " + sym_print(e.right.left);
            };
            return sym_print(e.left) + " + " + sym_print(e.right);

        case SUB:
            // right side needs parens if ADD/SUB to avoid ambiguity
            var sub_l: str = sym_print(e.left);
            var sub_r: str = sym_print_parens(e.right, 2);
            return sub_l + " - " + sub_r;

        case MUL:
            var ml: str = sym_print_parens(e.left, 3);
            var mr: str = sym_print_parens(e.right, 3);
            // Eat · when left is NUM and right is VAR or POW (3x, 3x²)
            if (e.left.kind == NUM && (e.right.kind == VAR || e.right.kind == POW)) {
                return sym_print(e.left) + sym_print(e.right);
            };
            // Eat · when both VAR/POW (xy, x²y)
            if ((e.left.kind == VAR || e.left.kind == POW) && (e.right.kind == VAR || e.right.kind == POW)) {
                return ml + mr;
            };
            return ml + "·" + mr;

        case DIV:
            // left: a/b/c reads as (a/b)/c, fine. right: wrap MUL/DIV too, a/(b*c) and a/(b/c)
            var dl: str = sym_print_parens(e.left, 3);
            var dr: str = sym_print_parens(e.right, 3);
            if (e.right.kind == MUL || e.right.kind == DIV) {
                dr = "(" + dr + ")";
            };
            return dl + "/" + dr;

        case POW:
            // base needs parens if ADD/SUB/MUL/DIV
            var pb: str = sym_print_parens(e.left, 5);
            var pe: str = sym_print(e.right);
            if (e.right.kind == NUM && e.right.value == float(int(e.right.value))) {
                return pb + to_superscript(pe);
            };
            return pb + "^" + pe;

        case NEG:
            // inner needs parens if ADD/SUB
            var ni: str = sym_print_parens(e.left, 2);
            return "-" + ni;

        case SIN:
            return "sin(" + sym_print(e.left) + ")";

        case COS:
            return "cos(" + sym_print(e.left) + ")";

        case LN:
            return "ln(" + sym_print(e.left) + ")";

        case EXP:
            return "exp(" + sym_print(e.left) + ")";
        
        case TAN:
            return "tan(" + sym_print(e.left) + ")";

        case INV_SIN:
            return "asin(" + sym_print(e.left) + ")";

        case INV_COS:
            return "acos(" + sym_print(e.left) + ")";

        case INV_TAN:
            return "atan(" + sym_print(e.left) + ")";

        case SINH:
            return "sinh(" + sym_print(e.left) + ")";

        case COSH:
            return "cosh(" + sym_print(e.left) + ")";

        case TANH:
            return "tanh(" + sym_print(e.left) + ")";

        default: return "?";
    };
};


// =============================================
// SIMPLIFICATION HELPERS
// =============================================

local function is_num(e: Expr, v: float) -> bool {
    return e.kind == NUM && e.value == v;
};

local function is_zero(e: Expr) -> bool {
    return is_num(e, 0.0);
};

local function is_one(e: Expr) -> bool {
    return is_num(e, 1.0);
};


// =============================================
// SYMBOLIC SIMPLIFICATION
// sym_simplify(expr) → simplified expression
// Rules:
//   x + 0 = x,  0 + x = x
//   x - 0 = x,  0 - x = -x
//   x * 0 = 0,  x * 1 = x
//   x / 1 = x,  x / x = 1
//   x ^ 0 = 1,  x ^ 1 = x
//   -(-x) = x
//   constant folding for NUM op NUM
// =============================================

function sym_equal(a: Expr, b: Expr) -> bool {

    // POW x^1 == x
    if (a.kind == POW && is_one(a.right)) { return sym_equal(a.left, b); };
    if (b.kind == POW && is_one(b.right)) { return sym_equal(a, b.left); };

    // MUL 1*x == x
    if (a.kind == MUL && is_one(a.left))  { return sym_equal(a.right, b); };
    if (a.kind == MUL && is_one(a.right)) { return sym_equal(a.left, b); };
    if (b.kind == MUL && is_one(b.left))  { return sym_equal(a, b.right); };
    if (b.kind == MUL && is_one(b.right)) { return sym_equal(a, b.left); };

    // NEG(-(-x)) == x
    if (a.kind == NEG && a.left.kind == NEG) { return sym_equal(a.left.left, b); };
    if (b.kind == NEG && b.left.kind == NEG) { return sym_equal(a, b.left.left); };

    // SUB as ADD of NEG: a - b == a + (-b)
    if (a.kind == SUB && b.kind == ADD) {
        if (sym_equal(a.left, b.left) && b.right.kind == NEG) {
            return sym_equal(a.right, b.right.left);
        };
    };
    if (a.kind == ADD && b.kind == SUB) {
        if (sym_equal(a.left, b.left) && a.right.kind == NEG) {
            return sym_equal(a.right.left, b.right);
        };
    };

    if (a.kind != b.kind) { return false; };

    // NUM: compare values
    if (a.kind == NUM) { return a.value == b.value; };

    // VAR: compare names
    if (a.kind == VAR) { return a.name == b.name; };

    // Unary nodes
    if (a.kind == NEG || a.kind == SIN || a.kind == COS || a.kind == LN || a.kind == EXP ||
        a.kind == TAN || a.kind == INV_SIN || a.kind == INV_COS || a.kind == INV_TAN ||
        a.kind == SINH || a.kind == COSH || a.kind == TANH) {
        return sym_equal(a.left, b.left);
    };

    // Binary nodes — structural
    var structural: bool = sym_equal(a.left, b.left) && sym_equal(a.right, b.right);
    if (structural) { return true; };

    // Commutative check for ADD and MUL
    if (a.kind == ADD || a.kind == MUL) {
        if (sym_equal(a.left, b.right) && sym_equal(a.right, b.left)) {
            return true;
        };
    };

    // Associativity for ADD and MUL: (a+b)+c == a+(b+c)
    if (a.kind == ADD || a.kind == MUL) {
        if (a.left.kind == a.kind && b.right.kind == b.kind) {
            if (sym_equal(a.left.left, b.left) &&
                sym_equal(a.left.right, b.right.left) &&
                sym_equal(a.right, b.right.right)) {
                return true;
            };
        };
    };

    return false;
};

function sym_simplify(e: Expr) -> Expr {
    match(e.kind) {

        case NUM: return e;
        case VAR: return e;

        case ADD:
            var al: Expr = sym_simplify(e.left);
            var ar: Expr = sym_simplify(e.right);
            if (al.kind == NUM && ar.kind == NUM) { return num(al.value + ar.value); };
            if (is_zero(ar)) { return al; };
            if (is_zero(al)) { return ar; };
            // sin²(x) + cos²(x) → 1
            if (al.kind == POW && ar.kind == POW) {
                if (is_num(al.right, 2.0) && is_num(ar.right, 2.0)) {
                    if (al.left.kind == SIN && ar.left.kind == COS) {
                        if (sym_equal(al.left.left, ar.left.left)) {
                            return num(1.0);
                        };
                    };
                    if (al.left.kind == COS && ar.left.kind == SIN) {
                        if (sym_equal(al.left.left, ar.left.left)) {
                            return num(1.0);
                        };
                    };
                };
            };
            return add(al, ar);

        case SUB:
            var sl: Expr = sym_simplify(e.left);
            var sr: Expr = sym_simplify(e.right);
            if (sl.kind == NUM && sr.kind == NUM) { return num(sl.value - sr.value); };
            if (is_zero(sr)) { return sl; };
            if (is_zero(sl)) { return neg(sr); };
            if (sym_equal(sl, sr)) { return num(0.0); };
            // 1 - sin²(x) → cos²(x)
            if (is_one(sl) && sr.kind == POW && is_num(sr.right, 2.0) && sr.left.kind == SIN) {
                return pow_e(cos_e(sr.left.left), num(2.0));
            };
            // 1 - cos²(x) → sin²(x)
            if (is_one(sl) && sr.kind == POW && is_num(sr.right, 2.0) && sr.left.kind == COS) {
                return pow_e(sin_e(sr.left.left), num(2.0));
            };
            // sin²(x) - 1 → -cos²(x)
            if (sl.kind == POW && is_num(sl.right, 2.0) && sl.left.kind == SIN && is_one(sr)) {
                return neg(pow_e(cos_e(sl.left.left), num(2.0)));
            };
            // cos²(x) - 1 → -sin²(x)
            if (sl.kind == POW && is_num(sl.right, 2.0) && sl.left.kind == COS && is_one(sr)) {
                return neg(pow_e(sin_e(sl.left.left), num(2.0)));
            };
            return sub(sl, sr);

        case MUL:
            var ml: Expr = sym_simplify(e.left);
            var mr: Expr = sym_simplify(e.right);
            if (ml.kind == NUM && mr.kind == NUM) { return num(ml.value * mr.value); };
            if (is_zero(ml) || is_zero(mr)) { return num(0.0); };
            if (is_one(mr)) { return ml; };
            if (is_one(ml)) { return mr; };

            // f * (-1) → -f   and   f * (-g) → -(f*g)
            if (is_num(mr, -1.0)) { return neg(ml); };
            if (mr.kind == NEG) { return neg(mul(ml, mr.left)); };

            // (f / x^n) * x^n → f
            if (ml.kind == DIV && mr.kind == POW) {
                if (sym_equal(ml.right, mr)) {
                    return sym_simplify(ml.left);
                };
            };
            if (mr.kind == DIV && ml.kind == POW) {
                if (sym_equal(mr.right, ml)) {
                    return sym_simplify(mr.left);
                };
            };
            // (f / x) * x → f
            if (ml.kind == DIV && sym_equal(ml.right, mr)) {
                return sym_simplify(ml.left);
            };
            if (mr.kind == DIV && sym_equal(mr.right, ml)) {
                return sym_simplify(mr.left);
            };

            // x * x → x^2
            if (sym_equal(ml, mr)) {
                return pow_e(ml, num(2.0));
            };

            return mul(ml, mr);

        case DIV:
            var dl: Expr = sym_simplify(e.left);
            var dr: Expr = sym_simplify(e.right);
            if (dl.kind == NUM && dr.kind == NUM && dr.value != 0.0) { return num(dl.value / dr.value); };
            if (is_zero(dl)) { return num(0.0); };
            if (is_one(dr)) { return dl; };
            // f/f = 1
            if (sym_equal(dl, dr)) { return num(1.0); };
            // (a/b) / (c/d) → (a*d) / (b*c)
            if (dl.kind == DIV && dr.kind == DIV) {
                return sym_simplify(div_e(
                    mul(dl.left, dr.right),
                    mul(dl.right, dr.left)
                ));
            };
            // a / (-b) → -(a/b)
            if (dr.kind == NEG) {
                return sym_simplify(neg(div_e(dl, dr.left)));
            };
            // x^n / x → x^(n-1)
            if (dl.kind == POW && sym_equal(dl.left, dr)) {
                return sym_simplify(pow_e(dl.left, sub(dl.right, num(1.0))));
            };
            // x^n / x^m → x^(n-m)
            if (dl.kind == POW && dr.kind == POW && sym_equal(dl.left, dr.left)) {
                return sym_simplify(pow_e(dl.left, sub(dl.right, dr.right)));
            };
            // x / x^n → x^(1-n)
            if (dr.kind == POW && sym_equal(dl, dr.left)) {
                return sym_simplify(pow_e(dl, sub(num(1.0), dr.right)));
            };
            // c*x^n / x → c*x^(n-1)
            if (dl.kind == MUL && dl.right.kind == POW && sym_equal(dl.right.left, dr)) {
                return sym_simplify(mul(dl.left, pow_e(dl.right.left, sub(dl.right.right, num(1.0)))));
            };
            // c*x^n / x^m → c*x^(n-m)
            if (dl.kind == MUL && dl.right.kind == POW && dr.kind == POW && sym_equal(dl.right.left, dr.left)) {
                return sym_simplify(mul(dl.left, pow_e(dl.right.left, sub(dl.right.right, dr.right))));
            };
            // (a + b) / c → a/c + b/c
            if (dl.kind == ADD) {
                return sym_simplify(add(
                    div_e(dl.left, dr),
                    div_e(dl.right, dr)
                ));
            };
            // (a - b) / c → a/c - b/c
            if (dl.kind == SUB) {
                return sym_simplify(sub(
                    div_e(dl.left, dr),
                    div_e(dl.right, dr)
                ));
            };
            return div_e(dl, dr);

        case POW:
            var pl: Expr = sym_simplify(e.left);
            var pr: Expr = sym_simplify(e.right);
            if (pl.kind == NUM && pr.kind == NUM) {
                var fold_ok: bool = true;
                if (pl.value == 0.0 && pr.value < 0.0) { fold_ok = false; };
                if (pl.value < 0.0) { fold_ok = false; };
                if (fold_ok) { return num(c_pow(pl.value, pr.value)); };
            };
            if (is_one(pr)) { return pl; };
            if (is_zero(pr)) { return num(1.0); };
            return pow_e(pl, pr);

        case NEG:
            var nl: Expr = sym_simplify(e.left);
            if (nl.kind == NEG) { return nl.left; };
            if (is_zero(nl)) { return num(0.0); };
            return neg(nl);

        case SIN:
            var sin_inner: Expr = sym_simplify(e.left);
            if (sin_inner.kind == NUM) {
                var pi: float = 3.14159265358979;
                if (sin_inner.value == pi / 2.0) { return num(1.0); };
                if (sin_inner.value == pi) { return num(0.0); };
            };
            // sin(-x) → -sin(x)
            if (sin_inner.kind == NEG) {
                return neg(sin_e(sin_inner.left));
            };
            // sin(0) → 0
            if (is_zero(sin_inner)) { return num(0.0); };
            return sin_e(sin_inner);

        case COS:
            var cos_inner: Expr = sym_simplify(e.left);
            if (cos_inner.kind == NUM) {
                var pi2: float = 3.14159265358979;
                if (cos_inner.value == pi2 / 2.0) { return num(0.0); };
                if (cos_inner.value == pi2) { return num(-1.0); };
            };
            // cos(-x) → cos(x)
            if (cos_inner.kind == NEG) {
                return cos_e(cos_inner.left);
            };
            // cos(0) → 1
            if (is_zero(cos_inner)) { return num(1.0); };
            return cos_e(cos_inner);

        case LN:
            var ln_inner: Expr = sym_simplify(e.left);
            // ln(1) → 0
            if (is_one(ln_inner)) { return num(0.0); };
            // ln(e^x) → x
            if (ln_inner.kind == EXP) { return ln_inner.left; };
            // ln(x*y) → ln(x) + ln(y)
            if (ln_inner.kind == MUL) {
                return add(ln_e(ln_inner.left), ln_e(ln_inner.right));
            };
            // ln(x/y) → ln(x) - ln(y)
            if (ln_inner.kind == DIV) {
                return sub(ln_e(ln_inner.left), ln_e(ln_inner.right));
            };
            // ln(x^n) → n*ln(x)  (general case, already handles most)
            if (ln_inner.kind == POW) {
                // ln(e^x) → x  (when base is e as a literal number)
                var e_val: float = 2.71828182845904;
                if (ln_inner.left.kind == NUM) {
                    if (ln_inner.left.value == e_val) {
                        return ln_inner.right;
                    };
                };
                // ln(a^b) → b*ln(a)  (general)
                return mul(ln_inner.right, ln_e(ln_inner.left));
            };
            return ln_e(ln_inner);

        case EXP:
            var exp_inner: Expr = sym_simplify(e.left);
            // e^0 → 1
            if (is_zero(exp_inner)) { return num(1.0); };
            // e^1 → e (as num)
            if (is_one(exp_inner)) { return num(2.71828182845904); };
            // e^ln(x) → x
            if (exp_inner.kind == LN) { return exp_inner.left; };
            // e^(ln(x) + ln(y)) → x*y  (exp distributes over add of logs)
            if (exp_inner.kind == ADD) {
                if (exp_inner.left.kind == LN && exp_inner.right.kind == LN) {
                    return mul(exp_inner.left.left, exp_inner.right.left);
                };
            };
            // e^(ln(x) - ln(y)) → x/y
            if (exp_inner.kind == SUB) {
                if (exp_inner.left.kind == LN && exp_inner.right.kind == LN) {
                    return div_e(exp_inner.left.left, exp_inner.right.left);
                };
            };
            // e^(a*ln(x)) → x^a  (reverse of ln(x^a) = a*ln(x))
            if (exp_inner.kind == MUL) {
                if (exp_inner.left.kind == LN) {
                    return pow_e(exp_inner.left.left, exp_inner.right);
                };
                if (exp_inner.right.kind == LN) {
                    return pow_e(exp_inner.right.left, exp_inner.left);
                };
            };
            // e^(-x) → stays as is, but simplify inner neg
            if (exp_inner.kind == NEG) {
                return exp_e(exp_inner);
            };
            return exp_e(exp_inner);

        case TAN:
            var tan_inner: Expr = sym_simplify(e.left);
            // tan(0) → 0
            if (is_zero(tan_inner)) { return num(0.0); };
            // tan(-x) → -tan(x)
            if (tan_inner.kind == NEG) { return neg(tan_e(tan_inner.left)); };
            return tan_e(tan_inner);

        case INV_SIN:
            var asin_inner: Expr = sym_simplify(e.left);
            // asin(0) → 0
            if (is_zero(asin_inner)) { return num(0.0); };
            // asin(1) → π/2
            if (is_one(asin_inner)) { return num(1.5707963267948966); };
            return asin_e(asin_inner);

        case INV_COS:
            var acos_inner: Expr = sym_simplify(e.left);
            // acos(1) → 0
            if (is_one(acos_inner)) { return num(0.0); };
            // acos(0) → π/2
            if (is_zero(acos_inner)) { return num(1.5707963267948966); };
            return acos_e(acos_inner);

        case INV_TAN:
            var atan_inner: Expr = sym_simplify(e.left);
            // atan(0) → 0
            if (is_zero(atan_inner)) { return num(0.0); };
            // atan(-x) → -atan(x)
            if (atan_inner.kind == NEG) { return neg(atan_e(atan_inner.left)); };
            return atan_e(atan_inner);

        case SINH:
            var sinh_inner: Expr = sym_simplify(e.left);
            // sinh(0) → 0
            if (is_zero(sinh_inner)) { return num(0.0); };
            // sinh(-x) → -sinh(x)
            if (sinh_inner.kind == NEG) { return neg(sinh_e(sinh_inner.left)); };
            return sinh_e(sinh_inner);

        case COSH:
            var cosh_inner: Expr = sym_simplify(e.left);
            // cosh(0) → 1
            if (is_zero(cosh_inner)) { return num(1.0); };
            // cosh(-x) → cosh(x)
            if (cosh_inner.kind == NEG) { return cosh_e(cosh_inner.left); };
            return cosh_e(cosh_inner);

        case TANH:
            var tanh_inner: Expr = sym_simplify(e.left);
            // tanh(0) → 0
            if (is_zero(tanh_inner)) { return num(0.0); };
            // tanh(-x) → -tanh(x)
            if (tanh_inner.kind == NEG) { return neg(tanh_e(tanh_inner.left)); };
            return tanh_e(tanh_inner);

        default: return e;
    };
};

local function sym_simplify_fix(prev: Expr, next: Expr) -> Expr {
    if (sym_equal(prev, next)) { return next; };
    var after: Expr = sym_simplify(next);
    return sym_simplify_fix(next, after);
};

function sym_simplify_full(e: Expr) -> Expr {
    var first: Expr = sym_simplify(e);
    return sym_simplify_fix(e, first);
};

function sym_diff(e: Expr, var_name: str) -> Expr {
    return sym_simplify_full(sym_diff_pass(e, var_name));
};

// =============================================
// SYMBOLIC EVALUATION
// sym_eval(expr, "x", 2.0) → float
// Evaluates expression at a specific point
// =============================================

function sym_eval(e: Expr, var_name: str, val: float) -> float {
    match(e.kind) {

        case NUM: return e.value;

        case VAR:
            if (e.name == var_name) { return val; };
            c_print_err("MochaSymCha: unbound variable in sym_eval: ");
            c_print_err(e.name);
            c_exit(2);
            return 0.0;  // unreachable, just to satisfy return type

        case ADD:
            return sym_eval(e.left, var_name, val) + sym_eval(e.right, var_name, val);

        case SUB:
            return sym_eval(e.left, var_name, val) - sym_eval(e.right, var_name, val);

        case MUL:
            var mul_lv: float = sym_eval(e.left, var_name, val);
            // 0 * ln(0): the x·ln(x) pieces of antiderivatives tend to 0, not an error
            if (mul_lv == 0.0 && e.right.kind == LN) { return 0.0; };
            return mul_lv * sym_eval(e.right, var_name, val);

        case DIV:
            var div_den: float = sym_eval(e.right, var_name, val);
            if (div_den == 0.0) {
                c_print_err("MochaLibError (mocha-SymCha): sym_eval divided by zero, the expression has a pole at this point.");
                c_exit(2);
            };
            return sym_eval(e.left, var_name, val) / div_den;

        // f^g
        case POW:
            var pbase: float = sym_eval(e.left, var_name, val);
            var pexp: float = sym_eval(e.right, var_name, val);
            if (pbase == 0.0 && pexp < 0.0) {
                c_print_err("MochaLibError (mocha-SymCha): sym_eval raised zero to a negative power, the expression has a pole at this point.");
                c_exit(2);
            };
            if (pexp == float(int(pexp))) {
                return fast_pow(pbase, int(pexp));
            };
            return c_pow(pbase, pexp);

        case NEG:
            return 0.0 - sym_eval(e.left, var_name, val);

        case SIN:
            var sv: float = sym_eval(e.left, var_name, val);
            return sv.sin(RAD);

        case COS:
            var cv: float = sym_eval(e.left, var_name, val);
            return cv.cos(RAD);

        case LN:
            var lv: float = sym_eval(e.left, var_name, val);
            if (lv == 0.0) {
                c_print_err("MochaLibError (mocha-SymCha): sym_eval took ln of zero, which is minus infinity.");
                c_exit(2);
            };
            return lv.log().real;
        
        case EXP:
            var ev: float = sym_eval(e.left, var_name, val);
            return c_pow(2.718281828459045, ev);

        case TAN:
            var tv: float = sym_eval(e.left, var_name, val);
            if (tv.cos(RAD) == 0.0) {
                c_print_err("MochaLibError (mocha-SymCha): sym_eval took tan at a pole (cos is 0), the expression has no finite value here.");
                c_exit(2);
            };
            return tv.tan(RAD);

        case INV_SIN:
            var asv: float = sym_eval(e.left, var_name, val);
            if (asv < -1.0 || asv > 1.0) {
                c_print_err("MochaLibError (mocha-SymCha): sym_eval took asin of a value outside [-1, 1], which has no real result.");
                c_exit(2);
            };
            return asv.inv_sin().real;

        case INV_COS:
            var acv: float = sym_eval(e.left, var_name, val);
            if (acv < -1.0 || acv > 1.0) {
                c_print_err("MochaLibError (mocha-SymCha): sym_eval took acos of a value outside [-1, 1], which has no real result.");
                c_exit(2);
            };
            return acv.inv_cos().real;

        case INV_TAN:
            var atv: float = sym_eval(e.left, var_name, val);
            return atv.inv_tan();

        case SINH:
            var shv: float = sym_eval(e.left, var_name, val);
            return shv.sinh();

        case COSH:
            var chv: float = sym_eval(e.left, var_name, val);
            return chv.cosh();

        case TANH:
            var thv: float = sym_eval(e.left, var_name, val);
            return thv.tanh();

        default:
            c_print_err("MochaSymCha: sym_eval does not support this expression kind.");
            c_exit(2);
            return 0.0;  // unreachable, just to satisfy return type
    };
};


// =============================================
// INDEFINITE INTEGRATION (SYMBOLIC)
// sym_antidv(expr, "x") → Expr (antiderivative)
// Print result + " + C" for full notation
// Falls back to expr*x for unsupported forms
// =============================================

// ============= HELPERS ============== //
local function sym_has_var(e: Expr, var_name: str) -> bool {
    if (e.kind == NUM) { return false; };
    if (e.kind == VAR) { return e.name == var_name; };
    if (sym_has_var(e.left, var_name)) { return true; };
    if (e.right != null) { return sym_has_var(e.right, var_name); };
    return false;
};

local function linear_coeff(e: Expr, var_name: str) -> float {
    if (e.kind == VAR && e.name == var_name) { return 1.0; };
    if (e.kind == MUL) {
        if (e.left.kind == NUM && e.right.kind == VAR && e.right.name == var_name) {
            return e.left.value;
        };
        if (e.right.kind == NUM && e.left.kind == VAR && e.left.name == var_name) {
            return e.right.value;
        };
    };
    if (e.kind == ADD || e.kind == SUB) {
        if (!sym_has_var(e.right, var_name)) { return linear_coeff(e.left, var_name); };
        if (!sym_has_var(e.left, var_name)) {
            var rc: float = linear_coeff(e.right, var_name);
            if (e.kind == SUB) { return 0.0 - rc; };
            return rc;
        };
    };
    return 0.0;
};

function sym_antidv(e: Expr, var_name: str) -> Expr {
    match(e.kind) {

        // ∫c dx = c*x
        case NUM:
            return mul(e, var_e(var_name));

        // ∫x dx = x²/2,  ∫y dx = y*x
        case VAR:
            if (e.name == var_name) {
                return div_e(pow_e(var_e(var_name), num(2.0)), num(2.0));
            };
            return mul(e, var_e(var_name));

        // ∫(f + g) dx = ∫f dx + ∫g dx
        case ADD:
            return add(sym_antidv(e.left, var_name), sym_antidv(e.right, var_name));

        // ∫(f - g) dx = ∫f dx - ∫g dx
        case SUB:
            return sub(sym_antidv(e.left, var_name), sym_antidv(e.right, var_name));

        // ∫c*f dx = c*∫f dx  (constant multiple rule)
        case MUL:
            if (e.left.kind == NUM) {
                return mul(e.left, sym_antidv(e.right, var_name));
            };
            if (e.right.kind == NUM) {
                return mul(e.right, sym_antidv(e.left, var_name));
            };

            // ── Integration by Parts (LIATE) ──
            // Identify polynomial side and function side
            var ibp_poly: Expr = null;
            var ibp_poly_found: int = 0;  // use int flag instead of null check
            var ibp_func: Expr = null;


            // x^n · sin(x), x^n · cos(x), x^n · e^x, x^n · ln(x)
            if (e.left.kind == POW && e.left.left.kind == VAR && e.left.left.name == var_name && e.left.right.kind == NUM) {
                if (e.right.kind == SIN || e.right.kind == COS || e.right.kind == EXP || e.right.kind == LN) {
                    ibp_poly = e.left;
                    ibp_func = e.right;
                    ibp_poly_found = 1;
                };
            };
            if (e.right.kind == POW && e.right.left.kind == VAR && e.right.left.name == var_name && e.right.right.kind == NUM) {
                if (e.left.kind == SIN || e.left.kind == COS || e.left.kind == EXP || e.left.kind == LN) {
                    ibp_poly = e.right;
                    ibp_func = e.left;
                    ibp_poly_found = 1;
                };
            };
            // x · sin(x), x · cos(x), x · e^x, x · ln(x)
            if (ibp_poly_found == 0) {
                if (e.left.kind == VAR && e.left.name == var_name) {
                    if (e.right.kind == SIN) {
                        ibp_poly = pow_e(e.left, num(1.0));
                        ibp_func = e.right;
                    };
                    if (e.right.kind == COS) { ibp_poly = pow_e(e.left, num(1.0)); ibp_func = e.right; };
                    if (e.right.kind == EXP) { ibp_poly = pow_e(e.left, num(1.0)); ibp_func = e.right; };
                    if (e.right.kind == LN)  { ibp_poly = pow_e(e.left, num(1.0)); ibp_func = e.right; };
                };
            };

            if (ibp_poly != null && ibp_func != null) {
                var ibp_degree: int = int(ibp_poly.right.value);
                // only whole, non-negative powers are handled below
                if (ibp_poly.right.value != float(ibp_degree) || ibp_degree < 0) {
                    return mul(e, var_e(var_name));
                };

                // ln case
                if (ibp_func.kind == LN && ibp_func.left.kind == VAR && ibp_func.left.name == var_name) {
                    var ln_n: float = float(ibp_degree);
                    var ln_np1: Expr = num(ln_n + 1.0);
                    var ln_v: Expr = div_e(pow_e(var_e(var_name), ln_np1), ln_np1);
                    return sub(mul(ln_v, ibp_func), div_e(pow_e(var_e(var_name), ln_np1), mul(ln_np1, ln_np1)));
                };

                var xv: Expr = var_e(var_name);
                var ibp_n: Expr = num(float(ibp_degree));

                // ── BASE CASES — no recursion ──
                if (ibp_degree == 1) {
                    if (ibp_func.kind == SIN) {
                        var sin_arg: Expr = ibp_func.left;
                        var sin_a2: float = linear_coeff(sin_arg, var_name);
                        if (sin_a2 == 0.0) { return mul(e, var_e(var_name)); };
                        // ∫x·sin(ax) = -x·cos(ax)/a + sin(ax)/a²
                        return add(
                            div_e(neg(mul(xv, cos_e(sin_arg))), num(sin_a2)),
                            div_e(sin_e(sin_arg), num(sin_a2 * sin_a2))
                        );
                    };
                    if (ibp_func.kind == COS) {
                        var cos_arg: Expr = ibp_func.left;
                        var cos_a2: float = linear_coeff(cos_arg, var_name);
                        if (cos_a2 == 0.0) { return mul(e, var_e(var_name)); };
                        // ∫x·cos(ax) = x·sin(ax)/a + cos(ax)/a²
                        return add(
                            div_e(mul(xv, sin_e(cos_arg)), num(cos_a2)),
                            div_e(cos_e(cos_arg), num(cos_a2 * cos_a2))
                        );
                    };
                    if (ibp_func.kind == EXP) {
                        var exp_arg: Expr = ibp_func.left;
                        var exp_a2: float = linear_coeff(exp_arg, var_name);
                        if (exp_a2 == 0.0) { return mul(e, var_e(var_name)); };
                        // ∫x·e^(ax) = x·e^(ax)/a - e^(ax)/a²
                        return sub(
                            div_e(mul(xv, exp_e(exp_arg)), num(exp_a2)),
                            div_e(exp_e(exp_arg), num(exp_a2 * exp_a2))
                        );
                    };
                };

                if (ibp_degree == 2 && ibp_func.left.kind == VAR && ibp_func.left.name == var_name) {
                    if (ibp_func.kind == SIN) {
                        // ∫x²·sin(x) = -x²cos(x) + 2xsin(x) + 2cos(x)
                        return add(add(neg(mul(ibp_poly, cos_e(xv))), mul(num(2.0), mul(xv, sin_e(xv)))), mul(num(2.0), cos_e(xv)));
                    };
                    if (ibp_func.kind == COS) {
                        // ∫x²·cos(x) = x²sin(x) + 2xcos(x) - 2sin(x)
                        return sub(add(mul(ibp_poly, sin_e(xv)), mul(num(2.0), mul(xv, cos_e(xv)))), mul(num(2.0), sin_e(xv)));
                    };
                    if (ibp_func.kind == EXP) {
                        // ∫x²·e^x = x²e^x - 2xe^x + 2e^x
                        return add(sub(mul(ibp_poly, exp_e(xv)), mul(num(2.0), mul(xv, exp_e(xv)))), mul(num(2.0), exp_e(xv)));
                    };
                };

                // degree > 2 — fallback for now
                return mul(e, var_e(var_name));
            };

            // fallback for non-IBP products
            return mul(e, var_e(var_name));

        // ∫(-f) dx = -(∫f dx)
        case NEG:
            return neg(sym_antidv(e.left, var_name));

        // ∫sin(f) dx — chain rule if f is linear
        case SIN:
            if (e.left.kind == VAR && e.left.name == var_name) {
                return neg(cos_e(e.left));  // existing
            };
            var sin_a: float = linear_coeff(e.left, var_name);
            if (sin_a != 0.0) {
                // ∫sin(ax+b) = -cos(ax+b)/a
                return div_e(neg(cos_e(e.left)), num(sin_a));
            };
            return mul(e, var_e(var_name));  // fallback

        // ∫cos(f) dx — chain rule if f is linear
        case COS:
            if (e.left.kind == VAR && e.left.name == var_name) {
                return sin_e(e.left);  // existing
            };
            var cos_a: float = linear_coeff(e.left, var_name);
            if (cos_a != 0.0) {
                // ∫cos(ax+b) = sin(ax+b)/a
                return div_e(sin_e(e.left), num(cos_a));
            };
            return mul(e, var_e(var_name));  // fallback

        // ∫e^f dx — chain rule if f is linear
        case EXP:
            if (e.left.kind == VAR && e.left.name == var_name) {
                return exp_e(e.left);  // existing
            };
            var exp_a: float = linear_coeff(e.left, var_name);
            if (exp_a != 0.0) {
                // ∫e^(ax+b) = e^(ax+b)/a
                return div_e(exp_e(e.left), num(exp_a));
            };
            return mul(e, var_e(var_name));  // fallback

        // ∫x^n dx and ∫(ax+b)^n dx
        case POW:
            // n = -1 would divide by zero below: ∫(ax+b)^-1 = ln(ax+b)/a
            if (e.right.kind == NUM && e.right.value == -1.0) {
                var inv_a: float = linear_coeff(e.left, var_name);
                if (inv_a != 0.0) {
                    return div_e(ln_e(e.left), num(inv_a));
                };
            };
            if (e.left.kind == VAR && e.left.name == var_name && e.right.kind == NUM) {
                var new_exp: Expr = num(e.right.value + 1.0);
                return div_e(pow_e(e.left, new_exp), new_exp);  // existing
            };
            // chain rule: ∫(ax+b)^n = (ax+b)^(n+1) / (a*(n+1))
            if (e.right.kind == NUM) {
                var pow_a: float = linear_coeff(e.left, var_name);
                if (pow_a != 0.0) {
                    var new_n: Expr = num(e.right.value + 1.0);
                    return div_e(
                        pow_e(e.left, new_n),
                        num(pow_a * (e.right.value + 1.0))
                    );
                };
            };
            return mul(e, var_e(var_name));  // fallback
        
        // ∫ln(f) dx — chain rule if f is linear
        case LN:
            if (e.left.kind == VAR && e.left.name == var_name) {
                return sub(mul(e.left, ln_e(e.left)), e.left);  // existing: x·ln(x) - x
            };
            var ln_a: float = linear_coeff(e.left, var_name);
            if (ln_a != 0.0) {
                // ∫ln(ax+b) = ((ax+b)/a) * ln(ax+b) - (ax+b)/a
                // which simplifies to (ax+b)·ln(ax+b)/a - (ax+b)/a
                var inner: Expr = e.left;
                var inner_over_a: Expr = div_e(inner, num(ln_a));
                return sub(
                    mul(inner_over_a, ln_e(inner)),
                    inner_over_a
                );
            };
            return mul(e, var_e(var_name));  // fallback
        
        // ∫tan(f) dx
        case TAN:
            if (e.left.kind == VAR && e.left.name == var_name) {
                return neg(ln_e(cos_e(e.left)));  // -ln|cos(x)|
            };
            var tan_a: float = linear_coeff(e.left, var_name);
            if (tan_a != 0.0) {
                return div_e(neg(ln_e(cos_e(e.left))), num(tan_a));
            };
            return mul(e, var_e(var_name));

        // ∫asin(x) dx = x·asin(x) + sqrt(1-x²) + C
        case INV_SIN:
            if (e.left.kind == VAR && e.left.name == var_name) {
                return add(
                    mul(e.left, asin_e(e.left)),
                    pow_e(sub(num(1.0), pow_e(e.left, num(2.0))), num(0.5))
                );
            };
            return mul(e, var_e(var_name));

        // ∫acos(x) dx = x·acos(x) - sqrt(1-x²) + C
        case INV_COS:
            if (e.left.kind == VAR && e.left.name == var_name) {
                return sub(
                    mul(e.left, acos_e(e.left)),
                    pow_e(sub(num(1.0), pow_e(e.left, num(2.0))), num(0.5))
                );
            };
            return mul(e, var_e(var_name));

        // ∫atan(x) dx = x·atan(x) - ln(1+x²)/2 + C
        case INV_TAN:
            if (e.left.kind == VAR && e.left.name == var_name) {
                return sub(
                    mul(e.left, atan_e(e.left)),
                    div_e(ln_e(add(num(1.0), pow_e(e.left, num(2.0)))), num(2.0))
                );
            };
            return mul(e, var_e(var_name));

        // ∫sinh(f) dx = cosh(f) + C
        case SINH:
            if (e.left.kind == VAR && e.left.name == var_name) {
                return cosh_e(e.left);
            };
            var sinh_a: float = linear_coeff(e.left, var_name);
            if (sinh_a != 0.0) {
                return div_e(cosh_e(e.left), num(sinh_a));
            };
            return mul(e, var_e(var_name));

        // ∫cosh(f) dx = sinh(f) + C
        case COSH:
            if (e.left.kind == VAR && e.left.name == var_name) {
                return sinh_e(e.left);
            };
            var cosh_a: float = linear_coeff(e.left, var_name);
            if (cosh_a != 0.0) {
                return div_e(sinh_e(e.left), num(cosh_a));
            };
            return mul(e, var_e(var_name));

        // ∫tanh(f) dx = ln(cosh(f)) + C
        case TANH:
            if (e.left.kind == VAR && e.left.name == var_name) {
                return ln_e(cosh_e(e.left));
            };
            var tanh_a: float = linear_coeff(e.left, var_name);
            if (tanh_a != 0.0) {
                return div_e(ln_e(cosh_e(e.left)), num(tanh_a));
            };
            return mul(e, var_e(var_name));

        default: return mul(e, var_e(var_name));
    };
};

function sym_print_antidv(e: Expr, var_name: str) -> str {
    var anti: Expr = sym_antidv(e, var_name);
    // same fallback detector sym_integral uses: part of it could not be integrated
    if (sym_antidv_has_fallback(anti, var_name)) {
        return "(no closed-form antiderivative found, use sym_integral for a numerical value)";
    };
    return sym_print(sym_simplify_full(anti)) + " + C";
};

// =============================================
// DEFINITE INTEGRATION (SYMBOLIC + NUMERICAL)
// sym_integral(expr, "x", a, b) → float
// Tries symbolic first via sym_antidv,
// falls back to Simpson's rule if symbolic fails
// =============================================

local function sym_antidv_has_fallback(a: Expr, var_name: str) -> bool {
    if (a.kind == NUM || a.kind == VAR) { return false; };
    // the fallback shape from sym_antidv: something * x
    if (a.kind == MUL && a.left.kind != NUM && a.right.kind == VAR && a.right.name == var_name) { return true; };
    if (sym_antidv_has_fallback(a.left, var_name)) { return true; };
    if (a.right != null) { return sym_antidv_has_fallback(a.right, var_name); };
    return false;
};

function sym_integral(e: Expr, var_name: str, a: float, b: float) -> float {
    var antidv: Expr = sym_antidv(e, var_name);
    // Detect fallback pattern — sym_antidv returns e*x when it can't handle input
    // Fallback result has kind MUL with right child VAR(var_name)
    if (sym_antidv_has_fallback(antidv, var_name)) {
        // Symbolic failed somewhere — fall back to Simpson's rule
        var n: int = 1000;
        var h: float = (b - a) / float(n);
        var sum: float = sym_eval(e, var_name, a) + sym_eval(e, var_name, b);
        var i: int = 1;
        while (i < n) {
            var xi: float = a + float(i) * h;
            if (i % 2 == 0) { sum = sum + 2.0 * sym_eval(e, var_name, xi); }
            else { sum = sum + 4.0 * sym_eval(e, var_name, xi); };
            i = i + 1;
        };
        return sum * h / 3.0;
    };
    // Symbolic succeeded — F(b) - F(a)
    return sym_eval(antidv, var_name, b) - sym_eval(antidv, var_name, a);
};

// =============================================
// DEFINITE LIMITS NTEGRATION (SYMBOLIC + NUMERICAL)
// falls back to numerical if symbolic fails
// =============================================
local function sym_has_div(e: Expr) -> bool {
    if (e.kind == DIV) { return true; };
    // a negative power is a division in disguise: x^-1 = 1/x
    if (e.kind == POW && e.right.kind == NUM && e.right.value < 0.0) { return true; };
    if (e.kind == NUM || e.kind == VAR) { return false; };
    if (e.kind == ADD || e.kind == SUB || e.kind == MUL || e.kind == POW) {
        return sym_has_div(e.left) || sym_has_div(e.right);
    };
    return sym_has_div(e.left);
};
local function sym_lhopital(orig: Expr, lh_num: Expr, lh_den: Expr, var_name: str, point: float, iter: int) -> float {
    if (iter >= 5) {
        c_print_err("###WARNING (mocha-SymCha): L'Hopital exhausted after 5 iterations, falling back to numerical.");
        return sym_limit_numerical(orig, var_name, point);
    };
    var dn: Expr = sym_diff(lh_num, var_name);
    var dd: Expr = sym_diff(lh_den, var_name);
    // if the derivative ratio cancels to a division-free form, e.g. (1/x)/(-1/xx) → -x, evaluate it directly
    var ratio: Expr = sym_simplify_full(div_e(dn, dd));
    if (!sym_has_div(ratio)) {
        return sym_eval(ratio, var_name, point);
    };
    var lnv: float = sym_eval(dn, var_name, point);
    var ldv: float = sym_eval(dd, var_name, point);
    if (ldv != 0.0) {
        return lnv / ldv;
    };
    // denominator is 0 but the numerator is not: that is a pole (k/0), not 0/0
    if (lnv != 0.0) {
        return sym_limit_numerical(orig, var_name, point);
    };
    return sym_lhopital(orig, dn, dd, var_name, point, iter + 1);
};

local function sym_eval_at_limit(e: Expr, var_name: str, point: float) -> float {
    // ln(0) is -infinity: use a huge negative stand-in so the 0*infinity check still works
    if (e.kind == LN) {
        if (sym_eval(e.left, var_name, point) == 0.0) { return -1000000000000.0; };
    };
    return sym_eval(e, var_name, point);
};

function sym_limit(e: Expr, var_name: str, point: float) -> float {

    // ── Case 1: Not DIV or MUL — direct eval, unless a division is hiding inside ──
    if (e.kind != DIV && e.kind != MUL) {
        if (sym_has_div(e)) {
            return sym_limit_numerical(e, var_name, point);
        };
        return sym_eval(e, var_name, point);
    };

    // ── Division hiding inside a DIV or MUL — exact eval would hit it ──
    if (sym_has_div(e.left) || sym_has_div(e.right)) {
        return sym_limit_numerical(e, var_name, point);
    };

    // ── Case 2: DIV ──
    if (e.kind == DIV) {
        // evaluate num and den separately — safe since neither is a raw division
        var nv: float = sym_eval(e.left, var_name, point);
        var dv: float = sym_eval(e.right, var_name, point);

        if (dv != 0.0) {
            return nv / dv;
        };

        // 0/0 — L'Hôpital
        if (nv == 0.0) {
            return sym_lhopital(e, e.left, e.right, var_name, point, 0);
        };

        // nv != 0, dv == 0 — true pole
        return sym_limit_numerical(e, var_name, point);
    };

    // ── Case 3: MUL — check for 0*∞ ──
    if (e.kind == MUL) {
        var ml: float = sym_eval_at_limit(e.left, var_name, point);
        var mr: float = sym_eval_at_limit(e.right, var_name, point);

        // both nonzero — safe
        if (ml != 0.0 && mr != 0.0) {
            return ml * mr;
        };

        // left → 0, check if right → ∞ by seeing if its reciprocal → 0
        if (ml == 0.0) {
            if (mr == 0.0) {
                // both sides → 0 — genuine 0*0, not 0*∞
                return 0.0;
            };
            var recip_r: float = 1.0 / mr;
            if (recip_r == 0.0 || (recip_r < 0.0 && 0.0 - recip_r < 0.000001) || (recip_r > 0.0 && recip_r < 0.0000001)) {
                // right side's reciprocal is ~0 → right side is huge → genuine 0*∞
                var rw: Expr = div_e(e.right, div_e(num(1.0), e.left));
                return sym_lhopital(rw, e.right, div_e(num(1.0), e.left), var_name, point, 0);
            };
            return 0.0;  // 0 * finite = 0
        };

        // right → 0
        if (mr == 0.0) {
            var recip_l: float = 1.0 / ml;
            if (recip_l == 0.0 || (recip_l < 0.0 && 0.0 - recip_l < 0.000001) || (recip_l > 0.0 && recip_l < 0.0000001)) {
                var rw2: Expr = div_e(e.left, div_e(num(1.0), e.right));
                return sym_lhopital(rw2, e.left, div_e(num(1.0), e.right), var_name, point, 0);
            };
            return 0.0;
        };

        return ml * mr;
    };

    return sym_limit_numerical(e, var_name, point);
};

function sym_limit_numerical(e: Expr, var_name: str, point: float) -> float {
    var h: float = 0.000000001;  // 1e-9 matching mocha_math_limit

    // if e is DIV, check denominators at offset points before evaluating
    if (e.kind == DIV) {
        var den_left: float  = sym_eval(e.right, var_name, point - h);
        var den_right: float = sym_eval(e.right, var_name, point + h);

        // denominator still zero at offset — pole is wide, limit likely DNE
        if (den_left == 0.0 || den_right == 0.0) {
            c_print_err("MochaLibError (mocha-SymCha): denominator is zero right next to the limit point, cannot estimate the limit.");
            c_exit(2);
        };

        var lv: float = sym_eval(e.left, var_name, point - h) / den_left;
        var rv: float = sym_eval(e.left, var_name, point + h) / den_right;
        var diff: float = lv - rv;
        if (diff < 0.0) { diff = 0.0 - diff; };
        if (diff >= 0.0001) {
            c_print_err("MochaLibWarn (mocha-sym): left/right estimates disagree, limit may not exist.");
        };
        return (lv + rv) / 2.0;
    };

    // non-DIV — safe to eval directly at offset points
    var lv2: float = sym_eval(e, var_name, point - h);
    var rv2: float = sym_eval(e, var_name, point + h);
    var diff2: float = lv2 - rv2;
    if (diff2 < 0.0) { diff2 = 0.0 - diff2; };
    if (diff2 >= 0.0001) {
        c_print_err("MochaLibWarn (mocha-sym): left/right estimates disagree, limit may not exist.");
    };
    return (lv2 + rv2) / 2.0;
};

// =============================================
// SERIES EXPANSION
// =============================================
local function sym_taylor_step(current: Expr, var_name: str, point: float, i: int, terms: int, factorial: float, result: Expr) -> Expr {
    if (i >= terms) { return result; };
    var fact: float = factorial;
    if (i > 0) { fact = factorial * float(i); };
    var coeff: float = sym_eval(current, var_name, point) / fact;
    // coeff * (x - point)^i
    var term: Expr = mul(
        num(coeff),
        pow_e(sub(var_e(var_name), num(point)), num(float(i)))
    );
    var next_result: Expr = add(result, term);
    var next_current: Expr = sym_diff(current, var_name);
    return sym_taylor_step(next_current, var_name, point, i + 1, terms, fact, next_result);
};

function sym_taylor(e: Expr, var_name: str, point: float, terms: int) -> Expr {
    return sym_simplify_full(sym_taylor_step(e, var_name, point, 0, terms, 1.0, num(0.0)));
};

// =============================================
// EQUATION SOLVING — Newton-Raphson
// sym_solve(expr, "x", initial_guess) -> float
// Finds x such that expr = 0
// e.g. sym_solve(sub(pow_e(var_e("x"), num(2.0)), num(2.0)), "x", 1.0)
//      → √2 ≈ 1.41421
// =============================================

function sym_solve(e: Expr, var_name: str, initial: float) -> float {
    var x: float = initial;
    var deriv: Expr = sym_diff(e, var_name);
    var i: int = 0;
    while (i < 100) {
        var fx: float = sym_eval(e, var_name, x);
        var fpx: float = sym_eval(deriv, var_name, x);
        if (fpx == 0.0) {
            c_print_err("MochaSymCha: derivative is zero, Newton-Raphson failed.");
            return x;
        };
        var x_new: float = x - fx / fpx;
        var diff: float = x_new - x;
        if (diff < 0.0) { diff = 0.0 - diff; };
        if (diff < 0.000001) { return x_new; };
        x = x_new;
        i = i + 1;
    };
    c_print_err("MochaSymCha: Newton-Raphson did not converge in 100 iterations.");
    return x;
};

// =============================================
// LAGRANGE INTERPOLATION
// sym_lagrange(xs, ys, n, var_name) -> Expr
// Returns polynomial passing through all n points
// e.g. 3 points → quadratic, 4 points → cubic
// =============================================

function sym_lagrange(xs: float[], ys: float[], n: int, var_name: str) -> Expr {
    if (n > xs.length || n > ys.length) {
        c_print_err("MochaLibError (mocha-SymCha): sym_lagrange was given n larger than the xs or ys array.");
        c_exit(2);
    };
    var result: Expr = num(0.0);
    var i: int = 0;
    while (i < n) {
        // Build basis polynomial Li(x) = Π (x - xj)/(xi - xj) for j ≠ i
        var basis: Expr = num(1.0);
        var j: int = 0;
        while (j < n) {
            if (j != i) {
                var num_part: Expr = sub(var_e(var_name), num(xs[j]));
                var den_part: float = xs[i] - xs[j];
                if (den_part == 0.0) {
                    c_print_err("MochaLibError (mocha-SymCha): sym_lagrange needs distinct x values.");
                    c_exit(2);
                };
                basis = mul(basis, div_e(num_part, num(den_part)));
            };
            j = j + 1;
        };
        // Add yi * Li(x) to result
        result = add(result, mul(num(ys[i]), basis));
        i = i + 1;
    };
    return sym_simplify_full(result);
};

// =============================================
// FOURIER SERIES
// sym_fourier(e, var_name, l, terms) -> Expr
// Returns partial Fourier series of f on [-l, l]
// a0/2 + Σ(an·cos(nπx/l) + bn·sin(nπx/l))
// =============================================

function sym_fourier(e: Expr, var_name: str, l: float, terms: int) -> Expr {
    if (l <= 0.0) {
        c_print_err("MochaLibError (mocha-SymCha): sym_fourier needs a half-period l greater than 0.");
        c_exit(2);
    };
    var pi: float = 3.14159265358979;
    // a0 = (1/l) * ∫f(x)dx on [-l, l]
    var a0: float = sym_integral(e, var_name, 0.0 - l, l) / l;
    var result: Expr = num(a0 / 2.0);
    var n: int = 1;
    while (n <= terms) {
        var nf: float = float(n);
        var freq: float = nf * pi / l;
        var cos_term: Expr = cos_e(mul(num(freq), var_e(var_name)));
        var sin_term: Expr = sin_e(mul(num(freq), var_e(var_name)));
        // an = (1/l) * ∫f(x)·cos(nπx/l)dx on [-l, l]
        var an: float = sym_integral(mul(e, cos_term), var_name, 0.0 - l, l) / l;
        // bn = (1/l) * ∫f(x)·sin(nπx/l)dx on [-l, l]
        var bn: float = sym_integral(mul(e, sin_term), var_name, 0.0 - l, l) / l;
        // only add non-negligible terms
        if (an * an > 0.000001 || bn * bn > 0.000001) {
            if (an * an > 0.000001) {
                result = add(result, mul(num(an), cos_term));
            };
            if (bn * bn > 0.000001) {
                result = add(result, mul(num(bn), sin_term));
            };
        };
        n = n + 1;
    };
    return sym_simplify_full(result);
};

// =============================================
// LAURENT SERIES (Restricted)
// sym_laurent(e, var_name, terms) -> Expr
// Handles poles at x=0 of the form f(x)/x^n
// e.g. sin(x)/x, 1/x², cos(x)/x
// For functions analytic at 0, reduces to Taylor
// =============================================

local function detect_pole_order(e: Expr, var_name: str) -> int {
    // DIV case: f(x) / x^n or f(x) / x
    if (e.kind == DIV) {
        // denominator is x
        if (e.right.kind == VAR && e.right.name == var_name) {
            return 1;
        };
        // denominator is x^n
        if (e.right.kind == POW) {
            if (e.right.left.kind == VAR && e.right.left.name == var_name) {
                // only whole exponents of 1 or more are real poles of the form f/x^n
                if (e.right.right.kind == NUM && e.right.right.value >= 1.0 && e.right.right.value == float(int(e.right.right.value))) {
                    return int(e.right.right.value);
                };
            };
        };
    };
    // no pole detected
    return 0;
};

function sym_laurent(e: Expr, var_name: str, terms: int) -> Expr {
    var order: int = detect_pole_order(e, var_name);

    // no pole — just do Taylor
    if (order == 0) {
        return sym_taylor(e, var_name, 0.0, terms);
    };

    // multiply by x^order to remove pole
    var analytic: Expr = mul(e, pow_e(var_e(var_name), num(float(order))));
    analytic = sym_simplify_full(analytic);

    // Taylor expand the analytic part around 0
    var taylor_part: Expr = sym_taylor(analytic, var_name, 0.0, terms + order);

    // divide back by x^order to restore pole
    var result: Expr = div_e(taylor_part, pow_e(var_e(var_name), num(float(order))));
    return sym_simplify_full(result);
};

// =============================================
// CHEBYSHEV SERIES
// sym_chebyshev(e, var_name, terms) -> Expr
// Approximates f on [-1, 1] using Chebyshev basis
// More numerically stable than Taylor for [-1,1]
// =============================================

// Evaluate Chebyshev polynomial Tn(x) numerically
local function cheby_T(n: int, x: float) -> float {
    if (n == 0) { return 1.0; };
    if (n == 1) { return x; };
    var t_prev: float = 1.0;
    var t_curr: float = x;
    var i: int = 2;
    while (i <= n) {
        var t_next: float = 2.0 * x * t_curr - t_prev;
        t_prev = t_curr;
        t_curr = t_next;
        i = i + 1;
    };
    return t_curr;
};

// Build Chebyshev polynomial Tn(x) as Expr
local function cheby_T_step(t_prev: Expr, t_curr: Expr, i: int, n: int, var_name: str) -> Expr {
    if (i > n) { return t_curr; };
    // T_n(x) = 2x*T_{n-1}(x) - T_{n-2}(x)
    var t_next: Expr = sym_simplify_full(sub(
        mul(mul(num(2.0), var_e(var_name)), t_curr),
        t_prev
    ));
    return cheby_T_step(t_curr, t_next, i + 1, n, var_name);
};

local function cheby_T_expr(n: int, var_name: str) -> Expr {
    if (n == 0) { return num(1.0); };
    if (n == 1) { return var_e(var_name); };
    return cheby_T_step(num(1.0), var_e(var_name), 2, n, var_name);
};

// Compute Chebyshev coefficients numerically using N sample points
local function cheby_coeff(e: Expr, var_name: str, n: int, num_points: int) -> float {
    // Use Chebyshev nodes: xk = cos((2k+1)π / 2N)
    var pi: float = 3.14159265358979;
    var sum: float = 0.0;
    var k: int = 0;
    while (k < num_points) {
        var xk: float = ((2.0 * float(k) + 1.0) * pi / (2.0 * float(num_points))).cos(RAD);
        var fxk: float = sym_eval(e, var_name, xk);
        sum = sum + fxk * cheby_T(n, xk);
        k = k + 1;
    };
    if (n == 0) { return sum / float(num_points); };
    return 2.0 * sum / float(num_points);
};

function sym_chebyshev(e: Expr, var_name: str, terms: int) -> Expr {
    var n: int = 50;  // sample points for coefficient computation
    var result: Expr = num(0.0);
    var i: int = 0;
    while (i < terms) {
        var ci: float = cheby_coeff(e, var_name, i, n);
        if (ci * ci > 0.000001) {
            var ti: Expr = cheby_T_expr(i, var_name);
            result = add(result, mul(num(ci), ti));
        };
        i = i + 1;
    };
    return sym_simplify_full(result);
};