from "mocha-processing" import *;
from "mocha-math" import *;

function one_tests(didLoad) -> null {
    var a: int[] = [1, 2, 3, 4];
    var f: float[] = [1.5, 2.5];
    var s: str[] = ["a", "b"];
    print(reduceFloat(f, lambda(x: float, y: float) -> float: x + y, 0.0), newLine=true);
};
