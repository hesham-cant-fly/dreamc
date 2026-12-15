#!/usr/bin/env python3
"""Generate a random C program from a seed.

The program mixes many expressions over fifteen types, casts, compound
assignments, the stepping operators and conditional expressions into one hash it
returns, so a build of it can be compared with the answer another compiler gives
for the same file. It also uses a bounds-safe arena allocator, arrays and
pointers into it, structs passed and returned by value, three functions, and a
loop with a bounded trip count, which is where a code generator's bugs live.

Usage: random_programs.py --seed N > program.c

A seed whose program once failed is kept in test/random_seeds.txt with the exit
code gcc gives it, and test/random_check.py runs them all again.
"""

import argparse
import random

TYPES = ["int", "unsigned int", "char", "signed char", "unsigned char", "short",
         "unsigned short", "long", "unsigned long", "long long", "unsigned long long",
         "float", "double", "long double", "_Bool"]

# The operators are split by what they take: a bit operator needs two integers, an
# arithmetic or comparison operator takes any arithmetic type. A generated program
# has to be valid C, so an expression carries which of the two it is.
UNSIGNED = ["unsigned int", "unsigned char", "unsigned short", "unsigned long",
            "unsigned long long"]
SIGNED = ["int", "char", "signed char", "short", "long", "long long", "float",
          "double", "long double"]

INT_BIN = ["+", "-", "*", "&", "|", "^", "<", ">", "<=", ">=", "==", "!=", "&&", "||"]
NUM_BIN = ["+", "-", "*", "<", ">", "<=", ">=", "==", "!=", "&&", "||"]
INT_UN = ["-", "+", "~", "!"]
# No unary minus on a floating point value: converting a negative one to an unsigned
# type is undefined, so a generated program that did it would be a different program
# in every compiler (6.3.1.4p1).
NUM_UN = ["+", "!"]
INT_COMPOUND = ["+=", "-=", "*=", "^=", "|=", "&="]
NUM_COMPOUND = ["+=", "-=", "*="]


def integer_leaf(rnd):
    kind = rnd.random()
    if kind < 0.40:
        return str(rnd.randint(-8, 8))
    if kind < 0.70:
        return rnd.choice(["a", "b"])
    if kind < 0.85:
        return "table[(%d) & 7]" % rnd.randint(-9, 9)
    return "((%s)%d)" % (rnd.choice(["int", "unsigned int", "char", "short", "long",
                                    "unsigned long", "long long", "_Bool"]), rnd.randint(-5, 5))


def integer_expr(depth, rnd):
    """An expression of an integer type."""
    if depth <= 0 or rnd.random() < 0.3:
        return integer_leaf(rnd)
    kind = rnd.random()
    if kind < 0.15:
        return "(%s(%s))" % (rnd.choice(INT_UN), integer_expr(depth - 1, rnd))
    if kind < 0.25:
        return "(%s ? %s : %s)" % (integer_expr(depth - 1, rnd), integer_expr(depth - 1, rnd), integer_expr(depth - 1, rnd))
    op = rnd.choice(INT_BIN)
    if op in ("<<", ">>"):
        return "((%s) & 0xff) %s %d" % (integer_expr(depth - 1, rnd), op, rnd.randint(0, 7))
    if op in ("/", "%"):
        return "(%s %s ((%s & 7) + 1))" % (integer_expr(depth - 1, rnd), op, integer_expr(depth - 1, rnd))
    return "(%s %s %s)" % (integer_expr(depth - 1, rnd), op, integer_expr(depth - 1, rnd))


def value_expr(depth, rnd):
    """An expression of any arithmetic type, which an object of any type can hold."""
    kind = rnd.random()
    if kind < 0.45:
        target = rnd.choice(TYPES)
        inner = integer_expr(depth, rnd)
        if target in UNSIGNED:
            # A negative value converted to an unsigned type is well defined for an
            # integer and undefined for a floating point one (6.3.1.4p1).
            return "((%s)((%s) & 0x7fffffff))" % (target, inner)
        return "((%s)(%s))" % (target, inner)
    if kind < 0.60:
        return "((%s)(%s))" % (rnd.choice(SIGNED), rnd.choice(["1.5", "2.25", "0.5", "3.0"]))
    if depth <= 0:
        return integer_expr(0, rnd)
    if kind < 0.70:
        return "(%s(%s))" % (rnd.choice(NUM_UN), value_expr(depth - 1, rnd))
    if kind < 0.80:
        return "(%s ? %s : %s)" % (integer_expr(depth - 1, rnd), value_expr(depth - 1, rnd), value_expr(depth - 1, rnd))
    op = rnd.choice(NUM_BIN)
    return "(%s %s %s)" % (value_expr(depth - 1, rnd), op, value_expr(depth - 1, rnd))


