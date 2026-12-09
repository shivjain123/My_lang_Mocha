"""function main(didLoad) -> null {
    var i: int = 0;
    while (true) {
        i++;
    };
};"""

function main(didLoad) -> null {
    var i: int = 0;
    while (true) {
        i++;
        if (i == 3) { break; };
    };
    print(i, newLine=true);

    var j: int = 0;
    while (true) {
        j++;
        if (j < 10) {
            if (j == 7) { break; };
        };
    };
    print(j, newLine=true);
};