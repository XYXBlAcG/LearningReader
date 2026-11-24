(() => {
    const packageFiles = [
        "pyodide.asm.wasm", "python_stdlib.zip", "pyodide-lock.json",
        "mpmath-1.3.0-py3-none-any.whl", "sympy-1.12-py3-none-any.whl", "lark-1.2.2-py3-none-any.whl",
    ];
    let worker, workerURL, pending, sequence = 0;

    async function resource(path) {
        const response = await fetch(path);
        if (!response.ok) throw new Error("无法载入本地核验资源：" + path);
        return response;
    }

    function dispose() {
        worker?.terminate();
        if (workerURL) URL.revokeObjectURL(workerURL);
        worker = workerURL = undefined;
    }

    function complete(result, error) {
        const job = pending;
        pending = undefined;
        clearTimeout(job?.timer);
        if (error) job?.reject(new Error(error));
        else job?.resolve(result);
    }

    async function start(job) {
        if (worker) return;
        const [scripts, entries, python, grammar] = await Promise.all([
            Promise.all(["runtime/pyodide.asm.js", "runtime/pyodide.js", "worker.js"].map(async path => (await resource(path)).text())),
            Promise.all(packageFiles.map(async name => [name, await (await resource("runtime/" + name)).arrayBuffer()])),
            resource("verify.py").then(response => response.text()),
            resource("formula.lark").then(response => response.text()),
        ]);
        if (pending !== job) return;
        workerURL = URL.createObjectURL(new Blob([scripts.join("\n")], { type: "application/javascript" }));
        worker = new Worker(workerURL);
        worker.onerror = event => {
            dispose();
            complete(undefined, event.message || "本地核验引擎启动失败");
        };
        worker.onmessage = ({ data }) => {
            if (pending?.id !== data.id) return;
            if (data.error) dispose();
            complete(data.result, data.error);
        };
        worker.postMessage({ files: Object.fromEntries(entries), python, grammar }, entries.map(([, buffer]) => buffer));
    }

    window.IntegralCAS = {
        run(input) {
            if (pending) return Promise.reject(new Error("已有核验正在运行"));
            return new Promise((resolve, reject) => {
                const job = { id: ++sequence, resolve, reject };
                pending = job;
                job.timer = setTimeout(() => {
                    dispose();
                    complete(undefined, "本地计算超时，已结束本次核验");
                }, worker ? 12000 : 30000);
                start(job).then(() => {
                    if (pending === job) worker.postMessage({ id: job.id, input });
                }).catch(error => {
                    if (pending !== job) return;
                    dispose();
                    complete(undefined, String(error));
                });
            });
        },
        cancel() {
            dispose();
            complete(undefined, "已取消核验");
        },
    };
})();
