import json
from pathlib import Path
import sys
import unittest

root = Path(__file__).resolve().parents[2]
runtime = root / "build/IntegralCASRuntime"
sys.path[:0] = [str(runtime / name) for name in (
    "lark-1.2.2-py3-none-any.whl", "sympy-1.12-py3-none-any.whl", "mpmath-1.3.0-py3-none-any.whl",
)] + [str(root / "Apps/iOS/IntegralCAS")]
from verify import verify_json


class AntiderivativeTests(unittest.TestCase):
    def check(self, f, candidate, interval="", mode="integrand"):
        return json.loads(verify_json(json.dumps({
            "target": f, "candidate": candidate, "variable": "x", "interval": interval, "mode": mode,
        })))

    def test_course_equivalent_forms_and_missing_domain(self):
        for candidate in (r"3\ln\left|x\right|+e^x+C", r"\frac{3}{2}\ln(x^2)+e^x+C"):
            self.assertEqual(self.check(r"\frac{3}{x}+e^x", candidate)["status"], "correct")
        result = self.check(r"\frac{3}{x}+e^x", r"3\ln x+e^x+C")
        self.assertEqual(result["status"], "domainMismatch")
        self.assertTrue(result["missing"])
        self.assertEqual(self.check(r"\frac{3}{x}+e^x", r"3\ln x+e^x+C", r"(0,\infty)")["status"], "correct")

    def test_antiderivative_with_a_hole_is_not_global(self):
        result = self.check("1/(1+x^2)", r"-\arctan(1/x)+C")
        self.assertEqual(result["status"], "domainMismatch")
        self.assertEqual(result["missing"], r"\left\{0\right\}")
        self.assertEqual(self.check("1", "x*x/x")["status"], "domainMismatch")
        self.assertEqual(self.check("1", "x+0/(x-1)")["status"], "domainMismatch")
        self.assertEqual(self.check("1", "x+0/(x-1)", "(1,3)")["status"], "correct")

    def test_quadratic_radical_logarithm_respects_both_branches(self):
        integrand = r"\frac{1}{x\sqrt{x^2+x+1}}"
        ratio = r"\frac{x+\sqrt{x^2+x+1}-1}{x+\sqrt{x^2+x+1}+1}"
        result = self.check(integrand, r"\ln(" + ratio + ")")
        self.assertEqual(result["status"], "domainMismatch")
        self.assertEqual(result["verified"], r"\left(0, \infty\right)")
        self.assertEqual(result["missing"], r"\left(-\infty, 0\right)")
        self.assertEqual(self.check(integrand, r"\ln(" + ratio + ")", r"(0,\infty)")["status"], "correct")
        self.assertEqual(self.check(integrand, r"\ln\left|" + ratio + r"\right|")["status"], "correct")

    def test_derivative_mismatch_has_counterexample_and_does_not_ignore_Cx(self):
        result = self.check("1/x", r"2\ln|x|")
        self.assertEqual(result["status"], "derivativeMismatch")
        self.assertTrue(result["counterexample"])
        self.assertNotEqual(self.check("1", "x+C*x")["status"], "correct")
        self.assertTrue(self.check("1", "x")["missingConstant"])

    def test_nondifferentiable_point_cannot_be_lost(self):
        self.assertEqual(self.check("0", "|x|")["status"], "derivativeMismatch")
        self.assertEqual(self.check("2*x", "|x|^2")["status"], "correct")

    def test_reference_has_only_comparison_authority(self):
        result = self.check(r"\ln|x|", r"\frac{1}{2}\ln(x^2)", mode="reference")
        self.assertEqual(result["status"], "correct")
        self.assertEqual(result["mode"], "reference")
        self.assertEqual(self.check("x", "x+2", "(0,1)", mode="reference")["status"], "correct")

    def test_full_parse_and_precedence(self):
        self.assertEqual(self.check("4*x", "2x^2+C")["status"], "correct")
        self.assertEqual(self.check("-2*x", "-x^2+C")["status"], "correct")
        self.assertEqual(self.check("x", r"\frac{x^2}{2} junk")["status"], "indeterminate")
        self.assertEqual(self.check("x", "x.__class__")["status"], "indeterminate")
        self.assertEqual(self.check("1", "x", "(2,1)")["status"], "indeterminate")
        self.assertEqual(self.check("1/x", r"\ln|x|", "(-1,1)")["status"], "indeterminate")


if __name__ == "__main__":
    unittest.main()
