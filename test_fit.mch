from "mocha-neuron" import *;

function make_net() -> Network {
    rand_seed(42);
    var net: Network = Network();
    net.add(Dense(3, 4, Activation.RELU));
    net.add(Dense(4, 2, Activation.SOFTMAX));
    return net;
};

function main(didLoad) -> null {
    var input: Tensor = Tensor(4, 3);
    input.put(0, 0, 1.0); input.put(0, 1, 2.0); input.put(0, 2, 3.0);
    input.put(1, 0, 4.0); input.put(1, 1, 5.0); input.put(1, 2, 6.0);
    input.put(2, 0, 7.0); input.put(2, 1, 8.0); input.put(2, 2, 9.0);
    input.put(3, 0, 0.1); input.put(3, 1, 0.2); input.put(3, 2, 0.3);

    var labels: Tensor = Tensor(4, 2);
    labels.put(0, 0, 1.0); labels.put(0, 1, 0.0);
    labels.put(1, 0, 0.0); labels.put(1, 1, 1.0);
    labels.put(2, 0, 0.0); labels.put(2, 1, 1.0);
    labels.put(3, 0, 1.0); labels.put(3, 1, 0.0);

    var a: Network = make_net();
    var best: float = a.fit(input, labels, 100000, 0.05, "mse", keep_best=true);
    var check: float = a.fit_step(input, labels, 0.05, "mse");
    print("keep_best returned: ", best, newLine=true);
    print("loss of restored weights: ", check, newLine=true);

    var b: Network = make_net();
    var last: float = b.fit(input, labels, 2000, 0.05, "mse");
    print("plain fit last loss: ", last, newLine=true);

    input.dispose();
    labels.dispose();
    a.dispose();
    b.dispose();
};