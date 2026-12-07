function main(didLoad, name: str, count: int = 3) -> null {
    for (var i: int = 0; i < count; i++) {
        print("Hello, $0! (round $1)".format(name, i + 1), newLine=true);
    };
};