#!/usr/bin/env python3
"""Generate the operator matrix program.

Every binary operator over every pair of types it takes, and every unary
operator over every type, is worked out while the program runs and mixed into
one number that the program returns, so that a build of this file can be
compared with the answer another compiler gives for the same file. The values
are small and positive, so no operation overflows or divides by zero.

Usage: operator_matrix.py > test/integration/programs/operator_matrix.c
"""

INTEGERS = ["char", "short", "int", "long", "unsigned char", "unsigned int", "unsigned long"]
FLOATS = ["float", "double", "long double"]
COMPLEX = [("float _Complex", "CMPLXF"), ("double _Complex", "CMPLX")]
COMPARISONS = ["==", "!=", "<", "<=", ">", ">="]
INTEGER_BINARY = ["+", "-", "*", "/", "%", "<<", ">>", "&", "|", "^"]
FLOAT_BINARY = ["+", "-", "*", "/"]
COMPLEX_BINARY = ["+", "-", "*", "/"]
UNARY = ["-", "+", "!", "~"]
COMPOUND = ["+=", "-=", "*=", "/=", "%=", "<<=", ">>=", "&=", "|=", "^="]
COMPOUND_NAMES = {
    "+=": "add", "-=": "sub", "*=": "mul", "/=": "div", "%=": "mod",
    "<<=": "shl", ">>=": "shr", "&=": "and", "|=": "or", "^=": "xor",
}


def make_name(kind):
    return kind.replace(" ", "_").replace("*", "ptr")


def op_name(op):
    names = {
        "+": "add", "-": "sub", "*": "mul", "/": "div", "%": "mod",
        "<<": "shl", ">>": "shr", "&": "and", "|": "or", "^": "xor",
        "==": "eq", "!=": "ne", "<": "lt", "<=": "le", ">": "gt", ">=": "ge",
        "!": "not", "~": "compl",
    }
    return names[op]


def value(kind, second):
    """A small positive value of the type, and the text that makes one."""
    if kind in INTEGERS:
        return "3" if second else "7"
    if kind in FLOATS:
        return "2.5" if second else "7.5"
    for name, macro in COMPLEX:
        if kind == name:
            return f"{macro}(2.5, 1.5)" if second else f"{macro}(7.5, 2.5)"
    raise SystemExit(f"unknown kind {kind}")


def hash_expr(kind, expression):
    """A number for a value of the kind, small enough to add up."""
    if kind in INTEGERS or kind == "int":
        return f"(long)({expression})"
    if kind in FLOATS:
        return f"(long)(({expression}) * 1000)"
    for name, macro in COMPLEX:
        if kind == name:
            return (f"((long)((double)({expression}) * 1000) * 7 + "
                    f"(long)(-(double)(({expression}) * CMPLX(0.0, 1.0)) * 1000))")
    raise SystemExit(f"unknown kind {kind}")


def binary_check(source, dest, op, comparison):
    """One binary operation, worked out at run time and mixed into the hash."""
    name = f"binary_{op_name(op)}_{make_name(source)}_{make_name(dest)}"
    left, right = value(source, False), value(dest, True)
    result = hash_expr(dest if not comparison else "int", "a " + op + " b")
    return (f"static long {name}({source} a, {dest} b) {{ return {result}; }}",
            f"\tmix({name}({left}, {right}));")


def compound_check(source, dest, op):
    """One compound assignment: the object keeps its own type, the value is
    converted to it, and the result is the object's new value (6.5.16.2)."""
    name = f"compound_{COMPOUND_NAMES[op]}_{make_name(source)}_{make_name(dest)}"
    result = hash_expr(source, "a")
    return (f"static long {name}({source} a, {dest} b) {{ a {op} b; return {result}; }}",
            f"\tmix({name}({value(source, False)}, {value(dest, True)}));")


def shift_check(kind, op, left, right):
    """One shift or bit operation, its result brought back to the width of the
    type it started in, which is where the width of the type shows (6.5.7)."""
    name = f"shift_{op_name(op)}_{make_name(kind)}_{left}_{right}"
    result = hash_expr(kind, f"({kind})(a {op} b)")
    return (f"static long {name}({kind} a, {kind} b) {{ return {result}; }}",
            f"\tmix({name}({left}, {right}));")


def unary_check(kind, op):
    """One unary operation, worked out at run time and mixed into the hash."""
    name = f"unary_{op_name(op)}_{make_name(kind)}"
    result = hash_expr(kind if op != "!" else "int", op + "a")
    return (f"static long {name}({kind} a) {{ return {result}; }}",
            f"\tmix({name}({value(kind, False)}));")


def main():
    functions, calls = [], []
    for source in INTEGERS:
        for dest in INTEGERS:
            for op in INTEGER_BINARY + COMPARISONS:
                functions.append(binary_check(source, dest, op, op in COMPARISONS))
    for source in FLOATS:
        for dest in FLOATS:
            for op in FLOAT_BINARY + COMPARISONS:
                functions.append(binary_check(source, dest, op, op in COMPARISONS))
    for source, _ in COMPLEX:
        for dest, _ in COMPLEX:
            for op in COMPLEX_BINARY + ["==", "!="]:
                functions.append(binary_check(source, dest, op, op in ["==", "!="]))
    # A shift or a bit operation whose result is brought back to the width of the
    # type it started in: 64 << 1 is 128 in an unsigned char and -128 in a signed
    # one, and 200 >> 1 is 100 either way because the value is read as unsigned
    # only when the type is.
    for kind in INTEGERS:
        for op in ["<<", ">>", "&", "|", "^"]:
            for left, right in [(7, 3), (64, 1)]:
                functions.append(shift_check(kind, op, left, right))
    for source in INTEGERS:
        for dest in INTEGERS:
            for op in COMPOUND:
                functions.append(compound_check(source, dest, op))
    for source in FLOATS:
        for dest in FLOATS:
            for op in COMPOUND[:4]:
                functions.append(compound_check(source, dest, op))
    for source, _ in COMPLEX:
        for dest, _ in COMPLEX:
            for op in COMPOUND[:4]:
                functions.append(compound_check(source, dest, op))
    for kind in INTEGERS:
        for op in UNARY:
            functions.append(unary_check(kind, op))
    for kind in FLOATS + [name for name, _ in COMPLEX]:
        for op in UNARY[:3]:
            functions.append(unary_check(kind, op))
    out = [
        "// Every binary operator over every pair of types it takes, and every unary",
        "// operator over every type, worked out while the program runs. Each result is",
        "// mixed into one number, which this program returns, so a build of it can be",
        "// compared with one another compiler makes (6.5.1 to 6.5.9). Generated by",
        "// test/operator_matrix.py: change that, not this.",
        "#include <complex.h>",
        "",
        "static long matrix_hash;",
        "",
        "static void mix(long value) { matrix_hash = (matrix_hash * 31 + value) & 0xfffffff; }",
        "",
    ]
    for function, _ in functions:
        out.append(function)
    out.append("")
    out.append("int main(void) {")
    for _, call in functions:
        out.append(call)
    out.append("\treturn (int)(matrix_hash % 251);")
    out.append("}")
    return "\n".join(out) + "\n"


if __name__ == "__main__":
    print(main(), end="")
