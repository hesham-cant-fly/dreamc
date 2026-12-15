#!/usr/bin/env python3
"""Generate the bit-field matrix program.

Bit-fields of every width from one to sixteen bits, signed and unsigned, each
written with a value that fits, a value that has to be cut down to the width, and
a value that only a signed field of that width can hold, then read back; the
members that share the storage unit with them; compound assignment and the
stepping operators; and the offsets the fields land on. Every result is mixed
into one number the program returns, so a build of it can be compared with the
answer another compiler gives for the same file (6.7.2.1, 6.3.1.3).

Usage: bitfield_matrix.py > test/integration/programs/bitfield_matrix.c
"""

WIDTHS = range(1, 17)


def struct_name(kind, width):
    return f"fields_{kind}_{width}"


# Structs whose run of bit-fields does not fill its storage unit, so another
# member sits in the bytes the unit still has. The layout gives the run the
# bytes its bits use and the other member the rest (6.7.2.1), which is what a
# static object of the type and a returned one both have to get right.
SHARED = [
    {"name": "unit_member", "body": ["unsigned int before : 3;", "unsigned int f : 5;", "char c;", "int tail;"],
     "init": [5, 17, 3, 42], "read": ["f", "before", "c", "tail"], "offsets": ["c", "tail"]},
    {"name": "after_byte", "body": ["char c;", "unsigned int f : 3;", "int tail;"],
     "init": [3, 5, 42], "read": ["c", "f", "tail"], "offsets": ["c", "tail"]},
    {"name": "three_bytes", "body": ["unsigned int before : 3;", "unsigned int f : 10;", "unsigned int after : 4;", "int tail;"],
     "init": [5, 517, 9, 42], "read": ["before", "f", "after", "tail"], "offsets": ["tail"]},
    {"name": "span_at_byte", "body": ["char c;", "unsigned int f : 16;", "char d;"],
     "init": [3, 4660, 7], "read": ["c", "f", "d"], "offsets": ["c", "d"]},
    {"name": "full_unit", "body": ["unsigned int a : 1;", "unsigned int b : 1;", "unsigned int c : 6;", "char t;"],
     "init": [1, 0, 37, 9], "read": ["a", "b", "c", "t"], "offsets": ["t"]},
]


def shared_family():
    """The structs whose run shares its unit with another member, each with a
    static object, a copy returned by value, and its measured layout."""
    out = [
        "// A run of bit-fields that does not fill its storage unit leaves bytes that",
        "// another member of the struct takes. The run's bytes and the member's are",
        "// separate members of the type, so a static object and a returned one have to",
        "// place both the same way the C layout does (6.7.2.1).",
        "",
    ]
    for shape in SHARED:
        name = shape["name"]
        out.append(f"struct shared_{name} {{")
        for line in shape["body"]:
            out.append(f"\t{line}")
        out.append("};")
        fields = ", ".join(str(value) for value in shape["init"])
        out.append(f"static struct shared_{name} g_shared_{name} = {{{fields}}};")
        out.append(f"static struct shared_{name} give_shared_{name}(void) {{ return g_shared_{name}; }}")
        out.append("")
    for shape in SHARED:
        name = shape["name"]
        reads = "".join(f"\tsum = sum * 10 + (long)v.{field};\n" for field in shape["read"])
        greps = "".join(f"\tsum = sum * 10 + (long)g_shared_{name}.{field};\n" for field in shape["read"])
        out.append(f"static long shared_{name}(void) {{\n"
                   f"\tstruct shared_{name} v = g_shared_{name};\n"
                   f"\tlong sum = 0;\n"
                   f"{reads}"
                   f"\t// The same members of the static object itself.\n"
                   f"{greps}"
                   f"\treturn sum;\n"
                   f"}}")
        out.append(f"static long returned_{name}(void) {{\n"
                   f"\tstruct shared_{name} w = give_shared_{name}();\n"
                   f"\tlong sum = 0;\n"
                   + "".join(f"\tsum = sum * 10 + (long)w.{field};\n" for field in shape["read"]) +
                   f"\treturn sum;\n"
                   f"}}")
        out.append(f"static long where_shared_{name}(void) {{\n"
                   f"\tstruct shared_{name} v;\n"
                   f"\tlong sum = (long)sizeof(struct shared_{name}) * 1000;\n"
                   + "".join(f"\tsum += (long)((char *)&v.{field} - (char *)&v);\n" for field in shape["offsets"]) +
                   f"\t// Every byte of the static object, read as bytes.\n"
                   f"\tunsigned char *bytes = (unsigned char *)&g_shared_{name};\n"
                   f"\tint i;\n"
                   f"\tfor (i = 0; i < (int)sizeof(struct shared_{name}); i++) sum += (long)bytes[i];\n"
                   f"\treturn sum;\n"
                   f"}}")
        out.append("")
    return out


