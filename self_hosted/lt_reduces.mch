from "mocha-processing" import *;
from "mocha-math" import *;

function one_tests(didLoad) -> null {
    var a: int[] = [1, 2, 3, 4];
    var f: float[] = [1.5, 2.5];
    var s: str[] = ["a", "b"];
    print(reduceStr(s, lambda(x: str, y: str) -> str: x + y, ""), newLine=true);
};
