from "mocha-stopwatch" import *;
from "mocha-math" import *;

// ============================================================
// 1. INTEGER SQUARE TEST (vast = 64-bit, so big squares never overflow)
// ============================================================
function is_square(n: vast) -> bool {
    var f: float = float(n);
    var r: float = f.sqrt().real;
    var root: vast = vast(r);
    if (root * root < n) {
        while ((root + 1) * (root + 1) <= n) {
            root = root + 1;
        };
    };
    if (root * root > n) {
        while (root * root > n) {
            root = root - 1;
        };
    };
    return root * root == n;
};

// ============================================================
// 2. GCD HELPER
// ============================================================
function gcd(a: int, b: int) -> int {
    var x: int = a;
    var y: int = b;
    while (y != 0) {
        var t: int = y;
        y = x % y;
        x = t;
    };
    return x;
};

// ============================================================
// 3. SEARCH 4D EULER BRICKS
// ============================================================
function search_4d(limit: int) -> int[][] {
    // ---- A: build every pair (lo, hi) where lo^2 + hi^2 is a perfect square ----
    var plo: int[] = [];
    var phi: int[] = [];
    var m: int = 2;
    while (m * m <= 2 * limit) {
        var n: int = 1;
        while (n < m) {
            if ((m - n) % 2 == 1 && gcd(m, n) == 1) {
                var x: int = m * m - n * n;
                var y: int = 2 * m * n;
                var lo: int = x;
                var hi: int = y;
                if (x > y) {
                    lo = y;
                    hi = x;
                };
                var k: int = 1;
                while (k * hi <= limit) {
                    plo.push(k * lo);
                    phi.push(k * hi);
                    k++;
                };
            };
            n++;
        };
        m++;
    };

    // ---- B: file the pairs by their smaller number (counting sort) ----
    // partners of a are nbr[begin[a]] .. nbr[begin[a+1] - 1]
    var total: int = plo.length;
    var size: int = limit + 2;
    var begin: int[] = alloc int[size];
    var fill: int[] = alloc int[size];
    var nbr: int[] = alloc int[total];
    var q: int = 0;
    while (q < size) {
        begin[q] = 0;
        fill[q] = 0;
        q++;
    };
    q = 0;
    while (q < total) {
        var l1: int = plo[q] + 1;
        begin[l1] = begin[l1] + 1;
        q++;
    };
    q = 1;
    while (q < size) {
        begin[q] = begin[q] + begin[q - 1];
        q++;
    };
    q = 0;
    while (q < total) {
        var l2: int = plo[q];
        nbr[begin[l2] + fill[l2]] = phi[q];
        fill[l2] = fill[l2] + 1;
        q++;
    };

    // ---- C: search, only ever looking at partners of a ----
    var results: int[][] = [[]];
    var a: int = 1;
    while (a <= limit) {
        var s: int = begin[a];
        var e: int = begin[a + 1];
        var av: vast = vast(a);
        var ib: int = s;
        while (ib < e) {
            var b: int = nbr[ib];
            var bv: vast = vast(b);
            var ic: int = s;
            while (ic < e) {
                var c: int = nbr[ic];
                if (c > b) {
                    var cv: vast = vast(c);
                    if (is_square(bv * bv + cv * cv) && is_square(av * av + bv * bv + cv * cv)) {
                        var id: int = s;
                        while (id < e) {
                            var d: int = nbr[id];
                            if (d > c) {
                                var dv: vast = vast(d);
                                if (is_square(bv * bv + dv * dv)
                                    && is_square(cv * cv + dv * dv)
                                    && is_square(av * av + bv * bv + dv * dv)
                                    && is_square(av * av + cv * cv + dv * dv)
                                    && is_square(bv * bv + cv * cv + dv * dv)
                                    && is_square(av * av + bv * bv + cv * cv + dv * dv)) {
                                    if (gcd(gcd(gcd(a, b), c), d) == 1) {
                                        var brick: int[] = [a, b, c, d];
                                        results.push(brick);
                                    };
                                };
                            };
                            id++;
                        };
                    };
                };
                ic++;
            };
            ib++;
        };
        a++;
    };
    return results;
};

// ============================================================
// 4. MAIN (unchanged)
// ============================================================
function main(didLoad) -> null {
    var sw: Stopwatch = Stopwatch();
    sw.begin();

    const LIMIT: int = 1000000;
    print("========================================", newLine=true);
    print("4D EULER BRICK SEARCH (MOCHA)", newLine=true);
    print("limit = ", LIMIT, newLine=true);
    print("========================================\n", newLine=true);

    var results: int[][] = search_4d(LIMIT);

    sw.end();
    var elapsed: float = sw.elapsed_ms();

    print("\n========================================", newLine=true);
    print("RESULTS", newLine=true);
    print("========================================", newLine=true);
    print("Found ", results.length, " 4D bricks in ", elapsed, "ms", newLine=true);

    if (results.length > 0) {
        var i: int = 0;
        while (i < results.length) {
            var brick: int[] = results[i];
            print("  (", brick[0], ", ", brick[1], ", ", brick[2], ", ", brick[3], ")", newLine=true);
            i++;
        };
    } else {
        print("  ❌ No 4D bricks found in this range.", newLine=true);
    };
};