def main():
    out = [
        "// Bit-fields of every width from one to sixteen bits, signed and unsigned,",
        "// written with values that fit, that must be cut down to the width, and that",
        "// only a signed field of that width can hold, read back with the members that",
        "// share their storage unit, and measured where they land. Everything is mixed",
        "// into one number, which this program returns, so a build of it can be",
        "// compared with one another compiler makes (6.7.2.1, 6.3.1.3). Generated by",
        "// test/bitfield_matrix.py: change that, not this.",
        "",
        "static long matrix_hash;",
        "",
        "static void mix(long value) { matrix_hash = (matrix_hash * 31 + value) & 0xfffffff; }",
        "",
    ]
    for kind, base in (("u", "unsigned int"), ("s", "int")):
        for width in WIDTHS:
            name = struct_name(kind, width)
            out.append(f"struct {name} {{")
            out.append(f"\tunsigned int before : 3;")
            out.append(f"\t{base} f : {width};")
            out.append(f"\tunsigned int after : 4;")
            out.append(f"\tint tail;")
            out.append("};")
    out.append("")
    for kind, base in (("u", "unsigned int"), ("s", "int")):
        limit = "((1u << %d) - 1u)"
        for width in WIDTHS:
            name = struct_name(kind, width)
            fits = 5 if width >= 3 else 1
            # The largest value the field holds, written into it.
            widest = f"(long){limit % width}" if kind == "u" else f"(long)({limit % width} >> 1)"
            out.append(f"static long check_{name}(void) {{\n"
                       f"\tstruct {name} v;\n"
                       f"\tv.before = 5;\n"
                       f"\tv.after = 9;\n"
                       f"\tv.tail = 7;\n"
                       f"\tv.f = {fits};\n"
                       f"\tlong sum = (long)v.f;\n"
                       f"\tv.f = {widest};\n"
                       f"\tsum = sum * 10 + (long)v.f;\n"
                       f"\tv.f = 1;\n"
                       f"\tv.f += 2;\n"
                       f"\tsum = sum * 10 + (long)v.f;\n"
                       f"\tv.f++;\n"
                       f"\tv.f--;\n"
                       f"\tsum = sum * 10 + (long)v.f;\n"
                       f"\t// The members beside the field keep their own bits (6.7.2.1).\n"
                       f"\tsum = sum * 10 + (long)v.before + (long)v.after * 2 + (long)v.tail * 3;\n"
                       f"\treturn sum;\n"
                       f"}}")
            out.append(f"static long cut_{name}(void) {{\n"
                       f"\tstruct {name} v;\n"
                       f"\tv.before = 0;\n"
                       f"\tv.after = 0;\n"
                       f"\tv.tail = 0;\n"
                       f"\tv.f = 300;\n"
                       f"\treturn (long)v.f;\n"
                       f"}}")
            out.append(f"static long start_{name}(void) {{\n"
                       f"\tstruct {name} v = {{1, 3, 2, 4}};\n"
                       f"\tstruct {name} w = v;\n"
                       f"\treturn (long)w.f * 10 + (long)w.before + (long)w.after * 2 + (long)w.tail * 3;\n"
                       f"}}")
            # A bit-field has no address, so the place the storage unit ends is what
            # measures the layout: the member after the fields.
            out.append(f"static long where_{name}(void) {{\n"
                       f"\tstruct {name} v;\n"
                       f"\treturn (long)((char *)&v.tail - (char *)&v) * 100 + (long)sizeof(struct {name});\n"
                       f"}}")
            out.append("")
    out.extend(shared_family())
    out.append("int main(void) {")
    for shape in SHARED:
        out.append(f"\tmix(shared_{shape['name']}());")
        out.append(f"\tmix(returned_{shape['name']}());")
        out.append(f"\tmix(where_shared_{shape['name']}());")
    for kind in ("u", "s"):
        for width in WIDTHS:
            name = struct_name(kind, width)
            for function in ("check", "cut", "start", "where"):
                out.append(f"\tmix({function}_{name}());")
    out.append("\treturn (int)(matrix_hash % 251);")
    out.append("}")
    return "\n".join(out) + "\n"


if __name__ == "__main__":
    print(main(), end="")
