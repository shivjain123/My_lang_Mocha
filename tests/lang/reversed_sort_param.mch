function main(didLoad) -> null {
    var a: int[] = [3, 1, 4, 1, 5, 9, 2, 6];
    sort(a, reverse=true);
    print("free desc:", newLine=true);
    var i: int = 0;
    while (i < a.length) { print(a[i], newLine=true); i++; };

    var b: str[] = ["pear", "apple", "fig"];
    b.sort(reverse=true);
    print("method desc:", newLine=true);
    var j: int = 0;
    while (j < b.length) { print(b[j], newLine=true); j++; };

    var flag: bool = false;
    var c: float[] = [2.5, 1.5, 3.5];
    sort(c, reverse=flag);
    print("flag false (ascending):", newLine=true);
    var k: int = 0;
    while (k < c.length) { print(c[k], newLine=true); k++; };

    flag = true;
    c.sort(reverse=flag);
    print("flag true (descending):", newLine=true);
    k = 0;
    while (k < c.length) { print(c[k], newLine=true); k++; };

    var big: int[] = [5, 3, 9, 1, 7, 2, 8, 4, 6, 0, 11, 15, 13, 12, 14, 10, 20, 18, 19, 17, 16];
    big.sort(reverse=true);
    print("21 elements (merge path), first/last:", newLine=true);
    print(big[0], newLine=true);
    print(big[20], newLine=true);
};