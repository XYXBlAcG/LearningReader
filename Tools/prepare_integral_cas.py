import hashlib
from pathlib import Path
from urllib.request import urlopen

base = "https://cdn.jsdelivr.net/pyodide/v0.26.1/full/"
runtime = {
    "pyodide.js": "509cc18c8f8a650dcf739d94012726f1b9e3263312c13814c6a1e77ceffc6bd6",
    "pyodide.asm.js": "1b849b89faaeafecd9dc038d3c40c10f2993a0ddae8446dcae57bd949dd223e1",
    "pyodide.asm.wasm": "6513434bacb1842fcb0835289fd59f94ad4ece53637ff28e609fe5716751652f",
    "pyodide-lock.json": "b31c8b0f5e5e1f4370ca2413b4c68ca6bfa61e34dc2357d6701677767cc23098",
    "python_stdlib.zip": "d816de0c44c907f953b409c2de507a4609b3ba743df973eca8a09d3a3ed0ea47",
    "sympy-1.12-py3-none-any.whl": "7a4792ab8d537fa71e1a0ee316e106132212e7ef1473fb6a31b325ad868f1802",
    "mpmath-1.3.0-py3-none-any.whl": "9fd7b1f3a8a915006c2b48071c89ba620780c714d7e60560d9095f38bb440d9d",
}
files = [(name, base + name, sha) for name, sha in runtime.items()]
files.append(("lark-1.2.2-py3-none-any.whl",
              "https://files.pythonhosted.org/packages/2d/00/d90b10b962b4277f5e64a78b6609968859ff86889f5b898c1a778c06ec00/lark-1.2.2-py3-none-any.whl",
              "c2276486b02f0f1b90be155f2c8ba4a8e194d42775786db622faccd652d8e80c"))

if __name__ == "__main__":
    output = Path(__file__).resolve().parents[1] / "build" / "IntegralCASRuntime"
    output.mkdir(parents=True, exist_ok=True)
    for name, url, sha in files:
        path = output / name
        if path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest() == sha:
            continue
        with urlopen(url, timeout=45) as response:
            data = response.read()
        if hashlib.sha256(data).hexdigest() != sha:
            raise ValueError("Runtime checksum mismatch: " + name)
        temporary = path.with_suffix(path.suffix + ".download")
        temporary.write_bytes(data)
        temporary.replace(path)
