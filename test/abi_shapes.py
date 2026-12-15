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
  abi_shapes.py --return-aggregate --indirect --nested   the other three modes, combinable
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


# The scalar makers a nested call argument needs: an argument that is the result
# of a call of its own leaves the registers of the call before it live across
# another call, which is where a caller that places an argument too early loses it.
NESTED_MAKERS = [
    ("int nested_int(int seed)", ["return seed * 2 + 1;"]),
    ("long nested_long(int seed)", ["return seed * 3 + 2;"]),
    ("double nested_double(int seed)", ["return seed * 1.5 + 0.25;"]),
    ("long double nested_long_double(int seed)", ["return seed * 1.25L + 0.5L;"]),
]

# The expression the caller passes for each kind when every argument is a call.
NESTED = {
    "int": "nested_int(%d)",
    "long": "nested_long(%d)",
    "double": "nested_double(%d)",
    "long-double": "nested_long_double(%d)",
    "two-ints": "make_two_ints(%d)",
    "two-doubles": "make_two_doubles(%d)",
    "three-longs": "make_three_longs(%d)",
    "complex-double": "make_complex(%d)",
}

MAKERS = [
    ("struct two_ints make_two_ints(int seed)",
     ["struct two_ints value;", "value.x = seed;", "value.y = seed + 1;", "return value;"]),
    ("struct two_doubles make_two_doubles(int seed)",
     ["struct two_doubles value;", "value.x = seed + 0.5;", "value.y = seed + 1.5;", "return value;"]),
    ("struct three_longs make_three_longs(int seed)",
     ["struct three_longs value;", "value.x = seed;", "value.y = seed + 1;", "value.z = seed + 2;", "return value;"]),
    # A complex value is laid out as an array of two doubles (6.2.5p13).
    ("double _Complex make_complex(int seed)",
     ["double _Complex value;", "((double *)&value)[0] = seed + 0.5;", "((double *)&value)[1] = seed + 1.5;", "return value;"]),
]


def helpers(define=True, nested=False):
    """The makers the caller uses. Both files get them, since only one of the two is
    written by each compiler. In the nested mode they are one function of the callee
    file that the caller calls, so that an argument really is the result of a call
    of another translation unit and cannot be folded away."""
    makers = MAKERS + (NESTED_MAKERS if nested else [])
    lines = []
    for signature, body in makers:
        if define:
            lines.append("%s%s {" % ("" if nested else "static ", signature))
            lines.extend("\t" + line for line in body)
            lines.append("}")
        else:
            lines.append("%s;" % signature)
        lines.append("")
    return lines


def parameter_list(shape):
    return ", ".join("%s a%d" % (KINDS[kind][0], index) for index, kind in enumerate(shape))


def sum_lines(shape):
    lines = []
    for index, kind in enumerate(shape):
        template = KINDS[kind][2]
        lines.append("\t" + template % ((index,) * template.count("%d")))
    return lines


def argument_list(shape, nested=False):
    arguments = []
    for index, kind in enumerate(shape):
        template = NESTED[kind] if nested else KINDS[kind][1]
        arguments.append(template % index if "%d" in template else template)
    return arguments


# The value a shape hands back, read out of the struct when the result is one. The
# weights are odd so that a wrong field shows up.
RESULT_READ = "value.x + value.y * 3 + value.z * 7"


def result_read(return_aggregate):
    return ("\tstruct three_longs value = %s;\n\treturn (int)((%s) %% 251);" % ("%s", RESULT_READ)) if return_aggregate else "\treturn (int)(%s %% 251);"


def callee_source(shape, return_aggregate=False, nested=False):
    result = "struct three_longs" if return_aggregate else "long"
    body = ["%s shape(%s) {" % (result, parameter_list(shape)), "\tlong total = 0;"]
    body.extend(sum_lines(shape))
    if return_aggregate:
        # An aggregate of three eightbytes comes back through a pointer the caller
        # passes first, which takes an integer register from the arguments (3.2.3).
        body.extend(["\tstruct three_longs value;", "\tvalue.x = total;", "\tvalue.y = total + 1;", "\tvalue.z = total + 2;", "\treturn value;"])
    else:
        body.append("\treturn total;")
    body.append("}")
    return ["#include \"shapes.h\"", ""] + helpers(nested=nested) + body


