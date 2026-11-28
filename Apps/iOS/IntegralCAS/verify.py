from dataclasses import dataclass
import json
from pathlib import Path
import re

from lark import Lark, Transformer, v_args
from lark.exceptions import LarkError, VisitError
import sympy as s


class Uncertain(ValueError):
    pass


grammar = Path(globals().get("__file__", "/verify.py")).with_name("formula.lark")
parser = Lark(grammar.read_text(encoding="utf-8"), parser="lalr")
functions = {name: getattr(s, name) for name in (
    "sin", "cos", "tan", "cot", "sec", "csc", "sinh", "cosh", "tanh", "log", "exp", "asin", "acos", "atan",
)}
functions.update(ln=s.log, arcsin=s.asin, arccos=s.acos, arctan=s.atan)


@dataclass(frozen=True)
class Formula:
    value: s.Expr
    restrictions: tuple = ()
    corners: tuple = ()


@v_args(inline=True)
class MathNodes(Transformer):
    def __init__(self, variable):
        super().__init__()
        self.variable = variable
        self.constants = {}

    def number(self, number):
        if len(number) > 20:
            raise Uncertain("数字位数超出核验范围。")
        return Formula(s.Rational(str(number)))

    def negative_number(self, number):
        return self.negative(self.number(number))

    def name(self, token):
        name = str(token)
        if name == str(self.variable):
            return Formula(self.variable)
        if name == "pi":
            return Formula(s.pi)
        if name in {"e", "E"}:
            return Formula(s.E)
        if re.fullmatch(r"C(?:_[0-9]+)?", name):
            return Formula(self.constants.setdefault(name, s.Symbol(name, real=True)))
        raise Uncertain(f"无法确认符号 {name}，请核对积分变量或代入参数值。")

    def group(self, core):
        return core

    def add(self, left, right):
        return Formula(left.value + right.value, left.restrictions + right.restrictions, left.corners + right.corners)

    def sub(self, left, right):
        return self.add(left, self.negative(right))

    def positive(self, value):
        return value

    def negative(self, value):
        return Formula(-value.value, value.restrictions, value.corners)

    def mul(self, left, right):
        return Formula(left.value * right.value, left.restrictions + right.restrictions, left.corners + right.corners)

    def divide(self, left, right):
        return Formula(left.value / right.value, left.restrictions + right.restrictions + (s.Ne(right.value, 0),),
                       left.corners + right.corners)

    def fraction(self, left, right):
        return self.divide(left, right)

    def power(self, base, exponent):
        b, p = base.value, exponent.value
        if p.is_Rational and (abs(p.p) > 100 or p.q > 32):
            raise Uncertain("幂指数超出可核验范围。")
        restrictions = base.restrictions + exponent.restrictions
        corners = base.corners + exponent.corners
        if b.is_Rational and p.is_Integer and max(abs(int(b.p)).bit_length(), int(b.q).bit_length()) * abs(int(p)) > 4096:
            raise Uncertain("精确数字的计算规模超出核验范围。")
        value = b ** p
        if p.is_Integer:
            if p < 0:
                restrictions += (s.Ne(b, 0),)
        elif p.is_Rational:
            if p.q % 2 == 0:
                restrictions += (b > 0 if p < 0 else b >= 0,)
            else:
                value = s.real_root(b, int(p.q)) ** int(p.p)
                if p < 0:
                    restrictions += (s.Ne(b, 0),)
            corners += (b,)
        else:
            restrictions += (b > 0,)
        return Formula(value, restrictions, corners)

    def square_root(self, value):
        return self.power(value, Formula(s.Rational(1, 2)))

    def indexed_root(self, index, value):
        n = int(index)
        if not 2 <= n <= 16:
            raise Uncertain("根指数超出可核验范围。")
        return self.power(value, Formula(s.Rational(1, n)))

    def absolute(self, value):
        return Formula(s.Abs(value.value), value.restrictions, value.corners + (value.value,))

    def function(self, name, argument):
        name = str(name).lstrip("\\")
        fn = functions[name]
        arg = argument.value
        restrictions = argument.restrictions
        corners = argument.corners
        if fn == s.log:
            restrictions += (arg > 0,)
        elif fn in {s.tan, s.sec}:
            restrictions += (s.Ne(s.cos(arg), 0),)
        elif fn in {s.cot, s.csc}:
            restrictions += (s.Ne(s.sin(arg), 0),)
        elif fn in {s.asin, s.acos}:
            restrictions += (arg >= -1, arg <= 1)
            corners += (arg - 1, arg + 1)
        return Formula(fn(arg), restrictions, corners)

    def function_power(self, name, exponent, argument):
        if exponent.value == -1 and str(name).lstrip("\\") in {"sin", "cos", "tan", "cot", "sec", "csc"}:
            raise Uncertain("请明确写反函数或倒数，例如 \\arctan(x) 或 1/\\tan(x)。")
        return self.power(self.function(name, argument), exponent)


