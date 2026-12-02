from "mocha-matvec" import *;

function mix3(a: int, b: int, c: int) -> int {
    return a * 100 + b * 10 + c;
};

class Box {
    var v: int;
    function constructor() -> null { this.v = 1; };
    function mix(m: int, k: int) -> int {
        return this.v * m * 10 + k;
    };
};

function named_tests(didLoad) -> null {
    print(mix3(c=3, a=1, b=2), newLine=true);
    print(mix3(1, c=3, b=2), newLine=true);
    var bx: Box = Box();
    print(bx.mix(k=3, m=2), newLine=true);
};