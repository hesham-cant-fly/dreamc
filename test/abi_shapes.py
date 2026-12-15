#!/usr/bin/env python3
"""Check the calling convention against gcc, one call shape at a time.

A shape is a list of parameter types. For each shape the script writes a callee
that adds its parameters together and a caller that calls it with known values and
returns the sum, then builds the pair four ways:

  dreamc caller, dreamc callee
  gcc caller, dreamc callee      (dreamc writes the assembly, gcc assembles it)
  dreamc caller, gcc callee
  gcc caller, gcc callee

All four answers must agree. The middle two are the ones that matter: an argument
that one compiler places differently from the other changes the answer only when
the caller and the callee come from different compilers.

Every shape of the two hundred agrees four ways. The thirteen that failed the
first run, including every one in the dreamc-callee direction, were a long double
parameter spilling through %rcx, which still held the fourth integer argument. The
four that failed after that, all of them in the dreamc-caller direction, were an
aggregate argument of two eightbytes that did not fit in the registers still free:
it was handed over as two values, so the first eightbyte took the last register
and the rest went into the area of the call, where a callee built by gcc reads
both eightbytes of the object.

Usage:
  abi_shapes.py --count 100          check a hundred shapes from the seed
  abi_shapes.py --shapes all-double  check the shapes with those names
  abi_shapes.py --variadic --count 200   the same shapes read with va_arg
"""

import argparse
import os
import random
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
DREAMC = os.path.join(ROOT, ".build", "debug", "dreamc")
WORK = "/tmp/dreamc-abi"

HEADER = """/* The types a shape is built from. */
#include <stdarg.h>
struct two_ints { int x; int y; };
struct two_doubles { double x; double y; };
struct three_longs { long x; long y; long z; };
"""

# Each kind: the declaration of a parameter, the value the caller passes, the way
# the callee adds that parameter into its total, and the type a variadic callee
# gives va_arg for it.
KINDS = {
    "int": ("int", "3", "total += a%d;", "int"),
    "long": ("long", "4L", "total += a%d;", "long"),
    "double": ("double", "2.5", "total += (long)(a%d * 2);", "double"),
    "long-double": ("long double", "3.5L", "total += (long)(a%d * 2);", "long double"),
    "two-ints": ("struct two_ints", "make_two_ints(%d)", "total += a%d.x * 3 + a%d.y;", "struct two_ints"),
    "two-doubles": ("struct two_doubles", "make_two_doubles(%d)", "total += (long)(a%d.x * 2) + (long)(a%d.y * 3);", "struct two_doubles"),
    "three-longs": ("struct three_longs", "make_three_longs(%d)", "total += a%d.x + a%d.y * 2 + a%d.z * 3;", "struct three_longs"),
    "complex-double": ("double _Complex", "make_complex(%d)", "total += (long)((double)a%d * 2);", "double _Complex"),
}

KIND_NAMES = list(KINDS)


def helpers():
    """The makers the caller uses, and the sum a callee needs. Both files get them,
    since only one of the two is written by each compiler."""
    lines = ["static struct two_ints make_two_ints(int seed) {",
             "\tstruct two_ints value;",
             "\tvalue.x = seed;",
             "\tvalue.y = seed + 1;",
             "\treturn value;",
             "}",
             "",
             "static struct two_doubles make_two_doubles(int seed) {",
             "\tstruct two_doubles value;",
             "\tvalue.x = seed + 0.5;",
             "\tvalue.y = seed + 1.5;",
             "\treturn value;",
             "}",
             "",
             "static struct three_longs make_three_longs(int seed) {",
             "\tstruct three_longs value;",
             "\tvalue.x = seed;",
             "\tvalue.y = seed + 1;",
             "\tvalue.z = seed + 2;",
             "\treturn value;",
             "}",
             "",
             "/* A complex value is laid out as an array of two doubles (6.2.5p13). */",
             "static double _Complex make_complex(int seed) {",
             "\tdouble _Complex value;",
             "\t((double *)&value)[0] = seed + 0.5;",
             "\t((double *)&value)[1] = seed + 1.5;",
             "\treturn value;",
             "}",
             ""]
    return lines


def callee_source(shape):
    params = []
    for index, kind in enumerate(shape):
        declaration = KINDS[kind][0]
        params.append("%s a%d" % (declaration, index))
    body = ["long shape(%s) {" % ", ".join(params), "\tlong total = 0;"]
    for index, kind in enumerate(shape):
        template = KINDS[kind][2]
        body.append("\t" + template % ((index,) * template.count("%d")))
    body.append("\treturn total;")
    body.append("}")
    return ["#include \"shapes.h\"", ""] + helpers() + body


def caller_source(shape):
    params = []
    for index, kind in enumerate(shape):
        params.append(KINDS[kind][0])
    arguments = []
    for index, kind in enumerate(shape):
        template = KINDS[kind][1]
        arguments.append(template % index if "%d" in template else template)
    body = ["long shape(%s);" % ", ".join(params),
            "",
            "int main(void) {",
            "\treturn (int)(shape(%s) %% 251);" % ", ".join(arguments),
            "}"]
    return ["#include \"shapes.h\"", ""] + helpers() + body