def parse_formula(raw, variable):
    if not isinstance(raw, str) or not 1 <= len(raw) <= 500:
        raise Uncertain("请输入一条长度不超过 500 字符的公式。")
    text = raw.strip()
    for start, end in ((r"\(", r"\)"), (r"\[", r"\]"), ("$$", "$$"), ("$", "$")):
        if text.startswith(start) and text.endswith(end):
            text = text[len(start):-len(end)].strip()
            break
    text = text.translate(str.maketrans({"−": "-", "×": "*", "·": "*", "÷": "/", "（": "(", "）": ")"}))
    text = text.replace("π", " pi ")
    text = re.sub(r"\\(?:left|right|bigl|bigr|Bigl|Bigr)\b", "", text)
    text = re.sub(r"\\(?:,|;|:|!|quad\b|qquad\b)", " ", text)
    text = re.sub(r"\\(?:cdot|times)\b", "*", text)
    text = re.sub(r"\\(?:lvert|rvert|vert)\b", "|", text)
    text = re.sub(r"\\(?:dfrac|tfrac)\b", r"\\frac", text)
    text = re.sub(r"\\frac\s*([0-9])\s*([0-9])\b", r"\\frac{\1}{\2}", text)
    text = re.sub(r"\\(?:operatorname|mathrm)\{(arcsin|arccos|arctan|ln|log|e)\}", r"\1", text)
    text = text.replace(r"\pi", " pi ")
    text = re.sub(r"C_\{([0-9]+)\}", r"C_\1", text)
    function_prefix = r"(?:ln|log|sin|cos|tan|cot|sec|csc|exp|asin|acos|atan)"
    if re.search(function_prefix + r"\s+[A-Za-z]\s*\^|" + function_prefix + r"\s*[0-9]+\s*[A-Za-z]", text):
        raise Uncertain("请为函数自变量加括号，明确幂作用在函数值还是自变量。")
    bars = text.split("|")
    if len(bars) % 2 == 0 or any(not part.strip() for part in bars[1::2]):
        raise Uncertain("绝对值括号不完整或存在歧义。")
    text = "".join(part if index == 0 else (r"\abs{" if index % 2 else "}") + part for index, part in enumerate(bars))
    if sum(text.count(ch) for ch in "({[") > 32:
        raise Uncertain("公式结构过长，建议分段核验。")
    try:
        formula = MathNodes(variable).transform(parser.parse(text))
    except VisitError as error:
        if isinstance(error.orig_exc, Uncertain):
            raise error.orig_exc
        raise Uncertain("公式中有暂不支持的运算。") from error
    except LarkError as error:
        raise Uncertain("公式未能完整识别，请检查分数、括号或函数名。") from error
    if formula.value.has(s.zoo, s.nan, s.I, s.oo, -s.oo):
        raise Uncertain("公式含非有限值或复数。")
    if s.count_ops(formula.value) > 100:
        raise Uncertain("公式运算量超出首批核验范围。")
    return formula


def radical_relation(expr, variable, relation):
    radicals = expr.atoms(s.Pow)
    roots = {root for root in radicals if root.exp == s.S.Half and root.base.is_polynomial(variable)}
    if len(roots) != 1:
        return None
    root = next(iter(roots))
    z = s.Dummy("root")
    numerator, denominator = s.together(expr.xreplace({root: z})).as_numer_denom()
    if not all(part.is_polynomial(z, variable) for part in (numerator, denominator)):
        return None

    def signs(part):
        part = s.rem(part, z**2 - root.base, z)
        a, b = part.subs(z, 0), part.coeff(z)
        p = s.expand(a*a - b*b*root.base)
        def positive(a, b):
            return (s.And(a > 0, s.Or(b >= 0, p > 0))
                    | s.And(s.Eq(a, 0), b > 0, root.base > 0)
                    | s.And(a < 0, b > 0, p < 0))
        return positive(a, b), positive(-a, -b)

    np, nn = signs(numerator)
    dp, dn = signs(denominator)
    valid = s.And(root.base >= 0, s.Or(dp, dn))
    positive = s.Or(s.And(np, dp), s.And(nn, dn))
    negative = s.Or(s.And(nn, dp), s.And(np, dn))
    allowed = {">": positive, ">=": ~negative, "<": negative, "<=": ~positive,
               "!=": np | nn, "==": ~(np | nn)}[relation]
    return s.And(valid, allowed).as_set()