FLOATS = ["float", "double", "long double"]
INTEGERS = [name for name in TYPES if name not in FLOATS]


def value_for(target_type, depth, rnd):
    """An expression an object of that type can hold without undefined behaviour.

    A floating point value converted to an integer type is undefined when its
    integral part does not fit (6.3.1.4p1), and a negative one converted to an
    unsigned type is undefined as well, so an integer object is filled from an
    integer expression masked to a value every type here holds."""
    if target_type in INTEGERS:
        return "((%s)((%s) & 0x7fffffff))" % (target_type, integer_expr(depth, rnd))
    return value_expr(depth, rnd)


def long_of(name, type_name):
    """The value of an object as a long. A floating point one is clamped first,
    because converting a value outside the range of long is undefined (6.3.1.4p1)
    and an integer expression here can be as large as an unsigned long."""
    if type_name in FLOATS:
        return "((long)((%s) > 1000 ? 1000 : ((%s) < -1000 ? -1000 : (%s))))" % (name, name, name)
    return "((long)%s)" % name


def compound_expr(rnd, target_type):
    """An expression a compound assignment on an object of that type can apply."""
    if target_type in ("float", "double", "long double"):
        return rnd.choice(NUM_COMPOUND), value_expr(2, rnd)
    return rnd.choice(INT_COMPOUND), integer_expr(2, rnd)


def function(name, rnd):
    """One function: a table, four locals of random types, and expressions over
    them mixed into the hash."""
    lines = ["static long %s(long a, long b) {" % name,
             "\tint table[8];",
             "\tint i;"]
    for i in range(8):
        lines.append("\ttable[%d] = %d;" % (i, rnd.randint(-20, 20)))
    types = {}
    for name in ["c", "d", "e", "g"]:
        t = rnd.choice(TYPES)
        types[name] = t
        lines.append("\t%s %s = %s;" % (t, name, value_for(t, 2, rnd)))
    for _ in range(6):
        t = rnd.choice(TYPES)
        cast = "(%s)(%s)" % (t, value_for(t, 2, rnd))
        lines.append("\t{ %s v = %s; mix(%s); mix(%s); }" % (t, value_for(t, 3, rnd), long_of("v", t), long_of(cast, t)))
    for _ in range(4):
        t = rnd.choice(TYPES)
        op, value = compound_expr(rnd, t)
        lines.append("\t{ %s v = %d; v %s %s; mix(%s); }" % (t, rnd.randint(-4, 4), op, value, long_of("v", t)))
    # The statements a code generator gets wrong: a switch with fallthrough, a
    # do-while, a while with a continue, a forward goto, and a variable length array.
    lines.append("\tswitch ((int)(a & 3)) {")
    lines.append("\tcase 0: mix(1);")
    lines.append("\tcase 1: mix(2); break;")
    lines.append("\tcase 2: mix(3); break;")
    lines.append("\tdefault: mix(4);")
    lines.append("\t}")
    lines.append("\t{ int k = 0; do { mix(k); k++; } while (k < 3); }")
    lines.append("\t{ int k = 0; while (k < 4) { k++; if (k == 2) continue; mix(k); } }")
    lines.append("\t{ int k = 0; goto halfway; halfway: k = k + 5; mix(k); }")
    lines.append("\t{ int n = (int)(b & 3) + 1; int vla[n]; int k; for (k = 0; k < n; k++) vla[k] = k; mix(vla[n - 1]); }")
    lines.append("\tfor (i = 0; i < 8; i++) { mix(table[i]); table[i] += (int)(a - b); }")
    lines.append("\tfor (i = 0; i < 4; i++) { mix((long)table[i * 2] * (long)table[i * 2 + 1]); }")
    lines.append("\tmix(%s + %s);" % (long_of("c", types["c"]), long_of("d", types["d"])))
    lines.append("\treturn %s * 3 + %s;" % (long_of("c", types["c"]), long_of("d", types["d"])))
    lines.append("}")
    return lines


