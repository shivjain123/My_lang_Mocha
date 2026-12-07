from "mocha-processing" import *;
from "mocha-math" import *;

function one_tests(didLoad) -> null {
    var a: int[] = [1, 2, 3, 4];
    var f: float[] = [1.5, 2.5];
    var s: str[] = ["a", "b"];
    print(filter(a, lambda(v: int) -> bool: v > 2), newLine=true);
};