def condition_domain(condition, variable):
    expr = condition.lhs - condition.rhs
    relation = condition.rel_op
    if isinstance(expr, s.Abs) and relation == ">":
        expr, relation = expr.args[0], "!="
    reduced = radical_relation(expr, variable, relation)
    if reduced is not None:
        return reduced
    if relation in {"!=", "=="}:
        zeros = s.solveset(expr, variable, domain=s.S.Reals)
        if zeros.has(s.ConditionSet):
            raise Uncertain("无法证明分母或函数在何处为零。")
        return s.S.Reals - zeros if relation == "!=" else zeros
    return s.solve_univariate_inequality(condition, variable, relational=False)


def real_domain(formula, variable):
    domain = s.S.Reals
    for condition in set(formula.restrictions):
        if condition is s.true:
            continue
        if condition is s.false:
            return s.S.EmptySet
        if condition.free_symbols - {variable}:
            raise Uncertain("定义域依赖未知参数，请先代入参数。")
        domain &= condition_domain(condition, variable)
    return domain


def requested_interval(text, variable):
    if not text.strip():
        return None
    match = re.fullmatch(r"([\[(])([^,，]+)[,，]([^,，]+)([\])])", text.strip())
    if not match:
        raise Uncertain("区间格式示例：(0, \\infty) 或 [-1, 1]。")
    values = []
    for part in match.group(2, 3):
        entry = re.sub(r"\s+", "", part)
        if entry in {"∞", "+∞", r"\infty", r"+\infty", "inf", "+inf"}:
            values.append(s.oo)
        elif entry in {"-∞", r"-\infty", "-inf"}:
            values.append(-s.oo)
        else:
            value = parse_formula(part, variable).value
            if value.free_symbols or value.is_real is not True or value.is_finite is not True:
                raise Uncertain("区间端点必须是实常数。")
            values.append(value)
    if (values[0] < values[1]) is not s.true:
        raise Uncertain("区间的左端点必须小于右端点。")
    return s.Interval(*values, left_open=match.group(1) == "(", right_open=match.group(4) == ")")


def on_interval(expr, variable, interval):
    t = s.Dummy("t", positive=True)
    a, b = interval.start, interval.end
    if a is not -s.oo and b is not s.oo:
        position = a + (b - a) * t / (1 + t)
    elif a is not -s.oo:
        position = a + t
    elif b is not s.oo:
        position = b - t
    else:
        return expr
    return s.simplify(expr.subs(variable, position))


def find_witness(expr, variable, domain):
    points = [s.S.Zero, s.S.One, -s.S.One, s.Rational(1, 2), s.Rational(-1, 2), s.Integer(2), s.Integer(-2)]
    if isinstance(domain, s.Interval):
        a, b = domain.start, domain.end
        if a.is_finite and b.is_finite:
            points.insert(0, (a + b) / 2)
        elif a.is_finite:
            points.insert(0, a + 1)
        elif b.is_finite:
            points.insert(0, b - 1)
    for point in points:
        if domain.contains(point) is not s.true:
            continue
        value = s.simplify(expr.subs(variable, point))
        if value.is_real is True and value.is_finite is True and value.is_zero is False:
            return {"point": s.latex(point), "difference": s.latex(value)}
    return None


def corner_failure(candidate, expected, variable, domain, reference=None):
    for expr in set(candidate.corners + (reference.corners if reference else ())):
        if expr == 0 or variable not in expr.free_symbols:
            continue
        roots = condition_domain(s.Eq(expr, 0, evaluate=False), variable).intersect(domain)
        if roots is s.S.EmptySet:
            continue
        if not isinstance(roots, s.FiniteSet) or len(roots) > 16:
            raise Uncertain("存在无法穷尽检查的根式或绝对值分界点。")
        for point in roots:
            y = candidate.value
            wanted = s.simplify(expected.subs(variable, point))
            for side in ("-", "+"):
                if isinstance(domain, s.Interval) and (
                    (side == "-" and point == domain.start) or (side == "+" and point == domain.end)
                ):
                    continue
                slope = s.limit((y - y.subs(variable, point)) / (variable - point), variable, point, dir=side)
                delta = s.simplify(slope - wanted)
                if delta.is_zero is False or slope in (s.oo, -s.oo, s.zoo):
                    return {"point": s.latex(point), "difference": s.latex(delta), "corner": True}
                if delta.is_zero is not True:
                    raise Uncertain("存在不能确认可导的分界点。")
    return None


def real_derivative(value, variable):
    differentiable = value.replace(
        lambda node: node.func == s.log and node.args[0].func == s.Abs,
        lambda node: s.log(node.args[0].args[0]),
    )
    return s.diff(differentiable, variable)