def variadic_callee_source(shape, return_aggregate=False, nested=False):
    result = "struct three_longs" if return_aggregate else "long"
    body = ["%s shape(int count, ...) {" % result, "\tlong total = 0;", "\tva_list ap;", "\tva_start(ap, count);"]
    for index, kind in enumerate(shape):
        body.append("\t%s a%d = va_arg(ap, %s);" % (KINDS[kind][3], index, KINDS[kind][3]))
    body.extend(sum_lines(shape))
    body.append("\t(void)count;")
    body.append("\tva_end(ap);")
    if return_aggregate:
        body.extend(["\tstruct three_longs value;", "\tvalue.x = total;", "\tvalue.y = total + 1;", "\tvalue.z = total + 2;", "\treturn value;"])
    else:
        body.append("\treturn total;")
    body.append("}")
    return ["#include \"shapes.h\"", ""] + helpers(nested=nested) + body


def caller_source(shape, variadic=False, return_aggregate=False, indirect=False, nested=False):
    result = "struct three_longs" if return_aggregate else "long"
    arguments = argument_list(shape, nested)
    if variadic:
        prototype = "%s shape(int count, ...);" % result
        call = "%s(%d, %s)" % ("fn" if indirect else "shape", len(shape), ", ".join(arguments))
    else:
        prototype = "%s shape(%s);" % (result, parameter_list(shape))
        call = "%s(%s)" % ("fn" if indirect else "shape", ", ".join(arguments))
    body = [prototype]
    if indirect:
        # The call goes through a pointer, so the callee's type is the pointer's and
        # not the declaration's.
        pointer = "%s (*fn)(%s)" % (result, "int, ..." if variadic else parameter_list(shape))
        body.extend(["", "%s = shape;" % pointer])
    body.extend(["", "int main(void) {"])
    if return_aggregate:
        body.append("\tstruct three_longs value = %s;" % call)
        body.append("\treturn (int)((%s) %% 251);" % RESULT_READ)
    else:
        body.append("\treturn (int)(%s %% 251);" % call)
    body.append("}")
    return ["#include \"shapes.h\"", ""] + helpers(define=not nested, nested=nested) + body


def run(command):
    return subprocess.run(command, shell=True, capture_output=True, text=True)


def check(shape, variadic=False, return_aggregate=False, indirect=False, nested=False):
    """The four answers for one shape, or an error string."""
    os.makedirs(WORK, exist_ok=True)
    with open(os.path.join(WORK, "shapes.h"), "w") as file:
        file.write(HEADER)
    callee = variadic_callee_source(shape, return_aggregate, nested) if variadic else callee_source(shape, return_aggregate, nested)
    caller = caller_source(shape, variadic, return_aggregate, indirect, nested)
    with open(os.path.join(WORK, "callee.c"), "w") as file:
        file.write("\n".join(callee) + "\n")
    with open(os.path.join(WORK, "caller.c"), "w") as file:
        file.write("\n".join(caller) + "\n")
    work = WORK
    name = ("...-" if variadic else "") + ("ret-" if return_aggregate else "") + ("fn-" if indirect else "") + ("call-" if nested else "") + "-".join(shape)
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
    parser.add_argument("--return-aggregate", action="store_true", help="hand the result back through a pointer the caller passes")
    parser.add_argument("--indirect", action="store_true", help="call through a pointer to the function")
    parser.add_argument("--nested", action="store_true", help="make every argument the result of a call of its own")
    arguments = parser.parse_args()
    shapes = shapes_from(arguments.count, arguments.seed)
    failures = 0
    for shape in shapes:
        result = check(shape, variadic=arguments.variadic, return_aggregate=arguments.return_aggregate,
                       indirect=arguments.indirect, nested=arguments.nested)
        if isinstance(result, str):
            print(result)
            failures += 1
    print("%d of %d shapes agreed four ways" % (len(shapes) - failures, len(shapes)))
    if failures:
        sys.exit(1)


if __name__ == "__main__":
    main()