def program(seed):
    rnd = random.Random(seed)
    out = [
        "/* Generated by test/random_programs.py from seed %d: change that, not this. */" % seed,
        "#include <stdarg.h>",
        "",
        "static long hash;",
        "static void mix(long v) { hash = (hash * 31 + v) & 0xfffffff; }",
        "",
        "static unsigned char arena[512];",
        "static int arena_used;",
        "",
        "static void *alloc(int size) {",
        "\tint at = (arena_used + 7) & ~7;",
        "\tif (size <= 0 || at + size > (int)sizeof arena) return 0;",
        "\tarena_used = at + size;",
        "\treturn arena + at;",
        "}",
        "",
        "struct point { int x; int y; long tag; };",
        "",
        "union bits { int whole; unsigned char part[4]; };",
        "",
        "enum colour { RED, GREEN = 5, BLUE };",
        "",
        "struct pair { struct point first; struct point second; };",
        "",
        "struct flags { unsigned low : 3; unsigned high : 5; int signed_bits : 7; unsigned wide : 12; unsigned top : 24; };",
        "",
        "struct bundle { int items[4]; struct point at; };",
        "",
        "struct nested { struct bundle inner; const int marker; char label[4]; };",
        "",
        "union either { struct point as_point; long as_number; };",
        "",
        "static long use_nested(struct nested n) { return (long)n.inner.items[1] + n.inner.at.x + n.marker + n.label[0]; }",
        "",
        "static const int held = 41;",
        "",
        "static const int *point_at_held(void) { return &held; }",
        "",
        "static long add_two(long a, long b) { return a + b; }",
        "",
        "static long times_two(long a, long b) { return a * b; }",
        "",
        "static struct point fill(struct point *out, int x, int y) {",
        "\tout->x = x;",
        "\tout->y = y;",
        "\tout->tag = (long)x + y;",
        "\treturn *out;",
        "}",
        "",
        "static int char_rank(char c) {",
        "\tif (c < 'a') return 0;",
        "\tif (c == 'a') return 1;",
        "\treturn 2;",
        "}",
        "",
        "static struct point make_point(int x, int y) {",
        "\tstruct point p;",
        "\tp.x = x;",
        "\tp.y = y;",
        "\tp.tag = (long)x * 31 + y;",
        "\treturn p;",
        "}",
        "",
        "static long use_point(struct point p) { return p.tag * 3 + p.x - p.y; }",
        "",
        "static long use_union(union bits u) { return (long)u.whole + u.part[0] + u.part[3]; }",
        "",
        "static long use_enum(enum colour c) { return (long)c + 1; }",
        "",
        "static long use_pair(struct pair p) { return p.first.x + p.second.y + p.first.tag - p.second.tag; }",
        "",
        "static long use_flags(struct flags f) { return (long)f.low + (long)f.high + (long)f.signed_bits + (long)f.wide + (long)f.top; }",
        "",
        "static long use_bundle(struct bundle b) { return (long)b.items[0] + b.items[3] + b.at.x - b.at.y; }",
        "",
        "static long count_calls(void) {",
        "\tstatic long calls;",
        "\tcalls += 1;",
        "\treturn calls;",
        "}",
        "",
        "static struct point shift_point(struct point p, int by) {",
        "\tp.x += by;",
        "\tp.y -= by;",
        "\tp.tag += by * 31;",
        "\treturn p;",
        "}",
        "",
        # Recursion that hands an aggregate down and back up.
        "static struct point walk(struct point p, int depth) {",
        "\tif (depth <= 0) return p;",
        "\treturn walk(shift_point(p, depth), depth - 1);",
        "}",
        "",
        "static long sum_flags(struct flags f, int depth) {",
        "\tif (depth <= 0) return use_flags(f);",
        "\tf.low = (unsigned)((f.low + 1) & 7u);",
        "\treturn (long)f.high + sum_flags(f, depth - 1);",
        "}",
        "",
        # A function pointer reached through a struct, and an array of bit-field
        # structs handed over by value inside another struct.
        "struct holder { long (*call)(long, long); };",
        "",
        "struct flag_box { struct flags items[3]; };",
        "",
        "static long use_flag_box(struct flag_box b) {",
        "\treturn use_flags(b.items[0]) + use_flags(b.items[1]) * 3 + use_flags(b.items[2]) * 7;",
        "}",
        "",
        # A union read as an array of bytes and as a bit-field struct.
        "union shape_bits { unsigned char bytes[8]; struct flags parts; };",
        "",
        "static long use_shape_bits(union shape_bits u) {",
        "\treturn use_flags(u.parts) + (long)u.bytes[0] * 5 + (long)u.bytes[7] * 11;",
        "}",
        "",
        # A variadic callee that reads its arguments in a loop: each one says what
        # kind the next is, so the va_list is walked over mixed kinds.
        "static long mixed_varargs(int count, ...) {",
        "\tva_list ap;",
        "\tlong total = 0;",
        "\tint k;",
        "\tva_start(ap, count);",
        "\tfor (k = 0; k < count; k++) {",
        "\t\tint kind = va_arg(ap, int);",
        "\t\tif (kind == 0) {",
        "\t\t\ttotal += (long)va_arg(ap, int);",
        "\t\t} else if (kind == 1) {",
        "\t\t\ttotal += (long)(va_arg(ap, double) * 2);",
        "\t\t} else if (kind == 2) {",
        "\t\t\ttotal += (long)(va_arg(ap, long double) * 3);",
        "\t\t} else {",
        "\t\t\tstruct point inside = va_arg(ap, struct point);",
        "\t\t\ttotal += inside.tag + inside.x - inside.y;",
        "\t\t}",
        "\t}",
        "\tva_end(ap);",
        "\treturn total;",
        "}",
        "",
        # A struct that holds an array of pointers, walked and dereferenced.
        "struct pointers { int *slots[4]; };",
        "",
        "static long use_pointers(struct pointers p) {",
        "\tlong total = 0;",
        "\tint k;",
        "\tfor (k = 0; k < 4; k++) total += (long)*p.slots[k];",
        "\treturn total;",
        "}",
        "",
        # Recursion whose result is a struct built out of the result of the call
        # below it.
        "static struct point grow(struct point p, int depth) {",
        "\tstruct point next;",
        "\tif (depth <= 0) return p;",
        "\tnext = grow(p, depth - 1);",
        "\tnext.x += depth;",
        "\tnext.tag += next.x;",
        "\treturn next;",
        "}",
        "",
    ]
    for index in range(3):
        out.extend(function("f%d" % index, rnd))
        out.append("")
    out.extend([
        "int main(void) {",
        "\tint i;",
        "\tfor (i = 0; i < 8; i++) {",
        "\t\tmix(f0(i, -i));",
        "\t\tmix(f1(i * 3, i + 1));",
        "\t\tmix(f2(i, i ^ 5));",
        "\t}",
        "\tint *values = alloc(4 * (int)sizeof(int));",
        "\tif (values) {",
        "\t\tfor (i = 0; i < 4; i++) values[i] = i * 7 - 3;",
        "\t\tmix(values[2] + *(values + 3));",
        "\t\tmix((long)(&values[3] - &values[0]));",
        "\t\t*(values + 1) += 5;",
        "\t\tmix(values[1]);",
        "\t}",
        "\tlong *big = alloc(3 * (int)sizeof(long));",
        "\tif (big) {",
        "\t\tbig[0] = 7;",
        "\t\tbig[1] = big[0] * 3;",
        "\t\tbig[2] = big[1] - big[0];",
        "\t\tmix(big[2]);",
        "\t}",
        "\tstruct point p = make_point(3, 4);",
        "\tmix(use_point(p));",
        "\tstruct point q = use_point(p) > 0 ? make_point(1, 2) : p;",
        "\tmix(use_point(q));",
        "\tstruct point *pp = &p;",
        "\tpp->x += 2;",
        "\tmix(use_point(*pp));",
        "\tstruct point r = shift_point(p, (int)(i & 3));",
        "\tmix(use_point(r));",
        "\tunion bits u;",
        "\tu.whole = (int)(i * 7 + 3);",
        "\tu.part[1] = (unsigned char)(i & 0xff);",
        "\tmix(use_union(u));",
        "\tmix((long)(sizeof(struct point) + sizeof(union bits)));",
        "\tstruct pair two;",
        "\ttwo.first = make_point(1, 2);",
        "\ttwo.second = shift_point(two.first, 2);",
        "\tmix(use_pair(two));",
        "\tenum colour c = (i & 1) ? GREEN : BLUE;",
        "\tswitch (c) { case RED: mix(1); break; case GREEN: mix(2); break; default: mix(3); }",
        "\tmix(use_enum(c));",
        "\tlong (*fp)(long, long) = f0;",
        "\tmix(fp(1, 2));",
        "\tstruct flags fl = { .low = 5, .high = 17, .signed_bits = -3, .wide = 4000, .top = 16777215 };",
        "\tfl.low = (unsigned)(i & 7);",
        "\tfl.high += (unsigned)(i & 3);",
        "\tfl.wide ^= (unsigned)(i * 137 & 4095);",
        "\tfl.top -= (unsigned)(i & 255);",
        "\tmix(use_flags(fl));",
        "\tint designated[4] = { [2] = 7, [0] = 1 };",
        "\tmix(designated[2] + designated[0] + designated[3]);",
        "\tstruct pair dp = { .second = { .x = 5, .y = 6 }, .first.tag = 9 };",
        "\tmix(use_pair(dp));",
        "\tchar word[] = \"abcde\";",
        "\tchar *cursor = word;",
        "\twhile (*cursor != 0) { mix((long)*cursor); cursor++; }",
        "\tmix((long)sizeof word);",
        "\tmix((long)(word[2]));",
        "\tmix((long)(((unsigned char *)values)[0]));",
        "\tmix(use_point((struct point){ .x = (int)(i + 1), .y = 2 }));",
        "\tmix((long)((int[]){ i, i + 1, i + 2 }[1]));",
        "\tstruct point *made = &(struct point){ 11, 12 };",
        "\tmade->x += 1;",
        "\tmix(use_point(*made));",
        "\tstruct nested nest = { { { 1, 2, 3, 4 }, { 5, 6, 7 } }, 9, { 'x', 'y', 0 } };",
        "\tmix(use_nested(nest));",
        "\tmix((long)*point_at_held());",
        "\tmix((long)char_rank((char)('a' + (i & 1))));",
        "\tchar letters[3] = { 'a', 'z', 'A' };",
        "\tmix((long)(letters[1] > letters[2]));",
        "\tmix((long)(letters[0] == 'a'));",
        "\tunion either pair;",
        "\tpair.as_point = make_point(2, 3);",
        "\tmix(pair.as_point.x + pair.as_point.y);",
        "\tpair.as_number = 1234;",
        "\tmix(pair.as_number);",
        "\tlong (*const table_of_functions[2])(long, long) = { add_two, times_two };",
        "\tint k;",
        "\tfor (k = 0; k < 2; k++) mix(table_of_functions[k](3, 4));",
        "\tstruct point filled;",
        "\tmix(use_point(fill(&filled, 5, 6)));",
        "\tint grid[3][4];",
        "\tint row, column, sum = 0;",
        "\tfor (row = 0; row < 3; row++) { for (column = 0; column < 4; column++) grid[row][column] = row * 4 + column; }",
        "\tfor (row = 0; row < 3; row++) { for (column = 0; column < 4; column++) sum += grid[row][column]; }",
        "\tmix((long)sum);",
        "\tstruct bundle bun = { { 1, 2, 3, 4 }, { 7, 8, 9 } };",
        "\tmix(use_bundle(bun));",
        "\tbun.items[2] = (int)(i + 5);",
        "\tmix(use_bundle(bun));",
        "\tconst int *read_only = &grid[0][0];",
        "\tmix((long)*read_only);",
        "\tint *const fixed = &grid[1][1];",
        "\tmix((long)*fixed);",
        "\tlong (*same_type)(long, long) = f1;",
        "\tmix(same_type(2, 3));",
        "\tmix(count_calls());",
        "\tmix(count_calls());",
        "\tvoid *address = (void *)values;",
        "\tmix((long)((int *)address)[1]);",
        "\tlong (*cast_pointer)(long, long) = (long (*)(long, long))f2;",
        "\tmix(cast_pointer(4, 5));",
        # A struct assigned to itself and to a copy of itself, through pointers and
        # array elements that name the same object.
        "\tstruct point selfy = make_point(7, 8);",
        "\tstruct point *same = &selfy;",
        "\t*same = selfy;",
        "\tselfy = *same;",
        "\t*same = *same;",
        "\tmix(use_point(selfy));",
        "\tstruct point couple[2];",
        "\tcouple[0] = make_point(1, 2);",
        "\tcouple[1] = couple[0];",
        "\tcouple[0] = couple[1];",
        "\tcouple[1] = couple[1];",
        "\tmix(use_point(couple[0]) + use_point(couple[1]));",
        "\tstruct pair overlapping;",
        "\toverlapping.first = make_point(3, 4);",
        "\toverlapping.second = overlapping.first;",
        "\toverlapping.first = overlapping.second;",
        "\tmix(use_pair(overlapping));",
        "\tunion either alias_union;",
        "\talias_union.as_point = make_point(5, 6);",
        "\talias_union.as_point = alias_union.as_point;",
        "\tmix(alias_union.as_point.x + alias_union.as_point.y);",
        # A chain of pointers to the function, and one reached through a struct.
        "\tlong (*chain_one)(long, long) = add_two;",
        "\tlong (**chain_two)(long, long) = &chain_one;",
        "\tlong (***chain_three)(long, long) = &chain_two;",
        "\tmix((**chain_three)(3, 4));",
        "\tmix((***chain_three)(5, 6));",
        "\tlong (**picked)(long, long) = (i & 1) ? &chain_one : chain_two;",
        "\tmix((*picked)(1, 2));",
        "\tstruct holder hold = { times_two };",
        "\tstruct holder *hold_at = &hold;",
        "\tmix(hold_at->call(2, 3));",
        "\tmix((*hold_at->call)(4, 5));",
        # An array of bit-field structs, each element handed over by value.
        "\tstruct flags flag_array[3];",
        "\tflag_array[0] = fl;",
        "\tflag_array[1] = fl;",
        "\tflag_array[2] = fl;",
        "\tflag_array[2].low = (unsigned)(i & 7);",
        "\tflag_array[1].wide = (unsigned)((i * 11) & 4095);",
        "\tmix(use_flags(flag_array[0]) + use_flags(flag_array[1]) + use_flags(flag_array[2]));",
        "\tstruct flag_box boxed = { { flag_array[0], flag_array[1], flag_array[2] } };",
        "\tmix(use_flag_box(boxed));",
        # Recursion that carries an aggregate each way.
        "\tstruct point walked = walk(make_point(1, 2), (int)(i & 3));",
        "\tmix(use_point(walked));",
        "\tmix(sum_flags(fl, (int)(i & 3)));",
        # A union whose members are an array and a bit-field struct, read both ways.
        "\tunion shape_bits view;",
        # The union is cleared through the bytes first: a bit-field struct leaves the
        # bits of its last byte that no field covers, and reading them would be an
        # indeterminate value, which is a different program in every compiler.
        "\t{ int k; for (k = 0; k < 8; k++) view.bytes[k] = 0; }",
        "\tview.parts.low = 3u;",
        "\tview.parts.high = 9u;",
        "\tview.parts.signed_bits = -5;",
        "\tview.parts.wide = 1234u;",
        "\tview.parts.top = 70000u;",
        "\tmix(use_shape_bits(view));",
        "\tview.bytes[1] = (unsigned char)(i & 0xff);",
        "\tmix(use_shape_bits(view));",
        "\tmix((long)view.bytes[3] + (long)view.bytes[6] * 3);",
        # A variadic callee that walks its own va_list over mixed kinds.
        "\tmix(mixed_varargs(4, 0, 7, 1, 2.5, 2, 3.5L, 3, make_point(1, 2)));",
        "\tmix(mixed_varargs(3, 1, 1.5, 0, -4, 3, make_point(3, 5)));",
        "\tmix(mixed_varargs(1, 2, 0.5L));",
        # A struct holding an array of pointers, walked and dereferenced.
        "\tint cells[4];",
        "\tcells[0] = (int)(i + 11);",
        "\tcells[1] = (int)(i * 2 + 22);",
        "\tcells[2] = (int)(i * 3 + 33);",
        "\tcells[3] = (int)(i * 4 + 44);",
        "\tstruct pointers held = { { &cells[0], &cells[1], &cells[2], &cells[3] } };",
        "\tmix(use_pointers(held));",
        "\theld.slots[2] = &cells[0];",
        "\tmix(use_pointers(held));",
        "\tmix((long)*held.slots[3]);",
        # A goto out of two loops, with a local that stays live across it.
        "\tint carried = 7;",
        "\tint outer, inner;",
        "\tfor (outer = 0; outer < 3; outer++) {",
        "\t\tfor (inner = 0; inner < 3; inner++) {",
        "\t\t\tint keep = outer * 3 + inner;",
        "\t\t\tif (keep == 4) { carried += inner; goto out_of_loops; }",
        "\t\t\tmix(keep);",
        "\t\t}",
        "\t}",
        "out_of_loops:",
        "\tmix(carried + outer);",
        # Recursion that returns a struct built out of its own result.
        "\tstruct point grown = grow(make_point(2, 3), (int)(i & 3) + 1);",
        "\tmix(use_point(grown));",
        "\tchar *bytes = (char *)&bun;",
        "\tmix((long)bytes[0]);",
        "\tmix((long)sizeof(struct bundle));",
        "\treturn (int)(hash % 251);",
        "}",
    ])
    return "\n".join(out) + "\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--seed", type=int, required=True)
    arguments = parser.parse_args()
    print(program(arguments.seed), end="")
