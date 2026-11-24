(() => {
    let runtime;
    self.onmessage = async ({ data }) => {
        if (data.files) {
            const root = "https://integral-cas.invalid/";
            runtime = (async () => {
                self.fetch = async input => {
                    const url = new URL(typeof input === "string" ? input : input.url || String(input), root);
                    const name = url.pathname.slice(1);
                    const file = url.origin === new URL(root).origin && data.files[name];
                    if (!file) throw new Error("未打包的核验组件：" + name);
                    return new Response(file, { headers: { "Content-Type": name.endsWith(".wasm") ? "application/wasm" : "application/octet-stream" } });
                };
                const py = await loadPyodide({ indexURL: root });
                await py.loadPackage("sympy");
                const wheel = "lark-1.2.2-py3-none-any.whl";
                py.FS.writeFile("/" + wheel, new Uint8Array(data.files[wheel]));
                py.FS.writeFile("/formula.lark", data.grammar);
                py.runPython("import sys\nsys.path.insert(0, '/" + wheel + "')\n");
                py.runPython(data.python);
                data.files = {};
                return py;
            })();
            runtime.catch(() => {});
            return;
        }
        try {
            const py = await runtime;
            py.globals.set("_verify_request", JSON.stringify(data.input));
            const result = JSON.parse(py.runPython("verify_json(_verify_request)"));
            self.postMessage({ id: data.id, result });
        } catch (error) {
            self.postMessage({ id: data.id, error: String(error) });
        }
    };
})();
