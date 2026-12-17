from "mocha-forge" import *;

function main(didLoad) -> null {
    rand_seed(42);

    var x: float[][] = alloc float[16][2];
    var y: int[] = alloc int[16];
    var i: int = 0;
    while (i < 16) {
        x[i][0] = float(i);
        x[i][1] = float(i) * 0.5;
        if (i < 8) { y[i] = 0; };
        if (i >= 8) { y[i] = 1; };
        i++;
    };
    y[2] = 1;
    y[5] = 1;
    y[10] = 0;
    y[13] = 0;

    var xv: float[][] = alloc float[8][2];
    var yv: int[] = alloc int[8];
    var j: int = 0;
    while (j < 8) {
        xv[j][0] = float(j * 2) + 0.5;
        xv[j][1] = (float(j * 2) + 0.5) * 0.5;
        if (j * 2 < 8) { yv[j] = 0; };
        if (j * 2 >= 8) { yv[j] = 1; };
        j++;
    };

    var gb: GradientBoosting = GradientBoosting(300, 3, 0.3, 0.8);
    var best: int = gb.fit_early(x, y, xv, yv, 10);
    print("best tree count: " + str(best), newLine=true);
    print("n_trees after: " + str(gb.n_trees), newLine=true);
    print("val accuracy: " + str(gb.accuracy(xv, yv)), newLine=true);

    gb.save("gbe_model.db");
    var gb2: GradientBoosting = GradientBoosting(5, 3, 0.3, 0.8);
    gb2.load("gbe_model.db");
    print("loaded n_trees: " + str(gb2.n_trees), newLine=true);
    print("loaded val accuracy: " + str(gb2.accuracy(xv, yv)), newLine=true);
};