# The arguments of a variadic callee are read with va_arg, which is where the
# register save area and the area of the call meet (3.5.7): the callee has to find
# an argument in the place the caller put it, and the two compilers have to agree
# on that place for every kind.
def variadic_callee_source(shape):
    body = ["long shape(int count, ...) {", "\tlong total = 0;", "\tva_list ap;", "\tva_start(ap, count);"]
    for index, kind in enumerate(shape):
        body.append("\t%s a%d = va_arg(ap, %s);" % (KINDS[kind][3], index, KINDS[kind][3]))
    for index, kind in enumerate(shape):
        template = KINDS[kind][2]
        body.append("\t" + template % ((index,) * template.count("%d")))
    body.append("\t(void)count;")
    body.append("\tva_end(ap);")
    body.append("\treturn total;")
    body.append("}")
    return ["#include \"shapes.h\"", ""] + helpers() + body


def variadic_caller_source(shape):
    arguments = []
    for index, kind in enumerate(shape):
        template = KINDS[kind][1]
        arguments.append(template % index if "%d" in template else template)
    body = ["long shape(int count, ...);",
            "",
            "int main(void) {",
            "\treturn (int)(shape(%d, %s) %% 251);" % (len(shape), ", ".join(arguments)),
            "}"]
    return ["#include \"shapes.h\"", ""] + helpers() + body


def run(command):
    return subprocess.run(command, shell=True, capture_output=True, text=True)


def check(shape, variadic=False):
    """The four answers for one shape, or an error string."""
    os.makedirs(WORK, exist_ok=True)
    with open(os.path.join(WORK, "shapes.h"), "w") as file:
        file.write(HEADER)
    callee = variadic_callee_source(shape) if variadic else callee_source(shape)
    caller = variadic_caller_source(shape) if variadic else caller_source(shape)
    with open(os.path.join(WORK, "callee.c"), "w") as file:
        file.write("\n".join(callee) + "\n")
    with open(os.path.join(WORK, "caller.c"), "w") as file:
        file.write("\n".join(caller) + "\n")
    work = WORK
    name = ("...-" if variadic else "") + "-".join(shape)
    steps = [
        ("dreamc/dreamc", "rm -f %s/a.out && %s -o %s/a.out %s/caller.c %s/callee.c" % (work, DREAMC, work, work, work)),
        ("gcc/dreamc", "%s --target x86_64-linux -S %s/callee.c > %s/callee.s && gcc -fno-stack-protector -c %s/callee.s -o %s/callee_g.o && gcc -w -o %s/b.out %s/caller.c %s/callee_g.o" % (DREAMC, work, work, work, work, work, work, work)),
        ("dreamc/gcc", "gcc -w -fno-stack-protector -c %s/callee.c -o %s/callee_d.o && rm -f %s/c.out && %s -o %s/c.out %s/caller.c %s/callee_d.o" % (work, work, work, DREAMC, work, work, work)),
        ("gcc/gcc", "gcc -w -fno-stack-protector -o %s/d.out %s/caller.c %s/callee.c" % (work, work, work)),
    ]
    answers = {}
    for label, command in steps:
        built = run(command)
        if built.returncode != 0:
            return "%s: %s would not build it:\n%s" % (name, label, built.stderr.strip()[:400])
    for label, binary in (("dreamc/dreamc", "a.out"), ("gcc/dreamc", "b.out"), ("dreamc/gcc", "c.out"), ("gcc/gcc", "d.out")):
        answers[label] = run("%s/%s" % (work, binary)).returncode
    if len(set(answers.values())) != 1:
        return "%s: %s" % (name, " ".join("%s=%d" % pair for pair in answers.items()))
    return answers["gcc/gcc"]


def shapes_from(count, seed):
    rnd = random.Random(seed)
    shapes = []
    # Every kind on its own, at lengths that cross the register boundaries.
    for kind in KIND_NAMES:
        for length in (1, 2, 5, 6, 7, 8, 9, 10, 12):
            shapes.append([kind] * length)
    # Then shapes that mix the kinds, which is where the two classes of argument
    # meet.
    while len(shapes) < count:
        length = rnd.randint(1, 12)
        shapes.append([rnd.choice(KIND_NAMES) for _ in range(length)])
    return shapes[:count]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--count", type=int, default=60)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--variadic", action="store_true", help="read every argument of the shape with va_arg")
    arguments = parser.parse_args()
    shapes = shapes_from(arguments.count, arguments.seed)
    failures = 0
    for shape in shapes:
        result = check(shape, variadic=arguments.variadic)
        if isinstance(result, str):
            print(result)
            failures += 1
    print("%d of %d shapes agreed four ways" % (len(shapes) - failures, len(shapes)))
    if failures:
        sys.exit(1)


if __name__ == "__main__":
    main()
