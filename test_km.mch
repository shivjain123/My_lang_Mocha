function main(didLoad) -> null {
    var v: vast[] = alloc vast[40];
    var seed: int = 11;
    var sum_before: vast = 0;
    var i: int = 0;
    while (i < 40) {
        seed = (seed * 75 + 74) % 65537;
        var x: vast = seed;
        v[i] = x * 100000 - 3000000;
        sum_before = sum_before + v[i];
        i++;
    };
    v.sort();
    var inversions: int = 0;
    var sum_after: vast = 0;
    i = 0;
    while (i < 40) {
        sum_after = sum_after + v[i];
        if (i > 0) {
            if (v[i - 1] > v[i]) { inversions++; };
        };
        i++;
    };
    print("inversions: $0".format(inversions), newLine=true);
    print("sums equal: $0".format(sum_before == sum_after), newLine=true);
};