def verify(payload):
    var = payload.get("variable", "")
    if not isinstance(var, str) or not re.fullmatch(r"[a-df-zA-BD-Z]", var):
        raise Uncertain("请选择单个积分变量，例如 x 或 t。")
    x = s.Symbol(var, real=True)
    mode = payload.get("mode", "integrand")
    if mode not in {"integrand", "reference"}:
        raise Uncertain("未知核验模式。")
    try:
        target = parse_formula(payload.get("target"), x)
    except Uncertain as error:
        raise Uncertain("核验基准：" + str(error)) from error
    try:
        candidate = parse_formula(payload.get("candidate"), x)
    except Uncertain as error:
        raise Uncertain("你的答案：" + str(error)) from error
    reference = target if mode == "reference" else None
    expected = real_derivative(target.value, x) if reference else target.value
    derivative = real_derivative(candidate.value, x)
    basis = real_domain(target, x)
    chosen = requested_interval(payload.get("interval", ""), x)
    if chosen is not None and chosen.is_subset(basis) is not True:
        raise Uncertain("指定区间超出被积函数或参考式可确认的实数定义域。")
    target_domain = basis if chosen is None else chosen
    if target_domain.is_empty is True:
        raise Uncertain("核验基准没有可用的实数区间。")
    actual = real_domain(candidate, x)
    covered = target_domain.intersect(actual)
    missing = target_domain - actual
    out = {
        "mode": mode, "targetDomain": s.latex(target_domain),
        "candidateDomain": s.latex(actual), "missing": s.latex(missing) if missing.is_empty is False else "",
        "derivative": s.latex(derivative), "expected": s.latex(expected),
        "missingConstant": not any(re.fullmatch(r"C(?:_[0-9]+)?", str(sym)) for sym in candidate.value.free_symbols),
    }
    if covered.is_empty is True:
        return dict(out, status="domainMismatch", message="答案在要求的区间内没有可核验的实数定义。")
    residual = s.simplify(derivative - expected)
    components = covered.args if isinstance(covered, s.Union) else (covered,)
    verified = []
    witness = None
    uncertain = False
    for interval in components:
        if not isinstance(interval, s.Interval):
            if residual == 0 and not candidate.corners and not (reference and reference.corners) and not covered.has(s.ConditionSet):
                verified.append(interval)
            else:
                witness = witness or find_witness(residual, x, interval)
                uncertain = uncertain or not witness
            continue
        corner = corner_failure(candidate, expected, x, interval, reference)
        if corner:
            witness = witness or corner
        elif residual == 0 or on_interval(residual, x, interval) == 0:
            verified.append(interval)
        else:
            proof = find_witness(residual, x, interval)
            witness = witness or proof
            uncertain = uncertain or not proof
    if verified:
        out["verified"] = s.latex(s.Union(*verified))
    if witness:
        return dict(out, status="derivativeMismatch", counterexample=witness,
                    message="要求的区间内存在不可导点。" if witness.get("corner") else "求导结果与核验基准不一致。")
    if missing.is_empty is False:
        return dict(out, status="domainMismatch", message="答案的实数定义域未覆盖要求的全部范围。")
    if missing.is_empty is not True or uncertain or not verified:
        return dict(out, status="indeterminate", message="未能证明在要求的全部区间上成立。")
    return dict(out, status="correct", message="在核验区间内与参考式相差常数。" if reference else "在核验区间内求导后与被积函数一致。")


def verify_json(request):
    payload = json.loads(request)
    try:
        result = integrate(payload) if payload.get("operation") == "integrate" else verify(payload)
    except Uncertain as error:
        result = {"status": "indeterminate", "mode": payload.get("mode", "integrand"), "message": str(error)}
    except (ValueError, TypeError, NotImplementedError, RecursionError, ZeroDivisionError):
        result = {"status": "indeterminate", "mode": payload.get("mode", "integrand"), "message": "符号引擎无法确认这个公式或区间。"}
    return json.dumps(result, ensure_ascii=False)


def integrate(payload):
    var = payload.get("variable", "")
    if not re.fullmatch(r"[a-df-zA-BD-Z]", var):
        raise Uncertain("请选择单个积分变量，例如 x 或 t。")
    x = s.Symbol(var, real=True)
    target = parse_formula(payload.get("target"), x).value
    solution = s.integrate(target, x)
    if not solution.has(s.Integral, s.Piecewise):
        formula = s.latex(solution)
        if len(formula) <= 500:
            try:
                checked = verify(dict(payload, candidate=formula))
                if checked["status"] == "correct":
                    return {"formula": formula, "message": "已求导验证。"}
            except Uncertain:
                pass
    return {"message": "本地引擎未找到可核验的原函数，可从课程参考答案提取。"}
