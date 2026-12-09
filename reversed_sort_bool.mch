function main(didLoad) -> null {
    var v: vast[] = [30, 10, 20, 50, 40];
    v.sort(reverse=true);
    print("vast desc (50 40 30 20 10):", newLine=true);
    var i: int = 0;
    while (i < v.length) { print(v[i], newLine=true); i++; };

    var b: bool[] = [false, true, false, true, true];
    b.sort(reverse=true);
    print("bool desc (true x3 then false x2):", newLine=true);
    var j: int = 0;
    while (j < b.length) { print(b[j], newLine=true); j++; };

    b.sort();
    print("bool asc (false x2 then true x3):", newLine=true);
    var k: int = 0;
    while (k < b.length) { print(b[k], newLine=true); k++; };
};